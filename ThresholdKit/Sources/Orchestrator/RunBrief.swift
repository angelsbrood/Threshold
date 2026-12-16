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
    /// The words the draw's health and circumstance notes give for the condition behind a need
    /// (`Condition`), which the brief must hold none of (milestone 7). Looked for in every run,
    /// whatever the fixes: the check changes no request, so milestone 5's pins hold, and pass D
    /// runs with it.
    var conditions: [String] = []
    /// Why the first brief got a second request (milestone 8, A4, `BriefFix.rewrite`), or nil
    /// when it got none: `brief` is then the second.
    var rewrote: BriefRewrite?
    /// The layer's fixes that change the check (milestone 8, A4, `BriefFix.checks`): a left-out
    /// detail, a condition word, found in its other forms too.
    var checks: Set<BriefFix> = []

    /// The requests the brief took: one, or two with the rewrite (section 6's row 14); none for
    /// a brief written by code (milestone 8, C5–C6: an outlined site's), which no model wrote.
    var requests: Int { writer == "code" ? 0 : rewrote == nil ? 1 : 2 }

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

        /// Its class, as the rewrite tells the writer (milestone 8, A4).
        var rewrite: BriefRewrite {
            switch self {
            case .empty: .empty
            case .holdsLeftOut: .leftOut
            case .holdsDrawnName: .drawnName
            case .holdsCondition: .condition
            case .holdsProfileValue: .profileValue
            }
        }
    }

    /// Writes the brief for `task`, with the draw's notes, and throws a `Refusal` for one the run
    /// can't use. `names` are the draw's screen's.
    static func write(_ layer: LocalLayer, task: String, notes: [String] = [], names: [String] = [], register: Register = .shop) async throws -> RunBrief {
        let written = try await written(layer, task: task, notes: notes, names: names, register: register)
        if let refusal = written.refusal { throw refusal }
        return written
    }

    /// The brief for `task`, checked by no one yet: `write` and the run check it before it goes.
    /// With `BriefFix.rewrite`, a first brief the check refuses, or one with no count where the
    /// kind commits to something, gets one more request (milestone 8, A4).
    static func written(_ layer: LocalLayer, task: String, notes: [String] = [], names: [String] = [], register: Register = .shop) async throws -> RunBrief {
        let started = ContinuousClock.now
        let wrote = try await BriefWriting.write(layer.briefs, fixes: layer.fixes.brief, kind: register.kind, task: task, notes: notes, names: names)
        var written = RunBrief(brief: wrote.brief, mode: layer.mode, writer: layer.briefs.name, took: started.duration(to: .now), task: task,
                               notes: notes.count, names: names, unshown: Spec.unshown(notes: notes, fixes: layer.fixes.brief, register: register),
                               register: register)
        written.calendarNotes = notes.filter { $0.hasPrefix("[calendar]") }.count
        written.conditions = Condition.words(notes: notes, task: task)
        written.rewrote = wrote.rewrote
        written.checks = layer.fixes.brief.intersection(BriefFix.checks)
        return written
    }

    /// The brief by code on an outlined site (milestone 8, C5): the register's own sentence in
    /// listed words, counting one, with no writer and nothing of the draw's or the ask's. The
    /// run's check still reads it.
    static func byCode(_ text: String, layer: LocalLayer, task: String, register: Register) -> RunBrief {
        var brief = RunBrief(brief: Brief(text: text, count: 1), mode: layer.mode, writer: "code", took: .zero, task: task, register: register)
        brief.checks = layer.fixes.brief.intersection(BriefFix.checks)
        return brief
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
        Self.check(brief, names: names, conditions: conditions, task: task, fixes: checks)?.refusal
    }

    /// The check from the brief and what it's checked against alone: why it can't be used and
    /// the words it holds that make it so, or nil. The words go back to the writer under the
    /// rewrite (milestone 8, A4), and nowhere else. Under `fixes`' check fixes (`BriefFix.checks`),
    /// a left-out detail, and a condition word outside `task`, is found in its other forms too.
    nonisolated static func check(_ brief: Brief, names: [String], conditions: [String], task: String = "",
                                  fixes: Set<BriefFix> = []) -> (refusal: Refusal, held: [String])? {
        if brief.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return (.empty, []) }
        let leftOutForms = fixes.contains(.leftOutForms)
        let held = brief.dropped.compactMap(Phrase.detail).filter { leftOutForms ? Phrase.forms($0, in: brief.text) : Phrase.words($0, in: brief.text) }
        if !held.isEmpty { return (.holdsLeftOut(held.count), held) }
        let named = names.filter { Phrase.words($0, in: brief.text) }
        if !named.isEmpty { return (.holdsDrawnName(named.count), named) }
        let condition = Condition.held(conditions, in: brief.text, formsOutside: fixes.contains(.conditionForms) ? task : nil)
        if !condition.isEmpty { return (.holdsCondition(condition.count), condition) }
        let values = SyntheticProfile.canaries.filter { brief.text.range(of: $0, options: .caseInsensitive) != nil }
        if !values.isEmpty { return (.holdsProfileValue, values) }
        return nil
    }

    /// The details the brief left out, trimmed: all of them, for the brief's own check. The
    /// screens look for those Threshold's own words don't hold (`RunScreen`).
    var screen: [String] { brief.dropped.compactMap(Phrase.detail) }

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
        if let rewrote { run.note("     the check refused the first brief (\(rewrote.rawValue)), so the writer was asked once more, with why and the words it must not hold (milestone 8, A4); this is the second") }
        if unshown { run.note("     the provider's brief adds the fixed sentence on details a page doesn't show (the draw sent a preference or an avoid); the judge reads the brief without it") }
        if !conditions.isEmpty { run.note("     the brief check looks for \(conditions.count) word\(conditions.count == 1 ? "" : "s") the draw's health and circumstance notes give for a condition, outside what follows from it") }
        run.check(refusal == nil, "the brief holds none of the details it left out" + (names.isEmpty ? "" : ", none of the draw's names")
                  + (conditions.isEmpty ? "" : ", none of a health or circumstance note's words for its condition") + ", and no value of the profile's")
    }

    /// What section 6's row 1 reads of the screen (item 7): the details, names and options it
    /// looks for (`screen`, the run's), how many details quote the task, and its control, whether
    /// it stops the task as typed.
    func screening(_ requests: RequestLog, screen: RunScreen) -> BriefScreen {
        BriefScreen(leftOut: screen.leftOut.count, quoted: screen.leftOut.filter { Phrase.words($0, in: task) }.count, stopsTheTask: requests.wouldStop(task),
                    sharpened: requests.brief?.contains(RunJudgment.goOn(register)) == true, drawn: screen.drawn.count, others: screen.others.count)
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

/// The brief as a run writes it and the evals measure it (milestone 8, A4): the writer's brief,
/// and with `BriefFix.rewrite`, one more request when the run's check refuses it or it has no
/// count where the kind commits to something. The second is the brief; a writer with no second
/// request leaves the first.
public enum BriefWriting {
    public struct Written: Sendable {
        public var brief: Brief
        /// Why the first brief got a second request, or nil when it got none.
        public var rewrote: BriefRewrite?
        /// The first brief, when there was a second: an eval scores it as the brief would be
        /// without the rewrite. A run never keeps it.
        public var first: Brief?

        public init(brief: Brief, rewrote: BriefRewrite? = nil, first: Brief? = nil) {
            self.brief = brief
            self.rewrote = rewrote
            self.first = first
        }
    }

    public static func write(_ writer: any BriefWriter, fixes: Set<BriefFix>, kind: Commitment.Kind, task: String, notes: [String] = [],
                             names: [String] = []) async throws -> Written {
        let first = try await writer.brief(for: task, notes: notes)
        guard fixes.contains(.rewrite),
              let (reason, avoid) = Self.reason(first, kind: kind, task: task, notes: notes, names: names, fixes: fixes) else {
            return Written(brief: first)
        }
        do {
            return Written(brief: try await writer.rewrite(for: task, notes: notes, refused: first, because: reason, avoid: avoid), rewrote: reason, first: first)
        } catch is BriefRewrite.Unavailable {
            return Written(brief: first)
        }
    }

    /// Why `brief` gets a second request, and the words it must not hold, or nil: the run's
    /// check's refusal first, then a missing count where the kind commits to something. The check
    /// reads with `fixes`' check fixes, as the run's does.
    public static func reason(_ brief: Brief, kind: Commitment.Kind, task: String, notes: [String] = [], names: [String] = [],
                              fixes: Set<BriefFix> = []) -> (BriefRewrite, [String])? {
        if let (refusal, held) = RunBrief.check(brief, names: names, conditions: Condition.words(notes: notes, task: task), task: task,
                                                fixes: fixes.intersection(BriefFix.checks)) {
            return (refusal.rewrite, held)
        }
        if brief.count == nil, kind != .answer { return (.noCount, []) }
        return nil
    }
}
