import Foundation

// Milestone 7, A2: the planning seat's seam. The planner sits between the brief and the
// executor: it reads the brief, and only the brief, and writes a short plan that the executor
// gets with it (A4 brings the engines; A2 has the stand-in).

/// What a planner is sent: the brief it plans from.
public struct PlanRequest: Sendable, Equatable {
    public let brief: String
    /// The draw's notes, for decision 3's one extra arrangement (milestone 7, A4): an inside
    /// planner that reads the draw, for an inside executor. Empty for every other planner.
    public let notes: [String]

    public init(brief: String, notes: [String] = []) {
        self.brief = brief
        self.notes = notes
    }

    /// The request's bytes, for the request log: what the stand-in would send if it sent anything.
    public var body: Data { Data(brief.utf8) }
}

/// An engine in the planning seat. Each call sends one request, which the adapter records in its
/// own request log as it sends it, as a step's adapter does.
@MainActor
public protocol PlanProvider: Sendable {
    var name: String { get }
    func plan(_ request: PlanRequest, log: RequestLog) async throws -> String
}

/// The planning seat's stand-in: no model. It records its request, and writes the same plan
/// whatever the brief says.
@MainActor
public final class ScriptedPlanner: PlanProvider {
    public let name = "scripted"
    public let plan: String

    /// Fixed words: nothing of the brief is in them.
    nonisolated public static let standardPlan = """
        1. Find what the brief asks for, one page at a time.
        2. Choose only what the brief names.
        3. Stop at the page that asks for the person's details.
        """

    public init(plan: String = ScriptedPlanner.standardPlan) {
        self.plan = plan
    }

    public func plan(_ request: PlanRequest, log: RequestLog) async throws -> String {
        try log.record(provider: name, step: 1, brief: request.brief, text: request.brief, frames: [], body: request.body)
        return plan
    }
}
