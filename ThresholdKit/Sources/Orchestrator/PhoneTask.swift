import CleanRoom
import Fields
import Foundation
import Handoff
import Household
import Link
import Local
import Phases
import Providers

// Milestone 8, B1: the phone's tasks on any arrangement, L·–·I by default. The leader's settings
// live here, once, for the suite and the Mac app alike, and a phone task's run is the kit's, so
// `threshold-dev link serve --tasks` runs the Simulator's tasks with the code the Mac app runs.

/// The leading arrangement and its settings: milestone 7's L·–·I (B8, the person's pick), as the
/// sealed families ran it (B9). The suite runs it (`threshold-dev suite`), and the Mac app runs
/// the iPhone's tasks on it unless a switch says otherwise (milestone 8, B1). A milestone that
/// changes its leader (pre-registration v4's judge, track A) changes it here, and both follow.
public enum Leader {
    public static let arrangement = "L·–·I"
    /// A run's fixes, `chosen` (milestone 9, the planner, 2026-12-17): the brief from the decided
    /// facts and the rule at the signal. Before it, stage 2's writer fixes (effort-medium, needs)
    /// with no `facts`, so the suite and the Mac app ran the writer and the old checks.
    public static let fixes = LocalFixes.chosen
    /// Inkling's thinking effort for a judgment (decision 2, 2026-12-12).
    public static let deliberationEffort = DeliberationEffort.minimal
    /// A local executor's reasoning effort and the screens each of its requests carries.
    public static let executorEffort = "minimal"
    public static let executorScreens = 5
    /// A local planner's effort for its plan and each oversight, where an arrangement seats one:
    /// stage 1's (B7) for its I planners, about 10 s an oversight against 85–146 s at the default.
    public static let plannerEffort = "minimal"
    public static let maxSteps = 30

    /// The local layer's models: a run's (`OMLXModels.run`: its escalation cap, token cap,
    /// decision ratio and unsure line), with the leader's fixes and Inkling's judgment at its
    /// effort, as the scenarios pass makes them from the suite's options. `OMLXModels.run`
    /// itself stays milestone 5's pass D's.
    public static var models: OMLXModels {
        var models = OMLXModels.run
        models.fixes = fixes
        models.deliberationEffort = deliberationEffort
        return models
    }
}

/// The seats a phone's task runs on (milestone 8, B1): the leader's L·–·I unless a switch says
/// otherwise, checked against the trust domain's boundary, with the leader's settings wherever
/// a seat takes them.
public struct TaskArrangement: Sendable, Equatable, CustomStringConvertible {
    /// An engine in each seat; L, the local layer, is `layer`'s.
    public private(set) var seats: Arrangement
    /// What L stands for: Clef and Inkling on oMLX with the leader's models, or the stand-ins.
    public let layer: LocalLayer.Mode

    /// `text` as `run --arrangement` reads it, its L `layer`'s. Refuses an arrangement that
    /// crosses the boundary.
    public init(_ text: String = Leader.arrangement, layer: LocalLayer.Mode = .omlx) throws {
        seats = try Arrangement.parse(text, layer: Self.engine(layer))
        self.layer = layer
        try Boundary.check(seats)
    }

    /// The leader's: L·–·I, Clef and Inkling on oMLX.
    public static var leader: TaskArrangement { try! TaskArrangement() }

    /// The orchestration seat's engine for L.
    public static func engine(_ layer: LocalLayer.Mode) -> Engine {
        layer == .omlx ? Leader.models.engine : Engine.localStandIns
    }

    /// From the Mac app's switches, read at the task's turn: `arrangement` the seats (the
    /// leader's when unset); `provider`, the Claude switch as it was, puts `claude` (or the
    /// `scripted` stand-in) in the execution seat; `local` makes L the stand-ins (`scripted`) or
    /// oMLX's (`omlx`, or unset). A value a switch doesn't take is refused, never read as unset.
    public static func switches(arrangement: String?, provider: String?, local: String?) throws -> TaskArrangement {
        let layer: LocalLayer.Mode
        switch local {
        case nil: layer = .omlx
        case let named?:
            guard let mode = LocalLayer.Mode(rawValue: named) else { throw Refusal(description: "the local layer is omlx or scripted: \"\(named)\"") }
            layer = mode
        }
        var made = try TaskArrangement(arrangement ?? Leader.arrangement, layer: layer)
        if let provider {
            guard let named = Orchestrator.Provider(rawValue: provider) else { throw Refusal(description: "the provider is claude or scripted: \"\(provider)\"") }
            made.seats.execution = named.engine
            try Boundary.check(made.seats)
        }
        return made
    }

    /// The Mac's development switch: the scripted stand-in executing, as it always has, with the
    /// stand-ins' local layer unless `local` names oMLX's. It always has one (milestone 9, DoD 3):
    /// the iPhone can approve its run, and is never asked about one nothing has checked.
    public static func development(local: String?) throws -> TaskArrangement {
        try switches(arrangement: "L·–·S", provider: nil, local: local ?? LocalLayer.Mode.scripted.rawValue)
    }

    /// The run's local layer, its seats and the leader's settings: its step limit, and where a
    /// seat takes them, a local executor's effort and screens and a local planner's effort. `key`
    /// reads Threshold's oMLX key, only when L is oMLX's.
    public func runSeats(key: () throws -> String) throws -> RunSeats {
        let local: LocalLayer.Setup? = switch (seats.orchestration, layer) {
        case (nil, _): nil
        case (_?, .omlx): .omlx(key: try key(), models: Leader.models)
        case (_?, .scripted): .scripted
        }
        var run = RunSeats(local: local, arrangement: seats, maxSteps: Leader.maxSteps)
        if case .local = seats.execution {
            run.executorEffort = Leader.executorEffort
            run.executorScreens = Leader.executorScreens
        }
        if case .local(let model)? = seats.planning, model != Engine.clef {
            run.plannerEffort = Leader.plannerEffort
        }
        return run
    }

    /// Seats `options` so.
    public func apply(to options: inout Orchestrator.Options, key: () throws -> String) throws {
        try runSeats(key: key).apply(to: &options)
    }

    /// For a run's folder name: the seats as `Arrangement.parse` reads them back, in ASCII
    /// ("L.-.I").
    public var folderName: String {
        seats.description.replacingOccurrences(of: "·", with: ".").replacingOccurrences(of: "–", with: "-")
    }

    public var description: String {
        seats.description + (layer == .scripted && seats.orchestration != nil ? " (L by the stand-ins)" : "")
    }
}

/// A task from the iPhone, run as the Mac runs it (moved here from the Mac app in milestone 8, B1,
/// so `threshold-dev link serve --tasks` runs a Simulator's tasks with the same code): one at a
/// time in `queue`, its card following it, working, waiting for the person, then completed with
/// what it committed to, or refused or failed with why.
@MainActor
public struct PhoneTask {
    /// What a task runs with, read when its turn comes, so a task queued behind others runs with
    /// the switches as they are then.
    public struct Turn: Sendable {
        public var arrangement: TaskArrangement
        public var out: URL
        /// A task split between agents (milestone 7, A5): a researcher's part, the person's pick
        /// on the iPhone's "Which one?" sheet, then a buyer's part.
        public var split = false
        /// With `split`: the researcher compares on the listing (A6's second host).
        public var listing = false
        /// The book the task is routed on, to one of its sites or none (milestone 8, B2). Nil, or
        /// a split task: the shop, as before routing.
        public var routing: RunRoute.Setup?
        /// The run's step limit, the leader's when nil (milestone 8, C7). With Claude in a seat
        /// the task's Claude budget is its step limit, so this caps what one task may ask: the
        /// person's cap over a sitting's Claude tasks holds by construction.
        public var maxSteps: Int?

        public init(arrangement: TaskArrangement, out: URL, split: Bool = false, listing: Bool = false, routing: RunRoute.Setup? = nil,
                    maxSteps: Int? = nil) {
            self.arrangement = arrangement
            self.out = out
            self.split = split
            self.listing = listing
            self.routing = routing
            self.maxSteps = maxSteps
        }

        /// The seats and the leader's settings (`TaskArrangement.apply`), then this turn's step
        /// limit when it names one. Before the run's Claude budget is taken, which follows it.
        public func apply(to options: inout Orchestrator.Options, key: () throws -> String) throws {
            try arrangement.apply(to: &options, key: key)
            if let maxSteps { options.maxSteps = maxSteps }
        }

        /// A step limit as a switch gives it: a whole number from 1 to the leader's, or nil when
        /// it's unset. Anything else is refused, never read as unset.
        public static func steps(_ value: Any?) throws -> Int? {
            guard let value else { return nil }
            guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(), let steps = Int(exactly: number),
                  (1...Leader.maxSteps).contains(steps)
            else { throw Refusal(description: "a step limit is a whole number from 1 to \(Leader.maxSteps), not \(value)") }
            return steps
        }
    }

    /// How a run ended: `app-run.json` for the Mac's development switch, and the card's last state.
    public struct Ending: Codable, Sendable {
        public var passed: Bool
        public var end: String
        public var firstFailure: String?

        public init(passed: Bool, end: String, firstFailure: String? = nil) {
            self.passed = passed
            self.end = end
            self.firstFailure = firstFailure
        }
    }

    /// How a run ended, for the card too: its state, what it committed to, why it stopped short in
    /// the person's terms (milestone 6) and who learned what (item 5).
    public typealias Outcome = (ending: Ending, state: LinkWire.CardState, result: String?, detail: String?, reason: StopReason?, footprint: Footprint?)

    public let queue: RunQueue
    /// The golden image and the rooms' folder; the run sets the egress itself.
    public var room: RoomManager.Settings
    /// The disclosure ledger the task goes into.
    public var ledger: URL?
    /// The run's process serves the link, so each run's report requires its listener's refusal.
    public var servesTheLink: Bool
    /// The link log of the host serving the phone: Threshold for macOS's, or a test host's.
    public var linkLog: URL
    /// Threshold's oMLX key, read only when the arrangement's local layer is oMLX's.
    public var key: () throws -> String
    /// The pushes Apple's service carried for a task so far, by its id.
    public var pushed: @MainActor (UUID) -> Set<Footprint.Push>
    public var notice: @Sendable (String) -> Void
    public var error: @Sendable (String) -> Void

    public init(queue: RunQueue, room: RoomManager.Settings, ledger: URL?, servesTheLink: Bool, linkLog: URL = LinkLog.standardURL, key: @escaping () throws -> String,
                pushed: @escaping @MainActor (UUID) -> Set<Footprint.Push> = { _ in [] }, notice: @escaping @Sendable (String) -> Void,
                error: @escaping @Sendable (String) -> Void) {
        self.queue = queue
        self.room = room
        self.ledger = ledger
        self.servesTheLink = servesTheLink
        self.linkLog = linkLog
        self.key = key
        self.pushed = pushed
        self.notice = notice
        self.error = error
    }

    /// The options every task starts from: any run's (`Orchestrator.Options.asked`), with this
    /// process's link and the ledger.
    public func options(task: String, out: URL, notes: [String]) -> Orchestrator.Options {
        var options = Orchestrator.Options.asked(task, out: out, room: room, notes: notes)
        options.servesTheLink = servesTheLink
        options.linkLog = linkLog
        options.ledger = ledger
        return options
    }

    /// `run`'s task as it runs on the turn `read`, with `context` as asked for already: the seats
    /// and the leader's settings, and everything the card and the phone bring.
    func options(for run: LinkDesk.Run, turn read: Turn, context: any ContextSource, notes: [String], changeCart: CartChange? = nil) throws -> Orchestrator.Options {
        var options = options(task: run.task.text, out: read.out, notes: notes)
        try read.apply(to: &options, key: key)
        // With Claude in a seat, every request goes in the ledger under the milestone and its
        // seat, and the task starts only with room for its step limit (milestone 7, A9).
        options.claudeBudget = try options.milestoneBudget()
        options.context = context
        // The ledger's line for the task (milestone 7, A6): the card's id, and the pushes so far.
        options.taskID = run.task.id
        // The report names the card too (milestone 8, B3), so the sitting's read of the phone's
        // cards finds each run's by its task's id.
        options.notes.append("card: \(run.task.id.uuidString)")
        // A reply from the card's Reply (milestone 7, A7): a new task on the first one's thread.
        options.thread = run.task.thread
        let task = run.task.id, pushed = pushed
        options.pushes = { Footprint.Push.allCases.filter(pushed(task).contains).map(\.rawValue) }
        // The phone's grants (milestone 6 grants, item 6): asked only if its Hello offers the
        // calendar and the ask needs a date.
        options.grants = PhoneGrants(run: run)
        options.changeCart = changeCart
        if read.split {
            // A split task's parts run on the shop and the listing: no route.
            options.listing = read.listing
        } else {
            options.routing = read.routing
            // What the person picks on an outline (a site's items where it lists advisories, C6), on this sheet.
            options.chooser = LinkChooser(run: run, split: false)
            // What a held form needs and nobody said; no task holds its forms yet.
            if options.holdsForms { options.boxAsker = LinkBoxAsker(run: run) }
        }
        return options
    }

    /// Runs `run`'s task with the paired iPhone's Face ID, when its turn comes. While another run
    /// goes first, its card says it waits its turn. `turn` and `releaseKey` are read then, so a
    /// phone paired again in the meantime is the one asked. The person's context is asked for at
    /// once, before the task waits its turn (milestone 5, item 2): a phone that sent it from Siri
    /// leaves the link soon after, and the run reads the grant when it starts. `changeCart` is
    /// the development switch's; the iPhone's own tasks have none.
    public func run(_ run: LinkDesk.Run, turn: @MainActor () throws -> Turn, notes: [String], changeCart: CartChange? = nil,
                    releaseKey: @MainActor () -> Data?) async -> Ending {
        let context = PhoneContext(run: run)
        do {
            try await queue.acquire(onWait: { Task { await run.update(queued: true) } })
        } catch {
            return Ending(passed: false, end: "cancelled while waiting its turn")
        }
        let queue = queue
        defer { Task { await queue.release() } }
        let read: Turn
        do {
            read = try turn()
        } catch {
            self.error("run couldn't start: \(error)")
            await run.update(.failed, detail: "the Mac's switches for the task couldn't be read", reason: .couldntStart)
            return Ending(passed: false, end: "not started: \(error)")
        }
        guard let releaseKey = releaseKey() else {
            await run.update(.failed, detail: "no iPhone is paired", reason: .notPaired)
            return Ending(passed: false, end: "not started: no iPhone is paired")
        }
        let options: Orchestrator.Options
        do {
            options = try self.options(for: run, turn: read, context: context, notes: notes, changeCart: changeCart)
        } catch {
            self.error("run couldn't start: \(error)")
            await run.update(.failed, detail: "the run couldn't start", reason: .couldntStart)
            return Ending(passed: false, end: "not started: \(error)")
        }
        // A split task's card says so from its start, so its Live Activity counts its own steps.
        if read.split { await run.update(split: .researching) }
        await run.update(.working, provider: options.execution.name)
        let authorizer = PhoneAuthorizer(run: run, releaseKey: releaseKey)
        let result = read.split ? await split(options, chooser: LinkChooser(run: run), authorizer: authorizer) : await self.run(options, authorizer: authorizer)
        // Who learned what, with the notices Apple's push service carried for the task.
        if var footprint = result.footprint {
            footprint.pushes = Footprint.Push.allCases.filter(pushed(run.task.id).contains)
            await run.update(footprint: footprint)
        }
        await run.update(result.state, result: result.result, detail: result.detail, reason: result.reason)
        return result.ending
    }

    /// Runs `options`, and says how it ended.
    public func run(_ options: Orchestrator.Options, authorizer: any Authorizer) async -> Outcome {
        notice("run: \(options.out.path), arrangement \(options.arrangement), local layer \(options.local?.description ?? "off")")
        do {
            let record = try await Orchestrator.run(options, authorizer: authorizer)
            return outcome(record, passed: record.passed, footprint: record.footprint)
        } catch {
            self.error("run couldn't start: \(error)")
            return (Ending(passed: false, end: "not started: \(error)"), .failed, nil, "the run couldn't start", .couldntStart, nil)
        }
    }

    /// Runs a task split between agents (milestone 7, A5), and says how it ended: as the buyer's
    /// run ended, once there is one, with both parts' checks and the whole task's ledger; as the
    /// researcher's, if it stopped short of putting options forward; else no pick, Refused.
    private func split(_ options: Orchestrator.Options, chooser: LinkChooser, authorizer: any Authorizer) async -> Outcome {
        notice("run: split, \(options.out.path), local layer \(options.local?.description ?? "off")")
        do {
            let record = try await ChoiceTask.run(options, chooser: chooser, authorizer: authorizer)
            if let buyer = record.buyer { return outcome(buyer, passed: record.passed, footprint: record.footprint) }
            guard record.researcher.passed, case .proposed? = record.researcher.endState else {
                return outcome(record.researcher, passed: false, footprint: record.footprint)
            }
            if Task.isCancelled { return (Ending(passed: false, end: "cancelled at the choice"), .cancelled, nil, nil, nil, record.footprint) }
            let end = "proposed \(record.offered.count), no pick (\(record.dropped) dropped)"
            notice("run: \(end)")
            return (Ending(passed: record.ledgerPassed, end: end), .refused, nil, "no option was picked", .noPick, record.footprint)
        } catch {
            self.error("run couldn't start: \(error)")
            return (Ending(passed: false, end: "not started: \(error)"), .failed, nil, "the run couldn't start", .couldntStart, nil)
        }
    }

    /// The outcome of `record`'s run: `passed` and `footprint` are the whole task's, a split
    /// task's both parts.
    private func outcome(_ record: RunRecord, passed: Bool, footprint: Footprint?) -> Outcome {
        let end = record.endState?.description ?? "no end state"
        if passed {
            notice("run passed: \(end)")
        } else {
            error("run failed: \(end); first failure: \(record.firstFailure ?? "none")")
        }
        let ending = Ending(passed: passed, end: end, firstFailure: record.firstFailure)
        let failing = passed ? nil : "a check failed: \(record.firstFailure ?? "see the run's report")"
        switch record.endState {
        case .completed(let reference)?: return (ending, .completed, reference, failing, passed ? nil : .checkFailed, footprint)
        case let end?:
            // A judged stop is Refused with a fixed reason; the model's words stay in the report.
            let card = end.card
            return (ending, card.state, nil, card.detail, end.stop, footprint)
        case nil:
            // Stopped before the room (the context, the brief) or short of an end: the card says why.
            if Task.isCancelled { return (ending, .cancelled, nil, nil, nil, footprint) }
            // A decision, Threshold's own or the person's, is Refused; anything else failed.
            let stop = record.stop ?? .noEndState
            let detail = switch stop {
            case .noSite: "no site Threshold knows fits the task"
            case .depends: "what to do depends on something neither the ask nor its notes settle"
            case .leftAlone: "by what the site showed, there was nothing to do"
            case .nothingFits: "nothing the site offered fits what was decided"
            case .numberMissing: "the site requires a number nothing decided gives"
            case .dateMissing: "the site requires a date or a time nothing decided gives"
            default: record.firstFailure ?? "the run ended without an end state"
            }
            return (ending, stop.turnedDown ? .refused : .failed, nil, detail, stop, footprint)
        }
    }
}
