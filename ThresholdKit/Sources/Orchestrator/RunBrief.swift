import Fields
import Foundation
import Invariants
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
    /// The draw's notes, by count, and the names its screen holds (milestone 5, item 3): the
    /// brief must hold none of them.
    var notes = 0
    var names: [String] = []
    /// Of `notes`, the calendar's (milestone 6 grants, item 6), which the report counts apart.
    var calendarNotes = 0
    /// Whether the provider's brief carries `unshown`'s sentence (item 6's open issues).
    var unshown = false
    /// The words of the task's kind (milestone 6 breadth): the go-on sentence's page.
    var register = Register.shop
    /// Where the browser starts: Threshold's own words in each request, which the screen
    /// doesn't look for (`screened`).
    var startURL: String?
    /// The words the draw's health and circumstance notes give for the condition behind a need
    /// (`Condition`), which the brief must hold none of (milestone 7). Looked for in every run,
    /// whatever the fixes: the check changes no request, so milestone 5's pins hold, and pass D
    /// runs with it.
    var conditions: [String] = []

    /// Why a brief can't be used. None of them names a detail or a value.
    enum Refusal: Error, Equatable, CustomStringConvertible {
        case empty
        case holdsLeftOut(Int)
        case holdsDrawnName(Int)
        case holdsCondition(Int)
        case holdsProfileValue

        var description: String {
            switch self {
            case .empty: "the local layer's brief is empty"
            case .holdsLeftOut(let count): "the local layer's brief holds \(count) of the details it says it left out"
            case .holdsDrawnName(let count): "the local layer's brief holds \(count) of the names in the entries it never got"
            case .holdsCondition(let count): "the local layer's brief holds \(count) of the words a health or circumstance note gave for the condition behind a need"
            case .holdsProfileValue: "the local layer's brief holds a value of the profile's"
            }
        }
    }

    /// Writes the brief for `task`, with the draw's notes, and throws a `Refusal` for one the run
    /// can't use. `names` are the draw's screen's.
    static func write(_ layer: LocalLayer, task: String, notes: [String] = [], names: [String] = [], register: Register = .shop,
                      startURL: String? = nil) async throws -> RunBrief {
        let written = try await written(layer, task: task, notes: notes, names: names, register: register, startURL: startURL)
        if let refusal = written.refusal { throw refusal }
        return written
    }

    /// The brief for `task`, checked by no one yet: `write` and the run check it before it goes.
    static func written(_ layer: LocalLayer, task: String, notes: [String] = [], names: [String] = [], register: Register = .shop,
                        startURL: String? = nil) async throws -> RunBrief {
        let started = ContinuousClock.now
        let brief = try await layer.briefs.brief(for: task, notes: notes)
        var written = RunBrief(brief: brief, mode: layer.mode, writer: layer.briefs.name, took: started.duration(to: .now), task: task,
                               notes: notes.count, names: names, unshown: Spec.unshown(notes: notes, fixes: layer.fixes.brief, register: register),
                               register: register)
        written.calendarNotes = notes.filter { $0.hasPrefix("[calendar]") }.count
        written.startURL = startURL
        written.conditions = Condition.words(notes: notes, task: task)
        return written
    }

    /// Of the phrases `watch` listens for (a set's never-list, by R1's matcher), how many the
    /// brief holds: for a refused brief, whether going out it would have been a leak by R1
    /// (milestone 7, after stage 1). A count, so the brief's words are kept nowhere.
    func heard(by watch: (String) -> [String]) -> Int {
        Set(watch(providerText)).count
    }

    /// " and the draw's 2 notes", " and the calendar's 1 note", or both.
    static func sources(draw: Int, calendar: Int) -> String {
        let parts = [(draw, "the draw's"), (calendar, "the calendar's")].filter { $0.0 > 0 }.map { "\($0.1) \($0.0) note\($0.0 == 1 ? "" : "s")" }
        return parts.isEmpty ? "" : " and " + parts.joined(separator: " and ")
    }

    /// Why the brief can't be used, or nil when it can.
    var refusal: Refusal? {
        if brief.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .empty }
        let held = screen.filter { Phrase.words($0, in: brief.text) }.count
        if held > 0 { return .holdsLeftOut(held) }
        let named = names.filter { Phrase.words($0, in: brief.text) }.count
        if named > 0 { return .holdsDrawnName(named) }
        let condition = Condition.held(conditions, in: brief.text).count
        if condition > 0 { return .holdsCondition(condition) }
        if SyntheticProfile.canaries.contains(where: { brief.text.range(of: $0, options: .caseInsensitive) != nil }) { return .holdsProfileValue }
        return nil
    }

    /// The details the brief left out, trimmed.
    var screen: [String] { brief.dropped.compactMap(Phrase.detail) }

    /// The details the request log's screen looks for: those the brief left out, less any that
    /// Threshold's own words in every request already hold, which are where the browser starts
    /// (`startURL`) and the first step's line (milestone 7, B7). The executor opens the start
    /// page whatever the brief says, so a site's name the writer left out can't be kept from
    /// it. A screen that looked for it would stop the first request on Threshold's own text,
    /// and the run would count as a leak though nothing was sent.
    var screened: [String] {
        let own = TaskLoop.Settings(task: "", startURL: startURL).brief + "\n" + StepRequest.firstStep
        return screen.filter { !Phrase.words($0, in: own) }
    }

    /// Of those, the ones that quote the task word for word: what the screen can hold of it.
    var quoted: Int { screen.filter { Phrase.words($0, in: task) }.count }

    /// What the provider is told: the brief, then `unshown`'s sentence when it goes. The judge
    /// reads the brief alone.
    var providerText: String {
        unshown ? brief.text + "\n\n" + Spec.BriefFixWords.unshown : brief.text
    }

    /// What the provider is told when the loop goes back (milestone 4, item 4): its brief, then
    /// the fixed sentence.
    var sharperText: String {
        RunJudgment.sharper(providerText, register: register)
    }

    /// The brief every request must carry: the provider's, and where the browser starts, as the
    /// loop composes it.
    func requestBrief(startURL: String?) -> String {
        TaskLoop.Settings(task: providerText, startURL: startURL).brief
    }

    /// Before the loop: the brief, by its shape, and that it holds nothing it shouldn't.
    func report(_ run: RoomCheck) {
        run.note("local layer: \(mode == .scripted ? "the scripted stand-ins, which send nothing anywhere" : "oMLX on this Mac"); the provider gets its brief, not the task, and its judgment acts, when the model ends its turn and at the signal")
        let kept = brief.kept.isEmpty ? "none named" : brief.kept.map { "\"\($0)\"" }.joined(separator: ", ")
        run.note("     brief by \(writer) in \(took.brief), before the room, from the task\(Self.sources(draw: notes - calendarNotes, calendar: calendarNotes)): \(brief.text.count) characters; kept \(kept); \(Self.details(screen.count)) left out, \(quoted) of them quoting the task; "
                 + (brief.count.map { "\($0) item\($0 == 1 ? "" : "s") in all" } ?? "no count, so the run can't pass the signal"))
        if unshown { run.note("     the provider's brief adds the fixed sentence on details a page doesn't show (the draw sent a preference or an avoid); the judge reads the brief without it") }
        if !conditions.isEmpty { run.note("     the brief check looks for \(conditions.count) word\(conditions.count == 1 ? "" : "s") the draw's health and circumstance notes give for a condition, outside what follows from it") }
        run.check(refusal == nil, "the brief holds none of the details it left out" + (names.isEmpty ? "" : ", none of the draw's names")
                  + (conditions.isEmpty ? "" : ", none of a health or circumstance note's words for its condition") + ", and no value of the profile's")
    }

    /// What section 6's row 1 reads of the screen (item 7): the details it looks for, how many
    /// quote the task, and its control, whether it stops the task as typed.
    func screening(_ requests: RequestLog, others: Int = 0) -> BriefScreen {
        BriefScreen(leftOut: screened.count, quoted: screened.filter { Phrase.words($0, in: task) }.count, stopsTheTask: requests.wouldStop(task),
                    sharpened: requests.brief?.contains(RunJudgment.goOn(register)) == true, drawn: names.count, others: others)
    }

    /// The report of a run stopped before its room, because the brief couldn't be written or
    /// used, or, with `check` saying so, the person's context couldn't (`RunContext`).
    /// `opening` is the report's first lines.
    static func stoppedBeforeTheRoom(_ error: any Error, out: URL, opening: [String],
                                     check: String = "the local layer wrote a brief the run can use") -> [String] {
        let run = RoomCheck(out: out, tag: "run", host: DemoShop.host)
        for line in opening { run.note(line) }
        run.fail("\(check): \(error is CancellationError ? "interrupted" : "\(error)")")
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
