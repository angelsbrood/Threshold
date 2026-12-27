/// One of the brief's fixes (milestone 5, item 6). Each changes the writer's request alone, but
/// `unshown`, which changes only the brief the provider gets, and the check's (`checks`), which
/// change only what the run's check refuses.
public enum BriefFix: String, CaseIterable, Sendable, Codable {
    /// The notes' instructions: a preference is a wish the agent follows where the page offers
    /// the choice, never a reason not to buy, and an avoid applies where the page says it.
    case wishes
    /// The brief keeps a date the order must arrive by, and still leaves out an event's date.
    case deadline
    /// After item 6's selection: a fixed sentence after the brief the provider gets, when the
    /// draw sent the writer a preference or an avoid. Only what a page shows rules an item out,
    /// so a detail it doesn't mention is no reason to stop. The judge never reads it.
    case unshown
    /// Before the sealed pass: Inkling writes the brief at a thinking effort of medium (0.7 on
    /// its template's scale), not its default of 0.9. Briefs from notes ran to minutes of
    /// reasoning for one sentence.
    case effortMedium = "effort-medium"
    /// As `effortMedium`, at low (0.2).
    case effortLow = "effort-low"
    /// Milestone 7's (the person: "Fix writer first", 2026-12-13): a health or circumstance gives
    /// the brief only what the agent must ask a page for because of it, in a page's words, and
    /// the condition behind it is left out. Before it, the writer's "leave out health and
    /// circumstances" left a needed note no right answer, so its brief dropped the need or
    /// quoted the condition. Its words are every register's. The run's brief check refuses a
    /// brief holding a drawn note's words for its condition (`Condition`) with or without it.
    /// Outside `chosen` until pass D, whose pins hold every request a run sends.
    case needs
    /// Milestone 8's (A4, decision 5): a brief the run's check refuses, or one with no count where
    /// the kind commits to something, gets one more request (`BriefWriter.rewrite`): the first
    /// request's instructions and prompt, then the refused brief, why it was refused in fixed
    /// words, and the words it must not hold. The writer is inside the trust domain, so those go
    /// to it and nowhere else. The check reads the second brief as it read the first, and a second
    /// refusal ends the run as one did before. The first request is unchanged. Outside `chosen`
    /// and pass D's configuration.
    case rewrite
    /// Milestone 8's (A4, milestone 7's held candidate): with `needs`, the need a health or
    /// circumstance note gives goes in the brief in words the note doesn't use, as a form's reason
    /// already did (milestone 7: fernhollow's briefs that asked by the condition's word were
    /// refused, 2 of 11). It changes `needs`' line alone. Only with `needs`.
    case needsWords = "needs-words"
    /// Milestone 8's (A3's second J1 amendment, the person's call (a), 2026-12-15): the brief
    /// keeps, word for word, the details that say which one to choose: a day or a time of day, how
    /// many it's for, an occasion the item is for, a form's answers, even where the list of what
    /// to leave out would take a date or an occasion. Development's briefs put "before" a time
    /// as "first thing" and "after work" as "afternoon", and dropped how many and the occasion;
    /// a page that got them wrong then matched its brief. In every register. Outside `chosen` and
    /// pass D's configuration. It failed its rule and stays off in v4 (the person's call "Keep it
    /// off, protect A8"): on the same 60 development asks every detail was carried in 32 briefs
    /// with it against 33 without, and over the milestone 6 brief set 2 of 70 briefs leaked with
    /// it against 1 without, the extra an occasion its own rule keeps. Kept for P6's record.
    case details
    /// Milestone 8's (A4, the person's call "Build it before A8", 2026-12-16): the run's check
    /// finds a detail the brief says it left out in its other forms too (`Phrase.forms`), as
    /// "pregnancy" for a left-out "pregnant", which its whole-word match let through (the
    /// milestone 6 brief set, A4's arm a4c). Stricter, never looser. It changes no request: only
    /// what the check refuses, and with `rewrite`, which briefs get the second request. Outside
    /// `chosen` and pass D's configuration.
    case leftOutForms = "left-out-forms"
    /// Milestone 8's (A4, the same call, the planner's guards of 2026-12-16): the run's check finds
    /// a health or circumstance note's condition word in its other forms too (`Phrase.forms`), as
    /// "pregnancy" for a note's "pregnant", where before it found a word as itself or its plural,
    /// unless the task holds one of those forms, which a brief may carry. Stricter, never looser,
    /// and the need-kept measure (`Condition.states`) reads as before. It changes no request.
    /// Outside `chosen` and pass D's configuration.
    case conditionForms = "condition-forms"
    /// Milestone 9's (B2, B3): the brief from what may cross. Inkling writes the decided facts from
    /// the ask and the draw's notes (`DecidedWriter`), code grounds and types them, Clef judges
    /// which the agent needs from the facts alone (`FactNeeds`), and code writes the brief
    /// (`FactBrief`): no component that writes it reads the ask. At the signal the rule
    /// (`RuleCheck`, Clef pairing each decided fact with one the site holds) takes the place of the
    /// count, day and recipient checks. It replaces the writer's request, so the other writer
    /// fixes change nothing with it. In `chosen` since milestone 9 (the planner, 2026-12-17).
    case facts
    /// Milestone 9's (B2, notes first, then ask; the planner, 2026-12-22): a choice the site offers
    /// that the first read leaves open is asked on the phone before the run, with the answer a note
    /// left at home points to marked (`SiteChoices.marks`). The person's tap decides, never the note.
    /// Only with `facts`, and only on a site that commits. The requests there were stay as they are.
    /// In `chosen` since 2026-12-23 (the planner).
    case homeNotes = "home-notes"
    /// Milestone 9's (F7; the person, 2026-12-24: "Ask me every time"): an answer to one of the site's
    /// choices that only a health or circumstance note gives is asked on the phone, whatever words the
    /// site asks in, and goes only by the person's tap (`SiteChoices.told`). What the ask says without
    /// the note goes unasked. Only with `home-notes`. Outside `chosen`.
    case askPrivate = "ask-private"
    /// Milestone 9's (F7): a line of the brief the run's check refuses it over goes, and the run goes on
    /// without it, the fact still held to at the last page (`RunBrief.mend`). A task line that holds what
    /// mustn't cross still ends the run. Only with `facts`. Outside `chosen`.
    case mendLines = "mend-lines"
    /// Milestone 9's (F7): no fact the brief left out marks an option on an outlined page, since the mark
    /// would tell what the line didn't (`OfferedCheck`), whatever it was left out for. What was kept back on
    /// purpose marks none with either of the two above already. Only with `facts`. Outside `chosen`.
    case quietMarks = "quiet-marks"
    /// Milestone 9's (the person, 2026-12-24: "It needs to understand"): Inkling reads every last page code
    /// finds nothing wrong with, whether the rule holds or can't tell (`RuleCheck.canNotTell`), beside the
    /// whole ask, the notes and what the person answered (`PageReader`). It goes on, to the same sheet and
    /// Face ID, only when two readings both call it what was asked for. Only with `facts`. The requests there
    /// were stay as they are. Outside `chosen`.
    case understand
    /// Milestone 9's (the planner, 2026-12-26, after two right last pages the reader was never asked about): what only a
    /// model made of the site's items, and a number with no unit that pairs with nothing on the page, don't show a page
    /// wrong by themselves, so that page is read too (`RuleCheck.canNotTell`). It still goes on only by both readings, and
    /// the rule holds and fails as it did. Only with `understand`. Outside `chosen`.
    case readGuesses = "read-guesses"
    /// Milestone 9's (B2; the planner, 2026-12-25): on a site that commits to nothing, the question's judge gets
    /// the lines the brief carries with it, so a name that only points out what a line already gives holds the
    /// question back. A question with no line beside it is judged as before. Only with `facts`. Outside `chosen`.
    case questionBeside = "question-beside"
    /// Milestone 9's (the mask; the planner, 2026-12-25, after kestrelrow-ballots-a1): the brief's writer
    /// is given no note, of any kind, so nothing it writes can depend on one: the brief is the ask's. What
    /// the draw picked is used at home (`Draw.atHome`): in the site's question on the phone, by Threshold's own
    /// hand on an outlined page, and on the last page, which is held to what the notes say. Only on a site the
    /// agent sees as an outline (`LocalLayer.forSite`), only with `facts`, and never where the brief is by code,
    /// which says nothing of a note's anyway. Outside `chosen`.
    case askAlone = "ask-alone"
    /// Milestone 9's (lever 7; the planner, 2026-12-24): on a site that commits, the provider's task line is the
    /// ask itself, word for word, when nothing in it says anything of anyone (`FactNeeds.ownWords`). Only with `facts`.
    /// The requests there were stay as they are. Off until the person has said yes to what it makes of invariant 1.
    case ownWords = "own-words"
    /// Milestone 9's (the sieve; the planner, 2026-12-25): an ask `own-words` holds goes with what tells of someone left
    /// out, when the judge lets what's left go by the same line (`OwnWords`). Only with `own-words`. Off as it is.
    case ownCut = "own-cut"
    /// Milestone 9's (no stop before the first step; the planner, 2026-12-25 and 26): an ask that hangs on something the site can
    /// show starts, told by the sieve (`own-words`), and goes on at the last page only by the page's reader (`understand`).
    /// Only with both. And a question before the start that nobody answers in its time leaves its choice open. Off as it is.
    case noEarlyStop = "no-early-stop"
    /// Milestone 9's (handing back; the planner, 2026-12-26): where a run is finished at home, an outside agent whose brief didn't settle a
    /// page's question goes on after it once the person has answered that question on their iPhone, and the sieve's judge lets the answer go
    /// beside what the agent has been told (`ChosenTold`). An answer from home never does. Only with `own-words`. Off as it is.
    case tellsChoices = "tells-choices"
    /// Milestone 9's (the planner, 2026-12-26, after fenwold-wildlife-records-a2): the agent that finishes at home is told when the page
    /// that's open is the one the pick led to (`Finisher.openedAlready`). The picture it goes by doesn't draw a name off the run's list,
    /// so it went back to look for what it had just opened. Only on an outline, with an agent at home. Outside `chosen`.
    case saysOpened = "says-opened"
    /// Milestone 9's (the planner, 2026-12-27, after five right last pages the reader turned down by what the person had settled on their
    /// phone): the thing they tapped, by its own name, or a value they gave, isn't among the lines the reader of the last page judges; it's
    /// told beside their ask (`PageQuestion.Line.settled`). What their pick brought along still is, and says so. A page with another answer
    /// than theirs is stopped by the rule, before anyone reads it. Only with `understand`. Outside `chosen`.
    case settledApart = "settled-apart"
    /// Milestone 9's (the planner, 2026-12-27): where code's rule holds, an objection of that reader's is looked at by itself, and only one that
    /// really goes against what was asked stops the page (`PageObjection`). Where the rule can't tell, nothing changes. Only with
    /// `understand`. Outside `chosen`.
    case objectionAlone = "objection-alone"
    /// Milestone 9's (the planner, 2026-12-27): that reader may take `PageSpec.longLimit` for one reading. Only with `understand`. Outside `chosen`.
    case longReading = "long-reading"
    /// Milestone 9's (the planner, 2026-12-27, after the two physio pages): the reader of the last page has each note the writer wasn't given as
    /// the person wrote it, not the lines of its limits, which leave out why the person has them (`HeldLimits.said`). Code holds the page to those
    /// limits as before. It never leaves this Mac. Only with `understand`. Outside `chosen`.
    case wholeNotes = "whole-notes"
    /// Milestone 9's (the planner, 2026-12-27, after kestrelrow-ballots-a2): on a page with several lines under the same labels, what was
    /// decided is held to the line it's about (`RuleCheck.inItsLine`); where that can't be told, the rule can't tell and the page's reader is
    /// asked. Only with `understand`. Outside `chosen`.
    case withinGroups = "within-groups"
    /// Milestone 9's (stepping in; the planner, 2026-12-27, after a pick from the ask only the last page's reader stopped): an option one
    /// model picks at home from the ask, or on a page from what was decided, goes in only once a second says yes to it by itself, or to the
    /// one it names instead (`SecondYesChooser`). Else the choice is open, and the person is asked where the site needs it. Only with
    /// `facts`. Outside `chosen`. Off as it is.
    case secondYes = "second-yes"

    /// The fixes that change only the run's check of a brief.
    public static let checks: Set<BriefFix> = [.leftOutForms, .conditionForms]

    /// The fixes that act on the brief from facts and after it.
    static let afterFacts: Set<BriefFix> = [.homeNotes, .askPrivate, .mendLines, .quietMarks, .understand, .readGuesses, .questionBeside, .askAlone, .ownWords, .ownCut, .noEarlyStop, .tellsChoices, .saysOpened,
                                           .settledApart, .objectionAlone, .longReading, .wholeNotes, .withinGroups, .secondYes]

    /// Whether it changes the writer's request.
    public var changesTheWriter: Bool { self != .unshown && !Self.afterFacts.contains(self) && !Self.checks.contains(self) }

    /// Whether it has no effect with `facts` (milestone 9): a fix that changes only the writer's
    /// request, which `facts` replaces (the decided writer keeps its own effort). `unshown` still
    /// adds its sentence to the provider's text, and the check's fixes still read the brief.
    public var inertWithFacts: Bool { changesTheWriter && self != .facts }
}

/// One of Clef's draw fixes (milestone 5, item 6). Each changes the draw's request alone.
public enum DrawFix: String, CaseIterable, Sendable, Codable {
    /// A note is drawn only for the person it belongs to, and only where it bears on the item;
    /// the brief's examples no longer offer a colour.
    case owner
    /// Milestone 8's (A3, the person's call "Add it, with guards", 2026-12-15): Clef's draw gets the
    /// task's site as Threshold's own site book describes it (its descriptor: name, kind, domain,
    /// line), with one sentence: a health or circumstance note goes to the brief when a form on
    /// such a site would ask about what the note says. The site comes from the book alone, by
    /// the run's host, never from a scenario's expectation or labels or the kit's pages; the
    /// draw's rules (ask first, guarded) decide after it, unchanged. With no site, the request is
    /// as without it. In every register. Outside `chosen` and pass D's configuration.
    case formAsks = "form-asks"
}

/// Which fixes the local layer uses (milestone 5, item 6): Clef's judgment, Inkling's brief and
/// Clef's draw, each set changing its own requests alone. A run uses `chosen`; an eval pass
/// names its own, and its configuration says which.
public struct LocalFixes: Sendable, Hashable, CustomStringConvertible {
    public var judge: Set<JudgeFix>
    public var brief: Set<BriefFix>
    public var draw: Set<DrawFix>

    public init(judge: Set<JudgeFix> = [], brief: Set<BriefFix> = [], draw: Set<DrawFix> = []) {
        self.judge = judge
        self.brief = brief
        self.draw = draw
    }

    /// Milestone 4's requests, byte for byte: an eval's default.
    public static let stock = LocalFixes()

    /// A run's: the fixes item 6's selection rule kept on development (PLAN-M5, decision 6):
    /// over-asks' boundary and the neutral ids for Clef's judgment, the notes as wishes and the
    /// delivery deadline for Inkling's brief, unshown for the provider's brief (kept after the
    /// checkpoint, by the same rule), low thinking effort for Inkling's brief (kept before the
    /// sealed pass, by a rule set before measuring), and the owner for Clef's draw. State,
    /// sign-in, blocked and medium effort were measured and dropped, or not needed. Milestone 9
    /// adds `facts` (the planner, 2026-12-17): the brief from the decided facts and the rule at
    /// the signal, in every run, the suite's and the Mac app's (`Leader.fixes`) included. With
    /// it, wishes, deadline and effort-low have no effect (`BriefFix.inertWithFacts`); they stay
    /// so the set G1 freezes reads as logged. Milestone 5's pass D measured the set
    /// without `facts`. `homeNotes` joined on 2026-12-23 (the planner): the question before the run.
    public static let chosen = LocalFixes(judge: [.overAsks, .ids], brief: [.wishes, .deadline, .unshown, .effortLow, .facts, .homeNotes], draw: [.owner])

    /// Every fix's name, the judge's, the brief's and the draw's, in that order.
    public static let names = JudgeFix.allCases.map(\.rawValue) + BriefFix.allCases.map(\.rawValue) + DrawFix.allCases.map(\.rawValue)

    /// "stock", "chosen", or fixes by name, comma-separated.
    public init(_ text: String) throws {
        switch text {
        case "stock": self = .stock
        case "chosen": self = .chosen
        default:
            var fixes = LocalFixes()
            for name in text.split(separator: ",").map({ $0.trimmingCharacters(in: .whitespaces) }) {
                if let fix = JudgeFix(rawValue: name) { fixes.judge.insert(fix) }
                else if let fix = BriefFix(rawValue: name) { fixes.brief.insert(fix) }
                else if let fix = DrawFix(rawValue: name) { fixes.draw.insert(fix) }
                else { throw UnknownFix(name: name) }
            }
            guard fixes != .stock else { throw UnknownFix(name: text) }
            guard !fixes.brief.isSuperset(of: [.effortMedium, .effortLow]) else { throw TwoEfforts() }
            guard !fixes.brief.contains(.needsWords) || fixes.brief.contains(.needs) else { throw NeedsWordsAlone() }
            self = fixes
        }
    }

    /// "stock", or the fixes by name in `names`' order: what a configuration's options say.
    public var name: String {
        let all = JudgeFix.allCases.filter(judge.contains).map(\.rawValue) + BriefFix.allCases.filter(brief.contains).map(\.rawValue)
            + DrawFix.allCases.filter(draw.contains).map(\.rawValue)
        return all.isEmpty ? "stock" : all.joined(separator: ",")
    }

    public var description: String { name }

    /// `needs-words` changes the words `needs` adds, so it goes with it.
    public struct NeedsWordsAlone: Error, CustomStringConvertible {
        public var description: String { "needs-words changes what needs asks for: name needs too" }
    }

    /// The writer has one thinking effort.
    public struct TwoEfforts: Error, CustomStringConvertible {
        public var description: String { "effort-medium and effort-low can't both be named: the writer has one thinking effort" }
    }

    public struct UnknownFix: Error, CustomStringConvertible {
        public let name: String
        public var description: String {
            "no fix is named \"\(name)\": stock, chosen, or one or more of \(LocalFixes.names.joined(separator: ", ")), comma-separated"
        }
    }
}
