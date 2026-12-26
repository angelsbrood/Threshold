import Foundation

/// Where the planning seat oversees the executor (milestone 7, A4): every k steps, and when the
/// model ends its turn. At the signal every agent is sealed, so there the signal and the judgment
/// are the gate.
public enum OversightPoint: String, Codable, Sendable {
    case checkpoint
    case modelEnded
}

/// An overseer's answer.
public enum Oversight: Sendable, Equatable, CustomStringConvertible {
    /// The executor is on its way.
    case goOn
    /// One line to the executor, which it gets after its brief from the next step on.
    case stepIn(String)
    /// The task can't go further: the run stops cleanly, before any ask.
    case stop

    /// The answer's kind, for a report: never the line.
    public var kind: String {
        switch self {
        case .goOn: "go on"
        case .stepIn: "step in"
        case .stop: "stop"
        }
    }

    public var description: String { kind }

    /// The most characters a step-in line keeps.
    public static let maxLine = 200

    /// The answer in a writing overseer's words: its first line that starts with the words GO ON,
    /// STEP IN with a line, or STOP (case ignored); nil when none does. A step-in line is one line,
    /// trimmed, cut at `maxLine`; one with no words is no answer.
    public static func read(_ text: String) -> Oversight? {
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "*`\""))
            let upper = line.uppercased()
            func starts(_ words: String) -> Bool {
                upper.hasPrefix(words) && upper.dropFirst(words.count).first.map { !$0.isLetter } ?? true
            }
            if starts("GO ON") { return .goOn }
            if starts("STOP") { return .stop }
            if starts("STEP IN") {
                let words = line.dropFirst("STEP IN".count).drop { $0 == ":" || $0 == " " || $0 == "-" }.trimmingCharacters(in: .whitespaces)
                guard !words.isEmpty else { return nil }
                return .stepIn(String(words.prefix(maxLine)))
            }
        }
        return nil
    }
}

/// What an overseer is shown: where, at which step, the brief (the one its request log expects),
/// what else the executor was given (the plan, any earlier step-in), the executor's steps so far
/// as text, and the screen now.
public struct OversightRequest: Sendable {
    public let point: OversightPoint
    public let step: Int
    public let brief: String
    public let given: String
    public let report: String
    /// The report as a screen reads it (`StepRequest.screenedHistory`).
    public let screenedReport: String
    public let frame: Frame

    public init(point: OversightPoint, step: Int, brief: String, given: String, report: String, screenedReport: String? = nil, frame: Frame) {
        self.point = point
        self.step = step
        self.brief = brief
        self.given = given
        self.report = report
        self.screenedReport = screenedReport ?? report
        self.frame = frame
    }

    /// Of the executor's `history`, as the overseer reads it and as a screen does.
    public init(point: OversightPoint, step: Int, brief: String, given: String, history: [HistoryEntry], frame: Frame) {
        let steps = StepRequest(step: step, instructions: "", brief: "", history: history, screenshot: frame)
        self.init(point: point, step: step, brief: brief, given: given, report: steps.historyText, screenedReport: steps.screenedHistory, frame: frame)
    }

    /// The same request with nothing to tell: Threshold's own words alone.
    public var blank: OversightRequest { OversightRequest(point: point, step: 1, brief: "", given: "", report: "", frame: Frame(png: Data(), width: 0, height: 0)) }

    /// Everything in words the overseer reads, for the request log's screen.
    public var text: String { [brief, given, screenedReport].filter { !$0.isEmpty }.joined(separator: "\n") }
}

/// The planning seat's oversight (milestone 7, A4). Each answer is a request of the seat's agent,
/// recorded in its request log (step 2 on, after the plan) before it goes.
@MainActor
public protocol Overseer: AnyObject {
    var name: String { get }
    func oversee(_ request: OversightRequest, log: RequestLog, step: Int) async throws -> Oversight
}

/// The stand-in's oversight: it records each request as a real overseer's would be, and answers
/// as it's told, go on by default.
@MainActor
public final class ScriptedOverseer: Overseer {
    public let name: String
    private var answers: [Oversight]

    /// Answers `answers` in turn, then go on.
    public init(name: String = "scripted", answers: [Oversight] = []) {
        self.name = name
        self.answers = answers
    }

    public func oversee(_ request: OversightRequest, log: RequestLog, step: Int) async throws -> Oversight {
        try log.record(provider: name, step: step, brief: request.brief, text: request.text, frames: [request.frame.sha256], body: Data(request.text.utf8))
        return answers.isEmpty ? .goOn : answers.removeFirst()
    }
}
