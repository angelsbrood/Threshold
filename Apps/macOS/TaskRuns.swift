import CleanRoom
import Fields
import Foundation
import Handoff
import Household
import Link
import Local
import Orchestrator
import os
import Phases

/// Runs a task the Mac's desk hands it: the iPhone's (work item 7), or the development
/// switch's. One at a time (the person, 2026-12-05): a task that comes during a run waits its
/// turn, and its card says so. The run itself is the kit's `PhoneTask` (milestone 8, B1), so
/// `threshold-dev link serve --tasks` runs the Simulator's tasks with this code; here are the
/// Mac's switches, its key and its pushes.
@MainActor
enum TaskRuns {
    /// The Mac's switch for the seats the iPhone's tasks run on (milestone 8, B1): an
    /// arrangement as `run --arrangement` writes it, the leader's L·–·I when unset (decision 4).
    ///
    ///     defaults write moon.Threshold.mac TaskArrangement -string 'L·K·I'
    static let arrangementKey = "TaskArrangement"

    /// The Claude switch, as it was (the person, 2026-12-05): `claude` puts Claude in the
    /// execution seat, so the leader's seats become L·–·C; `scripted`, the stand-in. Unset, the
    /// arrangement's executor drives the room.
    ///
    ///     defaults write moon.Threshold.mac TaskProvider -string claude
    static let providerKey = "TaskProvider"

    /// The Mac's switch for what L stands for: Clef and Inkling on oMLX, unset or `omlx`, or the
    /// stand-ins, `scripted`. With oMLX, Threshold's key comes from the app's Keychain group,
    /// copied there from the login keychain the first time. The development switch's local layer
    /// is the stand-ins' unless this names `omlx`. On the stand-ins only `TaskProvider` `scripted`
    /// reaches the ask: they decide nothing, so a model's run stops at the signal as not judged.
    ///
    ///     defaults write moon.Threshold.mac TaskLocal -string scripted
    static let localKey = "TaskLocal"

    /// The Mac's switch for a task split between agents (milestone 7, A5): off unless it's on.
    /// On, each of the iPhone's tasks runs as a researcher's part, the person's pick on the
    /// iPhone's "Which one?" sheet, then a buyer's part (`ChoiceTask`), read at the task's turn.
    /// No model chooses to split a task.
    ///
    ///     defaults write moon.Threshold.mac TaskSplit -bool true
    static let splitKey = "TaskSplit"

    /// With `TaskSplit`, the researcher compares on the listing, list.threshold.test, and the
    /// buyer buys on the shop (milestone 7, A6's second host), so the card can say no one learned
    /// both the address and what was looked at. Off, both parts run on the shop.
    ///
    ///     defaults write moon.Threshold.mac TaskListing -bool true
    static let listingKey = "TaskListing"

    /// The Mac's switch for the route (milestone 8, B2): each of the iPhone's tasks is routed to
    /// a site of the site book bundled in the app, or to none, by the local layer before anything
    /// is sent. Unset or `flat`, Clef's one choice over every site's own description and none;
    /// `off`, every task on the shop, as before. A split task is never routed.
    ///
    ///     defaults write moon.Threshold.mac TaskRoute -string off
    static let routeKey = "TaskRoute"

    /// A folder of site files the route's book also takes, beside the book bundled in the app
    /// (milestone 9, A3): read at each task's turn, so a site added there is routed to with no
    /// rebuild. A file the book can't take is refused by its name in the run's report, and the
    /// rest loads. Unset: the bundled book alone.
    ///
    ///     defaults write moon.Threshold.mac TaskBook -string ~/Threshold-sites
    static let bookKey = "TaskBook"

    /// The Mac's switch for the iPhone's tasks' step limit (milestone 8, C7): unset, the
    /// leader's; else a whole number from 1 to the leader's. With Claude in a seat it's also the
    /// task's Claude budget, so a sitting's Claude tasks stay inside the person's cap.
    ///
    ///     defaults write moon.Threshold.mac TaskMaxSteps -int 7
    static let maxStepsKey = "TaskMaxSteps"

    static let queue = RunQueue()

    typealias Ending = PhoneTask.Ending

    /// The switches as they are now: set from outside with `defaults write` while the app runs,
    /// so read fresh.
    private static var defaults: UserDefaults {
        UserDefaults.standard.synchronize()
        return UserDefaults.standard
    }

    /// The seats the iPhone's tasks run on, from the switches.
    static func arrangement() throws -> TaskArrangement {
        let defaults = defaults
        return try .switches(arrangement: defaults.string(forKey: arrangementKey), provider: defaults.string(forKey: providerKey),
                             local: defaults.string(forKey: localKey))
    }

    /// An iPhone task's turn: its seats, its folder in `runs/<stamp>-phone-<seats>`, whether
    /// it's split, its route and its step limit.
    static func phoneTurn() throws -> PhoneTask.Turn {
        let arrangement = try arrangement(), defaults = defaults
        return PhoneTask.Turn(arrangement: arrangement, out: folder("phone", arrangement: arrangement), split: defaults.bool(forKey: splitKey),
                              listing: defaults.bool(forKey: listingKey), routing: try routing(),
                              maxSteps: try PhoneTask.Turn.steps(defaults.object(forKey: maxStepsKey)))
    }

    /// The development switch's seats: the scripted stand-in executing, with the stand-ins' local
    /// layer unless `TaskLocal` names oMLX's.
    static func development() throws -> TaskArrangement {
        try .development(local: defaults.string(forKey: localKey))
    }

    /// Threshold's oMLX key, from the app's Keychain group.
    static func key() throws -> String {
        guard let group = LinkService.accessGroup else { throw LocalKey.Failure.missing("the app's Keychain group, which its entitlements don't name") }
        return try LocalKey.appGroup(group)
    }

    /// The site book: the one bundled in the app (its development sites, the outlined sites of
    /// milestone 8, C5, and the three originals), then `TaskBook`'s folder, read fresh.
    private static func book() throws -> SiteBook {
        guard let resources = Bundle.main.resourceURL else { throw Refusal(description: "the app has no resources") }
        let added = defaults.string(forKey: bookKey).map { URL(filePath: ($0 as NSString).expandingTildeInPath, directoryHint: .isDirectory) }
        return SiteBook.load([resources.appending(path: "scenarios"), resources.appending(path: "originals"), resources.appending(path: "outlined")] + (added.map { [$0] } ?? []))
    }

    /// The route from the switch, read fresh: nil when it's off. A value it doesn't take is
    /// refused, never read as unset.
    static func routing() throws -> RunRoute.Setup? {
        let value = defaults.string(forKey: routeKey) ?? "flat"
        if value == "off" { return nil }
        guard value == "flat" else { throw Refusal(description: "TaskRoute is off or flat, not \(value)") }
        return RunRoute.Setup(book: try book())
    }

    /// The phone task's runner, logging to `log`.
    private static func runner(_ log: Logger) -> PhoneTask {
        let room = RoomManager.Settings(golden: ThresholdPaths.images.appending(path: "golden.raw"), rooms: ThresholdPaths.rooms)
        // This process serves the link: each run's report requires its listener's refusal.
        return PhoneTask(queue: queue, room: room, ledger: ThresholdPaths.ledger, servesTheLink: true, key: key, pushed: { pushes[$0] ?? [] },
                         notice: { log.notice("\($0, privacy: .public)") }, error: { log.error("\($0, privacy: .public)") })
    }

    /// Runs `run`'s task with the paired iPhone's Face ID, when its turn comes (`PhoneTask.run`).
    static func onPhone(_ run: LinkDesk.Run, turn: @MainActor () throws -> PhoneTask.Turn, notes: [String], changeCart: CartChange? = nil,
                        releaseKey: @MainActor () -> Data?, log: Logger) async -> Ending {
        let ending = await runner(log).run(run, turn: turn, notes: notes, changeCart: changeCart, releaseKey: releaseKey)
        pushes.removeValue(forKey: run.task.id)
        return ending
    }

    /// Runs a task approved by the stub, with no card (the development switch's stub runs),
    /// when its turn comes.
    static func withStub(task: String, out: URL, notes: [String], changeCart: CartChange? = nil, log: Logger) async -> Ending {
        do {
            try await queue.acquire()
        } catch {
            return Ending(passed: false, end: "cancelled while waiting its turn")
        }
        defer { Task { await queue.release() } }
        let runner = runner(log)
        var options = runner.options(task: task, out: out, notes: notes)
        do {
            try development().apply(to: &options, key: key)
        } catch {
            log.error("run couldn't start: \(String(describing: error), privacy: .public)")
            return Ending(passed: false, end: "not started: \(error)")
        }
        options.changeCart = changeCart
        return await runner.run(options, authorizer: StubAuthorizer()).ending
    }

    /// A run's folder in `Application Support/Threshold/runs/`: `<stamp>-<tag>-<seats>`.
    static func folder(_ tag: String, arrangement: TaskArrangement) -> URL {
        ThresholdPaths.runs.appending(path: "\(ThresholdPaths.stamp())-\(tag)-\(arrangement.folderName)")
    }

    /// The pushes that went for each task still running, by kind (milestone 6, item 5).
    private static var pushes: [UUID: Set<Footprint.Push>] = [:]

    /// A push went for `task`: its card's footprint says so.
    static func pushed(_ kind: Footprint.Push, for task: UUID) {
        pushes[task, default: []].insert(kind)
    }
}
