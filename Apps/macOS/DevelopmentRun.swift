import CleanRoom
import Foundation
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
/// it, with `DevelopmentOut` naming the run's folder (and `DevelopmentChangeCart` for
/// `--change-cart`, the held cart's test switch), and opens the app: it takes the switch
/// at launch, or when it's opened again while it runs. The switch is taken once: its keys are
/// removed as the run starts. The run goes in Application Support/Threshold/runs, as
/// threshold-dev's do, its report's lines go to the unified log too (subsystem
/// moon.Threshold.mac), and `app-run.json` in its folder says how it ended, last.
enum DevelopmentRun {
    static let taskKey = "DevelopmentTask"
    static let authorizerKey = "DevelopmentAuthorizer"
    static let outKey = "DevelopmentOut"
    static let changeCartKey = "DevelopmentChangeCart"

    enum Approver: String, Sendable {
        case stub
        case phone
    }

    struct Switch: Sendable {
        let task: String
        let approver: Approver
        let out: URL
        /// `--change-cart`: the shop's page changes the cart once the person has approved.
        let changeCart: CartChange?
    }

    /// The switch, if it holds a task, which it no longer holds afterwards.
    static func take() -> Switch? {
        let defaults = UserDefaults.standard
        defaults.synchronize()
        guard let task = defaults.string(forKey: taskKey)?.trimmingCharacters(in: .whitespacesAndNewlines), !task.isEmpty else { return nil }
        let approver = defaults.string(forKey: authorizerKey).flatMap(Approver.init(rawValue:)) ?? .stub
        let out = defaults.string(forKey: outKey).map { URL(filePath: $0, directoryHint: .isDirectory) }
            ?? ThresholdPaths.runs.appending(path: "\(ThresholdPaths.stamp())-app-scripted\(approver == .phone ? "-phone" : "")")
        let changeCart = defaults.string(forKey: changeCartKey).flatMap(CartChange.init(rawValue:))
        for key in [taskKey, authorizerKey, outKey, changeCartKey] {
            defaults.removeObject(forKey: key)
        }
        return Switch(task: task, approver: approver, out: out, changeCart: changeCart)
    }

    /// The link's "away" switch (work item 8): `threshold-dev link away --seconds N` sets it and
    /// opens the app, which stops its listener for N seconds (1 to 900), as if the phone had
    /// left the home network. The desk and its open asks stay. Taken once, like the run's.
    static let awayKey = "DevelopmentLinkAway"

    /// The away switch's seconds, if it's set, which it no longer is afterwards.
    static func takeAway() -> Int? {
        let defaults = UserDefaults.standard
        defaults.synchronize()
        let seconds = defaults.integer(forKey: awayKey)
        defaults.removeObject(forKey: awayKey)
        return (1...900).contains(seconds) ? seconds : nil
    }

    /// What `app-run.json` holds: threshold-dev waits for it.
    typealias Ending = TaskRuns.Ending

    /// Runs the switch's task through `TaskRuns`, in its turn with the iPhone's tasks.
    @MainActor
    static func perform(_ order: Switch, launchedAtLogin: Bool, link: LinkService) async {
        let log = Logger(subsystem: "moon.Threshold.mac", category: "run")
        // Each line holds no value, as report.txt doesn't (milestone 2, work item 3).
        RoomCheck.echo = { line in log.notice("\(line, privacy: .public)") }
        log.notice("development run: \(order.out.path, privacy: .public), authorizer \(order.approver.rawValue, privacy: .public)")
        let notes = [
            "started by: Threshold for macOS, from its development switch (pid \(getpid()))",
            "launched as a login item: \(launchedAtLogin ? "yes" : "no"), by the open event",
            "authorizer: \(order.approver == .phone ? "the paired iPhone (Face ID)" : "the stub (doesn't count as Face ID's)")",
        ] + (order.changeCart.map { ["--change-cart \($0.rawValue): the shop's page changes the cart once the person has approved"] } ?? [])
        let ending: Ending
        switch order.approver {
        case .stub:
            ending = await TaskRuns.withStub(task: order.task, out: order.out, notes: notes, changeCart: order.changeCart, log: log)
        case .phone:
            guard let desk = link.desk, link.paired != nil else {
                log.error("development run couldn't start: no iPhone is paired")
                write(Ending(passed: false, end: "not started: no iPhone is paired"), to: order.out)
                return
            }
            let ended = OSAllocatedUnfairLock<Ending?>(initialState: nil)
            await desk.perform(order.task) { run in
                let ending = await TaskRuns.onPhone(run, turn: { PhoneTask.Turn(arrangement: try TaskRuns.development(), out: order.out) },
                                                    notes: notes, changeCart: order.changeCart,
                                                    releaseKey: { link.paired?.releasePub }, log: log)
                ended.withLock { $0 = ending }
            }
            ending = ended.withLock { $0 } ?? Ending(passed: false, end: "cancelled")
        }
        write(ending, to: order.out)
    }

    private static func write(_ ending: Ending, to out: URL) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        try? encoder.encode(ending).write(to: out.appending(path: "app-run.json"), options: .atomic)
    }
}
