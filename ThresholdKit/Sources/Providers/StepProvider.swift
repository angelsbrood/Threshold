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

    public init(step: Int, instructions: String, brief: String, history: [HistoryEntry], screenshot: Frame) {
        self.step = step
        self.instructions = instructions
        self.brief = brief
        self.history = history
        self.screenshot = screenshot
    }

    /// The history's line before the first step: Threshold's own words.
    public static let firstStep = "Nothing yet: this is the first step."

    /// The history as text, one line per step, for a provider that's sent it as text
    /// beside the latest screenshot.
    public var historyText: String {
        guard !history.isEmpty else { return Self.firstStep }
        return history.map { "Step \($0.step): \($0.call) → \($0.outcome)" }.joined(separator: "\n")
    }

    /// The history as a screen reads it: each call by what the agent put in it (`ToolCall.agentsWords`),
    /// each outcome whole, since a refusal repeats the call.
    public var screenedHistory: String {
        guard !history.isEmpty else { return Self.firstStep }
        return history.map { "\($0.call.agentsWords) → \($0.outcome)" }.joined(separator: "\n")
    }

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
