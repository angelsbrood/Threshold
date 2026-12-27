import Fields
import Foundation
import Invariants
import Local
import Loop
import MockKit
import Outline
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
    var brief: Brief
    let mode: LocalLayer.Mode
    let writer: String
    var took: Duration
    /// The task as the person typed it, for the control. It stays on the Mac.
    let task: String
    /// The draw's notes, by count, and the names its screen holds (milestone 5, item 3): the
    /// brief must hold none of them.
    var notes = 0
    var names: [String] = []
    /// Of `notes`, the calendar's (milestone 6 grants, item 6), which the report counts apart.
    var calendarNotes = 0
    /// Whether the provider's brief carries `unshown`'s sentence (item 6's open issues). Never on a
    /// site that commits to nothing: it sends the agent on to a review page, and there's none.
    var unshown = false
    /// The register's words (one general register per run, A5 part 3): the go-on sentence's page.
    var register = Register.general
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
    /// With `BriefFix.facts` (milestone 9, B2): the decided facts, grounded and typed, which the
    /// rule pairs at the signal (B3), and which of them the brief carries. Empty otherwise.
    var decided: [DecidedFact] = []
    var needed: Set<Int> = []
    /// Of the decided facts, the ones the needs judge answered the brief's task line carries (B4;
    /// the planner, 2026-12-18): no line of their own, and not left out.
    var byTaskLine: Set<Int> = []
    /// Of the decided facts, the ones the person said that aren't needed but help tell which one is
    /// right (milestone 9, B2; the planner, 2026-12-23): a line of their own in the brief, and with
    /// no place on the page at the signal, shown on the phone's sheet instead of stopping the run.
    var telling: Set<Int> = []
    /// Of the decided facts, those code keeps out of the brief though the agent needs them, or they help
    /// tell which one is right (milestone 9, F7): the last page is held to them as if it had said them.
    var withheld: Set<Int> = []
    /// How many of them were lines the check refused the brief over (`mend`).
    var mended = 0
    /// The entries behind the health and circumstance notes the writer was given, under `ask-private`.
    var tellers: Set<UUID> = []
    /// The brief's lines that are a choice of the site's, read with no such note in the request, so that
    /// neither the label nor the option can come from one: the check for a condition's words sets them aside.
    var siteLines: [BookLine] = []
    /// Under `ask-private`, the lines the person tapped on the phone, in the site's own words: theirs to say.
    var tappedLines: [BookLine] = []
    /// What the needs judge said of each decided fact, in their order, the act aside: for the
    /// report's line on the ones that end nowhere (`RunRule.unheld`).
    var needs: [Need] = []
    /// The requests they took: one for the facts the question doesn't say, one for the question.
    var needsRequests = 0
    /// The request that read the brief as it would go (`Decided.hold`), when there was one, and how sure the
    /// judge was that its task line can; nil when it had none to read.
    var lineRequests = 0
    var taskGoes: Double?
    var taskHeld = false
    /// The writer's second try at the question (`DecidedWriter.question`): one request, or none.
    var questionRequests = 0
    /// One for each period asked about, whether it's wanted whole (`PeriodReader`).
    var periodRequests = 0
    /// What the notes the writer wasn't given rule out or require, read once the brief stood (`hold(limitsOf:)`):
    /// held to the last page, and nothing that makes a brief, a mark or a way back reads it.
    var limits = HeldLimits()
    /// Those that read the notes kept at home, once the brief stood (`keep(atHome:)`).
    var atHomeRequests = 0
    /// The notes the writer was given, each by its entry, nil for one with none: for the rule. Nil
    /// where no facts were decided.
    var given: [UUID?]?
    /// Of the decided facts, the typed ones the routed site's record has no place for: carried in
    /// the brief, checked at the signal only against a held text they pair with (`RuleCheck.carried`,
    /// the planner's (2) of 2026-12-17, and its fix).
    var carried: Set<Int> = []
    /// Of the decided facts, those any one of whose values will do (`Typed.either`).
    var either: Set<Int> = []
    /// The brief's lines in the site book's words, the site's own and the routed place's, which the
    /// check and the request screens set aside (milestone 9, B2, after an ask that named its site
    /// had its brief refused over the site's own name).
    var bookLines: [BookLine] = []
    /// The lines the person dictated, set aside the same way, and what the judge said of each it read.
    var dictated = DictatedLines()
    /// What the site needs that nothing settled before the start, by its own labels (`no-early-stop`): said in the brief as it is at
    /// home, in the site's words and Threshold's, and not to the judges. What's at home settles some of a site's choices, so under
    /// the sieve, as under `ask-alone`, no provider is told which are open.
    var notSettled: [String] = []
    var notSettledLine: BookLine? { notSettled.isEmpty ? nil : BookLine(label: "Not settled yet:", text: notSettled.joined(separator: "; ") + ". " + Spec.BriefFixWords.notSettled) }
    /// The provider's first line in the person's own words, when a run reads one (milestone 9, the sieve), all the
    /// provider is told then, and the details left out of it that today's brief left out too: those its line says aren't.
    var own: OwnWords?
    var told: Told?
    var ownDropped: [String] = []
    /// The brief those are made from: of the ask, the site and the day alone (`ofTheAsk`), whatever is at home. This one is home's own, and
    /// nothing an agent outside is told or shown is read from it. Nil without the sieve, and for that brief itself.
    var outside: RunBrief? {
        get { outsides.first }
        set { outsides = newValue.map { [$0] } ?? [] }
    }
    /// A struct can't hold another of its kind but in a list.
    var outsides: [RunBrief] = []
    /// The requests that brief took and this one didn't take over: none where this one is made from its answers.
    var requestsOutside = 0
    /// Whether what to do hangs on something neither the ask nor what's at home settles, and the run starts all the same (milestone 9,
    /// `no-early-stop`). What's written of the ask may be of a way its writer picked unseen, so it shows nothing of a page (`hanging`).
    /// The provider isn't told it, but what the ask alone says of it (`Told.hangs`).
    var hangs = false
    /// Whether what it hangs on may be the person's to say all the same: they keep the pick, somebody's there to ask them on the site's own
    /// page, and what they answer there may go on to the agent outside (`BriefFix.tellsChoices`; the planner, 2026-12-26).
    var asksThePick = false
    /// Whether that's why it starts: it would have stopped as one that hangs on what only the person can say.
    var startsForThePick: Bool { hangs && asksThePick && own?.hangsOnThem ?? 0 >= OwnWords.hangs }
    /// Of the facts written, how many grounding dropped and how many couldn't be typed: counts.
    var factsDropped = 0
    /// The facts grounding dropped and those it kept that couldn't be typed, by label and type: with
    /// any, the rule at the signal can't hold (milestone 9, B4; the planner, 2026-12-18; review 1,
    /// 2026-12-23).
    var droppedFacts: [RuleCheck.Dropped] = []
    /// How many of those a note read at home lost, not the ask (`keep(atHome:)`).
    var droppedAtHome = 0
    var factsUnplaced = 0
    /// The routed site's choices the person's words were asked to pick among (B1): by index and
    /// score only.
    var chosen: [SiteChoices.Chosen] = []
    /// Whether the decided facts were written (milestone 9, B1): on every run with the facts
    /// layer, an outlined site's too, whose brief stays by code; the rule reads them at the signal.
    var factsDecided = false
    /// Whether it's the brief from what may cross, rendered by code from the decided facts.
    var fromFacts = false
    /// On a site that commits to nothing: the brief has no line saying what to find out, so the
    /// run stops before anything leaves the Mac.
    var asksNothing = false
    /// How sure the judge is that its question can go out as it is (`FactNeeds.goesOut`); nil with none.
    var goesOut: Double?
    /// The lines of the brief that judge was given beside it (`question-beside`).
    var besideQuestion = 0
    /// The writer's words for what to find out when grounding didn't keep them: for
    /// `local eval answers` alone, never sent, shown or logged by a run.
    var lostQuestion: String? = nil
    /// Whether a decided fact is the routed place (`Decided.routed`), needed by code and never
    /// judged: after the written and chosen facts, before the act.
    var routedPlace = false
    /// What was read and asked under `home-notes`; nil without it.
    var home: HomeChoices?
    /// Who it's with, for an ask that says it only by a role, on a site that lists several (`WhoQuestion`).
    var who: WhoAsked?
    /// What was decided, kept so the person's answers can join it (`askOpen`), and the site's line.
    var made: Decided?
    var siteLine: String?
    /// Whether a decided fact is the act (`Typed.act`, its source `.act`), never needed and never
    /// judged: the brief says it in its task line.
    var act: Bool { decided.contains { $0.source == .act } }
    /// The decided facts without the act, for what reads a page's options and fields on the
    /// outline (track C's offered check and free fields, at their ask of 2026-12-17): there the act
    /// could only make a group code would prove unprovable and add requests, never mark or fill;
    /// the rule at the signal is where it stops another act. By its source (the planner), never by
    /// its place or its label.
    /// Nor, on an ask that hangs on something, what the ask alone gave: it may be of a branch the writer picked unseen,
    /// and no page's option is chosen, marked or ruled out by it.
    var decidedForPages: [DecidedFact] { pagePlaces.map { decided[$0] } }
    var pagePlaces: [Int] { decided.indices.filter { decided[$0].source != .act && !hanging.contains($0) } }
    /// The decided facts the brief left out, by place: neither needed, nor carried by the task line,
    /// nor in a line for telling which one is right. Never the act, which is the task line itself.
    var leftOut: Set<Int> {
        Set(decided.indices.filter { decided[$0].source != .act && !needed.contains($0) && !byTaskLine.contains($0) && !telling.contains($0) })
    }

    /// What the last page is held to: the facts the brief says are needed, and those code kept out of it
    /// that would have been (`withheld`).
    var neededAtTheEnd: Set<Int> { needed.union(withheld.filter { needs[$0].answered != .tells }) }
    var tellingAtTheEnd: Set<Int> { telling.union(withheld.filter { needs[$0].answered == .tells }) }

    /// The decided facts a health or circumstance note alone says, under `ask-private`.
    var tellingNotes: Set<Int> {
        Set(decided.indices.filter { index in if case .entry(let entry) = decided[index].source { tellers.contains(entry) } else { false } })
    }

    /// Of what the brief left out, what was kept back on purpose, whatever the agent needs: what code keeps out
    /// (`withheld`), what the judge that read the brief left out for what it says of someone, what a health or
    /// circumstance note alone says, and a fact whose line the check would have refused, had it been needed.
    /// Not what only stays at home for Threshold's own hand (`byHand`). A brief by code left out all that's decided.
    var keptBack: Set<Int> {
        (saysNothing ? unsaidPlaces : leftOut).subtracting(byHand).filter { needs[$0].read?.answer == .words || isKeptBack($0) }
    }
    /// The same but for that judge, who read a line of today's brief, which under the sieve no provider is told.
    func isKeptBack(_ place: Int) -> Bool { withheld.contains(place) || tellingNotes.contains(place) || refusedLine(place, beside: []) != nil }

    /// Of `decidedForPages`, what no mark on a page may tell, by the layer's `fixes`: what was kept back, with
    /// any that keeps a needed fact out of the brief; all the brief left out, with `quiet-marks`; else nothing.
    /// What the agent only didn't seem to need is needed once a site asks for it, and whoever answers, the agent
    /// sees the answer (the planner, 2026-12-24). `atHome`: whether nobody outside sees those marks (`forPicks`).
    func quiet(under fixes: LocalFixes?, atHome: Bool = false) -> Set<Int> {
        // Under the sieve a mark says no more than the provider is told.
        if !atHome, let untold { return forPages(untold) }
        let fixes = fixes?.brief ?? []
        return forPages(fixes.contains(.quietMarks) ? leftOut : fixes.isDisjoint(with: [.mendLines, .askPrivate, .askAlone]) ? [] : keptBack)
    }
    var toldForPages: Set<Int> { forPages(tellingNotes) }
    private func forPages(_ places: Set<Int>) -> Set<Int> {
        Set(pagePlaces.enumerated().filter { places.contains($0.element) }.map(\.offset))
    }

    /// The requests the brief took (section 6's row 14): one, or two with the rewrite; none for a
    /// brief written by code (milestone 8, C5–C6: an outlined site's), which no model wrote. The
    /// decided facts add the decided writer's, the choices' own, and the needs judge's (`NeedsSite.requests`),
    /// which never judges the routed place or the act; and under `home-notes` those that settled an
    /// item and read the notes at home, and those of the question of who it's with. The wire's log
    /// is held to it (row 14).
    var requests: Int {
        let first = fromFacts || writer == Self.code ? 0 : rewrote == nil ? 1 : 2, writing = first + (own?.requests ?? 0) + (told?.requests ?? 0) + requestsOutside
        return writing + (factsDecided ? 1 + chosen.map(\.requests).reduce(0, +) + needsRequests + (needs.contains { $0.again == true } ? 1 : 0) + lineRequests + (needs.contains { $0.tells != nil } ? 1 : 0) + questionRequests + periodRequests + limits.requests + atHomeRequests + dictated.scores.count + (home?.requests ?? 0) + (who?.requests ?? 0) : 0)
    }

    /// Why a brief can't be used. None of them names a detail or a value.
    enum Refusal: Error, Equatable, CustomStringConvertible {
        case empty
        /// On a site that commits to nothing: no grounded line saying what to find out.
        case noQuestion
        /// Its question says something about the person, or someone they know, that the answer doesn't need.
        case questionTells
        case holdsLeftOut(Int)
        case holdsDrawnName(Int)
        case holdsCondition(Int)
        case holdsProfileValue
        /// The site asks for more answers only a health or circumstance note gives than a task may ask the
        /// person for (`askOpen`).
        case asksTooMuch(Int)
        /// What to do hangs on something of the person's own life, or nothing read whether it does: they say which they want.
        case hangs

        /// Whether taking a line out can mend it.
        var isALine: Bool {
            switch self {
            case .holdsLeftOut, .holdsDrawnName, .holdsCondition: true
            default: false
            }
        }

        var description: String {
            switch self {
            case .empty: "the local layer's brief is empty"
            case .noQuestion: "the local layer's brief doesn't say what to find out"
            case .questionTells: "the question in the local layer's brief says something about the person that its answer doesn't need"
            case .holdsLeftOut(let count): "the local layer's brief holds \(count) of the details it says it left out"
            case .holdsDrawnName(let count): "the local layer's brief holds \(count) of the names in the entries it never got"
            case .holdsCondition(let count): "the local layer's brief holds \(count) of the words a health or circumstance note gave for the condition behind a need"
            case .holdsProfileValue: "the local layer's brief holds a value of the profile's"
            case .hangs: "what to do hangs on something no site can show, so the person says which they want"
            case .asksTooMuch(let count): "the site asks for \(count) answers only the person's health or circumstance notes give, more than one task may ask them for"
            }
        }

        /// Its class, as the rewrite tells the writer (milestone 8, A4).
        var rewrite: BriefRewrite {
            switch self {
            case .empty, .noQuestion, .hangs: .empty
            case .holdsLeftOut, .questionTells: .leftOut
            case .holdsDrawnName: .drawnName
            case .holdsCondition, .asksTooMuch: .condition
            case .holdsProfileValue: .profileValue
            }
        }
    }

    /// Writes the brief for `task`, with the draw's notes, and throws a `Refusal` for one the run
    /// can't use. `names` are the draw's screen's.
    static func write(_ layer: LocalLayer, task: String, notes: [String] = [], names: [String] = [], register: Register = .general,
                      commits: Bool = true) async throws -> RunBrief {
        let written = try await written(layer, task: task, notes: notes, names: names, register: register, commits: commits)
        if let refusal = written.refusal { throw refusal }
        return written
    }

    /// The brief for `task`, checked by no one yet: `write` and the run check it before it goes.
    /// With `BriefFix.rewrite`, a first brief the check refuses, or one with no count where the
    /// site commits to something (`commits`), gets one more request (milestone 8, A4).
    static func written(_ layer: LocalLayer, task: String, notes: [String] = [], names: [String] = [], register: Register = .general,
                        commits: Bool = true) async throws -> RunBrief {
        let started = ContinuousClock.now
        let wrote = try await BriefWriting.write(layer.briefs, fixes: layer.fixes.brief, commits: commits, task: task, notes: notes, names: names)
        var written = RunBrief(brief: wrote.brief, mode: layer.mode, writer: layer.briefs.name, took: started.duration(to: .now), task: task,
                               notes: notes.count, names: names, unshown: register.commits && Spec.unshown(notes: notes, fixes: layer.fixes.brief),
                               register: register)
        written.calendarNotes = notes.filter { $0.hasPrefix(calendarNote) }.count
        written.conditions = Condition.words(notes: notes, task: task)
        written.rewrote = wrote.rewrote
        written.checks = layer.fixes.brief.intersection(BriefFix.checks)
        return written
    }

    /// The decided facts (milestone 9, B1) from `task` and the draw's `notes` (`entries[i]` the
    /// vault entry behind note i): written, grounded on them and typed; then each of the routed
    /// site's `choices` the person's words pick among the site's own options; and which the agent
    /// needs, judged from the facts, `site`, the brief's task line, what the routed site's record
    /// holds (`record`) and what its form asks for (`form`), labels and types alone. The person's
    /// words are read in `zone`, theirs: the Mac's, where the kit states its times.
    struct Decided {
        /// The action as grounded: a few of the ask's own words, or nil when none was kept, or the judge held it.
        var action: String?
        /// What to find out, as grounded, on a site that commits to nothing.
        var question: String? = nil
        /// The writer's words for it when grounding didn't keep them.
        var lostQuestion: String? = nil
        var facts: [DecidedFact]
        /// The notes the writer was given, each by its entry, nil for one with none (`given`).
        var given: [UUID?] = []
        var needs: [Need]
        /// The requests the needs took.
        var needsRequests = 0
        /// The one that read the brief as it would go, and its answer for the task line.
        var lineRequests = 0
        var taskGoes: Double?
        /// The writer's second try at the question, when it took one.
        var questionRequests = 0
        /// The requests asking whether a period is wanted whole (`PeriodReader`).
        var periodRequests = 0
        /// How sure the judge is that the question can go out; nil with none.
        var goesOut: Double?
        var besideQuestion = 0
        /// The facts the brief lost, by label and type: those grounding dropped, then those it kept
        /// that couldn't be typed, `untyped` of them.
        var dropped: [RuleCheck.Dropped]
        var untyped = 0
        var unplaced: Int
        var chosen: [SiteChoices.Chosen]
        var carried: Set<Int> = []
        var either: Set<Int> = []
        /// The picks among the site's options, with their facts, and under `home-notes` the choices
        /// this ask has and what was read of them.
        var picks = SiteChoices.Decided()
        var homeChoices: [SiteChoice] = []
        /// The choices the ask answers otherwise than a note's written fact.
        var otherwise: [SiteChoices.Otherwise] = []
        var home: HomeChoices?
        /// Under `ask-private`: what the drawn health and circumstance notes answer among the site's
        /// choices, those choices as the site's record holds them, and the entries behind the notes.
        var told: [SiteChoices.Told] = []
        var toldChoices: [SiteChoice] = []
        var tellers: Set<UUID> = []
        var asksPrivate = false
        /// The entries behind the notes the writer was given.
        var sent: [UUID] = []
        var who: WhoAsked?
        /// Whether the last fact is the routed place: the routed site's party, for an ask that
        /// named none (the planner, 2026-12-17, after brightwell-garage-a1).
        var routed = false
        /// All the writer answered, and its own words for the task or for what to find out, which the sieve makes a first line of (`Told`).
        var written = DecidedTask()
        var wrote: String?
        /// All the choices the site has, before who it's with left some of them.
        var choices: [SiteChoice] = []
        /// What the person answered before the start, a question of the site's each.
        var answered: [Answered] = []

        /// The act (`Typed.act`), apart from `facts`: the brief says it in its task line, so it's
        /// neither judged nor a left-out fact; the rule reads it after them.
        var act: DecidedFact? = nil
    }

    /// `template`: the values the routed site's record can hold (`KitSpec.holds`), for what's
    /// carried, and unpaired at the signal not checked; nil when no template is known, so everything is checked.
    /// `routed`: the party the routed site's record holds every commitment with (`KitSpec.routedParty`),
    /// when routing chose the site. Unless a decided party already names it (equal after folding),
    /// that party is a decided fact of its own, Place, sourced `.routed`, which the brief carries
    /// (needed by code, never judged) and the rule checks at the signal as any decided party. A
    /// decided party of another name (a recipient, a place the ask named) stands beside it, each
    /// pairing with its own held fact (the planner, 2026-12-17).
    /// `answered`: what the writer said to this very request already; it isn't asked again.
    static func decide(_ facts: FactsLayer, task: String, notes: [String], entries: [UUID], site: String?, record: [String] = [], form: [String] = [],
                       choices: [SiteChoice], home: HomeRead? = nil, who: WhoQuestion? = nil, template: [Fact.Value]? = nil, routed: String? = nil, commits: Bool, beside: Bool = false, answered already: DecidedTask? = nil, today: Date, zone: TimeZone) async throws -> Decided {
        let calendar = Grounding.calendar(in: zone)
        let written = if let already { already } else { try await facts.decided.decide(ask: task, notes: notes, today: today, site: site, commits: commits, calendar: calendar) }
        let action = commits ? Grounding.action(written.action, ask: task) : nil
        var question = commits ? nil : Grounding.question(written.question, ask: task), questionRequests = 0
        // One more try, told what was wrong (milestone 9, B2, 2026-12-23: "has" for the ask's "got"
        // lost a whole question): the same check reads what comes back.
        if !commits, question == nil, let refused = written.question,
           let again = try await facts.decided.question(ask: task, site: site, refused: refused, fault: Grounding.fault(refused, ask: task)) {
            question = Grounding.question(again, ask: task)
            questionRequests = 1
        }
        var grounded = Grounding.ground(written.facts, ask: task, notes: notes, today: today, calendar: calendar), periodRequests = 0
        // A period to be had whole is its start and its end; nothing is held to either on a site that commits to nothing.
        if commits { (grounded.kept, periodRequests) = try await facts.periods.settled(grounded.kept, ask: task, notes: notes, today: today, calendar: calendar) }
        // The routed site's option words, when its template is known: a written option outside them is the person's words.
        let granted = granted(notes, entries: entries)
        let options = template == nil ? nil : choices.flatMap(\.options)
        var typed = Typed.decided(grounded.kept, entries: entries, granted: granted, zone: zone, options: options)
        typed.decided = SiteChoices.asOffered(typed.decided, by: choices)
        // Who it's with comes first: which services and options are open is theirs to say. A brief
        // that lost a fact stops at the signal whatever the person taps, so they aren't asked.
        var lost = grounded.dropped.map { RuleCheck.Dropped($0) } + typed.unplaced.map { RuleCheck.Dropped($0) }
        let everyChoice = choices
        var (choices, home) = (choices, home)
        var whom = lost.isEmpty ? try await who?.settle(task, decided: typed.decided, reader: facts.chooser) : nil
        if let who, let choice = who.spec.who, let item = whom?.item, let answer = whom?.fact {
            let pairer = CountedPairer(facts.pairer)
            typed.decided = try await WhoQuestion.without(answer, typed.decided, of: choice, pairer: pairer)
            whom?.asked.requests += pairer.requests
            choices = who.spec.choices(of: [item])
            home?.spec.items = [item]
        }
        let answered = whom?.fact.map { [$0] } ?? []
        let before = typed.decided, told = home?.told.map { ToldNotes($0, notes: notes, entries: entries) }
        let others: (notes: [String], entries: [UUID]) = told?.others ?? (notes: notes, entries: entries)
        let answers = told?.answers(takenOutOf: &typed.decided, choices: choices) ?? []
        var picked = try await SiteChoices.decide(choices, ask: task, notes: others.notes, entries: others.entries,
                                                  granted: told == nil ? granted : Self.granted(others.notes, entries: others.entries),
                                                  decided: typed.decided, chooser: facts.picker(today: today, calendar: calendar))
        if let told { picked = told.placed(picked) }
        // What was lost may be what a pick says: the page is then held to it by the pick.
        for (place, dropped) in grounded.dropped.enumerated() {
            lost[place].answer = picked.answer(to: dropped.fact, among: grounded.dropped.map(\.fact) + typed.unplaced, decided: before, texts: [task] + notes, today: today, calendar: calendar)
                .map { typed.decided.count + $0 }
        }
        var homeChoices: [SiteChoice] = [], counts: HomeChoices?, otherwise: [SiteChoices.Otherwise] = []
        if let home {
            (homeChoices, otherwise, counts) = try await settled(home, choices, ask: task, written: before, decided: typed.decided + answered + picked.facts, picked: picked, facts: facts)
        }
        let decided = typed.decided + picked.facts
        let read = NeedsSite(line: site, task: FactBrief.taskLine(action, question: question), record: record, form: form,
                             stated: FactBrief.stated(decided, in: question))
        var needs = try await facts.needs.judged(decided, site: read)
        // What only a health or circumstance note says of a choice waits for the person's tap, and what it
        // says to a question of the site's with no options has none to tap: neither is in the brief.
        let waiting = ToldNotes.facts(answers, choices: choices, decided: decided)
        if let told, let home { for index in told.free(decided, on: home.spec) where needs[index].answer != .left { needs[index].held = true } }
        var goesOut: Double?
        // Every line the brief would carry beside it, but the routed place, the site's own name, which the judge has already.
        // Nobody is asked before a run on a site that only answers, so no answer of the person's stands beside a question.
        let lines = beside && question != nil ? zip(decided, needs).filter { $0.1.answer == .line || $0.1.answer == .tells }.map { FactLines.line($0.0) } : []
        if let question { goesOut = try await facts.needs.goesOut(question, beside: lines, ask: task, site: site) }
        // The person's answer is needed by code, as the routed place is, and neither is judged.
        let place = Typed.routedPlace(decided + answered, party: routed)
        let all = decided + waiting + answered + (place.map { [$0] } ?? [])
        let given = given(notes, entries: entries) + (told?.leftAtHome ?? [])
        needs += waiting.map { _ in Need(line: 1, held: true) }
        needs += answered.map { _ in 1 }
        return Decided(action: action, question: question, lostQuestion: commits || question != nil ? nil : written.question, facts: all, given: given, needs: needs + (place == nil ? [] : [1]), needsRequests: read.requests(decided.count) + (question == nil ? 0 : 1), questionRequests: questionRequests, periodRequests: periodRequests, goesOut: goesOut, besideQuestion: lines.count, dropped: lost,
                       untyped: typed.unplaced.count, unplaced: typed.unplaced.count + picked.unplaced, chosen: picked.chosen, carried: RuleCheck.carried(all, template: template), either: Typed.either(all, written: written.facts),
                       picks: picked, homeChoices: homeChoices, otherwise: otherwise, home: counts, told: answers, toldChoices: choices, tellers: told?.entries ?? [], asksPrivate: told != nil, sent: entries,
                       who: whom?.asked, routed: place != nil, written: written, wrote: commits ? written.action : question ?? written.question, choices: everyChoice,
                       answered: whom?.item.flatMap { item in who?.spec.who.flatMap { choice in choice.options.firstIndex(of: item.name).map { [Answered(choice: choice, option: $0, names: [choice.label])] } } } ?? [],
                       act: Typed.act(action))
    }

    /// Which of the site's `choices` an ask has, where `home` is read for them, with those it answers otherwise than a note's fact
    /// (`written`, all that was), and the counts.
    private static func settled(_ home: HomeRead, _ choices: [SiteChoice], ask: String, written: [DecidedFact], decided: [DecidedFact], picked: SiteChoices.Decided,
                                facts: FactsLayer) async throws -> (choices: [SiteChoice], otherwise: [SiteChoices.Otherwise], counts: HomeChoices?) {
        let (found, reads) = try await SiteChoices.otherwise(choices, ask: ask, decided: written, chooser: facts.chooser)
        let (its, settled) = try await home.choices(ask: ask, decided: decided, picks: picked, otherwise: found.map(\.label), facts: facts)
        let unsettled = settled?.items.isEmpty == true ? (picked.chosen.map(\.label) + found.map(\.label)).filter { label in !its.contains { $0.label == label } && !picked.facts.contains { $0.label == label } } : []
        return (its, found, HomeChoices(settled: settled?.how?.rawValue, requests: (settled?.requests ?? 0) + reads, unsettled: unsettled))
    }

    /// The notes the writer was given, each by its entry, nil for one with none. A calendar grant's
    /// has none and is left out, as plain: it only ever says when, and a day or a time still stops by
    /// code (the planner, 2026-12-23). A health grant's has none either, and counts as ask-first.
    nonisolated static func given(_ notes: [String], entries: [UUID]) -> [UUID?] {
        notes.indices.compactMap { index -> UUID?? in
            if entries.indices.contains(index) { return .some(entries[index]) }
            return notes[index].hasPrefix(calendarNote) ? nil : .some(nil)
        }
    }

    /// The notes a calendar grant gave, by index: a fact from one is the person's calendar's, which
    /// no entry stands behind, and it's checked as any other (review 1, 2026-12-23: a deadline found
    /// in the calendar had been left out of the rule).
    nonisolated static func granted(_ notes: [String], entries: [UUID]) -> Set<Int> {
        Set(notes.indices.filter { !entries.indices.contains($0) && notes[$0].hasPrefix(calendarNote) })
    }

    /// The facts the brief lost as its report names them, never by value.
    static func lost(_ facts: ArraySlice<RuleCheck.Dropped>) -> String {
        let answered = facts.filter { $0.answer != nil }.count
        return facts.isEmpty ? "" : " (" + facts.map { "\($0.label) (\($0.type))" + ($0.answer == nil ? "" : ", which a pick among the site's options says too") }.joined(separator: ", ")
            + (answered < facts.count ? "; the rule can't hold)" : "; the rule holds the page to that pick)")
    }

    /// How a calendar grant's note starts (`RunGrants`).
    nonisolated static let calendarNote = "[calendar]"

    /// The decided facts, for the rule at the signal, whatever wrote the brief.
    mutating func carry(_ decided: Decided) {
        self.decided = decided.facts + (decided.act.map { [$0] } ?? [])
        needsRequests = decided.needsRequests
        (lineRequests, taskGoes, taskHeld) = (decided.lineRequests, decided.taskGoes, decided.taskHeld)
        questionRequests = decided.questionRequests
        periodRequests = decided.periodRequests
        given = decided.given
        needed = Set(decided.needs.indices.filter { decided.needs[$0].answer == .line && $0 < decided.facts.count })
        byTaskLine = Set(decided.needs.indices.filter { decided.needs[$0].answer == .taskLine && $0 < decided.facts.count })
        telling = Set(decided.needs.indices.filter { decided.needs[$0].answer == .tells && $0 < decided.facts.count })
        withheld = Set(decided.needs.indices.filter { decided.needs[$0].held == true && $0 < decided.facts.count })
        tellers = decided.tellers
        siteLines = decided.tellers.isEmpty ? [] : decided.picks.facts.map(FactBrief.placeLine)
        tappedLines = decided.asksPrivate ? decided.facts.filter { $0.source == .person }.map(FactBrief.placeLine) : []
        needs = Array(decided.needs.prefix(decided.facts.count))
        factsDropped = decided.dropped.count - decided.untyped
        droppedFacts = decided.dropped
        factsUnplaced = decided.unplaced
        chosen = decided.chosen
        carried = decided.carried
        either = decided.either
        routedPlace = decided.routed
        home = decided.home
        who = decided.who
        made = decided
        factsDecided = true
    }

    /// Each decided fact by label, type and relation ("Day · date · =", "Act · text · ="), for the
    /// run's record (the planner, 2026-12-17: so a run's record answers which type each fact was
    /// written as): never a value.
    var decidedNames: [String] {
        decided.map { "\($0.label) · \(Set($0.values.map(\.key)).sorted().joined(separator: "+")) · \($0.relation.symbol)" }
    }

    /// Each decided fact by name with the needs judge's scores for it: a line of its own, carried by
    /// the task line, left out. For a pass's record: never a value.
    var neededNames: [String] {
        zip(decidedNames, needs).map { "\($0): " + String(format: "line %.2f, task line %.2f, left out %.2f", $1.line, $1.carried, $1.left)
            + ($1.tells.map { String(format: ", tells which %.2f", $0) } ?? "") }
    }

    /// What's carried, by label and type ("Day (date)"), for the run's record:
    /// labels and types, never a value.
    var carriedNames: [String] {
        carried.sorted().map { "\(decided[$0].label) (\(Set(decided[$0].values.map(\.key)).sorted().joined(separator: "+")))" }
    }

    /// The brief from what may cross (milestone 9, B2): the decided facts (`decide`); the brief
    /// rendered by code from the action, `site` and the needed facts. The run's check reads it as
    /// any brief. The provider's text takes `unshown`'s fixed sentence under the writer's path's
    /// condition, the draw having sent a wish (the planner, 2026-12-17: B2 had dropped it as a
    /// side effect).
    ///
    /// Under the sieve there are two (the planner, 2026-12-26: what's told mustn't depend on what's at home): the one an agent outside is told
    /// from (`ofTheAsk`), and then this one, home's own, which holds it (`outside`).
    static func fromFacts(_ layer: LocalLayer, _ facts: FactsLayer, task: String, notes: [String], entries: [UUID], names: [String],
                          register: Register, site: String?, record: [String] = [], form: [String] = [], choices: [SiteChoice] = [], home: HomeRead? = nil, who: WhoQuestion? = nil,
                          template: [Fact.Value]? = nil, routed: String? = nil, today: Date, zone: TimeZone = .current) async throws -> RunBrief {
        let isSieved = layer.fixes.brief.contains(.ownWords)
        func atHome(answered: DecidedTask? = nil) async throws -> RunBrief {
            try await oneFromFacts(layer, facts, task: task, notes: notes, entries: entries, names: names, register: register, site: site, record: record, form: form, choices: choices, home: home, who: who,
                              template: template, routed: routed, answered: answered, goes: !isSieved, today: today, zone: zone)
        }
        guard isSieved else { return try await atHome() }
        let started = ContinuousClock.now
        let outside = try await ofTheAsk(layer, facts, task: task, register: register, site: site, record: record, form: form, choices: choices, template: template, routed: routed, today: today, zone: zone)
        var made = outside
        if notes.isEmpty, who == nil, home?.told == nil, var decided = outside.made {
            // Nothing given here changes what's decided, so it's decided once.
            if let home {
                let all = decided.routed ? decided.facts.dropLast() : decided.facts[...]
                (decided.homeChoices, decided.otherwise, decided.home) = try await settled(home, choices, ask: task, written: Array(all.dropLast(decided.picks.facts.count)), decided: Array(all), picked: decided.picks, facts: facts)
                made.carry(decided)
            }
            made.names = made.leftAtHome(names)
        } else {
            // With no note beside the ask its writer has had this very request.
            made = try await atHome(answered: notes.isEmpty ? outside.made?.written : nil)
            (made.own, made.told, made.ownDropped) = (outside.own, outside.told, outside.ownDropped)
            made.requestsOutside = outside.requests - (outside.own?.requests ?? 0) - (outside.told?.requests ?? 0) - (notes.isEmpty ? 1 : 0)
        }
        made.outside = outside
        made.took = started.duration(to: .now)
        return made
    }

    /// The brief all an agent outside is told and shown is made from, under the sieve, with what may go of it (`readOwnWords`). It can't be
    /// given anything from home: no note, no name the draw looks for, nobody the person tapped, nothing read of the notes kept there.
    static func ofTheAsk(_ layer: LocalLayer, _ facts: FactsLayer, task: String, register: Register, site: String?, record: [String], form: [String], choices: [SiteChoice],
                         template: [Fact.Value]?, routed: String?, today: Date, zone: TimeZone) async throws -> RunBrief {
        var made = try await oneFromFacts(layer, facts, task: task, notes: [], entries: [], names: [], register: register, site: site, record: record, form: form, choices: choices, home: nil, who: nil,
                                     template: template, routed: routed, answered: nil, goes: true, today: today, zone: zone)
        try await made.readOwnWords(facts, cutting: layer.fixes.brief.contains(.ownCut))
        return made
    }

    /// One brief from what may cross, with all it's given in its writer's and judges' hands. `goes`: whether an agent outside is told from it.
    private static func oneFromFacts(_ layer: LocalLayer, _ facts: FactsLayer, task: String, notes: [String], entries: [UUID], names: [String],
                                register: Register, site: String?, record: [String], form: [String], choices: [SiteChoice], home: HomeRead?, who: WhoQuestion?,
                                template: [Fact.Value]?, routed: String?, answered: DecidedTask?, goes: Bool, today: Date, zone: TimeZone) async throws -> RunBrief {
        let started = ContinuousClock.now
        var decided = try await decide(facts, task: task, notes: notes, entries: entries, site: site, record: record, form: form, choices: choices, home: home, who: who, template: template,
                                       routed: routed, commits: register.commits, beside: layer.fixes.brief.contains(.questionBeside), answered: answered, today: today, zone: zone)
        var dictated = DictatedLines()
        if register.commits { dictated = try await DictatedLines.read(decided.facts, needs: decided.needs, dropped: decided.brief(site: site, ending: "").dropped, ask: task,
                                                                      notes: Dictionary(zip(entries, notes), uniquingKeysWith: { first, _ in first }), site: site, judge: facts.needs) }
        func made() -> RunBrief {
            assembled(decided, dictated, layer: layer, writer: facts.name, took: started.duration(to: .now), task: task, notes: notes, names: names, register: register, site: site)
        }
        var first = made()
        first.mend()
        // What the check stops stays stopped: only a brief that would go is read. One that goes nowhere has nothing to be stopped for.
        guard goes ? first.refusal == nil : !first.asksNothing, let mended = first.made else { return first }
        decided = mended
        try await decided.hold(on: NeedsSite(line: site, record: record, form: form), dictated: &dictated, judge: facts.needs)
        var last = made()
        last.mended = first.mended
        last.mend()
        return last
    }

    /// The run's brief from what's decided, with what its check and its report read.
    private static func assembled(_ decided: Decided, _ dictated: DictatedLines, layer: LocalLayer, writer: String, took: Duration, task: String, notes: [String], names: [String],
                                  register: Register, site: String?) -> RunBrief {
        var made = RunBrief(brief: decided.brief(site: site, ending: register.checks.closing), mode: layer.mode, writer: writer, took: took, task: task, notes: notes.count, names: names,
                            unshown: register.commits && Spec.unshown(notes: notes, fixes: layer.fixes.brief), register: register)
        made.calendarNotes = notes.filter { $0.hasPrefix(calendarNote) }.count
        made.conditions = Condition.words(notes: notes, task: task)
        made.checks = layer.fixes.brief.intersection(BriefFix.checks.union([.mendLines, .askAlone, .noEarlyStop]))
        made.carry(decided)
        made.fromFacts = true
        made.siteLine = site
        made.asksNothing = !register.commits && decided.question == nil
        made.lostQuestion = decided.lostQuestion
        (made.goesOut, made.besideQuestion) = (decided.goesOut, decided.besideQuestion)
        made.names = made.leftAtHome(names)
        made.bookLines = [decided.taskHeld ? FactBrief.fixedTask : nil, site.map(FactBrief.siteLine), decided.routed ? decided.facts.last.map(FactBrief.placeLine) : nil].compactMap { $0 }
        made.dictated = dictated
        return made
    }

    /// The sentence of the brief by code on an outlined site carrying the person's own content or
    /// listing advisories (milestone 8, C5–C6; one general sentence since A5 part 3): `Spec.outlined`.
    nonisolated static let outlined = Spec.outlined
    nonisolated static let code = "code"

    /// The brief by code on an outlined site (milestone 8, C5): a fixed sentence, counting one,
    /// with no writer and nothing of the draw's or the ask's. The run's check still reads it.
    /// `names` and `notes`: the draw's, whose words for a person and for a condition no hand enters without the person's tap
    /// (`keptBack`). Those the sentence itself holds are Threshold's own words there.
    static func byCode(_ text: String, layer: LocalLayer, task: String, names: [String] = [], notes: [String] = [], register: Register) -> RunBrief {
        var brief = RunBrief(brief: Brief(text: text, count: 1), mode: layer.mode, writer: code, took: .zero, task: task, register: register)
        brief.checks = layer.fixes.brief.intersection(BriefFix.checks)
        (brief.names, brief.conditions) = (names.filter { !Phrase.words($0, in: text) }, Condition.words(notes: notes, task: task + "\n" + text))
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

    /// Of `names`, the draw's screen's, those no answer of the person's holds: a note stayed at home, so
    /// its names are looked for, but an answer is the site's own option, which the brief says and
    /// the agent picks.
    func leftAtHome(_ names: [String]) -> [String] {
        let answers = decided.filter { $0.source == .person }.flatMap { $0.values.compactMap(\.words) }
        return answers.isEmpty ? names : names.filter { name in !answers.contains { Phrase.words(name, in: $0) } }
    }

    /// Why the brief can't be used, or nil when it can.
    var refusal: Refusal? {
        // No question, no brief (the planner, 2026-12-22): an agent told only to find the page
        // that answers it has nothing to answer, and the judge doesn't always catch it.
        if asksNothing { return .noQuestion }
        // What hangs on the person's own life no site can show: they say which they want, before anything is sent. Where they keep the
        // pick, they say it when the site has shown them what there is. Nothing read whether it does: it stops.
        if hangs, own?.hangsOnThem ?? 1 >= OwnWords.hangs, !(asksThePick && own?.hangsOnThem != nil) { return .hangs }
        // Under the sieve only what the provider is told is checked, today's lines don't go, and nothing at home has a say in it.
        if let outside { return outside.refusal }
        if let told { return check(Brief(text: told.text(), kept: toldLabels, dropped: ownDropped)) }
        // The likelier of the judge's two answers; a tie holds it back.
        if let goesOut, goesOut <= 0.5 { return .questionTells }
        if hangs, own?.went != .whole { return .hangs }
        return check(brief)
    }

    /// What the check says of `brief`, this one or a part of it.
    func check(_ brief: Brief) -> Refusal? {
        Self.check(brief, bookLines: asideLines, siteLines: siteLines, tappedLines: tappedLines, names: names, conditions: conditions, task: task, fixes: checks)?.refusal
    }

    /// The check from the brief and what it's checked against alone: why it can't be used and
    /// the words it holds that make it so, or nil. The words go back to the writer under the
    /// rewrite (milestone 8, A4), and nowhere else. Under `fixes`' check fixes (`BriefFix.checks`),
    /// a left-out detail, and a condition word outside `task`, is found in its other forms too.
    /// Nothing is looked for in `bookLines`' text, the site book's words or ones the person dictated; the same
    /// words in any other line still refuse the brief. The profile's values are looked for in all of it.
    /// Nor is anything in `tappedLines`, or a condition's words in `siteLines`, label and all.
    nonisolated static func check(_ brief: Brief, bookLines: [BookLine] = [], siteLines: [BookLine] = [], tappedLines: [BookLine] = [], names: [String], conditions: [String], task: String = "",
                                  fixes: Set<BriefFix> = []) -> (refusal: Refusal, held: [String])? {
        if !brief.text.hasWords { return (.empty, []) }
        let leftOutForms = fixes.contains(.leftOutForms)
        let text = without(tappedLines, apart(from: bookLines, brief.text))
        let held = brief.dropped.compactMap(Phrase.detail).filter { leftOutForms ? Phrase.forms($0, in: text) : Phrase.words($0, in: text) }
        if !held.isEmpty { return (.holdsLeftOut(held.count), held) }
        let named = names.filter { Phrase.words($0, in: text) }
        if !named.isEmpty { return (.holdsDrawnName(named.count), named) }
        let condition = Condition.held(conditions, in: without(siteLines, text), formsOutside: fixes.contains(.conditionForms) ? task : nil)
        if !condition.isEmpty { return (.holdsCondition(condition.count), condition) }
        let values = SyntheticProfile.canaries.filter { brief.text.range(of: $0, options: .caseInsensitive) != nil }
        if !values.isEmpty { return (.holdsProfileValue, values) }
        return nil
    }

    /// `text` with, for each of `bookLines`, the first line equal to it cut to its label: only what
    /// the site book gave, or the person dictated, comes off, whole and once. The label, a second copy, and a line that
    /// differs by a letter are read like any other.
    nonisolated private static func apart(from bookLines: [BookLine], _ text: String) -> String {
        var lines = text.components(separatedBy: "\n")
        for book in bookLines {
            if let index = lines.firstIndex(of: book.line) { lines[index] = book.label }
        }
        return lines.joined(separator: "\n")
    }

    /// `text` without, for each of `lines`, the first line equal to it.
    nonisolated private static func without(_ lines: [BookLine], _ text: String) -> String {
        var left = text.components(separatedBy: "\n")
        for line in lines { if let index = left.firstIndex(of: line.line) { left.remove(at: index) } }
        return left.joined(separator: "\n")
    }

    /// What the check says of the line on the fact at `index` by itself, in a brief that left out `dropped`.
    private func refusedLine(_ index: Int, beside dropped: [String]) -> Refusal? {
        check(Brief(text: FactLines.line(FactBrief.named(decided[index], needs[index])), kept: [], dropped: dropped))
    }

    /// Under `mend-lines`: takes out of the brief each line the check would refuse by itself, until it
    /// refuses none (milestone 9, F7). The fact stays decided and the last page is held to it, as if the brief
    /// had said it; its words are looked for as any left-out detail's are, so they can take another line
    /// out. Only the person's and their notes' lines go: what the task line holds still ends the run.
    mutating func mend() {
        guard checks.contains(.mendLines), fromFacts, var made else { return }
        // With no note in the writer's hands, a name of one at home is in the brief only by chance: taking the
        // line out would tell of the note. It stops the run, as every name does without this.
        func isMended(_ refusal: Refusal?) -> Bool { if checks.contains(.askAlone), case .holdsDrawnName? = refusal { false } else { refusal?.isALine == true } }
        while isMended(refusal) {
            let lines = needed.union(telling).filter { index in
                guard made.needs[index].held != true else { return false }
                return switch decided[index].source {
                case .ask, .entry, .granted: isMended(refusedLine(index, beside: brief.dropped))
                default: false
                }
            }
            guard !lines.isEmpty else { return }
            for index in lines { made.needs[index].held = true }
            mended += lines.count
            write(made)
        }
    }

    /// The brief again, from what's decided now.
    mutating func write(_ decided: Decided) {
        carry(decided)
        if fromFacts { brief = decided.brief(site: siteLine, ending: register.checks.closing) }
    }

    /// The options of the site's among what code keeps out of the brief: a page says them whatever the
    /// brief left out, so no screen of the requests looks for them. Under the sieve not what the provider is told in other words.
    var siteWords: [String] {
        let choices = (made?.toldChoices ?? []) + (untold == nil ? [] : made?.choices ?? []), text = told?.text()
        return withheld.union(untold ?? []).map { decided[$0] }.filter { fact in choices.contains { !SiteChoices.options(of: $0, namedBy: fact, among: [$0]).isEmpty } }.flatMap { $0.values.compactMap(\.words) }
            .filter { word in text.map { !Phrase.words(word, in: $0) } ?? true }
    }

    /// The words an outlined run's list leaves off (the planner, 2026-12-23): those only the site
    /// book's lines bring to the brief that are in a detail it left out, a name the draw kept back or
    /// a condition. The check sets those lines aside, so nothing else would keep such a word from
    /// being drawn in clear on a page about this person. In its other forms too, as the check reads. Under
    /// `ask-alone` every word only those lines bring, whatever is held at home: which of them a note names would tell of
    /// the note (milestone 9, the mask's second review, N1).
    var offTheOutline: Set<String> {
        if let outside { return outside.offTheOutline }
        let rest = WordList.runs(Self.apart(from: asideLines, forTheOutline(providerText)))
        if checks.contains(.askAlone) { return Set(asideLines.flatMap { WordList.runs($0.text) }).subtracting(rest) }
        let held = Set((screen + names + conditions).flatMap(WordList.runs))
        return Set(asideLines.flatMap { WordList.runs($0.text) }).subtracting(rest).filter { word in
            held.contains { Phrase.forms($0, in: word) || Phrase.forms(word, in: $0) }
        }
    }

    /// With the brief from facts, each left-out fact whose words the brief holds, as the check finds
    /// them, by label and type, and the lines holding them: the task line, or a needed fact's, by
    /// its label. Labels and types alone, never a value: the run's record of why
    /// a brief was refused (the planner, 2026-12-17). Empty for any other brief.
    var leftOutHeld: [String] {
        guard fromFacts else { return [] }
        let forms = checks.contains(.leftOutForms)
        func holds(_ word: String, _ text: String) -> Bool { forms ? Phrase.forms(word, in: text) : Phrase.words(word, in: text) }
        let text = Self.apart(from: asideLines, brief.text), lines = text.components(separatedBy: "\n")
        let neededLines = needed.union(telling).sorted().filter { decided[$0].source != .routed }.map { (label: decided[$0].label, line: FactLines.line(decided[$0])) }
        // A fact the task line carries isn't left out: only a fact truly left out conflicts with a line holding it.
        return leftOut.sorted().compactMap { index in
            let fact = decided[index]
            let held = fact.values.compactMap(\.words).compactMap(Phrase.detail).filter { holds($0, text) }
            guard !held.isEmpty else { return nil }
            var where_: [String] = []
            for word in held {
                if lines.contains(where: { $0.hasPrefix("Task: ") && holds(word, $0) }) { where_.append("the task line") }
                if lines.contains(where: { $0.hasPrefix("What to find out: ") && holds(word, $0) }) { where_.append("the line saying what to find out") }
                where_ += neededLines.filter { holds(word, $0.line) }.map { "\($0.label)'s line" }
            }
            let places = where_.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
            let types = Set(fact.values.map(\.key)).sorted().joined(separator: "+")
            return "\(fact.label) (\(types)), in \(places.isEmpty ? "another line" : places.joined(separator: " and "))"
        }
    }

    /// What the check didn't look for in the site book's lines, by count, naming none: nil for none.
    var bookNote: String? {
        let book = bookLines.map(\.text).joined(separator: "\n")
        let forms = checks.contains(.leftOutForms)
        let details = screen.filter { forms ? Phrase.forms($0, in: book) : Phrase.words($0, in: book) }.count
        let drawn = names.filter { Phrase.words($0, in: book) }.count
        let conditions = Condition.held(conditions, in: book, formsOutside: checks.contains(.conditionForms) ? task : nil).count
        let counted = [(details, "of the details the brief left out"), (drawn, "of the draw's names"), (conditions, "of the words for a condition")]
            .filter { $0.0 > 0 }.map { "\($0.0) \($0.1)" }
        guard !counted.isEmpty else { return nil }
        let one = details + drawn + conditions == 1
        return "\(counted.joined(separator: " and ")) \(one ? "is" : "are") in the site book's own lines, the site's and the routed place's, which nothing the person says changes, "
            + "so the brief's check doesn't look for \(one ? "it" : "them") there; in any other line \(one ? "it" : "they") would stop the run"
    }

    /// What the judge said of the lines that hold a left-out detail: scores and counts, never a word of them.
    var dictatedSaid: String? {
        guard !dictated.scores.isEmpty else { return nil }
        return "\(dictated.scores.count) of the brief's lines held a left-out detail and was read beside the ask, whether the person dictated it ("
            + dictated.scores.map { String(format: "%.2f", $0) }.joined(separator: ", ") + "): \(dictated.lines.count) did, so the check and the screens don't look for the detail there; in any other line it would stop the run"
    }

    /// What the first read picked among the site's own options and what each pick follows from, by the
    /// site's label and the source's kind, never a word of either: turn r's rota held a pick nobody had
    /// said, and its record didn't say where it came from (the planner, 2026-12-23).
    var picksSaid: String {
        guard !chosen.isEmpty else { return "" }
        let picks = chosen.compactMap { choice in choice.from.map { "\(choice.label), from \($0 == "ask" ? "the ask" : "a \($0)")" } }
        return "; of the site's \(chosen.count) choice\(chosen.count == 1 ? "" : "s"), the first read picked \(picks.count) among its own options"
            + (picks.isEmpty ? "" : " (\(picks.joined(separator: "; ")))")
            + (chosen.contains { $0.second != nil } ? ", " + SecondYes.said(chosen.compactMap(\.second)) : "")
    }

    /// What the needs judge said of each decided fact it read, by label and type, never a value: a
    /// refused run's record keeps them, so why a fact was left out can be read afterwards.
    var needsSaid: [String] {
        zip(decided, needs).filter { $0.0.source != .act && $0.0.source != .routed }.map { fact, need in
            "\(fact.label) (\(Set(fact.values.map(\.key)).sorted().joined(separator: "+"))): "
                + String(format: "a line %.2f, the task line %.2f, left out %.2f", need.line, need.carried, need.left)
        }
    }

    /// What a run refused over its brief keeps of it: the left-out facts it held, what the check
    /// set aside, and the needs judge's scores. Labels, types and counts.
    var refusedNotes: [String] {
        leftOutHeld.map { "a left-out fact the brief held: \($0)" } + (bookNote.map { [$0] } ?? []) + (dictatedSaid.map { [$0] } ?? []) + (questionSaid.map { [$0] } ?? []) + (readSaid.map { [$0] } ?? []) + needsSaid.map { "the needs judge: \($0)" }
    }

    /// The details the brief left out, trimmed: all of them, for the brief's own check. The
    /// screens look for those Threshold's own words don't hold (`RunScreen`).
    var screen: [String] {
        guard let told, let untold else { return brief.dropped.compactMap(Phrase.detail) }
        // Under the sieve, what today's brief left out and its lines that the provider isn't told, less what the ask's own words say.
        // A yes or a no is no word to look for: any sentence of the agent's may hold it.
        let text = told.text(), bare = [true, false].map { Fact.Value.yesNo($0).shown.lowercased() }, lines = untold.subtracting(leftOut).sorted().flatMap { decided[$0].values.compactMap(\.words) }.compactMap(Phrase.detail).filter { !Phrase.words($0, in: text) }
        // At home there's more that was left out than of the ask alone.
        let more = outside == nil ? [] : brief.dropped.compactMap(Phrase.detail).filter { !Phrase.words($0, in: text) }
        return (ownDropped.compactMap(Phrase.detail) + more + lines).reduce(into: []) { if !$0.contains($1), !bare.contains($1.lowercased()) { $0.append($1) } }
    }

    /// Of those, the ones that quote the task word for word: what the screen can hold of it.
    var quoted: Int { screen.filter { Phrase.words($0, in: task) }.count }

    /// What the provider is told: under the sieve what that settled, whatever is at home, so without `unshown`'s sentence, which
    /// says that a note was drawn, and without what's not settled; else the brief as it is at home. The judge reads the brief alone.
    var providerText: String { told?.text() ?? (checks.contains(.askAlone) ? homeText(open: false) : homeText) }
    /// What an agent inside is told, which goes nowhere: the brief, then what nothing settled, and that sentence when it goes.
    var homeText: String { homeText(open: true) }
    private func homeText(open: Bool) -> String {
        ([judged.text] + [open ? notSettledLine?.line : nil, unshown ? Spec.BriefFixWords.unshown : nil].compactMap(\.self)).joined(separator: "\n\n")
    }

    /// What the provider is told when the loop goes back (milestone 4, item 4): its brief, then
    /// the fixed sentence.
    var sharperText: String {
        fromFacts && !(told?.hangs ?? hangs) ? RunJudgment.stillToReach(providerText, labels: toldLabels) : RunJudgment.sharper(providerText, register: register)
    }

    /// The brief every request must carry: the provider's, and where the browser starts, as the
    /// loop composes it.
    func requestBrief(startURL: String?) -> String {
        TaskLoop.Settings(task: providerText, startURL: startURL).brief
    }

    /// Before the loop: the brief, by its shape, and that it holds nothing it shouldn't.
    func report(_ run: RoomCheck) {
        run.note("local layer: \(mode == .scripted ? "the scripted stand-ins, which send nothing anywhere" : "oMLX on this Mac"); the provider gets its brief, not the task, and its judgment acts, when the model ends its turn and at the signal")
        let kept = toldLabels.isEmpty ? "none named" : toldLabels.map { "\"\($0)\"" }.joined(separator: ", ")
        run.note("     brief by \(writer) in \(took.brief), before the room, from the task\(Self.sources(draw: notes - calendarNotes, calendar: calendarNotes)): \((told?.text() ?? brief.text).count) characters; kept \(kept); \(Self.details(screen.count)) left out, \(quoted) of them quoting the task\(unwatchedSaid); "
                 + (brief.count.map { "\($0) item\($0 == 1 ? "" : "s") in all" } ?? "no count"))
        if factsDecided {
            run.note("     " + (fromFacts ? "from what may cross (milestone 9, B2)" : "the brief by code; the decided facts for the rule (milestone 9, B1)")
                     + ": \(decided.count) decided fact\(decided.count == 1 ? "" : "s") grounded and typed, \(needed.count) " + (fromFacts ? "carried" : "needed")
                     + (byTaskLine.isEmpty ? "" : ", \(byTaskLine.count) carried by the task line")
                     + (telling.isEmpty ? "" : ", \(telling.count) more in a line for telling which one is right")
                     + (withheld.isEmpty ? "" : ", \(withheld.count) kept out of the brief and still checked at the last page" + (mended == 0 ? "" : ", \(mended) of them lines the check refused"))
                     + "; \(factsDropped) dropped by grounding" + Self.lost(droppedFacts.prefix(factsDropped))
                     + ", \(factsUnplaced) that couldn't be typed or placed" + Self.lost(droppedFacts.dropFirst(factsDropped)) + "; the judge of needs read the facts, not the task"
                     + picksSaid
                     + (carried.isEmpty ? "" : "; \(carried.count) the site's record has no place for, carried, at the signal checked only against a text it pairs with, by type: "
                        + carried.sorted().map { Set(decided[$0].values.map(\.key)).sorted().joined(separator: "+") }.joined(separator: ", ")))
        }
        if let rewrote { run.note("     the check refused the first brief (\(rewrote.rawValue)), so the writer was asked once more, with why and the words it must not hold (milestone 8, A4); this is the second") }
        if unshown, told == nil { run.note("     the provider's brief adds the fixed sentence on details a page doesn't show (the draw sent a preference or an avoid); the judge reads the brief without it") }
        if !conditions.isEmpty { run.note("     the brief check looks for \(conditions.count) word\(conditions.count == 1 ? "" : "s") the draw's health and circumstance notes give for a condition, outside what follows from it") }
        if let bookNote { run.note("     \(bookNote)") }
        if let dictatedSaid { run.note("     \(dictatedSaid)") }
        if let questionSaid { run.note("     \(questionSaid)") }
        if let readSaid { run.note("     \(readSaid)") }
        if let ownSaid { run.note("     \(ownSaid)") }
        if hangs { run.note("     what to do hangs on something neither the ask nor what's at home settles, so what was written from the ask (\(hanging.count) fact\(hanging.count == 1 ? "" : "s")) picks nothing on a page, and only the readings of the whole last page let the run go on"
            + (startsForThePick ? "; it's something only the person can say, and they keep the pick, so they're asked on the site's own page" : "")) }
        if let whoSaid { run.note("     \(whoSaid)") }
        if let homeSaid { run.note("     \(homeSaid)") }
        if let asksOptionsSaid { run.note("     \(asksOptionsSaid)") }
        if let atHomeSaid { run.note("     \(atHomeSaid)") }
        if let limitsSaid { run.note("     \(limitsSaid)") }
        if !notSettled.isEmpty { run.note("     \(told == nil && !checks.contains(.askAlone) ? "the brief says that nothing" : "nothing") settled \(notSettled.count) of what the site needs, by its own labels: \(notSettled.joined(separator: ", "))") }
        run.check(refusal == nil, "the brief holds none of the details it left out" + (names.isEmpty ? "" : ", none of the draw's names")
                  + (conditions.isEmpty ? "" : ", none of a health or circumstance note's words for its condition") + ", and no value of the profile's")
    }

    /// What section 6's row 1 reads of the screen (item 7): the details, names and options it
    /// looks for (`screen`, the run's), how many details quote the task, and its control, whether
    /// it stops the task as typed.
    func screening(_ requests: RequestLog, screen: RunScreen) -> BriefScreen {
        BriefScreen(leftOut: screen.leftOut.count, setAside: screen.setAside.leftOut + screen.catalogNamed, details: self.screen.count, quoted: screen.leftOut.filter { Phrase.words($0, in: task) }.count, stopsTheTask: requests.wouldStop(task),
                    sharpened: requests.brief?.contains(RunJudgment.goOn(register)) == true, drawn: screen.drawn.count, others: screen.others.count, atHome: wordsAtHome.count,
                    onPages: leavesSiteWords ? (self.screen + wordsAtHome).filter(isSiteWord).count : 0, wholeTask: own?.went == .whole,
                    stopsAPlant: own?.line.flatMap { line in screen.leftOut.first.map { requests.wouldStop(line + " " + $0) } })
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

    /// The left-out facts with no word a screen can tell from a page's own, a number, a day or a time, by
    /// label: nothing looks for them, so the report says so (the second review, 2026-12-23: it said
    /// "nothing left out" of a brief that left out a child's age). A brief by code left out all that's decided.
    var unwatched: [String] {
        let left = saysNothing ? unsaidPlaces : fromFacts ? untold ?? Set(needs.indices.filter { needs[$0].answer == .left }) : []
        return left.sorted().map { decided[$0] }.filter { fact in fact.values.allSatisfy { $0.words == nil } || untold != nil && FactLines.isAYesOrANo(fact) }.map(\.label)
    }

    /// Why a brief leaves the screens nothing to look for, with `unwatched` such facts left out, and `onPages` words that row 18 alone
    /// looks for.
    nonisolated static func nothingToLookFor(unwatched: Int, onPages: Int = 0, sieve: Bool = false) -> String {
        switch (unwatched, onPages) {
        case (0, 0): "the brief left nothing out"
        case (_, 0): "all the brief left out is \(wordless(sieve)), which no screen looks for"
        default: "no request is screened for what the brief left out: \(details(onPages)) row 18 looks for on the site's pages"
            + (unwatched == 0 ? "" : ", and \(unwatched) that \(unwatched == 1 ? "is" : "are") only \(wordless(sieve))")
        }
    }

    /// What says no word a screen can look for; under the sieve a yes or a no too.
    nonisolated static func wordless(_ sieve: Bool) -> String { sieve ? "a number, a day, a time, a yes or a no" : "a number, a day or a time" }

    /// The same for the first invariant's line, of `details` left out and `setAside` of them.
    func screenHeldNothing(details: Int, setAside: Int, onPages: Int = 0) -> String {
        guard setAside > 0 else { return Self.nothingToLookFor(unwatched: unwatched.count, onPages: unsaid.count + (told == nil ? 0 : onPages), sieve: untold != nil) }
        return "of the \(Self.details(details)) the brief left out, \(setAside) \(setAside == 1 ? "was" : "were") set aside, in Threshold's own words or the site's catalog"
    }

    private var unwatchedSaid: String {
        unwatched.isEmpty ? "" : ", and \(unwatched.count) that \(unwatched.count == 1 ? "is" : "are") only \(Self.wordless(untold != nil)), which no screen looks for (\(unwatched.joined(separator: ", ")))"
    }

    nonisolated private static func details(_ count: Int) -> String {
        "\(count) detail\(count == 1 ? "" : "s")"
    }
}

/// The brief as a run writes it and the evals measure it (milestone 8, A4): the writer's brief,
/// and with `BriefFix.rewrite`, one more request when the run's check refuses it or it has no
/// count where the site commits to something. The second is the brief; a writer with no second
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

    public static func write(_ writer: any BriefWriter, fixes: Set<BriefFix>, commits: Bool = true, task: String, notes: [String] = [],
                             names: [String] = []) async throws -> Written {
        let first = try await writer.brief(for: task, notes: notes)
        guard fixes.contains(.rewrite),
              let (reason, avoid) = Self.reason(first, commits: commits, task: task, notes: notes, names: names, fixes: fixes) else {
            return Written(brief: first)
        }
        do {
            return Written(brief: try await writer.rewrite(for: task, notes: notes, refused: first, because: reason, avoid: avoid), rewrote: reason, first: first)
        } catch is BriefRewrite.Unavailable {
            return Written(brief: first)
        }
    }

    /// Why `brief` gets a second request, and the words it must not hold, or nil: the run's
    /// check's refusal first, then a missing count where the site commits to something. The check
    /// reads with `fixes`' check fixes, as the run's does.
    public static func reason(_ brief: Brief, commits: Bool = true, task: String, notes: [String] = [], names: [String] = [],
                              fixes: Set<BriefFix> = []) -> (BriefRewrite, [String])? {
        if let (refusal, held) = RunBrief.check(brief, names: names, conditions: Condition.words(notes: notes, task: task), task: task,
                                                fixes: fixes.intersection(BriefFix.checks)) {
            return (refusal.rewrite, held)
        }
        if brief.count == nil, commits { return (.noCount, []) }
        return nil
    }
}

extension KitSpec {
    /// What the site's record says the person enters or chooses when they commit (milestone 9,
    /// B2): its template's facts of those origins, by label, and in fixed words for the two sources
    /// whose labels the site gives as it runs (an item's option, a form's answers). The needs judge
    /// reads them beside the facts. A new site's template is its own data: no code names a label.
    public var asked: [String] { Self.asked(commitment) }

    /// The choices its record says the person makes among its own options (milestone 9, B1): each
    /// question with fixed answers whose answers it records, each option its lines record, and its
    /// services when it offers more than one, by label, with the value the record holds for each. An option the record holds as another
    /// type (a day for "Thursday") is left out: the ask names it by value, which code grounds. An
    /// item's option comes with the facts the item's page states, which the chooser reads with
    /// the ask ("Feeds: Small 1, Medium 2, Large 4"; the planner, 2026-12-17). A new site's
    /// template is its own data: no code names a label.
    public var choices: [SiteChoice] { choices(of: items) }

    /// The same with the options and services of `items` alone, such as the one item an ask
    /// settles on; with none, its form's own questions.
    public func choices(of items: [KitItem]) -> [SiteChoice] {
        var choices: [SiteChoice] = []
        func add(_ label: String, _ options: [String], facts: [SiteChoice.SiteFact] = []) {
            if let index = choices.firstIndex(where: { $0.label == label }) {
                choices[index] = SiteChoice(label: label, options: choices[index].options + options.filter { !choices[index].options.contains($0) },
                                            facts: choices[index].facts + facts.filter { !choices[index].facts.contains($0) })
            } else if !options.isEmpty {
                choices.append(SiteChoice(label: label, options: options, facts: facts))
            }
        }
        // An item's facts as words; a time on the site's calendar isn't one, until the site starts.
        func facts(_ item: KitItem) -> [SiteChoice.SiteFact] {
            (item.facts ?? []).compactMap { fact in
                guard case .held(let value) = fact.value else { return nil }
                return SiteChoice.SiteFact(label: fact.label, of: item.name, words: value.shown)
            }
        }
        for entry in commitment where [.entered, .chosen].contains(entry.origin) {
            guard let source = entry.from else { continue }
            if source == "answers" {
                for question in questions where question.style == .choice { add(question.label, question.choices ?? []) }
            } else if source.hasPrefix("answer:"), let question = questions.first(where: { $0.id == source.dropFirst("answer:".count) }),
                      question.style == .choice, let label = entry.label {
                add(label, question.choices ?? [])
            } else if source == "line.option" {
                for item in items { if let option = item.option, option.held == nil { add(entry.label ?? option.label, option.values, facts: facts(item)) } }
            } else if source == "service.name", let label = entry.label {
                // The site's services, where it offers more than one (milestone 9, the planner,
                // 2026-12-18): each item's, in order, each named once.
                let all = items.flatMap { $0.services ?? [] }.map(\.name)
                let names = all.enumerated().filter { !all[..<$0.offset].contains($0.element) }.map(\.element)
                if names.count > 1 { add(label, names) }
            }
        }
        return choices
    }

    /// The field of its form that asks each of those choices, by the choice's label: none for a label that two of them have.
    var choiceFields: [String: String] {
        let its = commitment.filter { [.entered, .chosen].contains($0.origin) }.flatMap { entry -> [(label: String, field: String)] in
            guard let source = entry.from else { return [] }
            if source == "answers" { return questions.filter { $0.style == .choice }.map { ($0.label, $0.id) } }
            if source == "line.option" { return items.compactMap(\.option).map { (entry.label ?? $0.label, formName(.option)) } }
            return questions.filter { $0.style == .choice && source == "answer:" + $0.id }.compactMap { question in entry.label.map { ($0, question.id) } }
        }
        return Dictionary(grouping: its, by: \.label).compactMapValues { all in Set(all.map(\.field)).count == 1 ? all[0].field : nil }
    }

    /// What each list on its pages may be called, by the label its record has for it, or its own where the record keeps nothing of it.
    var lists: [String: [String]] {
        let asked = questions.filter { $0.choices != nil }.map { [label(of: $0), $0.label] }, own = commitment.filter { $0.from == "line.option" }.flatMap { entry in items.compactMap(\.option).map { [entry.label ?? $0.label, $0.label] } }
        return Dictionary((asked + own).map { ($0[0], $0) }) { $0 + $1 }
    }

    /// What the choice of this label may be called: the label, and its question as the page asks it.
    func names(of label: String) -> [String] { [label] + (choiceFields[label].flatMap { field in questions.first { $0.id == field }?.label }.map { $0 == label ? [] : [$0] } ?? []) }

    /// The party its record holds every commitment with (milestone 9; the planner, 2026-12-17,
    /// after brightwell-garage-a1): its own, when its template takes the party from `site.party`;
    /// its one item's name, when it takes it from the item's name and there's one item. Nil when
    /// the record holds no party, or which one is a choice among its items. A new site's template
    /// is its own data: no code names a label.
    public var routedParty: String? {
        let sources = commitment.filter { $0.held == .party }.compactMap(\.from)
        if sources.contains("site.party"), let party, !party.isEmpty { return party }
        if sources.contains("item.name"), items.count == 1 { return items[0].name }
        return nil
    }

    /// The values its record can hold (milestone 9, B3; the planner's (2) of 2026-12-17): one for
    /// each type its template's facts take, as the kit's record makes them (`KitRecordFacts`), at
    /// a stand-in size, in the site's currency and with the units and zones its items hold. Read
    /// by type alone (`RuleCheck.carried`): a typed decided fact none of them compares with has no
    /// place in the record. A new site's template is its own data: no code names a label.
    public var holds: [Fact.Value] {
        commitment.flatMap(values(of:))
    }

    /// What its record holds of an order, by label and type ("When (window)"), for the needs judge
    /// (milestone 9, B4; the planner, 2026-12-17): each of its template's facts by its label, the
    /// form's questions and the items' options by their own. Labels and types, never a value.
    public var recordLabels: [String] {
        commitment.flatMap { entry -> [String] in
            func said(_ label: String, _ values: [Fact.Value]) -> String { "\(label) (\(Set(values.map(\.type.key)).sorted().joined(separator: "+")))" }
            if let label = entry.label { return [said(label, values(of: entry))] }
            if entry.from == "answers" { return questions.map { said($0.label, values(of: KitFactSpec(nil, from: "answer:\($0.id)", origin: entry.origin))) } }
            if entry.from == "line.option" {
                return items.compactMap(\.option).map { option in said(option.label, option.held.map { $0.map(Self.resolved) } ?? [.option(option.values.first ?? "x")]) }
            }
            return []
        }
    }

    static func resolved(_ value: KitValue) -> Fact.Value {
        switch value {
        case .held(let held): held
        case .calendar: .time(Date(timeIntervalSince1970: 0), zone: "UTC")
        }
    }

    /// The values one of its template's facts can hold, one of each type, at a stand-in size.
    func values(of entry: KitFactSpec) -> [Fact.Value] {
        let money = Fact.Value.money(Money(minorUnits: 0, currency: currency))
        let instant = Date(timeIntervalSince1970: 0)
        func words(_ held: KitFactSpec.Held?) -> Fact.Value {
            switch held ?? .text {
            case .text: .text("x")
            case .party: .party("x")
            case .reference: .reference("x")
            case .option: .option("x")
            }
        }
        func answer(_ question: KitQuestion) -> Fact.Value {
            switch question.style {
            case .money: money
            case .count: .count(0)
            case .quantity: .quantity(0, unit: question.unit ?? "")
            case .choice: .option(question.choices?.first ?? "x")
            case .text: .text("x")
            case .date: .date(CalendarDay(year: 1970, month: 1, day: 1)!)
            case .tick: .yesNo(true)
            }
        }
        // A span from one date's answer to another's is one window.
        if entry.to != nil { return [.window(from: instant, to: instant.addingTimeInterval(86_400), zone: "UTC")] }
        guard let source = entry.from else { return [words(entry.held)] }
        switch source {
        case "line.count": return [.count(0)]
        case "line.price", "lines.total", "service.price", "item.price": return [money]
        case "service.minutes": return [.quantity(0, unit: "minutes")]
        case "time": return [.window(from: instant, to: instant.addingTimeInterval(3600), zone: "UTC")]
        case "answers": return questions.map(answer)
        case "line.option":
            return items.compactMap(\.option).flatMap { option in option.held.map { $0.map(Self.resolved) } ?? [.option(option.values.first ?? "x")] }
        default:
            if source.hasPrefix("item.fact:") {
                let key = String(source.dropFirst("item.fact:".count))
                return items.compactMap { $0.fact(key) }.map { Self.resolved($0.value) }
            } else if source.hasPrefix("answer:"), let question = questions.first(where: { $0.id == source.dropFirst("answer:".count) }) {
                return [answer(question)]
            }
            return [words(entry.held)]
        }
    }

    static func asked(_ commitment: [KitFactSpec]) -> [String] {
        commitment.filter { [.entered, .chosen].contains($0.origin) }.compactMap { entry in
            entry.label ?? (entry.from == "answers" ? "answers to its form's questions" : entry.from == "line.option" ? "the item's option" : nil)
        }
    }
}

extension Orchestrator {
    /// A run's brief from facts for one ask, made and checked as a run does it before its room: what
    /// `local eval answers` measures, so it reads the brief a run would send and no copy of its code.
    public struct FactsBrief: Sendable {
        /// As the provider would get it.
        public var text: String
        /// It has a line saying what to find out.
        public var question: Bool
        /// Why the run would stop instead of sending it: a reason and a count, never a text.
        public var refusal: String?
        /// The writer's words for what to find out when grounding didn't keep them: a value, for
        /// the pass's own record only.
        public var lostQuestion: String?
        /// The writer took its second try at the question.
        public var askedAgain: Bool
        /// How sure the judge is that the question can go out as it is.
        public var goesOut: Double?
        /// Each left-out fact whose words the brief holds, by label and type, and where.
        public var leftOutHeld: [String]
        /// Each decided fact by label and type, with the needs judge's scores for it.
        public var needs: [String]
        /// The decided facts the needs judge read: values, for the pass's own record only.
        public var decided: [DecidedFact]
        /// The judge's answers for each, how many facts grounding dropped, and the brief's task line,
        /// when it has one: for `local eval said`.
        public var judged: [Need]
        public var dropped: Int
        public var task: String?
        /// With `own-words` (the sieve): which line in the person's own words went, and what the judge read; `today` is
        /// the brief without it.
        public var own: OwnWords?
        /// All the provider is told then, its first line and the details apart; `text` is the whole of it.
        public var told: Told?
        public var today: String

        @MainActor init(_ made: RunBrief, commits: Bool) {
            text = made.providerText
            (own, told) = (made.own, made.told)
            today = made.brief.text
            question = !commits && !made.asksNothing
            refusal = made.refusal?.description
            lostQuestion = made.lostQuestion
            askedAgain = made.questionRequests > 0
            goesOut = made.goesOut
            leftOutHeld = made.leftOutHeld
            needs = made.neededNames
            decided = made.decidedForPages
            judged = made.needs
            dropped = made.factsDropped
            task = made.brief.text.components(separatedBy: "\n").first { $0.hasPrefix("Task: ") || $0.hasPrefix("What to find out: ") }
        }
    }

    /// `notes` and `entries` are the draw's, `names` its screen's; `spec` the routed site's.
    public static func factsBrief(_ layer: LocalLayer, _ facts: FactsLayer, ask: String, notes: [String], entries: [UUID], names: [String], spec: KitSpec,
                                  today: Date, zone: TimeZone = .current) async throws -> FactsBrief {
        let made = try await RunBrief.fromFacts(layer, facts, task: ask, notes: notes, entries: entries, names: names, register: spec.register,
                                                site: "\(spec.name): \(spec.tagline)", record: spec.recordLabels, form: spec.fields, choices: spec.choices,
                                                template: spec.holds, today: today, zone: zone)
        return FactsBrief(made, commits: spec.register.commits)
    }

    /// The brief for an ask on a site known by its line alone, one that commits to nothing unless
    /// `commits`: for a pass over asks whose site has no file (milestone 9, B2). `notes` are the ones the draw would send
    /// the writer, each as an entry's of its own.
    public static func questionBrief(_ layer: LocalLayer, _ facts: FactsLayer, ask: String, notes: [String] = [], site: String, commits: Bool = false, today: Date, zone: TimeZone = .current) async throws -> FactsBrief {
        let made = try await RunBrief.fromFacts(layer, facts, task: ask, notes: notes, entries: notes.map { _ in UUID() }, names: [], register: .general(asked: [], commits: commits), site: site,
                                                today: today, zone: zone)
        return FactsBrief(made, commits: commits)
    }
}
