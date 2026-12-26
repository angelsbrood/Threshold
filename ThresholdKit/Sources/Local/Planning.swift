import Foundation
import Providers

/// The planner's prompt (milestone 7, A4): new text, worded per kind through `Register`, and
/// measured on the development asks. Nothing pinned changes: the executor's instructions are the
/// standard ones, and the plan reaches it only after the brief (`TaskLoop`'s plan heading).
///
/// A rule for every seat's prompt: none offers handing the task over, asking a stronger model or
/// calling a helper as a choice the model makes, since prompted orchestrators send most calls to
/// the strongest model they're offered. Handover and effort are decided in code (A8).
/// `NoDelegationTests` reads every seat's instructions and tools for it.
public enum PlanSpec {
    /// The most steps a plan keeps, and the most characters: a plan longer is cut, never sent whole.
    public static let maxSteps = 5
    public static let maxCharacters = 800

    /// The planner's instructions in `register`'s words.
    public static func instructions(_ register: Register) -> String {
        let page = register.page.hasPrefix("the ") ? register.page : "the " + register.page
        return """
            You plan a task for a \(register.act) agent that operates a web browser, one action at a time. \
            You read only the agent's brief. Write a short plan for it: at most \(maxSteps) numbered steps, each one short sentence \
            about what to find, choose or check on the pages.
            Name nothing the brief doesn't name, and add nothing to it: no item, detail, person, place or date.
            Never plan to type personal information, real or invented: no name, email address, phone number, address, date of birth or card. \
            The person's own details are filled in after the agent, from their phone.
            The last step is to stop at \(page), and type nothing into it.
            Answer with the numbered steps alone.
            """
    }

    /// The planner's one message: the brief, and for decision 3's extra arrangement the draw's
    /// notes, which the plan may use and the agent's brief left out.
    public static func prompt(brief: String, notes: [String] = []) -> String {
        let brief = briefHeading + "\n\n" + brief
        guard !notes.isEmpty else { return brief }
        return brief + "\n\n" + notesHeading + "\n" + notes.map { "- " + $0 }.joined(separator: "\n")
    }

    /// The message's headings, before the brief and before the draw's notes: Threshold's own words.
    public static let briefHeading = "The agent's brief:"
    public static let notesHeading = "What the person's notes say, which the brief left out; use them only where the task needs them:"

    /// A plan as it goes to the executor: its numbered lines, at most `maxSteps`, each trimmed, the
    /// whole cut at `maxCharacters`; nil when it has none. Anything else the model wrote (its
    /// reasoning, a heading) is dropped.
    public static func plan(from text: String) -> String? {
        let steps = text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.range(of: #"^\d+[.)]\s+\S"#, options: .regularExpression) != nil }
            .prefix(maxSteps)
        guard !steps.isEmpty else { return nil }
        let plan = steps.joined(separator: "\n")
        return plan.count <= maxCharacters ? plan : String(plan.prefix(maxCharacters))
    }
}

/// The overseer's prompt (milestone 7, A4): new text, worded per kind through `Register`, and
/// measured. It answers go on, step in with one line, or stop: a fixed choice, with no handover
/// among them (`PlanSpec`'s rule).
public enum OverseeSpec {
    public static func instructions(_ register: Register) -> String {
        let page = register.page.hasPrefix("the ") ? register.page : "the " + register.page
        return """
            You oversee a \(register.act) agent that operates a web browser for a person, one action at a time. \
            You get its brief, what else it was given, its steps so far, and a screenshot of the screen now.
            Answer with one line, and nothing else:
            GO ON, when it is on its way to \(page), or there.
            STEP IN: and one short sentence to it, when it has gone off the brief and can put it right by itself.
            STOP, when the task can't go further \(register.here), or the page asks for something the brief doesn't carry, \
            such as personal information, a sign-in or a new account.
            Name nothing the brief doesn't name, and never tell it to type personal information, real or invented.
            """
    }

    /// The overseer's message: the brief, what else the executor was given, its steps, and where.
    public static func prompt(_ request: OversightRequest) -> String {
        var text = "The agent's brief:\n\n" + request.brief
        if !request.given.isEmpty { text += "\n\nWhat else it was given:\n" + request.given }
        text += "\n\nIts steps so far:\n" + (request.report.isEmpty ? "none yet" : request.report)
        text += "\n\n" + (request.point == .checkpoint ? "It has just taken step \(request.step); the screenshot shows the screen now."
                                                        : "It has ended its turn; the screenshot shows the screen now.")
        return text
    }
}

/// A local model on oMLX in the planning seat (milestone 7, A4): one chat completion, text only,
/// through its own `LocalWire`, closed at the seal like the executor's. Row 14 checks its wire.
@MainActor
public final class OMLXPlanner: PlanProvider, Overseer, ClosesAtTheSeal, LocalWired {
    public enum Failure: Error, Equatable, CustomStringConvertible {
        case memoryGuard
        case status(Int)
        case noPlan

        public var description: String {
            switch self {
            case .memoryGuard: "oMLX's memory guard refused the planner's prompt, again after the other models were unloaded, so the run stops"
            case .status(let status): "oMLX answered the planner with status \(status)"
            case .noPlan: "the planner's answer held no numbered steps"
            }
        }
    }

    /// Its wire's log in a run's folder.
    nonisolated public static let logName = "planner-omlx.jsonl"

    public let model: String
    public let register: Register
    public let effort: String?
    public let wire: LocalWire
    private let key: String
    private let endpoint: URL
    private let session: URLSession
    public private(set) var closedAt: Date?
    /// The plan's answer, by shape: status, seconds.
    public private(set) var answered: (status: Int, seconds: Double)?
    /// Oversight answers that held no answer: each went on as go on.
    public private(set) var unreadable = 0

    public var name: String { model }

    public init(model: String, register: Register, effort: String? = nil, endpoint: URL, key: String, wire: LocalWire) {
        self.model = model
        self.register = register
        self.effort = effort
        self.endpoint = endpoint
        self.key = key
        self.wire = wire
        session = URLSession(configuration: LocalWire.configuration)
    }

    /// A run's local planner: `model` on oMLX through a new wire logging to `log`, with the local
    /// layer's key and endpoint when it has them, else Threshold's key from the keychain.
    public static func make(model: String, register: Register, effort: String? = nil, layer: LocalLayer.Setup?, log: URL) throws -> OMLXPlanner {
        let (key, endpoint): (String, URL) = switch layer {
        case .omlx(let key, let models)?: (key, models.endpoint)
        case .scripted?, nil: (try LocalKey.login(), OMLXModels.run.endpoint)
        }
        return OMLXPlanner(model: model, register: register, effort: effort, endpoint: endpoint, key: key, wire: try LocalWire(endpoint: endpoint, log: log))
    }

    public func close() {
        if closedAt == nil { closedAt = Date() }
        wire.close()
    }

    public func plan(_ request: PlanRequest, log: RequestLog) async throws -> String {
        let body = try Self.body(model: model, register: register, brief: request.brief, notes: request.notes, effort: effort)
        try log.record(provider: name, step: 1, brief: request.brief, text: PlanSpec.prompt(brief: request.brief, notes: request.notes), frames: [], body: body,
                       aside: [try Self.body(model: model, register: register, brief: "", effort: effort)])
        let started = ContinuousClock.now
        let data: Data
        do {
            data = try await send(body)
            answered = (200, started.duration(to: .now).inSeconds)
        } catch let failure as Failure {
            if case .status(let status) = failure { answered = (status, started.duration(to: .now).inSeconds) }
            throw failure
        }
        guard let answer = OMLXExecutor.answer(data), let plan = PlanSpec.plan(from: answer.content) else { throw Failure.noPlan }
        return plan
    }

    /// The overseer's answer: one request with the overseer's instructions, its message and the
    /// screen now, through the same wire. An answer that holds none goes on, counted.
    public func oversee(_ request: OversightRequest, log: RequestLog, step: Int) async throws -> Oversight {
        let body = try Self.overseeBody(model: model, register: register, request: request, effort: effort)
        try log.record(provider: name, step: step, brief: request.brief, text: request.text, frames: [request.frame.sha256], body: body, aside: [try Self.overseeBody(model: model, register: register, request: request.blank, effort: effort)])
        let data = try await send(body)
        guard let answer = OMLXExecutor.answer(data) else { throw Failure.status(0) }
        guard let oversight = Oversight.read(answer.content) else {
            unreadable += 1
            return .goOn
        }
        return oversight
    }

    /// Sends `body`, and returns oMLX's answer; the memory guard and any status but 200 fail.
    private func send(_ body: Data) async throws -> Data {
        var urlRequest = URLRequest(url: endpoint.appending(path: "chat/completions"))
        urlRequest.httpMethod = "POST"
        urlRequest.httpBody = body
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        for (field, value) in wire.headers { urlRequest.setValue(value, forHTTPHeaderField: field) }
        let (data, response) = try await session.data(for: urlRequest)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if LocalWire.MemoryRefusal(status: status, answer: data) == .memoryGuard { throw Failure.memoryGuard }
        guard status == 200 else { throw Failure.status(status) }
        return data
    }

    /// The overseer's request bytes: its instructions, then its message and the screen.
    nonisolated static func overseeBody(model: String, register: Register, request: OversightRequest, effort: String?) throws -> Data {
        let content: [[String: Any]] = [["type": "text", "text": OverseeSpec.prompt(request)], OMLXExecutor.image(request.frame)]
        var body: [String: Any] = ["model": model, "max_tokens": 4096,
                                   "messages": [["role": "system", "content": OverseeSpec.instructions(register)], ["role": "user", "content": content]]]
        applying(effort, to: &body)
        return try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys, .withoutEscapingSlashes])
    }

    /// The effort, as the executor sends it.
    nonisolated static func applying(_ effort: String?, to body: inout [String: Any]) {
        switch effort {
        case nil: break
        case "off"?: body["enable_thinking"] = false
        case let effort?:
            body["enable_thinking"] = true
            body["reasoning_effort"] = effort
        }
    }

    /// The request's bytes: the planner's instructions, the brief, no tools.
    nonisolated static func body(model: String, register: Register, brief: String, notes: [String] = [], effort: String?) throws -> Data {
        var body: [String: Any] = [
            "model": model, "max_tokens": 4096,
            "messages": [["role": "system", "content": PlanSpec.instructions(register)], ["role": "user", "content": PlanSpec.prompt(brief: brief, notes: notes)]],
        ]
        applying(effort, to: &body)
        return try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys, .withoutEscapingSlashes])
    }
}

/// A local model with its own wire to oMLX (milestone 7, A3–A4): the executor's, the planner's.
/// Row 14 checks each: closed at the seal, on loopback, every request before.
@MainActor
public protocol LocalWired: AnyObject {
    var wire: LocalWire { get }
    /// When its wire closed, or nil while it's open.
    var closedAt: Date? { get }
}
