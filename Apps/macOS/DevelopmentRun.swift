import CleanRoom
import Foundation
import Handoff
import Link
import Orchestrator
import os

/// The development switch: one task, run with the scripted stand-in, approved by the stub or
/// by the paired iPhone's Face ID (work item 6).
///
///     defaults write moon.Threshold.mac DevelopmentTask -string "Find a plain white t-shirt …"
///     defaults write moon.Threshold.mac DevelopmentAuthorizer -string phone
///
/// or `-DevelopmentTask "…"` as a launch argument. `threshold-dev run --authorizer phone` sets
/// it, with `DevelopmentOut` naming the run's folder, and opens the app: it takes the switch
/// at launch, or when it's opened again while it runs. The switch is taken once: its keys are
/// removed as the run starts. The run goes in Application Support/Threshold/runs, as
/// threshold-dev's do, its report's lines go to the unified log too (subsystem
/// moon.Threshold.mac), and `app-run.json` in its folder says how it ended, last.
enum DevelopmentRun {
    static let taskKey = "DevelopmentTask"
    static let authorizerKey = "DevelopmentAuthorizer"
    static let outKey = "DevelopmentOut"

    enum Approver: String, Sendable {
        case stub
        case phone
    }

    struct Switch: Sendable {
        let task: String
        let approver: Approver
        let out: URL
    }

    /// The switch, if it holds a task, which it no longer holds afterwards.
    static func take() -> Switch? {
        let defaults = UserDefaults.standard
        defaults.synchronize()
        guard let task = defaults.string(forKey: taskKey)?.trimmingCharacters(in: .whitespacesAndNewlines), !task.isEmpty else { return nil }
        let approver = defaults.string(forKey: authorizerKey).flatMap(Approver.init(rawValue:)) ?? .stub
        let out = defaults.string(forKey: outKey).map { URL(filePath: $0, directoryHint: .isDirectory) }
            ?? ThresholdPaths.runs.appending(path: "\(ThresholdPaths.stamp())-app-scripted\(approver == .phone ? "-phone" : "")")
        for key in [taskKey, authorizerKey, outKey] {
            defaults.removeObject(forKey: key)
        }
        return Switch(task: task, approver: approver, out: out)
    }

    /// What `app-run.json` holds: threshold-dev waits for it.
    struct Ending: Codable, Sendable {
        var passed: Bool
        var end: String
        var firstFailure: String?
    }

    @MainActor
    static func perform(_ order: Switch, launchedAtLogin: Bool, link: LinkService) async {
        let log = Logger(subsystem: "moon.Threshold.mac", category: "run")
        // Each line holds no value, as report.txt doesn't (milestone 2, work item 3).
        RoomCheck.echo = { line in log.notice("\(line, privacy: .public)") }
        log.notice("development run: \(order.out.path, privacy: .public), authorizer \(order.approver.rawValue, privacy: .public)")
        let ending: Ending
        switch order.approver {
        case .stub:
            ending = await run(options(order, launchedAtLogin: launchedAtLogin), authorizer: StubAuthorizer(), log: log).ending
        case .phone:
            guard let desk = link.desk, let releaseKey = link.paired?.releasePub else {
                log.error("development run couldn't start: no iPhone is paired")
                write(Ending(passed: false, end: "not started: no iPhone is paired"), to: order.out)
                return
            }
            let ended = OSAllocatedUnfairLock<Ending?>(initialState: nil)
            await desk.perform(order.task) { run in
                let ending = await phoneRun(order, launchedAtLogin: launchedAtLogin, run: run, releaseKey: releaseKey, log: log)
                ended.withLock { $0 = ending }
            }
            ending = ended.withLock { $0 } ?? Ending(passed: false, end: "cancelled")
        }
        write(ending, to: order.out)
    }

    /// The run on the phone's desk: its card says what happens, and Face ID approves.
    @MainActor
    private static func phoneRun(_ order: Switch, launchedAtLogin: Bool, run: LinkDesk.Run, releaseKey: Data, log: Logger) async -> Ending {
        await run.update(.working, provider: "scripted")
        let result = await Self.run(options(order, launchedAtLogin: launchedAtLogin), authorizer: PhoneAuthorizer(run: run, releaseKey: releaseKey), log: log)
        await run.update(result.state, result: result.order, detail: result.detail)
        return result.ending
    }

    @MainActor
    private static func options(_ order: Switch, launchedAtLogin: Bool) -> Orchestrator.Options {
        let room = RoomManager.Settings(golden: ThresholdPaths.images.appending(path: "golden.raw"), rooms: ThresholdPaths.rooms)
        var options = Orchestrator.Options(task: order.task, provider: .scripted, out: order.out, room: room)
        options.notes = [
            "started by: Threshold for macOS, from its development switch (pid \(getpid()))",
            "launched as a login item: \(launchedAtLogin ? "yes" : "no"), by the open event",
            "authorizer: \(order.approver == .phone ? "the paired iPhone (Face ID)" : "the stub (doesn't count as Face ID's)")",
        ]
        return options
    }

    /// Runs, and says how it ended: for `app-run.json`, and for the task's card.
    @MainActor
    private static func run(_ options: Orchestrator.Options, authorizer: any Authorizer, log: Logger)
        async -> (ending: Ending, state: LinkWire.CardState, order: String?, detail: String?) {
        do {
            let record = try await Orchestrator.run(options, authorizer: authorizer)
            let end = record.endState?.description ?? "no end state"
            if record.passed {
                log.notice("development run passed: \(end, privacy: .public)")
            } else {
                log.error("development run failed: \(end, privacy: .public); first failure: \(record.firstFailure ?? "none", privacy: .public)")
            }
            let ending = Ending(passed: record.passed, end: end, firstFailure: record.firstFailure)
            let failing = record.passed ? nil : "a check failed: \(record.firstFailure ?? "see the run's report")"
            switch record.endState {
            case .completed(let order)?: return (ending, .completed, order, failing)
            case .handoffRefused(let why)?: return (ending, .refused, nil, why)
            case .handoffFailed(let why)?: return (ending, .failed, nil, why)
            case .loop(let state)?: return (ending, .failed, nil, "the provider stopped before checkout: \(state)")
            case nil: return (ending, .failed, nil, "the run ended without an end state")
            }
        } catch {
            log.error("development run couldn't start: \(String(describing: error), privacy: .public)")
            return (Ending(passed: false, end: "not started: \(error)"), .failed, nil, "the run couldn't start")
        }
    }

    private static func write(_ ending: Ending, to out: URL) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        try? encoder.encode(ending).write(to: out.appending(path: "app-run.json"), options: .atomic)
    }
}
