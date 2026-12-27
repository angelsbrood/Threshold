import Foundation
import Handoff
import Invariants
import Link
import Local
import Providers

/// One agent of a run (milestone 7, A2): its role, seat and engine (and so whether it's inside
/// the trust domain), its own request log (armed with the tripwire and the screen, and expecting
/// its own input), its own seal, and, for Claude, its own adapter, whose processes its checks
/// follow. A run holds an agent for each seat it fills past orchestration; every one is sealed at
/// the signal.
@MainActor
public final class RunAgent {
    /// What the agent does in the task, as the card names it.
    public enum Role: String, Sendable, CaseIterable {
        case executor
        case planner
        /// A second executor, for the one time a run goes back to put its last page right (milestone
        /// 9): the first's seal closed at the signal, and never opens again.
        case second = "second executor"
        /// The agent inside that goes on where the outside executor ended its turn (`Finisher`; milestone 9).
        case finisher
        /// A second agent inside, for the one time home goes back from the last page (`HomeReturn`; milestone 9).
        case returner = "second finisher"

        /// Whether it's inside whatever plays it.
        var isHomes: Bool { self == .finisher || self == .returner }
    }

    public let role: Role
    public let seat: Seat
    public let engine: Engine
    public let seal: any AgentSeal
    public let requests: RequestLog
    /// Claude's adapter, when Claude fills the seat.
    public let claude: ClaudeProvider?
    /// The local model's own wire, when a model on oMLX fills the seat (milestone 7, A3–A4): the
    /// executor's or the planner's. Row 14 checks it.
    public let local: (any LocalWired)?

    /// One that finishes a run at home is inside whatever plays it: `Options.check` takes no other, and a test's stand-in has no engine of its own.
    public var isInside: Bool { role.isHomes || engine.isInside }

    init(role: Role, seat: Seat, engine: Engine, seal: any AgentSeal, requests: RequestLog, claude: ClaudeProvider?, local: (any LocalWired)? = nil) {
        self.role = role
        self.seat = seat
        self.engine = engine
        self.seal = seal
        self.requests = requests
        self.claude = claude
        self.local = local
    }

    /// "the executor (claude)", for a report's line.
    public var name: String { "the \(role.rawValue) (\(engine.name))" }

    /// The request log's file for a role: the executor's keeps milestone 1's name.
    static func requestLogName(_ role: Role) -> String {
        switch role {
        case .executor: "requests.jsonl"
        case .planner: "requests-planner.jsonl"
        case .second: "requests-second.jsonl"
        case .finisher: "requests-finisher.jsonl"
        case .returner: "requests-returner.jsonl"
        }
    }

    /// The request logs a run's folder holds that any request was written to: of every agent asked anything, whatever the run says of them.
    static func requestLogs(in folder: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])) ?? []).filter { file in
            file.lastPathComponent.hasPrefix("requests") && file.pathExtension == "jsonl" && (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize != 0
        }
    }

    /// Row 17's edge 1, for an outside agent: the brief, in every request it was sent, screened by
    /// its request log. `planted` is a detail the screen looks for, for the control.
    func briefEdge(planted: String?) -> Edge {
        Edge(from: "orchestration", to: "the \(role.rawValue)", kind: .brief, crossings: requests.records.count,
             stopped: requests.trips.filter { $0.kind == .screen }.count, armed: requests.screenSize,
             controlCaught: planted.map { requests.wouldStop("A planted sentence: \($0).") })
    }

    /// Row 14's record of a local agent's wire: its sent count should be its request log's
    /// records (each step's, and each retry; the planner's one), and its images the frames those
    /// carried. Nil for an agent with no wire of its own.
    func localBoundary() -> LocalBoundary? {
        guard let local else { return nil }
        let wire = local.wire
        let records = requests.records
        return LocalBoundary(wire: .init(host: wire.endpoint.host, requests: wire.records.map { .init(time: $0.time, outcome: $0.outcome.rawValue, images: $0.images) },
                                         isClosed: wire.isClosed, control: wire.control()?.rawValue, made: records.count,
                                         framesSent: records.map(\.frames.count).reduce(0, +)),
                             closedAt: local.closedAt)
    }

    /// The agent on the card: its role, engine and side, and its own seconds.
    func footprint(brief: String?, wroteBrief: Bool, steps: Int, seconds: Int) -> Footprint.Agent {
        Footprint.Agent(provider: engine.name, brief: brief, wroteBrief: wroteBrief, sawNoValue: requests.trips.isEmpty, steps: steps, seconds: seconds,
                        role: role.rawValue, engine: engine.name, inside: isInside, ownSeconds: Int(seal.busy.components.seconds))
    }
}

/// What a planner is made from, for `Orchestrator.Options.planners`: the seat's engine and the run's folder.
public struct PlannerRequest: Sendable {
    public let engine: Engine
    public let folder: URL
}

extension Orchestrator.Options {
    /// Whether a Claude agent fills a seat: executing, or planning and overseeing (A4).
    public var seatsClaude: Bool { execution == .claude || planning == .claude }

    /// The run's share of the current milestone's Claude ledger (`ClaudeBudget.current`), or nil
    /// when no seat is Claude's (milestone 7, A9; the milestone follows `current` since
    /// milestone 8, B1). Every request its Claude agents make, the planner's and overseer's as
    /// the executor's, is entered under the milestone and the agent's seat, and the run starts
    /// only with room for its step limit. `run` and the Mac app's tasks take their budgets here.
    /// The pass is the run's folder, counted from the runs folder when it's there.
    public func milestoneBudget(ledger: URL = ThresholdPaths.claudeUse, milestoneCap: Int = ClaudeBudget.current.cap) throws -> ClaudeBudget? {
        guard seatsClaude else { return nil }
        let runs = ThresholdPaths.runs.path + "/"
        let pass = out.path.hasPrefix(runs) ? String(out.path.dropFirst(runs.count)) : out.lastPathComponent
        return try ClaudeBudget(ledger: ClaudeLedger(url: ledger), pass: pass, cap: stepLimit, milestoneCap: milestoneCap, milestone: ClaudeBudget.current.milestone)
    }
}
