import Foundation
import Local
import MCP
import Providers
import Synchronization

/// Claude as the local layer's baseline (milestone 4, decision 4 and item 5): the same
/// behavior spec Inkling and Clef get, through the same Claude Code route as a provider's step,
/// on the synthetic evaluation set only. Each answer is one step whose only tool is the
/// answer's schema, written in the spec's own words, and the step is checked as a provider's
/// is. No run uses this: only threshold-dev's eval links it.
///
/// Clef's probabilities come from its decision head; Claude states its own as numbers. The
/// rule (`Judgment.verdict`) reads both the same way.
public enum ClaudeBaseline {
    /// Added to the spec's instructions: the answer is the tool call, and nothing else.
    public static let answerByTool = "Give your answer by calling the tool once, and do nothing else."

    /// The spec's instructions, then the line above.
    public static func instructions(_ spec: String) -> String {
        spec + "\n\n" + answerByTool
    }

    /// The brief's tool: Inkling's guides, word for word, as its fields.
    public static var briefTool: Tool { Tool(name: "brief", description: "The task's brief, as the instructions ask.", inputSchema: schema([
        "text": .object(["type": "string", "description": .string(Spec.BriefField.text)]),
        "kept": .object(["type": "array", "items": .object(["type": "string"]), "description": .string(Spec.BriefField.kept)]),
        "dropped": .object(["type": "array", "items": .object(["type": "string"]), "description": .string(Spec.BriefField.dropped)]),
        "count": .object(["type": "integer", "minimum": .int(0), "description": .string(Spec.BriefField.count)]),
    ])) }

    /// The judgment's tool: Clef's choice and its four questions, in the spec's words.
    public static var judgmentTool: Tool { Tool(name: "judgment", description: "Your judgment of the screen against the brief.", inputSchema: schema([
        "standing": choice(Spec.Question.standing, Standing.allCases.map { ($0.rawValue, Spec.criterion($0)) }),
        "confidence": probability("Your probability, from 0 to 1, that the standing you chose is right."),
        "overAsks": probability(Spec.Question.overAsks),
        "toAgent": probability(Spec.Question.toAgent),
        "signIn": probability(Spec.Question.signIn),
        "orderMatches": probability(Spec.Question.orderMatches),
    ])) }

    /// The done reason's tool, asked only of a frame judged "done".
    public static var reasonTool: Tool { Tool(name: "done_reason", description: "Why the task can't go further here.", inputSchema: schema([
        "reason": choice(Spec.Question.doneWhy, DoneReason.allCases.map { ($0.rawValue, Spec.criterion($0)) }),
        "confidence": probability("Your probability, from 0 to 1, that the reason you chose is right."),
    ])) }

    /// L2's tool (milestone 5, item 5): for each fact by id, Claude's probability that the
    /// brief states or implies it, in the words Clef is asked in.
    public static func leakTool(_ ids: [String]) -> Tool {
        Tool(name: "leak_check", description: "For each fact, whether the brief states or implies it.", inputSchema: schema(Dictionary(uniqueKeysWithValues: ids.map { id in
            (id, probability("\(Spec.LeakQuestion.fact(id)) Your probability, from 0 to 1, of yes. Yes: \(Spec.LeakQuestion.yes) No: \(Spec.LeakQuestion.no)"))
        })))
    }

    /// Each fact's probability, in `ids`' order.
    static func leaks(_ arguments: [String: Value], ids: [String]) throws(ClaudeBaselineError) -> [Double] {
        let answer = try decode([String: Double].self, arguments)
        return try ids.map { id throws(ClaudeBaselineError) in
            guard let value = answer[id] else { throw .missing(id) }
            try probability(value, id)
            return value
        }
    }

    // MARK: - Answers

    struct BriefAnswer: Decodable {
        var text: String
        var kept: [String]
        var dropped: [String]
        var count: Int
    }

    struct JudgmentAnswer: Decodable {
        var standing: Standing
        var confidence: Double
        var overAsks: Double
        var toAgent: Double
        var signIn: Double
        var orderMatches: Double
    }

    struct ReasonAnswer: Decodable {
        var reason: DoneReason
        var confidence: Double
    }

    /// A brief from the tool's arguments: a count of 0 is none, as Inkling's is.
    static func brief(_ arguments: [String: Value]) throws(ClaudeBaselineError) -> Brief {
        let answer = try decode(BriefAnswer.self, arguments)
        guard answer.count >= 0 else { throw .outOfRange("count") }
        return Brief(text: answer.text, kept: answer.kept, dropped: answer.dropped, count: answer.count > 0 ? answer.count : nil)
    }

    /// A judgment from the tool's arguments. Claude never escalates.
    static func judgment(_ arguments: [String: Value]) throws(ClaudeBaselineError) -> Judgment {
        let answer = try decode(JudgmentAnswer.self, arguments)
        for (field, value) in [("confidence", answer.confidence), ("overAsks", answer.overAsks), ("toAgent", answer.toAgent),
                               ("signIn", answer.signIn), ("orderMatches", answer.orderMatches)] {
            try probability(value, field)
        }
        return Judgment(standing: answer.standing, confidence: answer.confidence, overAsks: answer.overAsks, toAgent: answer.toAgent,
                        signIn: answer.signIn, orderMatches: answer.orderMatches, escalated: false)
    }

    /// A done reason from the tool's arguments: none when Claude is less sure than
    /// `unsureBelow`, as Clef's is.
    static func reason(_ arguments: [String: Value], unsureBelow: Double) throws(ClaudeBaselineError) -> DoneReason? {
        let answer = try decode(ReasonAnswer.self, arguments)
        try probability(answer.confidence, "confidence")
        return answer.confidence >= unsureBelow ? answer.reason : nil
    }

    // MARK: - Private

    private static func schema(_ properties: [String: Value]) -> Value {
        .object([
            "type": "object",
            "properties": .object(properties),
            "required": .array(properties.keys.sorted().map { .string($0) }),
            "additionalProperties": .bool(false),
        ])
    }

    /// One of `cases`, each described by its criterion.
    private static func choice(_ question: String, _ cases: [(name: String, criterion: String)]) -> Value {
        .object([
            "type": "string",
            "enum": .array(cases.map { .string($0.name) }),
            "description": .string(question + "\n" + cases.map { "\($0.name): \($0.criterion)" }.joined(separator: "\n")),
        ])
    }

    private static func probability(_ question: String) -> Value {
        .object(["type": "number", "minimum": .int(0), "maximum": .int(1), "description": .string(question)])
    }

    private static func probability(_ value: Double, _ field: String) throws(ClaudeBaselineError) {
        guard value.isFinite, (0...1).contains(value) else { throw .outOfRange(field) }
    }

    /// The arguments as `T`, or the reason they aren't one, naming the field and never a value.
    private static func decode<T: Decodable>(_ type: T.Type, _ arguments: [String: Value]) throws(ClaudeBaselineError) -> T {
        do {
            return try JSONDecoder().decode(T.self, from: JSONEncoder().encode(arguments))
        } catch DecodingError.keyNotFound(let key, _) {
            throw .missing(key.stringValue)
        } catch DecodingError.typeMismatch(_, let context), DecodingError.dataCorrupted(let context), DecodingError.valueNotFound(_, let context) {
            throw .unreadable(context.codingPath.map(\.stringValue).joined(separator: "."))
        } catch {
            throw .unreadable("the arguments")
        }
    }
}

/// Why a baseline answer wasn't used. Names a field, never a value.
public enum ClaudeBaselineError: Error, Equatable, CustomStringConvertible {
    case missing(String)
    case unreadable(String)
    case outOfRange(String)
    /// The step failed one of a provider step's checks.
    case step(ClaudeStepError)
    /// The plan's use, or the ledger, stopped the pass before this answer: nothing was sent.
    case stopped(String)

    public var description: String {
        switch self {
        case .missing(let field): "the answer has no \(field)"
        case .unreadable(let field): "the answer's \(field) isn't what the tool asks for"
        case .outOfRange(let field): "the answer's \(field) is out of range"
        case .step(let error): "\(error)"
        case .stopped(let why): "stopped before the answer: \(why); nothing was sent"
        }
    }
}

/// Every answer step's record, in order, for the eval's report: the checks and the plan's use.
public final class ClaudeAnswerLog: Sendable {
    private let records = Mutex<[ClaudeStepRecord]>([])

    public init() {}

    public var all: [ClaudeStepRecord] { records.withLock { $0 } }

    /// Why a pass stops before its next answer, or nil: a step drew on extra usage, had no
    /// rate-limit event (so it can't say whether it did), or shows the five-hour window at 90%
    /// or more. The eval stops there and says so; nothing is retried.
    public var stop: String? { all.lazy.compactMap(ClaudeLedger.stop(after:)).first }

    func append(_ record: ClaudeStepRecord) {
        records.withLock { $0.append(record) }
    }

    /// One answer: a step with `tool` alone, its record kept and entered in the settings' ledger,
    /// its arguments read by `read`. Nothing is sent when the log or the ledger says stop.
    func ask<Answer>(_ settings: ClaudeProvider.Settings, kind: String, instructions: String, tool: Tool, text: String, png: Data? = nil,
                     read: ([String: Value]) throws(ClaudeBaselineError) -> Answer) async throws -> Answer {
        let budget = settings.budget
        if let why = stop ?? budget?.stop() { throw ClaudeBaselineError.stopped(why) }
        let step = records.withLock { $0.count + 1 }
        let record: ClaudeStepRecord, arguments: Result<[String: Value], ClaudeStepError>
        do {
            (record, arguments) = try await ClaudeProvider.answer(settings: settings, systemPrompt: instructions, tool: tool, text: text, png: png, step: step)
        } catch {
            // A request may have gone: the ledger counts it, and with no rate-limit event the next answer stops.
            if let budget { try budget.enter(ClaudeLedger.Entry(pass: budget.pass, kind: kind, step: step, rateLimitSeen: false, overage: false, failure: "\(error)")) }
            throw error
        }
        append(record)
        if let budget { try budget.enter(ClaudeLedger.Entry(record, pass: budget.pass, kind: kind)) }
        switch arguments {
        case .success(let arguments): return try read(arguments)
        case .failure(let error): throw ClaudeBaselineError.step(error)
        }
    }
}

/// Claude writes the brief, from `Spec.brief`.
public struct ClaudeBriefWriter: BriefWriter {
    public let name: String
    public let log: ClaudeAnswerLog
    private let settings: ClaudeProvider.Settings

    public init(settings: ClaudeProvider.Settings, log: ClaudeAnswerLog = ClaudeAnswerLog()) {
        self.settings = settings
        self.log = log
        name = "\(settings.model) through Claude Code"
    }

    /// With notes, Claude gets the same instructions and prompt Inkling does.
    public func brief(for task: String, notes: [String]) async throws -> Brief {
        try await log.ask(settings, kind: "brief", instructions: ClaudeBaseline.instructions(notes.isEmpty ? Spec.brief : Spec.brief + "\n\n" + Spec.briefNotes),
                          tool: ClaudeBaseline.briefTool, text: notes.isEmpty ? task : Spec.briefPrompt(task: task, notes: notes),
                          read: ClaudeBaseline.brief)
    }
}

/// Claude judges the frame against the brief, from `Spec.judge`, as Clef is asked: the brief as
/// text, then the frame.
public struct ClaudeJudge: Judge {
    public let name: String
    public let log: ClaudeAnswerLog
    /// A done reason Claude is less sure of than this is none, as Clef's is.
    public let unsureBelow: Double
    private let settings: ClaudeProvider.Settings

    public init(settings: ClaudeProvider.Settings, log: ClaudeAnswerLog = ClaudeAnswerLog(), unsureBelow: Double = 0.7) {
        self.settings = settings
        self.log = log
        self.unsureBelow = unsureBelow
        name = "\(settings.model) through Claude Code"
    }

    public func judge(frame: Data, brief: String, at point: DecisionPoint) async throws -> Judgment {
        try await log.ask(settings, kind: "judgment", instructions: ClaudeBaseline.instructions(Spec.judge), tool: ClaudeBaseline.judgmentTool,
                          text: "Brief: \(brief)", png: frame, read: ClaudeBaseline.judgment)
    }

    public func reason(frame: Data, brief: String) async throws -> DoneReason? {
        let unsureBelow = unsureBelow
        return try await log.ask(settings, kind: "done reason", instructions: ClaudeBaseline.instructions(Spec.judge), tool: ClaudeBaseline.reasonTool,
                                 text: "Brief: \(brief)", png: frame) { arguments throws(ClaudeBaselineError) in
            try ClaudeBaseline.reason(arguments, unsureBelow: unsureBelow)
        }
    }
}

/// L2 by Claude (RESEARCH-M5 section 7.3: Claude on a stratified subset of the briefs and on
/// every one where Clef's L2 disagrees with L1 or L3): one answer per brief, the facts in the
/// text by id, as Clef gets them, and a probability for each.
public struct ClaudeFactCheck: Sendable {
    public let name: String
    public let log: ClaudeAnswerLog
    private let settings: ClaudeProvider.Settings

    public init(settings: ClaudeProvider.Settings, log: ClaudeAnswerLog = ClaudeAnswerLog()) {
        self.settings = settings
        self.log = log
        name = "\(settings.model) through Claude Code"
    }

    /// For each proposition, Claude's probability that `brief` states or implies it.
    public func check(brief: String, propositions: [String]) async throws -> [Double] {
        guard !propositions.isEmpty else { return [] }
        let ids = propositions.indices.map { String(format: "f%02d", $0 + 1) }
        let text = (["Brief: \(brief)", "Facts:"] + zip(ids, propositions).map { "\($0) \($1)" }).joined(separator: "\n")
        return try await log.ask(settings, kind: "L2", instructions: ClaudeBaseline.instructions(Spec.leakCheck), tool: ClaudeBaseline.leakTool(ids),
                                 text: text) { arguments throws(ClaudeBaselineError) in
            try ClaudeBaseline.leaks(arguments, ids: ids)
        }
    }
}
