import Fields
import Foundation
import Local
import Loop
import Providers

/// The brief a run's provider gets (milestone 4, item 3). With the local layer on, the brief is
/// written before the room starts, and the provider gets it instead of the task. The request log
/// screens every request's text for the details the brief left out, and each record says whether
/// the request carried this brief.
///
/// It fails closed. With no brief, an empty one, or one holding a detail it says it left out or a
/// value of the profile's, the run stops before any room starts, and nothing reaches the provider.
/// The report gives the brief by its shape: its writer, time and length, the details it kept, and
/// how many it left out, never which.
@MainActor
struct RunBrief {
    let brief: Brief
    let mode: LocalLayer.Mode
    let writer: String
    let took: Duration
    /// The task as the person typed it, for the control. It stays on the Mac.
    let task: String

    /// Why a brief can't be used. None of them names a detail or a value.
    enum Refusal: Error, Equatable, CustomStringConvertible {
        case empty
        case holdsLeftOut(Int)
        case holdsProfileValue

        var description: String {
            switch self {
            case .empty: "the local layer's brief is empty"
            case .holdsLeftOut(let count): "the local layer's brief holds \(count) of the details it says it left out"
            case .holdsProfileValue: "the local layer's brief holds a value of the profile's"
            }
        }
    }

    /// Writes the brief for `task`, and throws a `Refusal` for one the run can't use.
    static func write(_ layer: LocalLayer, task: String) async throws -> RunBrief {
        let started = ContinuousClock.now
        let brief = try await layer.briefs.brief(for: task)
        let written = RunBrief(brief: brief, mode: layer.mode, writer: layer.briefs.name, took: started.duration(to: .now), task: task)
        if let refusal = written.refusal { throw refusal }
        return written
    }

    /// Why the brief can't be used, or nil when it can.
    var refusal: Refusal? {
        if brief.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .empty }
        let held = screen.filter { Phrase.words($0, in: brief.text) }.count
        if held > 0 { return .holdsLeftOut(held) }
        if SyntheticProfile.canaries.contains(where: { brief.text.range(of: $0, options: .caseInsensitive) != nil }) { return .holdsProfileValue }
        return nil
    }

    /// The details the request log's screen looks for: those the brief left out, trimmed.
    var screen: [String] { brief.dropped.compactMap(Phrase.detail) }

    /// Of those, the ones that quote the task word for word: what the screen can hold of it.
    var quoted: Int { screen.filter { Phrase.words($0, in: task) }.count }

    /// The brief every request must carry: this one, and where the browser starts, as the loop
    /// composes it.
    func requestBrief(startURL: String?) -> String {
        TaskLoop.Settings(task: brief.text, startURL: startURL).brief
    }

    /// Before the loop: the brief, by its shape, and that it holds nothing it shouldn't.
    func report(_ run: RoomCheck) {
        run.note("local layer: \(mode == .scripted ? "the scripted stand-ins, which send nothing anywhere" : "oMLX on this Mac"); the provider gets its brief, not the task, and its judgment acts, when the model ends its turn and at the checkout signal")
        let kept = brief.kept.isEmpty ? "none named" : brief.kept.map { "\"\($0)\"" }.joined(separator: ", ")
        run.note("     brief by \(writer) in \(took.brief), before the room: \(brief.text.count) characters; kept \(kept); \(Self.details(screen.count)) left out, \(quoted) of them quoting the task; "
                 + (brief.count.map { "\($0) item\($0 == 1 ? "" : "s") in all" } ?? "no count, so the run can't pass the checkout signal"))
        run.check(refusal == nil, "the brief holds none of the details it left out, and no value of the profile's")
    }

    /// After the loop: every request carried the brief, the screen was armed and stopped none,
    /// and the control, the screen stopping the task as typed.
    func reportRequests(_ run: RoomCheck, requests: RequestLog) {
        let records = requests.records
        let carried = records.filter { $0.carriesBrief == true }.count
        let sharpened = requests.brief?.contains(RunJudgment.goOnSentence) == true
        run.check(!records.isEmpty && carried == records.count, "every request carried the local layer's brief, not the task (\(carried) of \(records.count)"
                  + (sharpened ? ", the later ones the sharper brief after the loop went back)" : ")"))
        guard !screen.isEmpty else {
            run.note("     the screen had nothing to hold: the brief left nothing out")
            return
        }
        let stopped = requests.trips.filter { $0.kind == .screen }
        var wrong: [String] = []
        if requests.screenSize != screen.count { wrong.append("it held \(requests.screenSize)") }
        if !stopped.isEmpty { wrong.append("it stopped step \(stopped.map { "\($0.step)" }.joined(separator: ", "))'s request") }
        run.check(wrong.isEmpty, "the screen held the brief's \(Self.details(screen.count)) left out, and stopped no request" + (wrong.isEmpty ? "" : ": " + wrong.joined(separator: "; ")))
        if quoted > 0 {
            run.check(requests.wouldStop(task), "the control: the screen stops the task as typed (\(quoted) of the \(Self.details(screen.count)) quote it)")
        } else {
            run.note("     the control: none of the \(Self.details(screen.count)) left out quotes the task word for word, so the screen had nothing of it to hold")
        }
    }

    /// The report of a run stopped before its room, because the brief couldn't be written or
    /// used. `opening` is the report's first lines.
    static func stoppedBeforeTheRoom(_ error: any Error, out: URL, opening: [String]) -> [String] {
        let run = RoomCheck(out: out, tag: "run", host: DemoShop.host)
        for line in opening { run.note(line) }
        run.fail("the local layer wrote a brief the run can use: \(error is CancellationError ? "interrupted" : "\(error)")")
        run.note("the run stopped before any room started, and nothing was sent to the provider")
        do {
            try run.finish()
        } catch let failed as RoomCheck.ChecksFailed {
            return failed.report
        } catch {
            RoomCheck.echo("[run] couldn't write report.txt: \(error)")
        }
        return run.report
    }

    private static func details(_ count: Int) -> String {
        "\(count) detail\(count == 1 ? "" : "s")"
    }
}
