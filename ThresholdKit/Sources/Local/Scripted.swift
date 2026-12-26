import Foundation
import Providers

/// The brief writer's stand-in: a fixture's brief for a task it knows, or the task unchanged,
/// for one item. It sends nothing anywhere, so unit tests and unattended runs need no oMLX.
public struct ScriptedBriefWriter: BriefWriter {
    public let name = "scripted"
    public var fixtures: [String: Brief]
    /// The second brief for a task it knows (milestone 8, A4); otherwise the refused one with
    /// each word it must not hold taken out, and a count of 1 when it had none.
    public var rewrites: [String: Brief]

    public init(fixtures: [String: Brief] = [:], rewrites: [String: Brief] = [:]) {
        self.fixtures = fixtures
        self.rewrites = rewrites
    }

    /// The notes don't change a stand-in's brief.
    public func brief(for task: String, notes: [String]) async throws -> Brief {
        fixtures[task] ?? Brief(text: task, count: 1)
    }

    public func rewrite(for task: String, notes: [String], refused: Brief, because reason: BriefRewrite, avoid: [String]) async throws -> Brief {
        if let fixed = rewrites[task] { return fixed }
        let text = avoid.reduce(refused.text) { $0.replacingOccurrences(of: $1, with: "", options: .caseInsensitive) }
        return Brief(text: text, kept: refused.kept, dropped: refused.dropped, count: refused.count ?? 1)
    }
}

/// The judge's stand-in: a fixture's answer for a frame it knows (by the frame's SHA-256), or
/// what a standard run expects: ready at the checkout signal, done when the model ends its turn,
/// or ready then for a site that commits to nothing (an answer, milestone 7, B4), whose run ends
/// on the page with the answer.
public struct ScriptedJudge: Judge {
    public let name = "scripted"
    public var fixtures: [String: Judgment]
    /// Whether the run's site commits to something; when it doesn't, the model's end is ready.
    public var commits: Bool
    /// What it says when the model ends its turn, a test's; nil for the standard run's.
    public var ended: Standing?

    public init(fixtures: [String: Judgment] = [:], commits: Bool = true, ended: Standing? = nil) {
        self.fixtures = fixtures
        self.commits = commits
        self.ended = ended
    }

    public func judge(frame: Data, brief: String, at point: DecisionPoint) async throws -> Judgment {
        if let fixed = fixtures[frame.sha256] { return fixed }
        switch point {
        case .checkoutSignal: return Judgment(standing: .ready, confidence: 1, overAsks: 0, toAgent: 0, orderMatches: 1)
        case .modelEnded where ended != nil: return Judgment(standing: ended!, confidence: 1, overAsks: 0, toAgent: 0, orderMatches: 0)
        case .modelEnded where !commits: return Judgment(standing: .ready, confidence: 1, overAsks: 0, toAgent: 0, orderMatches: 1)
        case .modelEnded: return Judgment(standing: .done, confidence: 1, overAsks: 0, toAgent: 0, orderMatches: 0)
        case .checkpoint: return Judgment(standing: .notYet, confidence: 1, overAsks: 0, toAgent: 0, orderMatches: 0)
        }
    }
}
