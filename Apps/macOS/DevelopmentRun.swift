import CleanRoom
import Foundation
import Handoff
import Orchestrator
import os

/// The development switch: one task, run with the scripted stand-in and the stub authorizer,
/// until the link brings tasks from the phone.
///
///     defaults write moon.Threshold.mac DevelopmentTask -string "Find a plain white t-shirt …"
///
/// or `-DevelopmentTask "…"` as a launch argument. The task is taken once: the key is removed
/// as the run starts. The run goes in Application Support/Threshold/runs, as threshold-dev's
/// do, and its report's lines go to the unified log too (subsystem moon.Threshold.mac).
enum DevelopmentRun {
    static let key = "DevelopmentTask"

    /// The switch's task, if it holds one, which it no longer holds afterwards.
    static func take() -> String? {
        let defaults = UserDefaults.standard
        guard let task = defaults.string(forKey: key)?.trimmingCharacters(in: .whitespacesAndNewlines), !task.isEmpty else { return nil }
        defaults.removeObject(forKey: key)
        return task
    }

    @MainActor
    static func perform(_ task: String, launchedAtLogin: Bool) async {
        let log = Logger(subsystem: "moon.Threshold.mac", category: "run")
        // Each line holds no value, as report.txt doesn't (milestone 2, work item 3).
        RoomCheck.echo = { line in log.notice("\(line, privacy: .public)") }
        let out = ThresholdPaths.runs.appending(path: "\(ThresholdPaths.stamp())-app-scripted")
        let room = RoomManager.Settings(golden: ThresholdPaths.images.appending(path: "golden.raw"), rooms: ThresholdPaths.rooms)
        var options = Orchestrator.Options(task: task, provider: .scripted, out: out, room: room)
        options.notes = [
            "started by: Threshold for macOS, from its development switch (pid \(getpid()))",
            "launched as a login item: \(launchedAtLogin ? "yes" : "no"), by the open event",
        ]
        log.notice("development run: \(out.path, privacy: .public)")
        do {
            let record = try await Orchestrator.run(options, authorizer: StubAuthorizer())
            let end = record.endState?.description ?? "no end state"
            if record.passed {
                log.notice("development run passed: \(end, privacy: .public)")
            } else {
                log.error("development run failed: \(end, privacy: .public); first failure: \(record.firstFailure ?? "none", privacy: .public)")
            }
        } catch {
            log.error("development run couldn't start: \(String(describing: error), privacy: .public)")
        }
    }
}
