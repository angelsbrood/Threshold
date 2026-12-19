import CleanRoom
import Foundation
import Link
import Local
import Orchestrator
import Synchronization

/// `link serve --test --enroll --tasks`'s desk (milestone 8, B1): the paired phone's own tasks,
/// run with the kit's `PhoneTask`, the code Threshold for macOS runs them with, on the given
/// seats. Each run goes in the material folder; the disclosure ledger is the folder's too, so the
/// person's own is untouched. Its lines name the seats, how the run ended, its checks' counts and
/// its folder, never a value or the task's words.
@MainActor
enum TaskSim {
    /// The phone paired last: the one whose release key checks a task's release.
    final class Paired: Sendable {
        private let device = Mutex<PairedDevice?>(nil)

        nonisolated init() {}

        nonisolated func keep(_ paired: PairedDevice) {
            device.withLock { $0 = paired }
        }

        nonisolated var releaseKey: Data? {
            device.withLock { $0?.releasePub }
        }
    }

    /// The runner, with one queue for the server's life, as the Mac app's.
    private static var runner: PhoneTask?
    /// The route each task's turn takes (`link serve --task-route`); nil: the shop.
    private static var routing: RunRoute.Setup?

    /// Makes the runner, before the desk takes a task.
    static func prepare(out: URL, routing: RunRoute.Setup?, tell: @escaping @Sendable (String) -> Void) throws {
        if let routing { tell("TASK routing on: \(routing.book.sites.count) sites, Clef's flat choice over each site's own description on oMLX (the stand-in with --task-local scripted)") }
        Self.routing = routing
        runner = PhoneTask(queue: RunQueue(), room: try VM.RoomOptions.parse([]).settings, ledger: out.appending(path: "ledger.jsonl"), servesTheLink: false,
                           linkLog: out.appending(path: "link.jsonl"),
                           key: { try LocalKey.login() }, notice: { tell("TASK note: \($0)") }, error: { tell("TASK note: \($0)") })
    }

    static func run(_ run: LinkDesk.Run, arrangement: TaskArrangement, releaseKey: Data?, out: URL, tell: @escaping @Sendable (String) -> Void) async {
        if run.task.text == AskOnce.bidTask {
            // The probe's bid (milestone 9, C2): no site of the book makes it, so the test host
            // asks the phone for it as auth-sim's every-site round does, and its card keeps what
            // was approved. The phone has no code for it either way.
            tell("TASK from the phone (\(run.task.source.rawValue)): the probe's bid, asked by the test host")
            guard let releaseKey else {
                await run.update(.failed, detail: "no phone is paired")
                tell("TASK failed on the test host: the probe's bid, no phone paired")
                return
            }
            let released = await AskOnce.ask(run, releaseKey: releaseKey, sample: AskOnce.bid, name: "the probe's bid", tell: tell)
            tell("TASK \(released ? "passed" : "failed") on the test host: the probe's bid\(released ? ", released and checked" : "")")
            return
        }
        guard let runner else {
            await run.update(.failed, detail: "the test host has no runner")
            return
        }
        // The run's report lines go to stderr: the server's stdout carries only pairing codes.
        RoomCheck.echo = { FileHandle.standardError.write(Data("\($0)\n".utf8)) }
        tell("TASK from the phone (\(run.task.source.rawValue)), on \(arrangement): it runs when its turn comes")
        let notes = ["started by: the paired iPhone, at threshold-dev link serve --tasks (\(run.task.source == .intent ? "the App Intent" : "typed"))",
                     "authorizer: the paired iPhone (Face ID)"]
        // The folder is stamped when the task's turn comes, as the Mac app's are, so a task that
        // waited gets its own.
        var folder: URL?
        let ending = await runner.run(run, turn: {
            let stamped = out.appending(path: "run-\(ThresholdPaths.stamp())-\(arrangement.folderName)")
            folder = stamped
            return PhoneTask.Turn(arrangement: arrangement, out: stamped, routing: routing)
        }, notes: notes, releaseKey: { releaseKey })
        let report = folder.flatMap { try? String(contentsOf: $0.appending(path: "report.txt"), encoding: .utf8) } ?? ""
        let lines = report.split(separator: "\n")
        let passes = lines.filter { $0.hasPrefix("PASS ") }.count, fails = lines.filter { $0.hasPrefix("FAIL ") }.count
        // Row 14 on a local executor's own wire, with its control (milestone 7, A3–A4).
        let wire = lines.first { $0.contains("the local executor's wire") }
        // A task that fit none of the site book's sites opened no room, so no executor ran (milestone 8, B2).
        let noSite = lines.contains { $0.hasPrefix("PASS the local layer routed the ask before anything was sent") }
        let row14 = wire.map { $0.hasPrefix("PASS ") ? "passed, its control refused" : "failed" } ?? (noSite ? "no room, the ask fit no site" : "not in the report")
        // The route's line names the site and how sure (milestone 8, B2), never the ask.
        if let route = lines.first(where: { $0.hasPrefix("route: ") }) { tell("TASK \(route)") }
        tell("TASK \(ending.passed ? "passed" : "failed") on \(arrangement): \(ending.end)" + (ending.firstFailure.map { "; first failure: \($0)" } ?? "")
             + "; \(passes) PASS, \(fails) FAIL; row 14 on the executor's wire: \(arrangement.seats.execution.isInside ? row14 : "no local executor"); report in \(folder?.path ?? "no folder")")
    }
}
