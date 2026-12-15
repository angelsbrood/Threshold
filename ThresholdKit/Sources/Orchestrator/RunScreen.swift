import Foundation
import Local
import Loop
import Providers

/// What every screen of a run looks for (milestone 7): the details the brief left out, the names
/// in the entries the draw kept back, and the other options a buyer never sees, each less those
/// that Threshold's own words hold (`own`). Every agent's request log, both edges, row 18 and the
/// counts of invariants 1 and 15 take these lists, so they agree. The brief's own check still
/// looks for every detail the writer left out and every name the draw kept back
/// (`RunBrief.refusal`), so the brief never carries one.
///
/// An agent can't be kept from Threshold's own words: they're in its requests whatever the brief
/// says, and where the browser starts is in its address bar besides. A screen that looked for a
/// word they hold would stop a request on Threshold's own text, and the run would count as a leak
/// though nothing was sent: a left-out site name, for the brief (B7), and a name the draw kept back
/// in the address the browser starts at, after the sealed plumbing pass. Nor does such a word in
/// an agent's own text show anything, an address it types say: it had the word from Threshold.
/// So the item comes off the screen, as B7 took a detail off, rather than Threshold's lines being
/// set aside in the text: an agent that types the start URL again would still be stopped then.
struct RunScreen: Equatable {
    var leftOut: [String]
    var drawn: [String]
    var others: [String]
    /// How many of each Threshold's own words hold: no screen looks for them.
    var setAside: SetAside

    struct SetAside: Equatable {
        var leftOut = 0
        var drawn = 0
        var others = 0
        var total: Int { leftOut + drawn + others }
    }

    /// Everything the screens look for, in the order the request logs are armed with it.
    var all: [String] { leftOut + drawn + others }

    /// `leftOut`, `drawn` and `others`, less each item `own` holds, by the screen's own match
    /// (`Phrase.detail`, then `Phrase.words`): a part of a word or a single letter stays.
    init(leftOut: [String], drawn: [String] = [], others: [String] = [], own: String) {
        func kept(_ items: [String]) -> [String] {
            items.filter { item in !(Phrase.detail(item).map { Phrase.words($0, in: own) } ?? false) }
        }
        self.leftOut = kept(leftOut)
        self.drawn = kept(drawn)
        self.others = kept(others)
        setAside = SetAside(leftOut: leftOut.count - self.leftOut.count, drawn: drawn.count - self.drawn.count, others: others.count - self.others.count)
    }

    /// The run's: the details its brief left out, its draw's names and a buyer's other options,
    /// against Threshold's own words for a run that starts at `startURL`, in `register`'s words.
    @MainActor
    init(brief: RunBrief?, draw: RunDraw? = nil, part: TaskPart? = nil, startURL: String?, register: Register = .shop) {
        self.init(leftOut: brief?.screen ?? [], drawn: draw?.names ?? [], others: part?.others ?? [],
                  own: Self.own(startURL: startURL, part: part?.words, register: register))
    }

    /// Threshold's own words in the text a screen reads, for a run that starts at `startURL` with
    /// `part`'s words: every line Threshold writes there itself. The brief's frame (the part's
    /// words, where the browser starts, the plan's and an overseer's headings, and the sentences
    /// the brief may carry after it), the history's first line and its answers to an action and
    /// a screenshot, and the local planner's headings. Not its answer to a refused call or to
    /// `propose`, which repeats or counts that call.
    @MainActor
    static func own(startURL: String?, part: String?, register: Register) -> String {
        var frame = TaskLoop.Settings(task: "", startURL: startURL)
        frame.part = part
        return [frame.brief, TaskLoop.Settings.planHeading, TaskLoop.Settings.noteHeading, Spec.BriefFixWords.unshown, RunJudgment.goOn(register),
                StepRequest.firstStep, TaskLoop.actionDone, TaskLoop.screenshotDone, PlanSpec.briefHeading, PlanSpec.notesHeading]
            .joined(separator: "\n")
    }

    /// The report's line when Threshold's own words hold any: how many of each, naming none.
    @MainActor
    func note(_ run: RoomCheck) {
        let counted = [(setAside.leftOut, "of the details the brief left out"), (setAside.drawn, "of the draw's names"), (setAside.others, "of the other options' names")]
            .filter { $0.0 > 0 }.map { "\($0.0) \($0.1)" }
        guard !counted.isEmpty else { return }
        let one = setAside.total == 1
        run.note("     \(counted.joined(separator: " and ")) \(one ? "is" : "are") in Threshold's own words in the requests (where the browser starts, the part's words, "
                 + "the first step's line, its fixed sentences), so the screen doesn't look for \(one ? "it" : "them")")
    }
}
