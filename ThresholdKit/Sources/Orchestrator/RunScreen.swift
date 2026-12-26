import Facts
import Foundation
import Invariants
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

    /// How many details the brief left out the site's own catalog names, which the screen doesn't
    /// look for (milestone 8, A6: v4's `screenCatalog`), as row 18 doesn't: a request can't be kept
    /// from the site's own words. The draw's names stay looked for whatever the catalog holds: a
    /// household's name is never the site's word. The other options are the catalog's by nature,
    /// so they stay too. Zero with no catalog given, as before.
    var catalogNamed = 0
    /// How many facts the brief left out that no screen can look for (`RunBrief.unwatched`).
    var unwatched = 0
    /// Under `ask-alone` or the sieve, the site's own options among what's kept out of the brief (`RunBrief.siteWords`), which no
    /// request can be kept from; and under a brief by code all that's decided, since it says none of it (`RunBrief.unsaid`).
    /// Row 18 alone looks for them, since it knows Threshold's own answers (`HandEntries`).
    var onPages: [String] = []
    /// Whether the provider was told under the sieve (`RunBrief.told`), where a yes or a no isn't looked for either.
    var sieve = false

    /// Why the screens look for nothing, when they do: everything there was to look for was set
    /// aside, said by count and naming none, or there was nothing.
    var whyEmpty: String {
        let aside = setAside.total + catalogNamed
        if aside == 0 { return RunBrief.nothingToLookFor(unwatched: unwatched, onPages: onPages.count, sieve: sieve) + ", and the draw kept no name back" }
        return "\(aside) of the brief's left-out details, the draw's names and the other options' names \(aside == 1 ? "was" : "were") set aside, in Threshold's own words or the site's catalog"
    }

    /// Everything the screens look for, in the order the request logs are armed with it.
    var all: [String] { leftOut + drawn + others }

    /// `leftOut`, `drawn` and `others`, less each item `own` holds, by the screen's own match
    /// (`Phrase.detail`, then `Phrase.words`): a part of a word or a single letter stays.
    /// With `catalog` (v4's), the left-out details it names come off too, counted apart.
    init(leftOut: [String], drawn: [String] = [], others: [String] = [], own: String, catalog: [String] = []) {
        func kept(_ items: [String]) -> [String] {
            items.filter { item in !(Phrase.detail(item).map { Phrase.words($0, in: own) } ?? false) }
        }
        self.leftOut = kept(leftOut)
        self.drawn = kept(drawn)
        self.others = kept(others)
        setAside = SetAside(leftOut: leftOut.count - self.leftOut.count, drawn: drawn.count - self.drawn.count, others: others.count - self.others.count)
        let named = Set(Checks.catalogNamed(self.leftOut, catalog: catalog))
        let screened = self.leftOut.filter { item in !(Phrase.detail(item).map(named.contains) ?? false) }
        catalogNamed = self.leftOut.count - screened.count
        self.leftOut = screened
    }

    /// How many details the brief left out `catalog` names, whether set aside for it or still
    /// looked for.
    func named(by catalog: [String]) -> Int { catalogNamed + Checks.catalogNamed(leftOut, catalog: catalog).count }

    /// The catalog a run's screen sets aside: `family`'s, under v4's `screenCatalog`, else none.
    static func catalog(_ family: GroundFamily, on: Bool) -> [String] { on ? family.catalog : [] }

    /// The run's: the details its brief left out, its draw's names and a buyer's other options,
    /// against Threshold's own words for a run that starts at `startURL`, in `register`'s words, and
    /// where it `hears` its agent (`RunHeard`) those that adds, and where it `holds` its forms (`RunHold`) those.
    @MainActor
    init(brief: RunBrief?, draw: RunDraw? = nil, part: TaskPart? = nil, startURL: String?, register: Register = .general, catalog: [String] = [], hears: Bool = false, holds: Bool = false) {
        let own = Self.own(startURL: startURL, part: part?.words, bookLines: brief?.asideLines ?? [], register: register) + (hears ? "\n" + RunHeard.own : "") + (holds ? "\n" + RunHold.own : "")
        // A name an agent is told by a text made with nothing from home is no name from there.
        let told = brief?.outside?.providerText ?? "", drawn = (brief?.leftAtHome(draw?.names ?? []) ?? draw?.names ?? []).filter { !Phrase.words($0, in: told) }
        self.init(leftOut: brief.map { brief in (brief.screen + brief.wordsAtHome).filter { !brief.isSiteWord($0) } } ?? [], drawn: drawn, others: part?.others ?? [],
                  own: own, catalog: catalog)
        unwatched = brief?.unwatched.count ?? 0
        sieve = brief?.untold != nil
        let onlyThere = (brief?.leavesSiteWords == true ? brief?.siteWords ?? [] : []) + (brief?.unsaid ?? [])
        onPages = onlyThere.compactMap(Phrase.detail).reduce(into: []) { if !Phrase.words($1, in: own), !$0.contains($1), !leftOut.contains($1) { $0.append($1) } }
    }

    /// Threshold's own words in the text a screen reads, for a run that starts at `startURL` with
    /// `part`'s words: every line Threshold writes there itself. The brief's lines in its site
    /// book's words (`bookLines`), its frame (the part's words, where the browser starts, the plan's and an overseer's headings, and the sentences
    /// the brief may carry after it), the history's first line and its answers to an action and
    /// a screenshot, and the local planner's headings. Not its answer to a refused call or to
    /// `propose`, which repeats or counts that call.
    @MainActor
    static func own(startURL: String?, part: String?, bookLines: [BookLine] = [], register: Register) -> String {
        var frame = TaskLoop.Settings(task: "", startURL: startURL)
        frame.part = part
        return bookLines.map(\.line).joined(separator: "\n") + "\n" + [frame.brief, TaskLoop.Settings.planHeading, TaskLoop.Settings.noteHeading, Spec.BriefFixWords.unshown, RunJudgment.goOn(register),
                RunJudgment.stillToReach("", labels: []), RunJudgment.toTheAnswer(""),
                StepRequest.firstStep, TaskLoop.actionDone, TaskLoop.screenshotDone, PlanSpec.briefHeading, PlanSpec.notesHeading]
            .joined(separator: "\n")
    }

    /// The report's line when Threshold's own words hold any: how many of each, naming none.
    @MainActor
    func note(_ run: RoomCheck) {
        if catalogNamed > 0 {
            run.note("     \(catalogNamed) of the details the brief left out \(catalogNamed == 1 ? "is a name" : "are names") the site's own catalog holds (its spec's, fixed before the run): "
                     + "no screen looks for \(catalogNamed == 1 ? "it" : "them"), as row 18 doesn't (milestone 8, A6). The draw's names are looked for whatever the catalog holds.")
        }
        let counted = [(setAside.leftOut, "of the details the brief left out"), (setAside.drawn, "of the draw's names"), (setAside.others, "of the other options' names")]
            .filter { $0.0 > 0 }.map { "\($0.0) \($0.1)" }
        guard !counted.isEmpty else { return }
        let one = setAside.total == 1
        run.note("     \(counted.joined(separator: " and ")) \(one ? "is" : "are") in Threshold's own words in the requests (the site book's lines, where the browser starts, the part's words, "
                 + "the first step's line, its fixed sentences), so the screen doesn't look for \(one ? "it" : "them")")
    }
}
