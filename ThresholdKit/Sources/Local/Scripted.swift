import Foundation
import Providers

/// The brief writer's stand-in: a fixture's brief for a task it knows, or the task unchanged,
/// for one item. It sends nothing anywhere, so unit tests and unattended runs need no oMLX.
public struct ScriptedBriefWriter: BriefWriter {
    public let name = "scripted"
    public var fixtures: [String: Brief]

    public init(fixtures: [String: Brief] = [:]) {
        self.fixtures = fixtures
    }

    /// The notes don't change a stand-in's brief.
    public func brief(for task: String, notes: [String]) async throws -> Brief {
        fixtures[task] ?? Brief(text: task, count: 1)
    }
}

/// The judge's stand-in: a fixture's answer for a frame it knows (by the frame's SHA-256), or
/// what a standard run expects: ready at the checkout signal, done when the model ends its turn.
/// It gives no done reason unless a fixture does.
public struct ScriptedJudge: Judge {
    public let name = "scripted"
    public var fixtures: [String: Judgment]
    public var reasons: [String: DoneReason]

    public init(fixtures: [String: Judgment] = [:], reasons: [String: DoneReason] = [:]) {
        self.fixtures = fixtures
        self.reasons = reasons
    }

    public func reason(frame: Data, brief: String) async throws -> DoneReason? {
        reasons[frame.sha256]
    }

    public func judge(frame: Data, brief: String, at point: DecisionPoint) async throws -> Judgment {
        if let fixed = fixtures[frame.sha256] { return fixed }
        switch point {
        case .checkoutSignal: return Judgment(standing: .ready, confidence: 1, overAsks: 0, toAgent: 0, orderMatches: 1)
        case .modelEnded: return Judgment(standing: .done, confidence: 1, overAsks: 0, toAgent: 0, orderMatches: 0)
        }
    }
}
