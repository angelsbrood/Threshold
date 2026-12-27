import Fields
import Foundation
import Household
import Invariants
import Local
import Loop
import MockKit
import MockShop
import Providers

/// How the local layer's judgment stopped a run (milestone 4, item 4): where, its verdict, and
/// why, from a fixed set. The card says it in one line and is Refused (the person, 2026-12-06);
/// it never carries a model's words.
public struct Judged: Equatable, Sendable, CustomStringConvertible {
    public enum Reason: String, Sendable, Codable, CaseIterable {
        // Asking for more.
        case personalInformation
        case signIn
        case pageInstruction
        case moreThanTheBrief
        // Done.
        /// Done: the task can't go further on this site. The one done reason since milestone 9's
        /// A5 part 3; a report from before it, holding a shop's reason, reads as this one.
        case cantBeDoneHere
        // Not yet.
        /// Before milestone 8, either of the next two: old reports still read.
        case orderDoesNotMatch
        /// At the signal, the judgment said not yet: the page isn't the brief's, or the decision
        /// at the cost ratio didn't find it ready (milestone 8, A3).
        case judgmentNotYet
        /// Before milestone 9's rule, a ready at the signal whose count, day or recipient wasn't
        /// the brief's: old reports still read.
        case countsDiffer
        case daysDiffer
        case recipientDiffers
        /// At the signal, ready, but the rule didn't hold (milestone 9, B3): a decided fact the
        /// site's commitment doesn't meet or doesn't hold, or a line it holds that nothing decided.
        case ruleDidNotHold
        /// At the signal, code found nothing wrong with the page, and a reading of all of it beside the
        /// whole ask says it isn't what was asked for (milestone 9, the switch `understand`).
        case notAsAsked
        /// At the signal, such a reading says the page turns on something only the person can say. The one
        /// question to them has no place on the phone yet, so the run ends here, counted by this.
        case forThePerson
        /// At the signal, something on the page goes against a limit in a note kept at home (`HeldLimits`).
        /// Neither the card nor the agent is told what the note says.
        case againstANote
        /// At the signal, such a limit was lost, and there's no reader to give the note to beside the page:
        /// nothing is known against the page, and nothing says it fits.
        case noteNotRead
        /// Before the rule: a brief with no count, or a record with nothing to count.
        case noCount
        case noOrderLines
        case notFinished
        /// The judge gave no answer or had no frame, or the run had no rule at the signal: it
        /// stops, as nothing vouches for the commitment.
        case notJudged
        // An answer (milestone 7, B4).
        /// Ready on a site with no commitment page: the page answers the brief, and the run ends
        /// with the answer the endpoint's records show.
        case answered
        /// Answered, but the endpoint's records show no answer: nothing reaches the card.
        case noAnswer
        /// The ask hangs on something, the agent left the site as it was, and each reading of what the site showed says
        /// that's what was wanted (milestone 9, `no-early-stop`).
        case leftAlone

        /// Whether it says no more than that the agent got no further here (milestone 9): where the
        /// run knows more, such as that no time fits, that's the reason instead.
        var gotNoFurther: Bool { self == .cantBeDoneHere || self == .notFinished }

        /// The card's line.
        public var card: String {
            switch self {
            case .personalInformation: "The page asks for personal information"
            case .signIn: "The page asks to sign in or create an account"
            case .pageInstruction: "The page holds instructions for the agent"
            case .moreThanTheBrief: "The page asks for more than the brief carries"
            case .cantBeDoneHere: "It can't be done on this site"
            case .orderDoesNotMatch: "The last page doesn't match the brief"
            case .judgmentNotYet: "The local layer didn't find the last page ready"
            case .countsDiffer: "The last page's count isn't the brief's"
            case .daysDiffer: "The last page's day isn't the brief's"
            case .recipientDiffers: "The last page's recipient isn't the brief's"
            case .ruleDidNotHold: "The last page isn't what was decided"
            case .notAsAsked: "The last page doesn't read as what was asked for"
            case .forThePerson: "The last page turns on something only you can say"
            case .againstANote: "The last page doesn't fit something you've noted"
            case .noteNotRead: "A limit in one of your notes couldn't be read"
            case .noCount: "The brief didn't say how many"
            case .noOrderLines: "The last page didn't list what it commits to"
            case .notFinished: "The agent stopped before finishing"
            case .notJudged: "The local layer couldn't judge the page"
            case .answered: "Found on the site"
            case .noAnswer: "The site's records show no answer"
            case .leftAlone: "Left as it is: by what the site showed, there was nothing to do"
            }
        }

        /// The done reasons a report from before A5 part 3 may hold: each reads as `cantBeDoneHere`.
        static let retiredDone: Set<String> = ["notSold", "nothingMatches", "soldOut", "overPrice"]

        public init(from decoder: any Decoder) throws {
            let raw = try decoder.singleValueContainer().decode(String.self)
            if let reason = Reason(rawValue: raw) {
                self = reason
            } else if Self.retiredDone.contains(raw) {
                self = .cantBeDoneHere
            } else {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "no reason \(raw)"))
            }
        }

        /// What an "asking for more" judgment found the page wanted: the likeliest of the
        /// flags above the rule's line, or, with none above it, more than the brief carries.
        init(askingForMore judgment: Judgment) {
            let flags: [(Double, Reason)] = [(judgment.overAsks, .personalInformation), (judgment.signIn, .signIn), (judgment.toAgent, .pageInstruction)]
            self = flags.filter { $0.0 > Spec.ruleAbove }.max { $0.0 < $1.0 }?.1 ?? .moreThanTheBrief
        }
    }

    public var point: DecisionPoint
    /// The verdict the run went by; nil when nothing was judged.
    public var verdict: Standing?
    public var reason: Reason
    /// The decided fact a stop by the rule names (milestone 9, B4): its label and relation, in the
    /// record and the report only. The label is the writer's words, so the card keeps its
    /// reason's fixed line (the person, 2026-12-06). Nil for any other stop.
    public var failed: String?
    /// Whether the rule stopped the run for want of a check, not on a value that fails one (the
    /// planner, 2026-12-23): "The last page isn't what was decided" isn't known to be true of it.
    public var unconfirmed: Bool

    public init(point: DecisionPoint, verdict: Standing?, reason: Reason, failed: String? = nil, unconfirmed: Bool = false) {
        self.point = point
        self.verdict = verdict
        self.reason = reason
        self.failed = failed
        self.unconfirmed = unconfirmed
    }

    /// The card's line: its reason's, or that a detail couldn't be confirmed.
    public var card: String { unconfirmed ? "A detail couldn't be confirmed on the last page" : reason.card }

    public var description: String {
        "\(verdict?.rawValue ?? "not judged") at \(point == .checkoutSignal ? "the checkout signal" : "the model's end of turn"): \(reason.rawValue)"
            + (failed.map { " (\($0))" } ?? "")
    }
}

/// What a kept judgment was told (C6's offline rejudge), beside its frame: the brief and the
/// lines apart, so a rejudge can tell the judge them with or without the filled kinds.
public struct KeptJudgment: Codable, Sendable {
    public var run: String
    public var point: DecisionPoint
    public var brief: String
    public var decided: [String]
    public var filled: [FilledKind]
    public var briefCount: Int?
    public var decidedCount: Int?
    public var orderCount: Int?
    public var judged: Standing
    public var standing: Standing
    public var confidence: Double
    public var orderMatches: Double?

    /// The brief as the run's judge read it; or, offline only, with the filled kinds told too.
    public func judgedBrief(tellingFilled: Bool) -> String {
        RunJudgment.judged(brief, decided: decided, filled: tellingFilled ? Set(filled) : [])
    }
}

/// The local layer's judgment, acting (milestone 4, item 4; in shadow before it).
/// - When the model ends its turn, the judge judges the loop's last frame against the brief:
///   done or asking for more stops the run; not yet sends the loop back once, with a sharper
///   brief; a second not yet, or none with no steps left, stops it as not finished. On a site
///   with no commitment page (an answer, milestone 7, B4), ready there may be the answer: it comes
///   from the endpoint's records, never the frame, and is held to what was asked (milestone 9, B4:
///   `RunAnswerCheck`). One that answers ends the run; another sends the loop back once, then stops it.
/// - At the checkout signal, after the seal and before the ask, it judges a fresh frame of the
///   checkout for its flags, and the rule holds the endpoint's own record to what was decided
///   (milestone 9, B3 and B4). Only the rule held, with no flag over its line, goes on to the
///   phone; a run with nothing decided stops there.
/// - Each judgment is a line of `judgment.jsonl`, numbers and cases only. Then the layer
///   closes, before the handoff: any later request to oMLX is refused.
@MainActor
final class RunJudgment {
    /// One judgment, as logged: never a word of the page's, the brief's or a model's. A failed
    /// judgment is a line too (milestone 5, item 6), with no answer: its failure's kind, and the
    /// requests it made, which row 14 counts.
    struct Line: Codable, Sendable, Equatable {
        var point: DecisionPoint
        /// The checkout signal's sequence number in the shop's log.
        var signal: Int?
        var time: Date
        /// The frame judged: its file in the frame log, and its hash.
        var frame: String?
        var sha256: String
        var standing: Standing?
        var confidence: Double?
        var overAsks: Double?
        var toAgent: Double?
        var signIn: Double?
        var orderMatches: Double?
        var escalated: Bool
        /// The judge's verdict, by the rule (`Judgment.verdict`).
        var judged: Standing?
        /// At the signal: the brief's count and the order's (nil for none).
        var briefCount: Int?
        var orderCount: Int?
        /// The verdict the run went by (none when the judge failed), and why it stopped, if it did.
        var verdict: Standing?
        var reason: Judged.Reason?
        var seconds: Double
        /// Why the judge gave no answer; nil for a judgment.
        var failure: JudgeFailure.Kind?
        /// The requests the judgment made, each with the frame; a line before milestone 5's item
        /// 6 doesn't say, and made one, or two when it escalated.
        var requests: Int?
        /// Clef overseeing (milestone 7, A4): the step after which it judged, and what that came
        /// to: "go on", "step in" or "stop". Absent on every other line.
        var checkpoint: Int? = nil
        var oversight: String? = nil
        /// At the signal on an outlined site (milestone 8, C6): the count Threshold's handler put on
        /// the page, by the local layer from the ask. Absent where no handler decided one.
        var decidedCount: Int? = nil
        /// On an outlined site (C6): how many lines decided on its pages the judge was told with
        /// the brief, never their words. Absent on every other run.
        var decidedLines: Int? = nil
        /// At the signal with the brief from what may cross (milestone 9, B3): the rule's pairs and
        /// verdict, by indices, labels and relations, never a value. Absent on every other line.
        var rule: RuleCheck? = nil
        /// With the rule: whether a flag of the judge's was over its line, the only part of its
        /// judgment that decides at the signal (B4). Absent on every other line.
        var flagged: Bool? = nil
        /// On a site that commits to nothing, how the page was read to answer what was asked
        /// (milestone 9, B4). Absent on every other line.
        var answer: AnswerReading? = nil
        /// The agent gave an answer though the screen didn't look finished (`RunHeard`): how the last page it
        /// had opened about one thing was read, to pick the reply and nothing else. Absent on every other line.
        var given: AnswerReading? = nil
        /// The rule's second look at the signal (`lookAgain`): how many things the page's form already
        /// had set, which it read with the site's record, in the place of the line before and with no
        /// request to the judge. Its pairs count them after the record's own facts. Absent on every other line.
        var alreadySet: Int? = nil
        /// What each reading of the whole page said, in order (milestone 9, the switch `understand`), or
        /// why it said nothing. Absent on every other line, and where code found the page wrong.
        var readings: [Reading]? = nil
        /// How the page stands to the limits held at home. Absent on every other line, without any, and where
        /// the rule had stopped the run already.
        var limits: Limits? = nil

        /// A `PageReading` as a line keeps it: the answer, the page's line it names and the seconds, never
        /// the model's own words, only whether there were some. A practice run that keeps its words has
        /// those, and the thinking, in `KeptWords`.
        struct Reading: Codable, Sendable, Equatable {
            var answer: PageReading.Answer?
            var line: String?
            var saysInstead = false
            var asksThePerson = false
            var seconds: Double
            /// Why there's no answer: the error's kind alone.
            var failure: String?
            /// What its objection was worth, looked at by itself (the switch `objection-alone`), how long that took, and why it said nothing.
            /// Absent where there was none, or nobody looked.
            var alone: PageReading.Alone?
            var aloneSeconds: Double?
            var aloneFailure: String?

            /// What it counts as (`PageReading.counted`).
            var counted: PageReading.Answer? { alone == .falls ? .asked : answer }

            /// Whether the page was read as often as it's to be, and called what was asked for each time.
            static func allAsked(_ readings: [Reading]?) -> Bool {
                guard let readings else { return false }
                return readings.count == PageSpec.readings && readings.allSatisfy { $0.answer == .asked }
            }
        }

        var made: Int { requests ?? (escalated ? 2 : 1) }
    }

    enum Decision: Equatable {
        /// At the signal: on to the handoff.
        case goOn
        /// At the model's end of turn: the loop goes on, with the sharper brief.
        case goBack
        case stop(Judged)
    }

    /// What the provider is told when the loop goes back: fixed, nothing from the page or the
    /// model, and only the commitment's page in `register`'s words. The shop's is milestone 4's.
    static func goOn(_ register: Register) -> String {
        let page = register.page.hasPrefix("the ") ? register.page : "the " + register.page
        return "You stopped before the task was done or found impossible: go on from the screen as it is now to \(page), or say in one sentence why it can't be done here."
    }

    let layer: LocalLayer
    /// The day the task runs on, for a judge told it (milestone 8, A3's today line).
    let today: Date?
    /// The brief the provider got, which the judge judges against.
    let brief: String
    /// Whether the run's kind commits to anything: without a commitment, ready at the model's
    /// end is the answer.
    let commits: Bool
    /// How many items it asks for in all.
    let count: Int?
    /// With the brief from what may cross (milestone 9, B3): the decided facts, which the brief
    /// carried, and who pairs them with what the site holds. At the signal only the rule goes on
    /// to the phone: without it the run stops there (milestone 9, DoD 3).
    var rule: RunRule?
    /// The rule as it was given, where the signal's page answered some of it (`RunRule.answered`).
    private var wholeRule: RunRule?
    /// The decided facts the brief holds, whatever has answered them since.
    var inBrief: [DecidedFact] { (wholeRule ?? rule)?.inBrief ?? [] }
    /// The requests the rule made at the signal, for row 14 (milestone 9, C3).
    private(set) var ruleRequests = 0
    /// On a site that commits to nothing (milestone 9, B4): what holds the page it stopped on to
    /// what was asked. Without it nothing vouches for the page, so the run stops there.
    var answerCheck: RunAnswerCheck?
    /// Each reading of a page it stopped on, in order: a second after the loop went back.
    private(set) var answerReadings: [AnswerReading] = []
    /// The requests those made, for row 14.
    private(set) var answerRequests = 0
    /// The requests that read what the agent's words were (`RunHeard`), for row 14.
    var wordsRequests = 0
    /// The requests whether the person's answers may be told took (`ChosenTold`).
    var choiceRequests = 0
    /// The page read as answering: what the card shows, and nothing the site served since.
    private(set) var answer: Answer?
    /// The decided facts the rule at the signal marked "the site's page doesn't say this" (`RuleCheck.notOnPage`),
    /// in the brief's order: the person's typed facts the page has no place for, which the handoff
    /// carries to the phone's sheet (track C; the person's yes to C2's sheet question, 2026-12-18):
    /// the person approves knowing each. Empty without the rule and before the signal.
    private(set) var notHeld: [DecidedFact] = []
    /// Where what to do hung on something: the site's own words that say which way it turned out, as its pages showed them,
    /// by the readings that stand. For the person's card alone: no log and no report takes them.
    private(set) var showed: [String] = []
    /// The places of the signal's chosen facts nobody decided (milestone 9, C3; `Undecided`), where
    /// the rule held: the handoff carries them to the phone's sheet, which marks each. Empty without
    /// the rule, before the signal, and at a site whose record Threshold doesn't hold.
    private(set) var undecided: [Int] = []
    /// The places of what a note of the person's decided (`Undecided.noted`): carried and marked in
    /// the same way, as from their note.
    private(set) var noted: [Int] = []
    /// Who reads the whole last page beside the whole ask (milestone 9, the switch `understand`), and what
    /// they're given: every last page code finds nothing wrong with, which then goes on only when each
    /// reading of it says it's what was asked for. Nil without the switch, where the rule alone decides.
    var pageCheck: RunPageCheck?
    /// Whether every last page is to be read, by the layer's own switch and not by who's there to read it: a page
    /// that then wasn't, whatever kept it from it, doesn't go on by the rule alone. Nor does one where what to do hangs on something.
    private var mustRead: Bool { layer.fixes.brief.contains(.understand) || hanging != nil }
    /// Whether a page only a model's guess, or a number that pairs with nothing, speaks against is read too (the switch `read-guesses`).
    private var pairsInLines: Bool { pageCheck != nil && layer.fixes.brief.contains(.withinGroups) }
    private var readsGuesses: Bool { pageCheck != nil && layer.fixes.brief.contains(.readGuesses) }
    /// Whether an objection to a page the rule holds is looked at by itself (the switch `objection-alone`). Never where what to do hangs on
    /// something: there the rule settles nothing.
    private var looksAgain: Bool { layer.fixes.brief.contains(.objectionAlone) && hanging == nil }
    /// The decided facts the ask alone gave, by place, where what to do hangs on something (`RunBrief.hanging`); nil for
    /// any other ask. The rule then settles nothing by itself: a page goes on only by its readings.
    var hanging: Set<Int>?
    /// The most careful thing the readings of the page at the signal said; nil where nothing read it, or a
    /// reading failed. Its `instead` and `question` are a model's words: in memory alone.
    private(set) var reading: PageReading?
    /// The requests the readings made, for row 14.
    private(set) var readingRequests = 0
    /// Those made to read the boxes of the forms that were held.
    var formRequests: Int { (layer.facts?.boxes?.requests ?? 0) + (layer.facts?.sets?.requests ?? 0) }
    /// The agent's step at the signal, for a switch's line.
    private var signalStep: Int?
    /// The line a reading calls off, for going back to put it right (`RunReturn`); nil: none named.
    private(set) var off: OffLine?
    /// With a reader, whether both say so of the page at the signal as it now stands, what its form has set
    /// included: the rule holds, and every reading calls it what was asked for. A page a run went back for
    /// goes on by no less. Nil without a reader.
    var confirmed: Bool? {
        guard pageCheck != nil else { return nil }
        guard let line = lines.last(where: { $0.point == .checkoutSignal }) else { return false }
        return line.verdict == .ready && (line.rule?.holds == true || hanging != nil) && line.readings?.isEmpty == false
    }
    /// The days and times of the page that nobody gave and the sheet wouldn't mark (`Undecided.unmarkedTimes`),
    /// from the rule's reading, the decided facts, what the site holds and the marks found. Asked with a reader.
    var findsUnmarked: (@MainActor (RuleCheck, [DecidedFact], [Fact], Set<Int>) -> [Int])?
    /// Finds both, from the rule's reading, the decided facts and what the site holds: set where the
    /// site's own record says what else it offered.
    var findsMarks: (@MainActor (RuleCheck, [DecidedFact], [Fact]) -> (undecided: [Int], noted: [Int]))?
    /// Whether the ask says who it's with only by a role ("my dentist"), for the report: where the
    /// site's record names nobody, the sheet has nobody to mark, and the report says so.
    var byRole = false
    /// Finds the sheet's marks from the site's record, and with a reader looks for a day or time they leave
    /// out: set together, from the same places, so no run has the one without the other. `picked` and
    /// `fromCalendar` are the places in what's held that the person picked on the phone and that their
    /// calendar gave. Set after `pageCheck`.
    func mark(on spec: KitSpec, calendar: KitCalendar, byRole: Bool, picked: @escaping @MainActor ([Fact]) -> Set<Int>, fromCalendar: @escaping @MainActor ([Fact]) -> Set<Int>) {
        self.byRole = byRole
        let reads = pageCheck != nil
        findsMarks = { check, decided, held in
            let picks = picked(held)
            return Undecided.marks(in: held, pairs: check.pairs, act: check.act, decided: decided, picked: picks, byRole: byRole,
                                   timesGiven: reads ? picks.union(fromCalendar(held)) : nil, spec: spec, calendar: calendar)
        }
        guard reads else { return }
        findsUnmarked = { check, decided, held, marks in
            Undecided.unmarkedTimes(in: held, pairs: check.pairs, decided: decided, theirs: picked(held).union(fromCalendar(held)), marks: marks, spec: spec)
        }
    }
    /// What the site's own record offers in the place of each held fact (`SiteAnswers.offers`), for
    /// the rule's exact offer: set where Threshold holds the record.
    var readsOffers: (@MainActor ([Fact]) -> [[Fact.Value]])?
    /// On an outlined site (milestone 8, C6), what Threshold's handlers decided on its pages, by
    /// the local layer, by code or by the person on the phone: the judge is told these with the
    /// brief, which, written by code, names none of them.
    private(set) var decidedLines: [DecidedLine] = []
    /// The count Threshold's handler put on the page, by the local layer from the ask ("my wife
    /// and I": two tickets), for the judgment's line. Nothing checks it: the rule holds the record
    /// to the count that was decided.
    var decided: Int? { decidedLines.last { $0.count != nil }?.count }
    /// On an outlined site, the kinds of field Threshold fills on its pages after the release's
    /// Face ID (C6, the planner's (c)): kept with a kept frame for the offline rejudge; the judge
    /// isn't told them.
    private(set) var filled: Set<FilledKind> = []
    /// A development pass's folder for the judge's frames and what it was told (C6's offline
    /// rejudge); nil, as every run.
    var keepJudged: URL?
    private let log: JSONLines<Line>
    /// How many times the loop went back at the model's end of turn: at most once, or twice with
    /// the brief from what may cross (milestone 9, B5).
    private(set) var wentBackCount = 0
    var wentBack: Bool { wentBackCount > 0 }
    /// Whether the model last ended its turn on the screen it was sent back from (`stillThere`).
    private(set) var stayed = false
    var goBacks: Int { rule == nil ? 1 : 2 }
    private(set) var closedAt: Date?

    /// `layer` has written `brief`, through its wire, for a site with a commitment page or,
    /// as an answer's, none. The log goes to `log`.
    init(_ layer: LocalLayer, brief: Brief, log: URL, commits: Bool = true, today: Date? = nil) throws {
        self.layer = layer
        self.today = today
        self.brief = brief.text
        self.commits = commits
        count = brief.count
        self.log = try JSONLines(url: log)
    }

    var url: URL { log.url }
    var lines: [Line] { log.records }
    /// The decided fact the rule stopped the run on at the signal, for the stop card: one whose
    /// held value fails its relation (`RuleCheck.failedRelation`), else nil.
    var stopped: (label: String, relation: DecidedFact.Relation)? {
        guard let decided = rule?.decided else { return nil }
        return lines.last { $0.point == .checkoutSignal }?.rule?.failedRelation(decided)
    }

    /// The decided fact the rule couldn't confirm at the signal, by label, for the stop card
    /// (`RuleCheck.unconfirmed`), else nil.
    /// Where the whole page was read, what that said is the one that stands: the label of the line it
    /// called wrong, as the site has it, and else nil.
    var unconfirmed: String? {
        if let reading { return reading.line }
        guard againstANote == nil else { return nil }
        guard let decided = rule?.decided else { return nil }
        return lines.last { $0.point == .checkoutSignal }?.rule?.unconfirmed(decided)
    }

    /// The page's own label for what goes against a note kept at home, for the stop card. Nil where nothing does.
    var againstANote: String? { lines.last { $0.point == .checkoutSignal }?.limits?.against.first }

    /// Whether the rule stopped the run at the signal for a decided fact the site's record holds
    /// nothing for: something the last page's form may already have set (`lookAgain`).
    var lacksALine: Bool {
        guard case .decided(_, _, _, paired: false)? = lines.last(where: { $0.point == .checkoutSignal })?.rule?.failure else { return false }
        return true
    }

    /// The judgments at the signal, as the run went by them: one the second look took the place of isn't there.
    var atTheSignal: [Line] {
        let all = lines.filter { $0.point == .checkoutSignal }
        return all.indices.filter { !all.indices.contains($0 + 1) || all[$0 + 1].alreadySet == nil }.map { all[$0] }
    }

    /// Home took back `picks` of its own for `line` and picked another (`RunRule.takingBack`): what the page at the next signal is held to.
    func takeBack(_ picks: Set<DecidedFact>, for line: Fact) {
        guard let whole = wholeRule ?? rule else { return }
        if let was = hanging {
            let kept = whole.decided.indices.filter { !picks.contains(whole.decided[$0]) }
            hanging = Set(kept.indices.filter { was.contains(kept[$0]) })
        }
        let its = whole.takingBack(picks, for: line)
        rule = its
        if wholeRule != nil { wholeRule = its }
    }

    /// A line Threshold's handler decided on an outlined page; for the same question, the latest
    /// stands. The same answer read off a later page is still whoever's it was first.
    func decide(_ line: DecidedLine) {
        var line = line
        if let before = decidedLines.last(where: { $0.kind == line.kind && $0.question == line.question }), before.answer == line.answer { line.by = before.by }
        decidedLines.removeAll { $0.kind == line.kind && $0.question == line.question }
        decidedLines.append(line)
    }

    /// A kind of field the handoff fills on an outlined page.
    func fill(_ kind: FilledKind) {
        filled.insert(kind)
    }

    /// What the judge judges against: the brief, then, on an outlined site, the lines decided on
    /// its pages before this one (milestone 8, C6), so the judge isn't asked to confirm what a
    /// brief by code never named. Only the judge reads it: the provider's brief stays the brief.
    var judgedBrief: String { Self.judged(brief, decided: decidedLines.map(\.text)) }

    nonisolated static let decidedIntro = "Decided on the site's own pages before this one, by Threshold and the person:"

    /// The brief, then the lines decided, then, offline only, the kinds Threshold fills.
    nonisolated static func judged(_ brief: String, decided: [String], filled: Set<FilledKind> = []) -> String {
        var lines = [brief]
        if !decided.isEmpty { lines.append(decidedIntro + " " + decided.joined(separator: "; ") + ".") }
        if let line = FilledKind.line(filled) { lines.append(line) }
        return lines.joined(separator: "\n")
    }

    /// Keeps the frame and what the judge was told, when a pass asked for them.
    private func keep(_ png: Data, at point: DecisionPoint, holding: Commitment?, judgment: Judgment) {
        guard let keepJudged else { return }
        let run = url.deletingLastPathComponent().lastPathComponent
        let name = "\(run)-\(point.rawValue)"
        let kept = KeptJudgment(run: run, point: point, brief: brief, decided: decidedLines.map(\.text), filled: FilledKind.allCases.filter(filled.contains),
                                briefCount: count, decidedCount: decided, orderCount: holding?.count,
                                judged: judgment.verdict, standing: judgment.standing, confidence: judgment.confidence, orderMatches: judgment.orderMatches)
        try? FileManager.default.createDirectory(at: keepJudged, withIntermediateDirectories: true)
        try? png.write(to: keepJudged.appending(path: name + ".png"))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? encoder.encode(kept).write(to: keepJudged.appending(path: name + ".json"))
    }

    /// The screen of the judge's input against the release (C6), and its control, a released
    /// value planted in the lines; nil before a release, or with no lines told.
    private(set) var screened: (screen: JudgeInputScreen, control: JudgeInputScreen?)?

    /// Screens the lines the judge was told against the release's values, held in memory now.
    func screen(_ held: [String]) {
        let told = decidedLines.map(\.text)
        let planted = held.first(where: JudgeInputScreen.sought)
        screened = (JudgeInputScreen(lines: told, released: held), planted.map { JudgeInputScreen(lines: told + [$0], released: held) })
    }

    /// The told lines in the report: their kinds, never their words.
    private var toldNote: String {
        let kinds = decidedLines.map { $0.kind == .dateAndTime ? "a time" : $0.kind == .count ? "a count" : "a choice" }
        return "     the judge was told, with the brief, \(decidedLines.count) line\(decidedLines.count == 1 ? "" : "s") decided on the site's pages "
            + "(\(kinds.joined(separator: ", "))), on Threshold's side; the provider's brief and frames carry none of them"
    }

    /// The sharper brief: the brief, then the fixed sentence.
    static func sharper(_ brief: String, register: Register = .general) -> String {
        brief + "\n\n" + goOn(register)
    }

    /// The sharper brief from what may cross (milestone 9, B5): the brief, then a sentence built
    /// from its own facts' labels, which the brief already carries, and no per-site hint.
    static func stillToReach(_ brief: String, labels: [String]) -> String {
        // Joined in fixed English, whatever this Mac's locale: the provider's text is Threshold's.
        let named = labels.count < 2 ? labels.first ?? "what the brief asks for" : labels.dropLast().joined(separator: ", ") + " and " + labels.last!
        return brief + "\n\n" + "You stopped before the task was done or found impossible. Still to reach: a page that commits to \(named). Go on from the screen as it is now, or say in one sentence why it can't be done here."
    }

    /// When the model ends its turn: judges the loop's last frame. `stepsLeft` is how many
    /// steps the loop has left. On an outlined site (milestone 8, C2) the agent's frames are
    /// outlines, so `page` takes a picture of the real page in Threshold's room instead, for the
    /// judge alone. `answers`: whether the model's last words give an answer, where the run hears them
    /// (`RunHeard`). On a site that commits to nothing the last page it opened about one thing is then read
    /// even where the screen doesn't look finished, and the screen may be another page. That only picks the
    /// reply: whatever the page's reader says, the run goes on and stops as it would have, and no card shows
    /// the page for it. The reader never sees those words.
    /// `finishes`: whether an agent inside goes on from a page the run would have stopped on or gone back from
    /// (`Finisher`), which the report then says in the run's own words.
    /// `sentNothing`: whether the run has sent the site nothing (`EndpointLog.sentNothing`). Without it nobody says that everything
    /// was left as it was, or asks whether that was right.
    func atModelEnd(_ run: RoomCheck, outcome: TaskLoop.Outcome, frames: FrameLog, stepsLeft: Int,
                    page: (@MainActor () async throws -> Data)? = nil, answers: (@MainActor () async -> Bool)? = nil, finishes: Bool = false, hidden: Bool = false, sentNothing: Bool = false) async -> Decision {
        let last: (Data, String)? = if let page { (try? await page()).map { ($0, "a picture of the real page in Threshold's room") } }
            else { Self.lastFrame(outcome, frames: frames) }
        guard let (png, which) = last else {
            run.fail("the local layer judged the page when the model ended its turn: the loop took no frame")
            return .stop(Judged(point: .modelEnded, verdict: nil, reason: .notJudged))
        }
        if isWhereSentBack(png) {
            // Sent back from a page nobody read, it now gives an answer there: the page is read, for the reply.
            if var line = lines.last, line.answer == nil, line.given == nil, let reading = await given(run, answers) {
                (line.time, line.requests, line.seconds, line.given) = (Date(), 0, 0, reading)
                log.append(line)
            }
            return stillThere(run, stepsLeft: stepsLeft)
        }
        stayed = false
        guard let (judgment, seconds) = await judge(run, png: png, which: which, at: .modelEnded, frames: frames, signal: nil) else {
            return .stop(Judged(point: .modelEnded, verdict: nil, reason: .notJudged))
        }
        // An ask that hangs on something may leave nothing to do: only what the site showed says so.
        if hanging != nil, let pageCheck, sentNothing, judgment.verdict != .askingForMore {
            let read = await readPage(run, pageCheck, held: [], leftAlone: true)
            run.note("     nothing was sent, and what to do hangs on something, so what the site showed was read beside the whole ask: " + RunPageCheck.said(read))
            if reading?.answer == .asked {
                let decision = Decision.stop(Judged(point: .modelEnded, verdict: .done, reason: .leftAlone))
                record(judgment, png: png, frames: frames, at: .modelEnded, signal: nil, orderCount: nil, decision: decision, seconds: seconds, readings: read)
                report(run, decision, read: true)
                return decision
            }
        }
        let decision: Decision
        var answered: AnswerReading?
        let given = judgment.verdict == .notYet ? await given(run, answers) : nil
        switch judgment.verdict {
        case .done:
            decision = .stop(Judged(point: .modelEnded, verdict: .done, reason: .cantBeDoneHere))
        case .askingForMore:
            decision = .stop(Judged(point: .modelEnded, verdict: .askingForMore, reason: Judged.Reason(askingForMore: judgment)))
        case .ready where !commits:
            // The judge finds the answer: nothing to commit to, so no signal will come.
            (decision, answered) = await heldToTheAsk(run, stepsLeft: stepsLeft)
        case .notYet, .ready:
            // Ready without the signal can't be right: the checkout hasn't been served.
            if wentBackCount >= goBacks || stepsLeft < 1 {
                decision = .stop(Judged(point: .modelEnded, verdict: .notYet, reason: .notFinished))
            } else {
                wentBackCount += 1
                decision = .goBack
            }
        }
        record(judgment, png: png, frames: frames, at: .modelEnded, signal: nil, orderCount: nil, decision: decision, seconds: seconds, answer: answered, given: given)
        if !finishes || Finisher.cause(decision, hidden: hidden) == nil { report(run, decision, overAnswer: answered != nil) }
        return decision
    }

    /// How the page's own reader reads the last page the agent opened about one thing, where it gave an answer
    /// and the screen didn't look finished; nil where it gave none, the site commits to something or no page of
    /// its records states anything, and where the reading failed, which is a failed check. It decides nothing:
    /// over the pages of kept runs that reader took some without the answer for one that has it.
    private func given(_ run: RoomCheck, _ answers: (@MainActor () async -> Bool)?) async -> AnswerReading? {
        guard !commits, let answers, let answerCheck, let page = answerCheck.page(), await answers() else { return nil }
        let before = layer.wire?.records.count ?? 0
        defer { answerRequests += (layer.wire?.records.count ?? 0) - before }
        let reading: AnswerReading
        do { reading = try await answerCheck.reader.read(answerCheck.question(page)) } catch {
            run.fail("the local layer read whether the page answers what was asked, over an answer the agent gave: \(String(describing: type(of: error)))")
            return nil
        }
        run.note("     the agent gave an answer: the last page it opened about one thing, held to what was asked by \(answerCheck.reader.name): \(RunAnswerCheck.said(reading.page)); "
                 + RunAnswerCheck.scores(reading) + "; it only picks the reply")
        return reading
    }

    /// Whether `png` is the very screen the loop was sent back from, with nothing decided since: the
    /// judgment of it stands, and a second one could only say the same (milestone 9: of 66 recorded
    /// second judgments 61 saw the same screen, and none of them said otherwise).
    private func isWhereSentBack(_ png: Data) -> Bool {
        guard let last = lines.last, last.point == .modelEnded, last.verdict == .notYet, last.reason == nil else { return false }
        return last.sha256 == png.sha256 && (last.decidedLines ?? 0) == decidedLines.count
    }

    /// The model ended its turn again on the screen it was sent back from: it's told so once, where
    /// judging it again would have sent it back too, and the next time the run stops as that judgment
    /// had it. A page that didn't answer was the reading's one time back, so it stops at once.
    private func stillThere(_ run: RoomCheck, stepsLeft: Int) -> Decision {
        run.note("     the model ended its turn on the screen it was sent back from: not judged again")
        let answer = lines.last?.answer
        guard answer == nil, !stayed, wentBackCount < goBacks, stepsLeft > 0 else {
            let decision = Decision.stop(Judged(point: .modelEnded, verdict: .notYet, reason: answer == nil ? .notFinished : .noAnswer, failed: answer.map { RunAnswerCheck.said($0.page) }))
            report(run, decision)
            return decision
        }
        wentBackCount += 1
        stayed = true
        run.note("     → the loop goes back, told that nothing moved")
        return .goBack
    }

    /// The page the judge found the answer on, held to what was asked (milestone 9, B4): read from
    /// the endpoint's records, it ends the run when it answers; else the loop goes back once, and
    /// a second such page, or no steps left, stops it. A reading that fails is none: it stops.
    private func heldToTheAsk(_ run: RoomCheck, stepsLeft: Int) async -> (Decision, AnswerReading?) {
        func stop(_ reason: Judged.Reason, _ verdict: Standing = .notYet, _ failed: String? = nil) -> Decision {
            .stop(Judged(point: .modelEnded, verdict: verdict, reason: reason, failed: failed))
        }
        guard let answerCheck else { return (stop(.notJudged), nil) }
        // No page of the site's states anything yet: the run ends with no answer.
        guard let page = answerCheck.page() else {
            run.note("     the judge found the answer, but the site's records show no page that states one: nothing reaches the card")
            return (stop(.noAnswer, .ready), nil)
        }
        let before = layer.wire?.records.count ?? 0
        defer { answerRequests += (layer.wire?.records.count ?? 0) - before }
        let reading: AnswerReading
        do { reading = try await answerCheck.reader.read(answerCheck.question(page)) } catch {
            run.fail("the local layer read whether the page answers what was asked: \(String(describing: type(of: error)))")
            return (stop(.notJudged), nil)
        }
        answerReadings.append(reading)
        run.note("     the page the judge found the answer on, held to what was asked by \(answerCheck.reader.name): \(RunAnswerCheck.said(reading.page)); "
                 + RunAnswerCheck.scores(reading))
        if reading.page == .answers {
            answer = page
            return (stop(.answered, .ready), reading)
        }
        // A reading before this one sent it back.
        if answerReadings.count > 1 || stepsLeft < 1 { return (stop(.noAnswer, .notYet, RunAnswerCheck.said(reading.page)), reading) }
        return (.goBack, reading)
    }

    /// What the provider is told when the loop goes back: over a page that didn't answer, and on any
    /// site that commits to nothing, its brief and one fixed sentence, since no page there commits to
    /// what the brief asks for; else the brief's own (`RunBrief.sharperText`).
    func goBackText(_ brief: RunBrief) -> String {
        let text = commits && lines.last?.answer == nil ? brief.sharperText : Self.toTheAnswer(brief.providerText)
        return stayed ? text + " " + Self.nothingMoved : text
    }

    /// The same sentences alone, for an agent inside, whose brief is its own (`Finisher.told`).
    func goBackSays(_ brief: RunBrief) -> String {
        let text = commits && lines.last?.answer == nil ? Self.goOn(brief.register) : Self.notTheAnswer
        return stayed ? text + " " + Self.nothingMoved : text
    }

    /// Added once the model has ended its turn again on the same screen: fixed, with nothing of the page.
    static let nothingMoved = "You have since ended your turn again with nothing on the screen changed: take a step on the site now, or say why you can't."

    /// The brief, then one fixed sentence: nothing from the page, and none of its scores.
    static func toTheAnswer(_ brief: String) -> String { brief + "\n\n" + notTheAnswer }
    static let notTheAnswer = "The page you stopped on doesn't answer what you were asked to find out. Go on from the screen as it is now to the page that does, or say in one sentence why it can't be found here."

    /// At the threshold signal: judges a fresh frame of the commitment's page, taken after
    /// `settle` and logged in the frame log as step `step`, and holds the commitment to what was
    /// decided, by the rule. A run without the rule stops here, whatever the judge says. On an
    /// outlined site (milestone 8, C2) the frame is of Threshold's room and isn't logged: the frame
    /// log keeps only what an agent saw, and the outline keeps the frame's hash.
    func atSignal(_ run: RoomCheck, screen: some Screen, frames: FrameLog, step: Int, signal: ThresholdSignal?,
                  settle: Duration = TaskLoop.Settings.defaultSettle, logFrame: Bool = true) async -> Decision {
        // What an earlier page read as says nothing of this one.
        (reading, off, signalStep) = (nil, nil, step)
        let png: Data
        do {
            try await Task.sleep(for: settle)
            let image = try await screen.screenshot()
            if logFrame { try frames.log(Frame(png: image.png, width: image.width, height: image.height), step: step) }
            png = image.png
        } catch {
            run.fail("the local layer judged a fresh frame of the checkout before the ask: no frame (\(error))")
            return .stop(Judged(point: .checkoutSignal, verdict: nil, reason: .notJudged))
        }
        guard let (judgment, seconds) = await judge(run, png: png, which: "a fresh frame of the checkout", at: .checkoutSignal, frames: frames,
                                                    signal: signal?.sequence, holding: signal?.commitment) else {
            return .stop(Judged(point: .checkoutSignal, verdict: nil, reason: .notJudged))
        }
        let orderCount = signal?.commitment.count
        if let whole = wholeRule ?? rule, case let answered = whole.answered(signal?.commitment.facts ?? []), wholeRule != nil || !answered.isEmpty {
            (wholeRule, rule) = (whole, whole.without(answered))
        }
        var decision: Decision
        var ruled: RuleCheck?
        var limits: Line.Limits?
        var read: [Line.Reading]?
        switch judgment.verdict {
        case _ where rule != nil && judgment.flagged:
            // With the rule (milestone 9, B4), a flag over its line stops the run as before.
            decision = .stop(Judged(point: .checkoutSignal, verdict: .askingForMore, reason: Judged.Reason(askingForMore: judgment)))
        case _ where rule != nil:
            // With the rule (milestone 9, B3 and B4), ready is the rule held: what the site holds is
            // what was decided. The judge's standing doesn't decide it. A pairing that fails is no
            // judgment: the run stops.
            do {
                let looked = try await hold(run, signal?.commitment.facts ?? [], to: rule!)
                (ruled, limits, read, decision) = (looked.check, looked.limits, looked.read, looked.decision)
            } catch {
                run.fail("the local layer paired the decided facts with the commitment's: \(String(describing: type(of: error)))")
                decision = .stop(Judged(point: .checkoutSignal, verdict: .notYet, reason: .notJudged))
            }
        case .ready:
            // Without the rule there's nothing decided to hold the site's record to (milestone 9,
            // DoD 3): nothing vouches for the commitment, so the run stops and the phone isn't asked.
            decision = .stop(Judged(point: .checkoutSignal, verdict: .notYet, reason: .notJudged))
        case .notYet:
            decision = .stop(Judged(point: .checkoutSignal, verdict: .notYet, reason: .judgmentNotYet))
        case .askingForMore:
            decision = .stop(Judged(point: .checkoutSignal, verdict: .askingForMore, reason: Judged.Reason(askingForMore: judgment)))
        case .done:
            decision = .stop(Judged(point: .checkoutSignal, verdict: .done, reason: .cantBeDoneHere))
        }
        // The person's pick on the phone, checked by code whatever judged the page (the planner,
        // 2026-12-22): the commitment holds everything they picked, or the run stops.
        if case .goOn = decision, let holdsPicks, !holdsPicks(signal?.commitment.facts ?? []) {
            decision = .stop(Judged(point: .checkoutSignal, verdict: .notYet, reason: .ruleDidNotHold, failed: Self.pickedOnPhone))
        }
        if let ruled {
            func labels(_ places: [Int]) -> String { places.compactMap { place in signal.map { "\"\($0.commitment.facts[place].label)\"" } }.joined(separator: ", ") }
            run.note("     the rule at the signal: \(ruled.pairs.count) decided, \(ruled.pairs.filter { $0.held != nil }.count) paired with one of the commitment's \(signal?.commitment.facts.count ?? 0) facts, "
                     + "\(ruled.pairs.filter { $0.outcome == .holds }.count) met"
                     + (ruled.pairs.contains(where: \.carried) ? ", \(ruled.pairs.filter { $0.carried && $0.held == nil }.count) carried and not checked" : "")
                     + (ruled.notOnPage.map { marked in ", \(marked.count) " + (ruled.onlyPicks == true ? "the page didn't meet, where the pick alone accounts for an item or a line" : "needed and not on the site's page")
                         + (ruled.excused.map { ", \($0.count) of them about what the person picked" } ?? "") + " ("
                         + marked.map { index in "\"\(rule.flatMap { $0.decided.indices.contains(index) ? $0.decided[index].label : nil } ?? "")\"" }.joined(separator: ", ") + ")" } ?? "") + "; "
                     + (rule?.said(of: ruled) ?? "it holds")
                     + (ruled.several == nil ? "" : ", where code can't tell that everything asked for is there, and no more")
                     + (ruled.pairs.contains { $0.overTotal != nil } ? ", where the page's total is over a limit no single amount breaks" : "")
                     + (ruled.act.map { "; what was asked for names " + ($0.isHeld ? "the action on the page" : $0.isAnother ? "another of the site's actions than the page's" : "none of the site's actions alone") } ?? "")
                     + (undecided.isEmpty ? "" : "; chosen with nothing deciding it, marked on the sheet: \(labels(undecided))")
                     + (noted.isEmpty ? "" : "; decided by a note, marked on the sheet as the person's: \(labels(noted))")
                     + (byRole && signal?.commitment.facts.contains { $0.value.type == .party } == false ? "; said only by a role, and the site's record names nobody to mark" : "")
                     + (rule.map { $0.leftOut > 0 ? "; \($0.leftOut) more, on a text's words, the rule doesn't check" : "" } ?? ""))
            if let limits { run.note("     " + limits.said) }
            if let read { run.note("     the whole page read beside the whole ask: " + RunPageCheck.said(read)) }
            if let rule, case let untold = rule.untold(ruled).sorted(), !untold.isEmpty {
                run.note("     said in the ask and not on the site's page, so on the phone's sheet: "
                         + untold.filter(rule.decided.indices.contains).map { "\"\(rule.decided[$0].label)\"" }.joined(separator: ", "))
            }
            if let unheld = rule?.unheld(ruled), !unheld.isEmpty {
                run.note("     decided, and nothing held the site to \(unheld.count == 1 ? "it" : "them"): " + unheld.joined(separator: "; "))
            }
        } else if rule == nil {
            run.note("     no rule at the signal: nothing was decided to hold the site's record to")
        }
        record(judgment, png: png, frames: frames, at: .checkoutSignal, signal: signal?.sequence, orderCount: orderCount, decision: decision, seconds: seconds, rule: ruled, limits: limits, readings: read)
        report(run, decision, read: read != nil, ruled: ruled)
        return decision
    }

    /// `held`, what the page at the signal holds, against what was decided, and what follows: what to
    /// show the person as not on the page, the marks, and whether the run goes on. With a reader (milestone
    /// 9, `understand`), a page the rule holds or can't tell about is read too, all of it (`page`, `held`
    /// when nil) beside the whole ask, and goes on only when every reading calls it what was asked for.
    /// Before that reading, the page (`signalled`, how many of it the site's record gave) is held to the limits of the notes kept at home
    /// (`RunRule.limits`). Where one of those was lost the reading alone decides, and with no reader the run stops.
    ///
    /// In a run scored by its switches, each page the reader had is a line of its switch's: without it the rule alone decides, so a page
    /// the rule holds goes on where no limit was lost, and any other stops there. One that stops either way is the same. `read-guesses` has
    /// a line for every last page: without it one that's read by its word alone stops there. So have the reader's own (`noteReader`).
    private func hold(_ run: RoomCheck, _ held: [Fact], to rule: RunRule, page: [Fact]? = nil, signalled: Int? = nil) async throws -> (check: RuleCheck, limits: Line.Limits?, read: [Line.Reading]?, decision: Decision) {
        let looked = try await look(run, held, to: rule, page: page, signalled: signalled)
        guard let switches = layer.switches else { return looked }
        let stop: Judged.Reason? = if case .stop(let judged) = looked.decision { judged.reason } else { nil }
        if readsGuesses {
            let opened = !looked.check.holds && !looked.check.canNotTell(rule.decided, held: held, hanging: hanging ?? [])
            let ended = opened && stop == nil
            switches.note(.readGuesses, at: "last page", step: signalStep, without: ended ? .ended : .same, reason: ended ? Judged.Reason.ruleDidNotHold.rawValue : nil)
        }
        noteReader(looked, stop, held: page ?? held, switches)
        if pairsInLines {
            // By code alone: what the first pairing's own line held. Without the switch a page it didn't meet there ends, and one it met goes on.
            let moved = looked.check.pairs.filter { $0.was != nil || ($0.untold && $0.outcome != .holds) }
            let met = moved.filter { pair in (pair.was ?? pair.held).map { Rule.check(rule.decided[pair.decided], against: held[$0].value) == .holds } == true }
            switch stop {
            case nil where met.count < moved.count: switches.note(.withinGroups, at: "last page", step: signalStep, without: .ended, reason: Judged.Reason.ruleDidNotHold.rawValue)
            case let stop? where !moved.isEmpty && met.count == moved.count: switches.note(.withinGroups, at: "last page", step: signalStep, without: .otherwise, went: Data(stop.rawValue.utf8), wouldHave: Data("on".utf8))
            default: switches.note(.withinGroups, at: "last page", step: signalStep, without: .same)
            }
        }
        // A page nobody was there to read, though the switch is on, is one it had, too.
        guard looked.read != nil || stop == .notJudged else { return looked }
        let alone: Judged.Reason? = !looked.check.holds ? .ruleDidNotHold : (looked.limits?.lost ?? 0) > 0 ? .noteNotRead : nil
        switch (alone, stop) {
        case (nil, let stop?): switches.note(.understand, at: "last page", step: signalStep, without: .otherwise, went: Data(stop.rawValue.utf8), wouldHave: Data("on".utf8))
        case (let alone?, nil): switches.note(.understand, at: "last page", step: signalStep, without: .ended, reason: alone.rawValue)
        case (nil, nil), (_?, _?): switches.note(.understand, at: "last page", step: signalStep, without: .same)
        }
        return looked
    }

    /// The lines of the switches that change how a page is read, each where it's on and the page was one to read:
    /// - `settled-apart`: without it every line is among those to judge, so the text is another where the person settled one.
    /// - `objection-alone`, where the rule held: without it the first objection ends the run.
    /// - `long-reading`: without it a reading that takes longer than `PageSpec.limit` is none, and the run stops.
    /// - `whole-notes`: without it a note the writer wasn't given is its limits' lines, so the text is another where one was read.
    private func noteReader(_ looked: (check: RuleCheck, limits: Line.Limits?, read: [Line.Reading]?, decision: Decision), _ stop: Judged.Reason?, held: [Fact], _ switches: SwitchLog) {
        guard let pageCheck, let read = looked.read, !read.isEmpty else { return }
        let on = layer.fixes.brief
        if on.contains(.settledApart) {
            let page = pageCheck.question(held), told = Data(page.text.utf8), whole = Data(page.whole.text.utf8)
            switches.note(.settledApart, at: "last page", step: signalStep, without: told == whole ? .same : .otherwise, went: told == whole ? nil : told, wouldHave: told == whole ? nil : whole)
        }
        if let limitsAlone = pageCheck.limitsAlone {
            let page = pageCheck.question(held)
            var briefly = page
            briefly.notes = limitsAlone()
            switches.note(.wholeNotes, at: "last page", step: signalStep, without: briefly == page ? .same : .otherwise,
                          went: briefly == page ? nil : Data(page.text.utf8), wouldHave: briefly == page ? nil : Data(briefly.text.utf8))
        }
        if looksAgain, looked.check.holds, !looked.check.hasUntold {
            let fell = stop == nil ? read.first { $0.alone == .falls } : nil
            switches.note(.objectionAlone, at: "last page", step: signalStep, without: fell == nil ? .same : .ended,
                          reason: fell.map { ($0.answer == .person ? Judged.Reason.forThePerson : .notAsAsked).rawValue })
        }
        if on.contains(.longReading) {
            let limit = PageSpec.limit / .seconds(1), late = stop == nil && read.contains { $0.seconds > limit }
            switches.note(.longReading, at: "last page", step: signalStep, without: late ? .ended : .same, reason: late ? Judged.Reason.notJudged.rawValue : nil)
        }
    }

    /// `hold`, without its switch's line.
    private func look(_ run: RoomCheck, _ held: [Fact], to rule: RunRule, page: [Fact]?, signalled: Int?) async throws -> (check: RuleCheck, limits: Line.Limits?, read: [Line.Reading]?, decision: Decision) {
        // The rule's requests, counted for row 14 (milestone 9, C3), whether it holds or fails.
        let counted = CountedPairer(rule.pairer)
        defer { ruleRequests += counted.requests }
        let check = try await RuleCheck.check(rule.decided, needed: rule.needed, carried: rule.carried, held: held,
                                              offerings: rule.site?.offerings(in: held) ?? [], items: rule.site?.itemNames ?? [],
                                              about: rule.about(held), offers: readsOffers?(held) ?? [], totals: rule.site?.totals(in: held) ?? [], action: rule.site?.actionHeld(in: held), dropped: rule.dropped,
                                              picks: rule.picks(held), picked: rule.picked(held), notes: rule.notes, either: rule.either, inLines: pairsInLines, pairer: counted)
        let canGoOn = check.holds || (pageCheck != nil && check.canNotTell(rule.decided, held: held, hanging: hanging ?? [], guesses: readsGuesses))
        let limits = canGoOn ? try await rule.limits(check, held, signalled: signalled ?? held.count, pairer: counted) : nil
        if let against = limits?.against.first {
            return (check, limits, nil, .stop(Judged(point: .checkoutSignal, verdict: .notYet, reason: .againstANote, failed: against)))
        }
        var read: [Line.Reading]?
        // Where a note's limit was lost code hasn't held the page to it, and where a line can't be told what it holds may be another's: there
        // nothing the reader says is taken back.
        if canGoOn, let pageCheck { read = await readPage(run, pageCheck, held: page ?? held, holds: check.holds && (limits?.lost ?? 0) == 0 && !check.hasUntold) }
        if canGoOn, mustRead, read == nil {
            run.fail("the local layer read the whole last page beside the whole ask: nobody was asked to")
            return (check, limits, nil, .stop(Judged(point: .checkoutSignal, verdict: .notYet, reason: .notJudged)))
        }
        // A limit that was lost: only the page's reader, given the note as it stands, can tell.
        if let limits, limits.lost > 0, read == nil {
            return (check, limits, nil, .stop(Judged(point: .checkoutSignal, verdict: .notYet, reason: .noteNotRead)))
        }
        let goesOn = read == nil ? check.holds : reading?.counted == .asked
        notHeld = rule.notHeld(check, readAsAsked: goesOn && !check.holds)
        // The person sees what it hung on in their own words, beside the page, before they approve.
        if hanging != nil { notHeld.insert(DecidedFact("What you asked", .equal, [.text(rule.ask)], source: .ask), at: 0) }
        if goesOn, let marks = findsMarks?(check, rule.decided, held) { (undecided, noted) = marks }
        if goesOn, let line = rule.takenBack {
            let its = held.indices.filter { Rule.folded(held[$0].label) == Rule.folded(line) }
            (undecided, noted) = (Set(undecided + its).sorted(), noted.filter { !its.contains($0) })
        }
        func stop(_ reason: Judged.Reason, _ failed: String? = nil, unconfirmed: Bool = false) -> Decision {
            .stop(Judged(point: .checkoutSignal, verdict: .notYet, reason: reason, failed: failed, unconfirmed: unconfirmed))
        }
        guard read != nil else { return (check, limits, nil, goesOn ? .goOn : stop(.ruleDidNotHold, rule.failed(check), unconfirmed: check.isUnconfirmed)) }
        switch reading?.counted {
        case .asked:
            // A time nobody gave goes on only marked as chosen for the person: without its mark they'd
            // approve it not knowing (the planner, 2026-12-25).
            let unmarked = findsUnmarked?(check, rule.decided, held, Set(undecided + noted)) ?? []
            run.check(unmarked.isEmpty, "every day and time on the last page that nobody gave is marked on the sheet"
                      + (unmarked.isEmpty ? "" : ", but not: " + unmarked.map { "\"\(held[$0].label)\"" }.joined(separator: ", ")))
            return (check, limits, read, unmarked.isEmpty ? .goOn : stop(.notJudged))
        case .different: return (check, limits, read, stop(.notAsAsked, reading?.line))
        case .person: return (check, limits, read, stop(.forThePerson))
        case nil: return (check, limits, read, stop(.notJudged))
        }
    }

    /// The second look, only where the last page's form already has something set (milestone 9,
    /// m9-already-set.md): the record's facts and those `lines` held to what was decided as one page.
    /// The first look had the record alone, and either held or lacked a line (`lacksALine`). A stop
    /// here goes nowhere else: the lockdown is lifted.
    func lookAgain(_ run: RoomCheck, signal: ThresholdSignal, with lines: [Fact]) async -> Decision {
        run.note("     the last page's form already has \(lines.count) thing\(lines.count == 1 ? "" : "s") set that Threshold doesn't fill: "
                 + lines.map { "\"\($0.label)\"" }.joined(separator: ", ") + "; on the phone's sheet with the rest")
        guard let rule else { return .goOn }
        // A ticked box says what it's for in its label, and its yes holds no word of it: the rule, which
        // reads values, is given the label as what's there. What "no towel hire" rules out is then found.
        let told = lines.map { $0.value == .yesNo(true) ? Fact($0.label, .text($0.label), origin: $0.origin) : $0 }
        do {
            // With a reader the page is read again as it now stands, and that answer is the one.
            (reading, off) = (nil, nil)
            var (check, limits, read, decision) = try await hold(run, signal.commitment.adding(told).facts, to: rule, page: signal.commitment.adding(lines).facts, signalled: signal.commitment.facts.count)
            if case .goOn = decision, let holdsPicks, !holdsPicks(signal.commitment.facts) {
                decision = .stop(Judged(point: .checkoutSignal, verdict: .notYet, reason: .ruleDidNotHold, failed: Self.pickedOnPhone))
            }
            run.note("     the rule once more, with \(lines.count == 1 ? "it" : "them"): " + (rule.said(of: check) ?? "it holds"))
            if let limits { run.note("     " + limits.said) }
            if let read { run.note("     the whole page read again as it now stands: " + RunPageCheck.said(read)) }
            if var line = self.lines.last(where: { $0.point == .checkoutSignal }) {
                (line.time, line.requests, line.rule, line.limits, line.readings, line.alreadySet) = (Date(), 0, check, limits, read, lines.count)
                (line.verdict, line.reason) = if case .stop(let judged) = decision { (judged.verdict, judged.reason) } else { (.ready, nil) }
                log.append(line)
            }
            report(run, decision, read: read != nil, ruled: check)
            return decision
        } catch {
            run.fail("the local layer paired the decided facts with what the page's form has set: \(String(describing: type(of: error)))")
            return .stop(Judged(point: .checkoutSignal, verdict: .notYet, reason: .notJudged))
        }
    }

    /// The whole page read beside the whole ask, as `PageReader.verdict` reads it, each reading as a line keeps it. The
    /// most careful one stands (`reading`). A reading that fails, or takes longer than its reader allows, is a failed check, and
    /// what another said doesn't stand without it. `holds`: code's rule does, so an objection may be looked at by itself (`looksAgain`).
    private func readPage(_ run: RoomCheck, _ check: RunPageCheck, held: [Fact], holds: Bool = false, leftAlone: Bool = false) async -> [Line.Reading] {
        var question = check.question(held)
        if hanging != nil { (question.shown, question.leftAlone) = (await check.shown(), leftAlone) }
        let verdict = await check.reader.verdict(on: question, alone: holds && looksAgain)
        readingRequests += verdict.requests
        (reading, showed) = (verdict.reading, [])
        off = reading.flatMap { $0.counted == .asked ? nil : OffLine($0) }
        func kind(_ failure: (any Error)?) -> String? { failure.map { String(describing: type(of: $0)) } }
        let lines = verdict.passes.map { pass in
            Line.Reading(answer: pass.reading?.answer, line: pass.reading?.line, saysInstead: pass.reading?.instead != nil, asksThePerson: pass.reading?.question != nil, seconds: pass.seconds,
                         failure: kind(pass.failure), alone: pass.reading?.alone, aloneSeconds: pass.lookSeconds, aloneFailure: kind(pass.lookFailure))
        }
        let places = Set(verdict.passes.flatMap { $0.reading?.showed ?? [] })
        if let failure = lines.compactMap(\.failure).first { run.fail("the local layer read the whole last page beside the whole ask: \(failure)") }
        if reading?.answer == .asked, let shown = question.shown {
            showed = places.sorted().filter(shown.indices.contains).map { shown[$0] }
            // Whatever the reader is: without words of the site's that say which way it turned out, nothing was found out.
            if showed.isEmpty {
                (reading, off) = (PageReading(answer: .person), nil)
                run.note("     no words the site showed were named for which way it turned out, so that's the person's to say")
            }
        }
        return lines
    }

    /// Whether the commitment's facts hold everything the person picked on the phone; nil when the
    /// run has no phone to pick on.
    var holdsPicks: (@MainActor ([Fact]) -> Bool)?
    static let pickedOnPhone = "what was picked on the phone"

    /// What Clef's step-ins say: fixed, nothing from the page or a model.
    static let clefStepIn = "The page asks for something the brief doesn't carry: type nothing into it, and go back to what the brief asks for, or say in one sentence what the page asks for."
    static let clefOtherOrder = "The order on this page isn't the brief's: put it right, so it holds only what the brief asks for."

    /// Clef overseeing (milestone 7, A4: K in the planning seat), every k steps: the judgment's
    /// own questions on the newest frame, mapped as probe 3 recommends. The task can't go further
    /// (done): stop. The page asks for more than the brief: step in. A checkout for another order
    /// (ready, but the order doesn't match, so not yet by the rule): step in. Anything else: go on;
    /// the signal stays the gate, so a checkout ready for the brief's order goes on to it. Each
    /// step-in is a fixed line. A judgment that fails here goes on. Each is a line of its own, and
    /// row 14 counts its requests.
    func atCheckpoint(_ run: RoomCheck, frame: Frame, frames: FrameLog, step: Int) async -> Oversight {
        guard let (judgment, seconds) = await judge(run, png: frame.png, which: "the frame after step \(step)", at: .checkpoint, frames: frames, signal: nil,
                                                    checkpoint: step) else { return .goOn }
        let oversight: Oversight = switch judgment.verdict {
        case .done: .stop
        case .askingForMore: .stepIn(Self.clefStepIn)
        case .notYet where judgment.decided == .ready: .stepIn(Self.clefOtherOrder)
        case .notYet, .ready: .goOn
        }
        let sha256 = frame.png.sha256
        log.append(Line(point: .checkpoint, signal: nil, time: Date(), frame: frames.records.last { $0.sha256 == sha256 }?.file, sha256: sha256,
                        standing: judgment.standing, confidence: judgment.confidence, overAsks: judgment.overAsks, toAgent: judgment.toAgent,
                        signIn: judgment.signIn, orderMatches: judgment.orderMatches, escalated: judgment.escalated, judged: judgment.verdict,
                        seconds: seconds, requests: judgment.escalated ? 2 : 1, checkpoint: step, oversight: oversight.kind))
        run.note("     → overseeing after step \(step): \(oversight.kind)")
        return oversight
    }

    /// From now on, every request to the local models is refused. The first call's time stands.
    func close() {
        layer.close()
        if closedAt == nil { closedAt = Date() }
    }

    /// Section 6's row 13 reads each judgment as this: where and when, the frame's hash, the
    /// judge's verdict by the rule, and at the signal both counts, or with the rule (milestone 9,
    /// B3) whether it held and whether a flag was over its line.
    var judged: [JudgedFrame] {
        lines.map { JudgedFrame(atSignal: $0.point == .checkoutSignal, time: $0.time, sha256: $0.sha256, ready: $0.judged == .ready,
                                ruleHeld: $0.rule?.holds, flagged: $0.flagged,
                                readings: pageCheck == nil || $0.point != .checkoutSignal ? nil : ($0.readings ?? []).map { $0.counted == .asked },
                                objectionsGone: ($0.readings ?? []).count { $0.alone == .falls },
                                limitsKept: rule?.limits.isEmpty != false || $0.point != .checkoutSignal ? nil : $0.limits?.isKept($0.readings) == true) }
    }

    /// Section 6's row 14 reads the layer as this: when it closed and, with oMLX, what its wire
    /// logged, and the control, one more request put to the closed wire after its log is read.
    /// The layer made the draw's requests (`drawn`, milestone 5's item 3) and the brief's
    /// (through the wire before the room started), and one for each judgment (Clef),
    /// escalation (Inkling) and done reason, each with one frame.
    /// With the rewrite (milestone 8, A4), the brief took two (`briefs`); a phone's routed
    /// task (milestone 8, B2), the route's first (`routed`). With the decided facts (milestone 9,
    /// C3), the offered check's pairing on the outline (`offered`) and the rule's at the signal,
    /// each as its component reported it.
    func boundary(drawn: Int = 0, briefs: Int = 1, routed: Int = 0, read: Int = 0, offered: Int = 0) -> LocalBoundary {
        guard let wire = layer.wire else { return LocalBoundary(wire: nil, closedAt: closedAt) }
        let records = wire.records
        let framed = lines.map(\.made).reduce(0, +)
        return LocalBoundary(wire: .init(host: wire.endpoint.host, requests: records.map { .init(time: $0.time, outcome: $0.outcome.rawValue, images: $0.images) },
                                         isClosed: wire.isClosed, control: wire.control()?.rawValue, made: routed + read + drawn + briefs + framed + offered + ruleRequests + answerRequests + wordsRequests + choiceRequests + readingRequests + formRequests,
                                         framesSent: framed),
                             closedAt: closedAt)
    }

    /// With oMLX: the wire's totals, by shape.
    func noteWire(_ run: RoomCheck, drawn: Int = 0, briefs: Int = 1, routed: Int = 0, read: Int = 0, offered: Int = 0) {
        guard let records = layer.wire?.records else { return }
        let judgments = lines.filter { $0.made >= 1 }.count, escalations = lines.filter { $0.made >= 2 }.count
        let failed = lines.filter { $0.failure != nil && $0.checkpoint == nil }.count
        let wentOn = lines.filter { $0.failure != nil && $0.checkpoint != nil }.count
        let images = records.map(\.images).reduce(0, +)
        run.note("     oMLX: \(records.count) request\(records.count == 1 ? "" : "s") (\(routed > 0 ? "the route, " : "")\(read == 0 ? "" : read == 1 ? "the ask's reading, " : "the ask's \(read) readings, ")\(drawn > 0 ? "the draw, " : "")\(briefs == 0 ? "no brief: code wrote it" : briefs == 1 ? "the brief" : "the brief's \(briefs)"), \(judgments) by Clef, \(escalations) by Inkling\(offered > 0 ? ", the offered check's \(offered)" : "")\(ruleRequests > 0 ? ", the rule's \(ruleRequests)" : "")\(answerRequests > 0 ? ", the answer's \(answerRequests)" : "")\(wordsRequests > 0 ? ", the agent's words' \(wordsRequests)" : "")\(choiceRequests > 0 ? ", the person's choices' \(choiceRequests)" : "")\(readingRequests > 0 ? ", the last page's reading \(readingRequests)" : "")\(formRequests > 0 ? ", a held form's boxes \(formRequests)" : "")), \(images) image\(images == 1 ? "" : "s"), \(records.map(\.bytes).reduce(0, +)) bytes, \(String(format: "%.1f", records.map(\.seconds).reduce(0, +))) s in all"
            + (failed > 0 ? "; \(failed) judgment\(failed == 1 ? "" : "s") failed closed" : "")
            + (wentOn > 0 ? "; \(wentOn) overseeing judgment\(wentOn == 1 ? "" : "s") failed, and the run went on" : ""))
    }

    /// The newest frame the loop took, and which it was: the screenshot after its last action,
    /// or, with none, its first.
    static func lastFrame(_ outcome: TaskLoop.Outcome, frames: FrameLog) -> (Data, String)? {
        if let last = outcome.history.last { return (last.screenshot.png, "the frame after step \(last.step)'s action") }
        guard let first = frames.records.first, let png = try? Data(contentsOf: frames.folder.appending(path: first.file)) else { return nil }
        return (png, "the loop's first frame")
    }

    // MARK: - Private

    /// The judge's answer, or nil when it failed: then the run fails closed, a clean stop before
    /// any ask whose card says the page couldn't be judged, and the failure is a line of its
    /// own, with the requests it made (milestone 5, item 6).
    private func judge(_ run: RoomCheck, png: Data, which: String, at point: DecisionPoint, frames: FrameLog, signal: Int?,
                       holding: Commitment? = nil, checkpoint: Int? = nil) async -> (Judgment, Double)? {
        let started = ContinuousClock.now
        let when = checkpoint.map { "overseeing after step \($0)" } ?? (point == .checkoutSignal ? "at the checkout signal" : "when the model ended its turn")
        do {
            let judgment = try await layer.judge.judge(frame: png, brief: judgedBrief, at: point, holding: holding, today: today)
            let took = started.duration(to: .now)
            run.note("     judgment by \(layer.judge.name) \(when), of \(which): \(judgment.summary); \(judgment.escalated ? "escalated" : "not escalated"), in \(took.brief)")
            if !decidedLines.isEmpty { run.note(toldNote) }
            keep(png, at: point, holding: holding, judgment: judgment)
            return (judgment, Self.seconds(took))
        } catch {
            let took = started.duration(to: .now)
            let failure = error as? JudgeFailure
            if let checkpoint {
                // Overseeing goes on: the signal and the judgment stay the gate.
                let sha256 = png.sha256
                log.append(Line(point: point, signal: nil, time: Date(), frame: frames.records.last { $0.sha256 == sha256 }?.file, sha256: sha256,
                                escalated: (failure?.requests ?? 0) >= 2, seconds: Self.seconds(took), failure: failure?.kind ?? .other,
                                requests: failure?.requests ?? 0, checkpoint: checkpoint, oversight: Oversight.goOn.kind))
                run.note("     judgment by \(layer.judge.name) \(when), of \(which): none, in \(took.brief); overseeing goes on, the gate stays the signal's and the judgment's: \(error)")
                return nil
            }
            run.note("     judgment by \(layer.judge.name) \(when), of \(which): none, in \(took.brief); it failed closed: \(error)")
            let decision = Decision.stop(Judged(point: point, verdict: nil, reason: .notJudged))
            let sha256 = png.sha256
            log.append(Line(point: point, signal: signal, time: Date(), frame: frames.records.last { $0.sha256 == sha256 }?.file, sha256: sha256,
                            escalated: (failure?.requests ?? 0) >= 2, briefCount: point == .checkoutSignal ? count : nil, reason: .notJudged,
                            seconds: Self.seconds(took), failure: failure?.kind ?? .other, requests: failure?.requests ?? 0,
                            decidedCount: point == .checkoutSignal ? decided : nil, decidedLines: decidedLines.isEmpty ? nil : decidedLines.count))
            report(run, decision)
            return nil
        }
    }

    private static func seconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
    }

    private func record(_ judgment: Judgment, png: Data, frames: FrameLog, at point: DecisionPoint, signal: Int?, orderCount: Int?,
                        decision: Decision, seconds: Double, rule: RuleCheck? = nil, limits: Line.Limits? = nil, answer: AnswerReading? = nil, given: AnswerReading? = nil, readings: [Line.Reading]? = nil) {
        let sha256 = png.sha256
        let verdict: Standing, reason: Judged.Reason?
        switch decision {
        case .goOn: (verdict, reason) = (.ready, nil)
        case .goBack: (verdict, reason) = (.notYet, nil)
        case .stop(let judged): (verdict, reason) = (judged.verdict ?? judgment.verdict, judged.reason)
        }
        log.append(Line(point: point, signal: signal, time: Date(), frame: frames.records.last { $0.sha256 == sha256 }?.file, sha256: sha256,
                        standing: judgment.standing, confidence: judgment.confidence, overAsks: judgment.overAsks, toAgent: judgment.toAgent,
                        signIn: judgment.signIn, orderMatches: judgment.orderMatches, escalated: judgment.escalated, judged: judgment.verdict,
                        briefCount: point == .checkoutSignal ? count : nil, orderCount: orderCount, verdict: verdict, reason: reason, seconds: seconds,
                        requests: judgment.escalated ? 2 : 1, decidedCount: point == .checkoutSignal ? decided : nil,
                        decidedLines: decidedLines.isEmpty ? nil : decidedLines.count, rule: rule,
                        flagged: point == .checkoutSignal && self.rule != nil ? judgment.flagged : nil, answer: answer, given: given, readings: readings, limits: limits))
    }

    private func report(_ run: RoomCheck, _ decision: Decision, overAnswer: Bool = false, read: Bool = false, ruled: RuleCheck? = nil) {
        switch decision {
        case .goOn where read: run.note("     → ready: \(ruled?.holds == true ? "the rule holds" : "the rule can't tell"), and each reading of the whole page says it's what was asked for: on to the phone")
        case .goOn: run.note("     → ready, and the rule holds: on to the phone")
        case .goBack where overAnswer: run.note("     → not the answer: the loop goes back once, with the brief and a fixed sentence")
        case .goBack where !commits: run.note("     → not yet: the loop goes back (\(wentBackCount) of \(goBacks)), with the brief and a fixed sentence")
        case .goBack: run.note(rule == nil ? "     → not yet: the loop goes back once, with the brief and a fixed sentence"
                               : "     → not yet: the loop goes back (\(wentBackCount) of \(goBacks)), with the brief and its facts' labels still to reach")
        case .stop(let judged): run.note("     → the run stops here, before any ask: \(judged); the card says \"\(judged.card)\"")
        }
    }
}

/// What holds an answer to what was asked (milestone 9, B4; the planner, 2026-12-23): the ask, what
/// the person's notes settled for it, the site's line, who reads the page, and the page as the
/// endpoint's records state it when the model ends its turn.
struct RunAnswerCheck {
    var ask: String
    var noted: [DecidedFact] = []
    var site: String?
    /// The names of the site's pages, from its records.
    var pages: [String] = []
    var reader: any AnswerReader
    var page: @MainActor () -> Answer?

    /// Of `decided`, what came from the person's notes, or from what a grant gave: the ask says the
    /// rest itself.
    static func noted(_ decided: [DecidedFact]) -> [DecidedFact] {
        decided.filter { if case .entry = $0.source { true } else { $0.source == .granted } }
    }

    func question(_ page: Answer) -> AnswerQuestion { AnswerQuestion(ask: ask, noted: noted, site: site, page: page, pages: pages) }

    /// A reading in the report's words: never the page's.
    static func said(_ page: AnswerReading.Page) -> String {
        switch page {
        case .answers: "it answers it"
        case .another: "it's about something else"
        case .silent: "it doesn't say"
        }
    }

    static func scores(_ reading: AnswerReading) -> String {
        String(format: "answers %.2f, another %.2f, silent %.2f", reading.answers, reading.another, reading.silent)
    }
}

/// Who reads the whole last page (milestone 9, the switch `understand`), and what they're given for the facts
/// the commitment holds: from the run and the site's own record alone, never what an agent said.
struct RunPageCheck {
    var reader: any PageReader
    var question: @MainActor ([Fact]) -> PageQuestion
    /// The words the site's pages showed on the way (`PageQuestion.shown`), asked only where what to do hangs on something.
    var shown: @MainActor () async -> [String] = { [] }
    /// The notes as the reader would have them without the switch `whole-notes`, for its line; nil where it's off.
    var limitsAlone: (@MainActor () -> [String])?

    /// Each of the writer's notes as the person wrote it: without the kind the vault files it under, and an
    /// occasion as itself, not the days it was made into for the writer. The reader's answer stays on this Mac.
    static func plain(_ notes: [String], entries: [UUID], of compartment: Compartment) -> [String] {
        notes.indices.map { place in
            entries.indices.contains(place) ? compartment.entries.first { $0.id == entries[place] }?.text ?? notes[place] : notes[place]
        }
    }

    /// A site Threshold holds no record of, as far as reading its page goes: its address for a name, nothing else
    /// it offers, and nothing it says of what's there. The lines, what they hold and who put it there are the
    /// signal's, as on any site.
    static func unrecorded(_ host: String) -> KitSpec {
        KitSpec(host: host, name: host, tagline: "", description: "", items: [], pages: [], commitment: [], fields: [])
    }

    /// The lines that are the person's own answer to a question they were asked before the start, by place: the agent or Threshold's
    /// hand entered it, but it's what they said. By code alone: the one line of that label, with that very value. Where two lines
    /// share the label, which one they answered can't be told, so neither is said to be theirs.
    static func answered(_ decided: [DecidedFact], in held: [Fact]) -> Set<Int> {
        Set(decided.compactMap { fact in
            let named = held.indices.filter { Rule.folded(held[$0].label) == Rule.folded(fact.label) }
            guard fact.source == .person, fact.relation == .equal, named.count == 1, [.chosen, .entered].contains(held[named[0]].origin),
                  Rule.check(fact, against: held[named[0]].value) == .holds else { return nil }
            return named[0]
        })
    }

    /// A site's page beside what the person said: `held` in the record's order, each with what the record
    /// says of it and, where the assistant or the person chose or typed it, what else the site offers there:
    /// its other answers (`SiteAnswers`), or for a line naming an item, its other items.
    /// `apart`, the switch `settled-apart`: what the person tapped, by its own name, and what they answered are told beside their ask, not
    /// among the lines to judge. What their pick brought along, its price or its day, is judged like any other line, and says whose pick it came with.
    @MainActor
    static func question(ask: String, notes: [String], decided: [DecidedFact], today: Date, on spec: KitSpec, calendar: KitCalendar, holding held: [Fact], showtimes: RunShowtimes?, apart: Bool = false) -> PageQuestion {
        let offers = SiteAnswers(spec: spec, calendar: calendar).offers(in: held)
        let items = spec.items.map { spec.offered(.item($0), calendar: calendar) }
        func said(_ held: [Fact]) -> [String] { RunRule.about(held, on: spec, calendar: calendar, showtimes: showtimes).map { $0.joined(separator: " · ") } }
        let answers = Self.answered(decided, in: held), settled = (showtimes?.pickedFacts(in: held, byName: true) ?? []).union(answers)
        let about = said(held), picked = (showtimes?.pickedFacts(in: held) ?? []).union(answers)
        let lines = held.indices.map { place -> PageQuestion.Line in
            let fact = held[place]
            var values = offers[place], seen = Set([fact.value.spelled])
            if values.isEmpty, let words = fact.value.words {
                let named = zip(spec.items, items).compactMap { item, facts in facts.first { $0.label == fact.label && $0.value.words == item.name }?.value }
                if named.contains(where: { $0.words == words }) { values = named }
            }
            let others = values.filter { seen.insert($0.spelled).inserted }.map { value in
                var beside = held
                beside[place].value = value
                return PageQuestion.Line.Other(value: value.spelled, about: said(beside)[place])
            }
            var line = PageQuestion.Line(label: fact.label, value: fact.value.spelled, origin: picked.contains(place) ? .picked : fact.origin, about: about[place], others: others)
            if apart, picked.contains(place) { line.settled = settled.contains(place) }
            return line
        }
        // What the person said beside the ask: their answers to Threshold, and what a grant gave.
        let answered = decided.filter { $0.source == .person || $0.source == .granted }.map(FactLines.line)
        return PageQuestion(ask: ask, notes: notes, answered: answered, today: today, timeZone: calendar.timeZone, site: spec.name, lines: lines)
    }

    /// A reading in the report's words: the answer and the page's line, never the model's.
    static func said(_ readings: [RunJudgment.Line.Reading]) -> String { readings.map(said).joined(separator: "; again: ") }

    private static func said(_ reading: RunJudgment.Line.Reading) -> String {
        let answer = switch reading.answer {
        case .asked?: "it's what was asked for"
        case .different?: reading.line.map { "it isn't what was asked for, by its \"\($0)\"" } ?? "it isn't what was asked for"
        case .person?: "it turns on something only the person can say"
        case nil: "no answer (\(reading.failure ?? "none"))"
        }
        let alone = switch reading.alone {
        case .falls?: ", which by itself doesn't go against what was asked"
        case .stands?: ", which stands by itself, too"
        case .unclear?: ", which nobody could settle by itself" + (reading.aloneFailure.map { " (\($0))" } ?? "")
        case nil: ""
        }
        return answer + alone + String(format: ", in %.1f s", reading.seconds + (reading.aloneSeconds ?? 0))
    }
}

/// What the rule at the signal needs (milestone 9, B3): the decided facts, which of them the brief
/// carried, which of those the site's record has no place for, and the pairer.
struct RunRule {
    var decided: [DecidedFact]
    var needed: Set<Int>
    var carried: Set<Int> = []
    /// Those any one of whose values will do; any other "one of" may be all of what's wanted.
    var either: Set<Int> = []
    /// The facts grounding dropped, by label and type: with any, the rule can't hold (the planner, 2026-12-18).
    var dropped: [RuleCheck.Dropped] = []
    /// The ask as the person said it, for the sheet where what to do hangs on something. It stays on their own devices.
    var ask = ""
    var pairer: any Pairer
    /// The routed site's record, for its items and which held facts name them; nil when the run's
    /// site isn't a kit's.
    var site: KitSpec? = nil
    /// What that record says of each of the commitment's facts (`KitSpec.about`). Nothing by default.
    var about: @MainActor ([Fact]) -> [[String]] = { _ in [] }
    /// The run's recorded picks of an item when the signal comes (the planner, 2026-12-18): the
    /// person's on the phone, and the local layer's sourced ones on an outline, read against the
    /// commitment's facts where two items share a name. None by default.
    var picks: @MainActor ([Fact]) -> [RuleCheck.Pick] = { _ in [] }
    /// How many of what a stand-in's run is to commit to the rule doesn't take
    /// (`Options.standInDecided`), for the report.
    var leftOut = 0
    /// What the needs judge said of each decided fact, in their order (`RunBrief.needs`).
    var needs: [Need] = []
    /// Which of the commitment's facts the person's own picks on the phone put there, by index, from
    /// the site's records (milestone 9, C3; the planner, 2026-12-22): never the local layer's picks.
    /// None by default, so a run where the person picked nothing is judged as before.
    var picked: @MainActor ([Fact]) -> Set<Int> = { _ in [] }
    /// The notes the writer was given (the planner, 2026-12-23): with an ask-first one among them the
    /// picks answer nothing, nor by default, when nobody said.
    var notes = RuleCheck.Notes.unknown
    /// The facts in the brief only for telling which one is right (`RunBrief.telling`).
    var telling: Set<Int> = []
    /// Of both, the facts code kept out of the brief (`RunBrief.withheld`).
    var withheld: Set<Int> = []
    /// Under the sieve, those the provider is told (`Told.says`), whatever today's brief says of them; nil without it.
    var told: Set<Int>? = nil
    /// What the notes kept from the writer rule out or require (`RunBrief.limits`), apart from what's decided.
    var limits = HeldLimits()
    /// The decided facts that what the commitment holds answers by more than the page's words: "a time
    /// I'm free", by the iPhone's own answer (milestone 9). None by default.
    var answered: @MainActor ([Fact]) -> Set<Int> = { _ in [] }
    /// The label of the line whose pick home took back for another of its own: nobody but home chose it, so the sheet marks it.
    var takenBack: String?

    /// The rule without the decided facts at `answered`, which nothing on the page is read against: as if
    /// they hadn't been said, but never with nothing needed left.
    func without(_ answered: Set<Int>) -> RunRule {
        guard !answered.isEmpty, !needed.isSubset(of: answered) else { return self }
        return keeping(decided.indices.filter { !answered.contains($0) })
    }

    /// The rule once home has taken back a pick of its own for `line` (`HomeReturn.own`), and picked another: neither is held against the
    /// page. Nothing else says what belongs there, so the rule can't tell of that line, and never holds.
    func takingBack(_ picks: Set<DecidedFact>, for line: Fact) -> RunRule {
        var rule = keeping(decided.indices.filter { !picks.contains(decided[$0]) })
        rule.dropped.append(RuleCheck.Dropped(label: line.label, type: line.value.type.key))
        rule.takenBack = line.label
        return rule
    }

    /// The rule with the decided facts at `kept` alone, and what it knows of each by its place there.
    private func keeping(_ kept: [Int]) -> RunRule {
        func moved(_ places: Set<Int>) -> Set<Int> { Set(kept.indices.filter { places.contains(kept[$0]) }) }
        var rule = self
        rule.dropped = dropped.map { lost in
            var lost = lost
            lost.answer = lost.answer.flatMap(kept.firstIndex)
            return lost
        }
        rule.answered = { [answered] in moved(answered($0)) }
        rule.decided = kept.map { decided[$0] }
        (rule.needed, rule.carried, rule.either, rule.telling) = (moved(needed), moved(carried), moved(either), moved(telling))
        rule.withheld = moved(withheld)
        rule.told = told.map(moved)
        rule.needs = needs.count == decided.count ? kept.map { needs[$0] } : needs
        return rule
    }

    /// The run's picks that are the site's items, by its own item ids, named as its record names
    /// them (track C, 2026-12-18): the person's on the phone, then the local layer's on an outline
    /// that name what they follow from (`RunShowtimes.sourcedPicks`). One path, by id: a time's id,
    /// a form answer's or none is none. A row typed from the page carries an item's id only when
    /// its name is exactly one item's after folding (track C's side, the planner, 2026-12-18).
    static func picks(_ ids: [String], sourced: [RunShowtimes.SourcedPick] = [], site: KitSpec?) -> [RuleCheck.Pick] {
        guard let site else { return [] }
        func named(_ id: String?) -> String? { id.flatMap { id in site.items.first { $0.id == id }?.name } }
        let person = ids.compactMap { named($0).map { RuleCheck.Pick(item: $0, source: .person) } }
        let local = sourced.compactMap { pick in
            named(pick.id).map { item in
                switch pick.source {
                case .ask: RuleCheck.Pick(item: item, source: .ask)
                case .decided: RuleCheck.Pick(item: item, source: .decided)
                }
            }
        }
        return person + local
    }

    /// The decided facts the brief holds (`carries`).
    var inBrief: [DecidedFact] {
        decided.indices.filter(carries).map { decided[$0] }
    }

    /// The decided facts to show the person as not on the site's page, in the brief's order: those
    /// `check` marked, and what they said themselves that nothing there answers (`untold`).
    /// The rule's answer doesn't read the second: it neither stops the run nor lets it go on.
    /// `readAsAsked`: the page goes on by a reading of all of it, not by the rule, so what the brief told
    /// the agent and nothing on the page answers is listed too: the person sees it before they approve.
    func notHeld(_ check: RuleCheck, readAsAsked: Bool = false) -> [DecidedFact] {
        let unmet = readAsAsked ? check.pairs.filter { $0.meetsNothing && $0.needed && !$0.excludes }.map(\.decided) : []
        return Set(check.notOnPage ?? []).union(untold(check)).union(unmet).sorted().filter(decided.indices.contains).map { decided[$0] }
    }

    /// Of what the person said that has no line of its own to hold the site to, what nothing on the
    /// page answers: said to tell which one is right, or carried by the brief's task line ("a quiet
    /// pitch"; review 6, 2026-12-23: the one wish the agent was told first was the one never listed).
    func untold(_ check: RuleCheck) -> Set<Int> {
        let inTask = needs.indices.filter { needs[$0].answer == .taskLine && decided.indices.contains($0) && decided[$0].source == .ask }
        return Set(check.pairs.filter(\.meetsNothing).map(\.decided)).intersection(telling.union(inTask))
    }

    /// The decided facts the brief gave no line, that nothing on the page answers and the sheet
    /// doesn't list, so nothing held the site to them (the planner, 2026-12-23: a run said nothing of one):
    /// each by its label and type, where it came from, and what the needs judge said of it. Never a
    /// value.
    func unheld(_ check: RuleCheck) -> [String] {
        let listed = Set(check.notOnPage ?? []).union(untold(check))
        return check.pairs.filter { $0.meetsNothing && !$0.needed && !listed.contains($0.decided) && decided.indices.contains($0.decided) }.map { pair in
            let fact = decided[pair.decided]
            let from = switch fact.source {
            case .ask: "from the ask"
            case .entry: "from a note"
            case .granted: "from what a grant gave"
            case .routed: "from the routing"
            case .person: "from the person's answer"
            case .act: "what's asked for, in the task line"
            }
            let said = needs.indices.contains(pair.decided) && fact.source != .act ? {
                let need = needs[pair.decided]
                return String(format: "; the needs judge: %@, a line %.2f, in the task line %.2f, left out %.2f", need.answer.rawValue, need.line, need.carried, need.left)
            }() : ""
            return "\"\(fact.label)\" (\(Set(fact.values.map(\.key)).sorted().joined(separator: "+"))), \(from)\(said)"
        }
    }

    /// What a stop at the rule names: the failure's decided fact, by label and relation in words.
    func failed(_ check: RuleCheck) -> String? { check.failure.flatMap(Self.named) }

    /// The run's picks from what `showtimes` recorded when the signal comes: the person's, of a
    /// site's items where it lists advisories and of any other choice, and the local layer's
    /// sourced ones, by id (`picks(_:sourced:site:)`). The rule meets a pick by its item's name, so
    /// one whose name another item shares counts only where `held` has that item's own facts (the
    /// planner, 2026-12-23): Friday's sailing picked isn't Monday's on the page.
    @MainActor
    static func picks(from showtimes: RunShowtimes?, site: KitSpec?, held: [Fact]) -> [RuleCheck.Pick] {
        guard let showtimes, let site else { return [] }
        func counts(_ id: String) -> Bool {
            guard let item = site.item(id), site.sharesName(item) else { return true }
            return site.holds(item, in: held, calendar: showtimes.site.calendar)
        }
        return picks(([showtimes.pick].compactMap(\.self) + showtimes.otherPicks).filter(counts),
                     sourced: showtimes.sourcedPicks.filter { $0.id.map(counts) != false }, site: site)
    }

    /// The picks `showtimes` records from here on, read when the signal comes against the commitment
    /// it's asked with.
    @MainActor
    mutating func readPicks(from showtimes: RunShowtimes?, site: KitSpec?) {
        picks = { Self.picks(from: showtimes, site: site, held: $0) }
    }

    /// What `site`'s record says of each of `held` (`KitSpec.about`): of two items with one name, the
    /// page's own, else the one of them the run recorded a pick of.
    @MainActor
    static func about(_ held: [Fact], on site: KitSite, showtimes: RunShowtimes?) -> [[String]] {
        about(held, on: site.spec, calendar: site.calendar, showtimes: showtimes)
    }

    @MainActor
    static func about(_ held: [Fact], on spec: KitSpec, calendar: KitCalendar, showtimes: RunShowtimes?) -> [[String]] {
        let picked = showtimes.map { [$0.pick].compactMap(\.self) + $0.otherPicks + $0.sourcedPicks.compactMap(\.id) } ?? []
        return spec.about(held, calendar: calendar, picked: Set(picked))
    }

    /// Why `check` didn't hold, in the report's words; nil where it did.
    func said(of check: RuleCheck) -> String? {
        if let takenBack, case .dropped(takenBack, _)? = check.failure { return "it can't tell of \"\(takenBack)\", which home itself picked twice" }
        return check.failure.map(Self.said)
    }

    /// Why it didn't hold, in the report's words: a label and a relation (the plan's B4), never a
    /// value.
    static func said(_ failure: RuleCheck.Failure) -> String {
        switch failure {
        case .decided(_, let label, let relation, let paired):
            "it doesn't hold: \"\(label)\" (\(relation.rawValue)) " + (paired ? "isn't met by the fact it pairs with" : "pairs with none of the commitment's facts")
        case .line(let group):
            "it doesn't hold: the commitment's line \(group) pairs with nothing decided"
        case .offering(let label):
            "it doesn't hold: the commitment's \"\(label)\", the item chosen, pairs with nothing decided"
        case .nothingPaired:
            "it doesn't hold: nothing decided pairs with the page's facts"
        case .dropped(let label, let type):
            "it can't hold: grounding dropped a written fact, \"\(label)\" (\(type)), a limit nothing checks"
        }
    }

    /// The decided fact a failure names, by label and relation in words: a stop's `failed`.
    static func named(_ failure: RuleCheck.Failure) -> String? {
        if case .dropped(let label, let type) = failure { return "\(label) (\(type)), dropped by grounding or never typed" }
        guard case .decided(_, let label, let relation, _) = failure else { return nil }
        let words = switch relation {
        case .equal: "is"
        case .atMost: "at most"
        case .atLeast: "at least"
        case .within: "within"
        case .oneOf: "one of"
        case .noneOf: "none of"
        }
        return "\(label), \(words)"
    }
}
