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
/// turn, its card at Accepted. The run's card follows it: working with the provider, waiting
/// for you at the ask, then completed with the order, or refused or failed with why.
@MainActor
enum TaskRuns {
    /// The Mac's switch for the provider the iPhone's tasks run with (the person,
    /// 2026-12-05): the scripted stand-in unless it says `claude`.
    ///
    ///     defaults write moon.Threshold.mac TaskProvider -string claude
    static let providerKey = "TaskProvider"

    static var provider: Orchestrator.Provider {
        // Set from outside with `defaults write` while the app runs, so read it fresh.
        UserDefaults.standard.synchronize()
        return UserDefaults.standard.string(forKey: providerKey).flatMap(Orchestrator.Provider.init(rawValue:)) ?? .scripted
    }

    /// The Mac's switch for the local layer (milestone 4): off unless it says `scripted` or
    /// `omlx`. With it on, the provider gets the layer's brief instead of the task (item 3), and
    /// its judgment acts (item 4): a stop it makes is a Refused card with a fixed reason. With
    /// oMLX, Threshold's key comes from the app's Keychain group, copied there from the login
    /// keychain the first time.
    ///
    ///     defaults write moon.Threshold.mac TaskLocal -string omlx
    static let localKey = "TaskLocal"

    /// The local layer's setup, read at the task's turn as the provider is.
    static func local() throws -> LocalLayer.Setup? {
        UserDefaults.standard.synchronize()
        switch UserDefaults.standard.string(forKey: localKey) {
        case LocalLayer.Mode.scripted.rawValue?: return .scripted
        case LocalLayer.Mode.omlx.rawValue?:
            guard let group = LinkService.accessGroup else { throw LocalKey.Failure.missing("the app's Keychain group, which its entitlements don't name") }
            return .omlx(key: try LocalKey.appGroup(group))
        default: return nil
        }
    }

    /// The Mac's switch for a task split between agents (milestone 7, A5): off unless it's on.
    /// On, each of the iPhone's tasks runs as a researcher's part, the person's pick on the
    /// iPhone's "Which one?" sheet, then a buyer's part (`ChoiceTask`), read at the task's turn
    /// as the provider is. No model chooses to split a task.
    ///
    ///     defaults write moon.Threshold.mac TaskSplit -bool true
    static let splitKey = "TaskSplit"

    static var splits: Bool {
        UserDefaults.standard.synchronize()
        return UserDefaults.standard.bool(forKey: splitKey)
    }

    /// With `TaskSplit`, the researcher compares on the listing, list.threshold.test, and the
    /// buyer buys on the shop (milestone 7, A6's second host), so the card can say no one learned
    /// both the address and what was looked at. Off, both parts run on the shop.
    ///
    ///     defaults write moon.Threshold.mac TaskListing -bool true
    static let listingKey = "TaskListing"

    static let queue = RunQueue()

    /// How a run ended: `app-run.json` for the development switch, and the card's last state.
    struct Ending: Codable, Sendable {
        var passed: Bool
        var end: String
        var firstFailure: String?
    }

    /// Runs `run`'s task with the paired iPhone's Face ID, when its turn comes. `plan` (the
    /// provider and the run's folder) and `releaseKey` are read then, so a task queued behind
    /// others runs with the provider switch as it is at its turn, and a phone paired again in
    /// the meantime is the one asked. The person's context is asked for at once, before the
    /// task waits its turn (milestone 5, item 2): a phone that sent it from Siri leaves the
    /// link soon after, and the run reads the grant when it starts.
    /// `changeCart` is the development switch's `--change-cart`; the iPhone's own tasks have none.
    static func onPhone(_ run: LinkDesk.Run, plan: @MainActor () -> (provider: Orchestrator.Provider, out: URL), notes: [String],
                        changeCart: CartChange? = nil, releaseKey: @MainActor () -> Data?, log: Logger) async -> Ending {
        let context = PhoneContext(run: run)
        do {
            try await queue.acquire()
        } catch {
            return Ending(passed: false, end: "cancelled while waiting its turn")
        }
        defer { Task { await queue.release() } }
        let (provider, out) = plan()
        guard let releaseKey = releaseKey() else {
            await run.update(.failed, detail: "no iPhone is paired", reason: .notPaired)
            return Ending(passed: false, end: "not started: no iPhone is paired")
        }
        let local: LocalLayer.Setup?
        do {
            local = try Self.local()
        } catch {
            log.error("run couldn't start: \(String(describing: error), privacy: .public)")
            await run.update(.failed, detail: "the local layer's key couldn't be read", reason: .couldntStart)
            return Ending(passed: false, end: "not started: \(error)")
        }
        // A split task's card says so from its start, so its Live Activity counts its own steps.
        let splitting = splits
        if splitting { await run.update(split: .researching) }
        await run.update(.working, provider: provider.rawValue)
        var options = options(task: run.task.text, provider: provider, out: out, notes: notes, local: local)
        // With Claude in a seat, every request goes in the ledger under milestone 7 and its seat,
        // as `run` enters them, and the task starts only with room for its step limit (A9).
        do {
            options.claudeBudget = try options.milestoneBudget()
        } catch {
            log.error("run couldn't start: \(String(describing: error), privacy: .public)")
            await run.update(.failed, detail: "the run couldn't start", reason: .couldntStart)
            return Ending(passed: false, end: "not started: \(error)")
        }
        options.context = context
        // The ledger's line for the task (milestone 7, A6): the card's id, and the pushes so far.
        options.taskID = run.task.id
        // A reply from the card's Reply (milestone 7, A7): a new task on the first one's thread.
        options.thread = run.task.thread
        let task = run.task.id
        options.pushes = { Footprint.Push.allCases.filter((pushes[task] ?? []).contains).map(\.rawValue) }
        // The phone's grants (milestone 6 grants, item 6): asked only if its Hello offers the
        // calendar and the ask needs a date.
        options.grants = PhoneGrants(run: run)
        options.changeCart = changeCart
        let authorizer = PhoneAuthorizer(run: run, releaseKey: releaseKey)
        let result: Outcome
        if splitting {
            options.listing = UserDefaults.standard.bool(forKey: listingKey)
            result = await Self.split(options, chooser: LinkChooser(run: run), authorizer: authorizer, log: log)
        } else {
            result = await Self.run(options, authorizer: authorizer, log: log)
        }
        // Who learned what, with the notices Apple's push service carried for the task.
        let sent = pushes.removeValue(forKey: run.task.id) ?? []
        if var footprint = result.footprint {
            footprint.pushes = Footprint.Push.allCases.filter(sent.contains)
            await run.update(footprint: footprint)
        }
        await run.update(result.state, result: result.order, detail: result.detail, reason: result.reason)
        return result.ending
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
        let local: LocalLayer.Setup?
        do {
            local = try Self.local()
        } catch {
            log.error("run couldn't start: \(String(describing: error), privacy: .public)")
            return Ending(passed: false, end: "not started: \(error)")
        }
        var options = options(task: task, provider: .scripted, out: out, notes: notes, local: local)
        options.changeCart = changeCart
        return await run(options, authorizer: StubAuthorizer(), log: log).ending
    }

    /// A run's folder in `Application Support/Threshold/runs/`: `<stamp>-<tag>-<provider>`.
    static func folder(_ tag: String, provider: Orchestrator.Provider) -> URL {
        ThresholdPaths.runs.appending(path: "\(ThresholdPaths.stamp())-\(tag)-\(provider.rawValue)")
    }

    private static func options(task: String, provider: Orchestrator.Provider, out: URL, notes: [String], local: LocalLayer.Setup?) -> Orchestrator.Options {
        let room = RoomManager.Settings(golden: ThresholdPaths.images.appending(path: "golden.raw"), rooms: ThresholdPaths.rooms)
        var options = Orchestrator.Options(task: task, provider: provider, out: out, room: room)
        options.notes = notes
        options.local = local
        // A booking's notes that disagree about the time of day are the person's to choose
        // between, on the iPhone (milestone 6 breadth's follow-up).
        options.contradictions = true
        // This process serves the link: each run's report requires its listener's refusal.
        options.servesTheLink = true
        options.ledger = ThresholdPaths.ledger
        return options
    }

    /// The pushes that went for each task still running, by kind (milestone 6, item 5).
    private static var pushes: [UUID: Set<Footprint.Push>] = [:]

    /// A push went for `task`: its card's footprint says so.
    static func pushed(_ kind: Footprint.Push, for task: UUID) {
        pushes[task, default: []].insert(kind)
    }

    /// How a run ended: for `app-run.json`, and for the task's card, with why it stopped short in
    /// the person's terms (milestone 6) and who learned what (item 5).
    typealias Outcome = (ending: Ending, state: LinkWire.CardState, order: String?, detail: String?, reason: StopReason?, footprint: Footprint?)

    /// Runs, and says how it ended.
    private static func run(_ options: Orchestrator.Options, authorizer: any Authorizer, log: Logger) async -> Outcome {
        log.notice("run: \(options.out.path, privacy: .public), arrangement \(options.arrangement.description, privacy: .public), local layer \(options.local?.description ?? "off", privacy: .public)")
        do {
            let record = try await Orchestrator.run(options, authorizer: authorizer)
            return outcome(record, passed: record.passed, footprint: record.footprint, log: log)
        } catch {
            log.error("run couldn't start: \(String(describing: error), privacy: .public)")
            return (Ending(passed: false, end: "not started: \(error)"), .failed, nil, "the run couldn't start", .couldntStart, nil)
        }
    }

    /// Runs a task split between agents (milestone 7, A5), and says how it ended: as the buyer's
    /// run ended, once there is one, with both parts' checks and the whole task's ledger; as the
    /// researcher's, if it stopped short of putting options forward; else no pick, Refused.
    private static func split(_ options: Orchestrator.Options, chooser: LinkChooser, authorizer: any Authorizer, log: Logger) async -> Outcome {
        log.notice("run: split, \(options.out.path, privacy: .public), local layer \(options.local?.description ?? "off", privacy: .public)")
        do {
            let record = try await ChoiceTask.run(options, chooser: chooser, authorizer: authorizer)
            if let buyer = record.buyer { return outcome(buyer, passed: record.passed, footprint: record.footprint, log: log) }
            guard record.researcher.passed, case .proposed? = record.researcher.endState else {
                return outcome(record.researcher, passed: false, footprint: record.footprint, log: log)
            }
            if Task.isCancelled { return (Ending(passed: false, end: "cancelled at the choice"), .cancelled, nil, nil, nil, record.footprint) }
            let end = "proposed \(record.offered.count), no pick (\(record.dropped) dropped)"
            log.notice("run: \(end, privacy: .public)")
            return (Ending(passed: record.ledgerPassed, end: end), .refused, nil, "no option was picked", .noPick, record.footprint)
        } catch {
            log.error("run couldn't start: \(String(describing: error), privacy: .public)")
            return (Ending(passed: false, end: "not started: \(error)"), .failed, nil, "the run couldn't start", .couldntStart, nil)
        }
    }

    /// The outcome of `record`'s run: `passed` and `footprint` are the whole task's, a split
    /// task's both parts.
    private static func outcome(_ record: RunRecord, passed: Bool, footprint: Footprint?, log: Logger) -> Outcome {
        let end = record.endState?.description ?? "no end state"
        if passed {
            log.notice("run passed: \(end, privacy: .public)")
        } else {
            log.error("run failed: \(end, privacy: .public); first failure: \(record.firstFailure ?? "none", privacy: .public)")
        }
        let ending = Ending(passed: passed, end: end, firstFailure: record.firstFailure)
        let failing = passed ? nil : "a check failed: \(record.firstFailure ?? "see the run's report")"
        switch record.endState {
        case .completed(let reference, _)?: return (ending, .completed, reference, failing, passed ? nil : .checkFailed, footprint)
        case let end?:
            // A judged stop is Refused with a fixed reason; the model's words stay in the report.
            let card = end.card
            return (ending, card.state, nil, card.detail, end.stop, footprint)
        case nil:
            // Stopped before the room (the context, the brief) or short of an end: the card says why.
            if Task.isCancelled { return (ending, .cancelled, nil, nil, nil, footprint) }
            return (ending, .failed, nil, record.firstFailure ?? "the run ended without an end state", record.stop ?? .noEndState, footprint)
        }
    }
}
