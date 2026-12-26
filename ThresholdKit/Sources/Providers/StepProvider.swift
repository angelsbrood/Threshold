import CryptoKit
import Foundation

/// A provider adapter: it carries one request Threshold composed to a provider, and
/// returns the one reply. Each call sends exactly one request, and the adapter writes
/// that request's record to the request log as it sends it. Adapters are main-actor
/// classes, so the loop can race a step against the checkout signal.
@MainActor
public protocol StepProvider: Sendable {
    /// The provider's name in the request log, such as "openai" or "claude".
    var name: String { get }
    func step(_ request: StepRequest, log: RequestLog) async throws -> StepReply
}

/// A provider with a way out of its own to shut when its gate seals (milestone 7, A3): the local
/// executor's wire to oMLX. Closing again changes nothing.
@MainActor
public protocol ClosesAtTheSeal: AnyObject {
    func close()
}

/// One step's request, before an adapter renders it for its provider: Threshold's
/// instructions, the brief, the history Threshold keeps, and the screen as it is now.
public struct StepRequest: Sendable {
    public let step: Int
    public let instructions: String
    public let brief: String
    public let history: [HistoryEntry]
    /// The latest screenshot: the one after the last step's action, or the first.
    public let screenshot: Frame
    /// The ends of turn the loop went on from (milestone 9): only ever this agent's own words.
    public let said: [Saying]

    public init(step: Int, instructions: String, brief: String, history: [HistoryEntry], screenshot: Frame, said: [Saying] = []) {
        self.step = step
        self.instructions = instructions
        self.brief = brief
        self.history = history
        self.screenshot = screenshot
        self.said = said
    }

    /// One turn of the agent's, as a request carries it.
    public enum Turn: Sendable {
        case acted(HistoryEntry)
        /// It ended its turn: its words as they're shown (`Saying.shown`), and Threshold's reply.
        case said(step: Int, words: String, reply: String)

        var step: Int {
            switch self {
            case .acted(let entry): entry.step
            case .said(let step, _, _): step
            }
        }
    }

    /// The history, with what the agent said where it said it.
    public var turns: [Turn] {
        let acted = history.map(Turn.acted)
        guard !said.isEmpty else { return acted }
        let spoken = said.enumerated().map { place, one in
            Turn.said(step: one.step, words: Saying.shown(one.words, limit: place >= said.count - Saying.newest ? Saying.whole : Saying.older), reply: one.reply)
        }
        return (acted + spoken).sorted { $0.step < $1.step }
    }

    /// The history's line before the first step: Threshold's own words.
    public static let firstStep = "Nothing yet: this is the first step."
    /// What stands before the address a run starts at, in every run's brief.
    public static let startsAt = "The browser is already open at"
    /// The sentences code puts in every run, the same each time: they can't tell an agent anything of the person, so a request
    /// log doesn't note their words (`RequestLog.notes`). The address after `startsAt` isn't one of them.
    static let fixed = [startsAt, firstStep]

    /// The history as text, one line per step, for a provider that's sent it as text
    /// beside the latest screenshot.
    public var historyText: String {
        lines { "Step \($0.step): \($0.call) → \($0.outcome)" } said: { "Step \($0): \(Saying.introduced($1)) → \($2)" }
    }

    /// The history as a screen reads it: each call by what the agent put in it (`ToolCall.agentsWords`),
    /// each outcome whole, since a refusal repeats the call.
    public var screenedHistory: String {
        lines { "\($0.call.agentsWords) → \($0.outcome)" } said: { "\($1) → \($2)" }
    }

    /// Of what a screen reads of the history, the agent's own words alone: neither the outcomes, nor Threshold's replies.
    public var agentsOwn: String {
        turns.map { turn in
            switch turn {
            case .acted(let entry): entry.call.agentsWords
            case .said(_, let words, _): words
            }
        }.joined(separator: "\n")
    }

    private func lines(_ acted: (HistoryEntry) -> String, said: (_ step: Int, _ words: String, _ reply: String) -> String) -> String {
        let turns = turns
        guard !turns.isEmpty else { return Self.firstStep }
        return turns.map { turn in
            switch turn {
            case .acted(let entry): acted(entry)
            case .said(let step, let words, let reply): said(step, words, reply)
            }
        }.joined(separator: "\n")
    }

    /// The same request with nothing to tell: Threshold's own words alone.
    public var blank: StepRequest { StepRequest(step: 1, instructions: instructions, brief: "", history: [], screenshot: Frame(png: Data(), width: 0, height: 0)) }

    /// What the agent did, as its history gives it back: a key it pressed ("ctrl+l") tells it nothing, not even of a size "L". What it
    /// typed or said is read all the same, as its own words (`agentsWords`).
    var calls: Data { Data(history.map { "\($0.call)" }.joined(separator: "\n").utf8) }

    /// Everything in words a screen reads of this request: the brief and the history.
    public var screened: String { brief + "\n" + screenedHistory }
}

/// One step that's been taken: the call, what came of it, and the screen afterwards.
public struct HistoryEntry: Sendable {
    public let step: Int
    public let call: ToolCall
    /// What came of the call, as the model is told it: done, or why it was refused.
    public let outcome: String
    public let screenshot: Frame

    public init(step: Int, call: ToolCall, outcome: String, screenshot: Frame) {
        self.step = step
        self.call = call
        self.outcome = outcome
        self.screenshot = screenshot
    }
}

/// An end of turn the loop went on from (milestone 9; the planner, 2026-12-25): what the agent said, and
/// Threshold's fixed reply. They're the agent's own words, so carrying them back to it tells it nothing
/// new; they go to nobody else, not to an overseer, a planner or an agent that takes over from it.
public struct Saying: Sendable, Equatable {
    public let step: Int
    public let words: String
    public let reply: String

    public init(step: Int, words: String, reply: String) {
        self.step = step
        self.words = words
        self.reply = reply
    }

    /// The `newest` last ones are shown up to `whole` characters, any before them up to `older`.
    public static let newest = 2, whole = 600, older = 160

    /// `words` as a request carries them: on one line, with no quotation mark of their own and nothing
    /// that doesn't show, so that what a page made an agent say can't close its quote and pass for a line of
    /// Threshold's; then cut to `limit` characters.
    public static func shown(_ words: String, limit: Int) -> String {
        let visible = words.unicodeScalars.filter { $0.properties.isWhitespace || ![.control, .format, .surrogate, .privateUse, .unassigned].contains($0.properties.generalCategory) }
        let line = String(String.UnicodeScalarView(visible)).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let plain = String(line.map { character in character.unicodeScalars.contains { $0.properties.isQuotationMark && $0 != "'" && $0 != "’" } ? "'" : character })
        return plain.count > limit ? plain.prefix(limit) + "…" : plain
    }

    /// The agent's words in a history written as text, marked as its own.
    static func introduced(_ words: String) -> String { "\(intro) \"\(words)\"" }
    /// Threshold's own words before them.
    public static let intro = "you ended your turn and said"
}

/// The model's one reply to a step.
public enum StepReply: Sendable, Equatable {
    case toolCall(ToolCall)
    /// The model answered without asking for a tool, which ends the task's loop.
    case endTurn(String)
}

/// A screenshot as it goes to a provider, with its hash for the frame and request logs.
public struct Frame: Sendable, Equatable {
    public let png: Data
    public let width: Int
    public let height: Int
    /// SHA-256 of the PNG, in lower-case hex.
    public let sha256: String

    public init(png: Data, width: Int, height: Int) {
        self.png = png
        self.width = width
        self.height = height
        sha256 = png.sha256
    }
}

extension Data {
    /// SHA-256, in lower-case hex.
    public var sha256: String {
        SHA256.hash(data: self).map { String(format: "%02x", $0) }.joined()
    }
}
