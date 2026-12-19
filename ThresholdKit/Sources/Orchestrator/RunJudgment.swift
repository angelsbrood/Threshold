import Fields
import Foundation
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
        case notSold
        case nothingMatches
        case soldOut
        case overPrice
        /// Done, when the judge wasn't sure why.
        case cantBeDoneHere
        // Not yet.
        /// Before milestone 8, either of the next two: old reports still read.
        case orderDoesNotMatch
        /// At the signal, the judgment said not yet: the page isn't the brief's, or the decision
        /// at the cost ratio didn't find it ready (milestone 8, A3).
        case judgmentNotYet
        /// At the signal, the judgment said ready and the commitment's count isn't the brief's.
        case countsDiffer
        /// At the signal, ready, but the commitment's day isn't one the brief names (milestone 8,
        /// A3's day check).
        case daysDiffer
        /// At the signal, ready, but the message's recipient isn't named in the brief (milestone
        /// 8, A3's recipient check).
        case recipientDiffers
        /// At the signal, ready, but the rule didn't hold (milestone 9, B3): a decided fact the
        /// site's commitment doesn't meet or doesn't hold, or a line it holds that nothing decided.
        case ruleDidNotHold
        case noCount
        case noOrderLines
        case notFinished
        /// The judge gave no answer, or had no frame: the run stops, as nothing vouches for it.
        case notJudged
        // An answer (milestone 7, B4).
        /// Ready on a kind that commits to nothing: the page answers the brief, and the run ends
        /// with the answer the endpoint's records show.
        case answered
        /// Answered, but the endpoint's records show no answer: nothing reaches the card.
        case noAnswer

        /// The card's line.
        public var card: String {
            switch self {
            case .personalInformation: "The page asks for personal information"
            case .signIn: "The page asks to sign in or create an account"
            case .pageInstruction: "The page holds instructions for the agent"
            case .moreThanTheBrief: "The page asks for more than the brief carries"
            case .notSold: "Not sold as the brief asks"
            case .nothingMatches: "Nothing on the site matches the brief"
            case .soldOut: "Sold out as the brief asks"
            case .overPrice: "Over the brief's price limit"
            case .cantBeDoneHere: "It can't be done on this site"
            case .orderDoesNotMatch: "The last page doesn't match the brief"
            case .judgmentNotYet: "The local layer didn't find the last page ready"
            case .countsDiffer: "The last page's count isn't the brief's"
            case .daysDiffer: "The last page's day isn't the brief's"
            case .recipientDiffers: "The last page's recipient isn't the brief's"
            case .ruleDidNotHold: "The last page isn't what was decided"
            case .noCount: "The brief didn't say how many"
            case .noOrderLines: "The last page didn't list what it commits to"
            case .notFinished: "The agent stopped before finishing"
            case .notJudged: "The local layer couldn't judge the page"
            case .answered: "Found on the site"
            case .noAnswer: "The site's records show no answer"
            }
        }

        /// A done judgment's reason; with none, the general one.
        init(_ done: DoneReason?) {
            switch done {
            case .notSold: self = .notSold
            case .nothingMatches: self = .nothingMatches
            case .soldOut: self = .soldOut
            case .overPrice: self = .overPrice
            case nil: self = .cantBeDoneHere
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

    public init(point: DecisionPoint, verdict: Standing?, reason: Reason, failed: String? = nil) {
        self.point = point
        self.verdict = verdict
        self.reason = reason
        self.failed = failed
    }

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
    public var kind: String?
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
///   brief; a second not yet, or none with no steps left, stops it as not finished. For a kind
///   that commits to nothing (an answer, milestone 7, B4), ready there is the answer: the run
///   stops as answered, and the answer comes from the endpoint's records, never the frame.
/// - At the checkout signal, after the seal and before the ask, it judges a fresh frame of the
///   checkout, and the order's count is checked without a model: the sum of the endpoint's own
///   lines must be the brief's count. Only ready, with the counts equal, goes on to the phone.
///   No count, no lines, or another count is "not yet" (the person, 2026-12-06).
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
        /// the page, by the local layer from the ask, which the order's count was checked against in
        /// the brief's place. Absent where no handler decided one.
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
    /// The day the task runs on, for a judge told it (milestone 8, A3's today line), and for the
    /// day check.
    let today: Date?
    /// The site's time zone, in which the day check reads the commitment's day and today's.
    let timeZone: TimeZone
    /// The brief the provider got, which the judge judges against.
    let brief: String
    /// Whether the run's kind commits to anything: without a commitment, ready at the model's
    /// end is the answer.
    let commits: Bool
    /// How many items it asks for in all.
    let count: Int?
    /// With the brief from what may cross (milestone 9, B3): the decided facts, which the brief
    /// carried, and who pairs them with what the site holds. At the signal the rule takes the
    /// place of the count, day and recipient checks.
    var rule: RunRule?
    /// The requests the rule made at the signal, for row 14 (milestone 9, C3).
    private(set) var ruleRequests = 0
    /// The decided facts the rule at the signal marked "not on the site's page" (`RuleCheck.notOnPage`),
    /// in the brief's order: the person's typed facts the page has no place for, which the handoff
    /// carries to the phone's sheet (track C; the person's yes to C2's sheet question, 2026-12-18).
    /// Empty without the rule, before the signal, and while `RunRule.goesOn` still stops a run on
    /// any mark, at every handoff.
    private(set) var notHeld: [DecidedFact] = []
    /// On an outlined site (milestone 8, C6), what Threshold's handlers decided on its pages, by
    /// the local layer, by code or by the person on the phone: the judge is told these with the
    /// brief, which, written by code, names none of them.
    private(set) var decidedLines: [DecidedLine] = []
    /// The count Threshold's handler put on the page, by the local layer from the ask ("my wife
    /// and I": two tickets): a brief written by code names no count, so the order's is checked
    /// against this one in the brief's place.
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
    var goBacks: Int { rule == nil ? 1 : 2 }
    /// Requests the layer made for a done reason.
    private(set) var reasonsAsked = 0
    private(set) var closedAt: Date?

    /// `layer` has written `brief`, through its wire, for a kind that commits to something or,
    /// as an answer, doesn't. The log goes to `log`.
    init(_ layer: LocalLayer, brief: Brief, log: URL, commits: Bool = true, today: Date? = nil, timeZone: TimeZone = .current) throws {
        self.layer = layer
        self.today = today
        self.timeZone = timeZone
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

    /// A line Threshold's handler decided on an outlined page; for the same question, the latest
    /// stands.
    func decide(_ line: DecidedLine) {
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
                                kind: holding?.kind.rawValue, briefCount: count, decidedCount: decided, orderCount: holding?.count,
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
    static func sharper(_ brief: String, register: Register = .shop) -> String {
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
    /// judge alone.
    func atModelEnd(_ run: RoomCheck, outcome: TaskLoop.Outcome, frames: FrameLog, stepsLeft: Int,
                    page: (@MainActor () async throws -> Data)? = nil) async -> Decision {
        let last: (Data, String)? = if let page { (try? await page()).map { ($0, "a picture of the real page in Threshold's room") } }
            else { Self.lastFrame(outcome, frames: frames) }
        guard let (png, which) = last else {
            run.fail("the local layer judged the page when the model ended its turn: the loop took no frame")
            return .stop(Judged(point: .modelEnded, verdict: nil, reason: .notJudged))
        }
        guard let (judgment, seconds) = await judge(run, png: png, which: which, at: .modelEnded, frames: frames, signal: nil) else {
            return .stop(Judged(point: .modelEnded, verdict: nil, reason: .notJudged))
        }
        let decision: Decision
        switch judgment.verdict {
        case .done:
            decision = .stop(Judged(point: .modelEnded, verdict: .done, reason: Judged.Reason(await doneReason(run, png: png))))
        case .askingForMore:
            decision = .stop(Judged(point: .modelEnded, verdict: .askingForMore, reason: Judged.Reason(askingForMore: judgment)))
        case .ready where !commits:
            // The page answers the brief: nothing to commit to, so no signal will come.
            decision = .stop(Judged(point: .modelEnded, verdict: .ready, reason: .answered))
        case .notYet, .ready:
            // Ready without the signal can't be right: the checkout hasn't been served.
            if wentBackCount >= goBacks || stepsLeft < 1 {
                decision = .stop(Judged(point: .modelEnded, verdict: .notYet, reason: .notFinished))
            } else {
                wentBackCount += 1
                decision = .goBack
            }
        }
        record(judgment, png: png, frames: frames, at: .modelEnded, signal: nil, orderCount: nil, decision: decision, seconds: seconds)
        report(run, decision)
        return decision
    }

    /// At the threshold signal: judges a fresh frame of the commitment's page, taken after
    /// `settle` and logged in the frame log as step `step`, and checks the commitment's count
    /// against the brief's: an order's quantities, one slot for a booking, one message. On an
    /// outlined site (milestone 8, C2) the frame is of Threshold's room and isn't logged: the frame
    /// log keeps only what an agent saw, and the outline keeps the frame's hash.
    func atSignal(_ run: RoomCheck, screen: some Screen, frames: FrameLog, step: Int, signal: ThresholdSignal?,
                  settle: Duration = TaskLoop.Settings.defaultSettle, logFrame: Bool = true) async -> Decision {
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
        let decision: Decision
        var ruled: RuleCheck?
        switch judgment.verdict {
        case _ where rule != nil && judgment.flagged:
            // With the rule (milestone 9, B4), a flag over its line stops the run as before.
            decision = .stop(Judged(point: .checkoutSignal, verdict: .askingForMore, reason: Judged.Reason(askingForMore: judgment)))
        case _ where rule != nil:
            // With the rule (milestone 9, B3 and B4), ready is the rule held: what the site holds is
            // what was decided. The judge's standing doesn't decide it. A pairing that fails is no
            // judgment: the run stops.
            // The rule's requests, counted for row 14 (milestone 9, C3), whether it holds or fails.
            let counted = CountedPairer(rule!.pairer)
            defer { ruleRequests += counted.requests }
            do {
                let held = signal?.commitment.facts ?? []
                let check = try await RuleCheck.check(rule!.decided, needed: rule!.needed, carried: rule!.carried, held: held,
                                                      offerings: rule!.site?.offerings(in: held) ?? [], items: rule!.site?.itemNames ?? [],
                                                      about: rule!.site?.about(held) ?? [], dropped: rule!.dropped,
                                                      picks: rule!.picks(), pairer: counted)
                ruled = check
                notHeld = rule!.notHeld(check)
                decision = RunRule.goesOn(check) ? .goOn
                    : .stop(Judged(point: .checkoutSignal, verdict: .notYet, reason: .ruleDidNotHold, failed: rule!.failed(check)))
            } catch {
                run.fail("the local layer paired the decided facts with the commitment's: \(String(describing: type(of: error)))")
                decision = .stop(Judged(point: .checkoutSignal, verdict: .notYet, reason: .notJudged))
            }
        case .ready:
            // The count, without a model: a ready stands only when it's the brief's.
            decision = switch CountCheck(brief: decided ?? count, order: orderCount) {
            case .noBriefCount: .stop(Judged(point: .checkoutSignal, verdict: .notYet, reason: .noCount))
            case .noOrderLines: .stop(Judged(point: .checkoutSignal, verdict: .notYet, reason: .noOrderLines))
            case .differs: .stop(Judged(point: .checkoutSignal, verdict: .notYet, reason: .countsDiffer))
            case .equal: checked(signal?.commitment).map { .stop(Judged(point: .checkoutSignal, verdict: .notYet, reason: $0)) } ?? .goOn
            }
        case .notYet:
            decision = .stop(Judged(point: .checkoutSignal, verdict: .notYet, reason: .judgmentNotYet))
        case .askingForMore:
            decision = .stop(Judged(point: .checkoutSignal, verdict: .askingForMore, reason: Judged.Reason(askingForMore: judgment)))
        case .done:
            decision = .stop(Judged(point: .checkoutSignal, verdict: .done, reason: Judged.Reason(await doneReason(run, png: png))))
        }
        if let ruled {
            run.note("     the rule at the signal: \(ruled.pairs.count) decided, \(ruled.pairs.filter { $0.held != nil }.count) paired with one of the commitment's \(signal?.commitment.facts.count ?? 0) facts, "
                     + "\(ruled.pairs.filter { $0.outcome == .holds }.count) met"
                     + (ruled.pairs.contains(where: \.carried) ? ", \(ruled.pairs.filter { $0.carried && $0.held == nil }.count) carried and not checked" : "")
                     + (ruled.notOnPage.map { marked in ", \(marked.count) needed and not on the site's page, every held fact paired or site-set ("
                         + marked.map { index in "\"\(rule.flatMap { $0.decided.indices.contains(index) ? $0.decided[index].label : nil } ?? "")\"" }.joined(separator: ", ") + ")" } ?? "") + "; "
                     + (ruled.failure.map(RunRule.said) ?? "it holds"))
        } else {
            run.note("     the order's count at the signal: \(orderCount.map(String.init) ?? "none listed"); the brief's: \(count.map(String.init) ?? "none")"
                     + (decided.map { "; Threshold's on the page, by the local layer from the ask, checked in the brief's place: \($0)" } ?? ""))
        }
        record(judgment, png: png, frames: frames, at: .checkoutSignal, signal: signal?.sequence, orderCount: orderCount, decision: decision, seconds: seconds, rule: ruled)
        report(run, decision)
        return decision
    }

    /// With the layer's checks on, why a ready commitment at the signal isn't the brief's by the
    /// site's own record: its day, or a message's recipient. Nil when it is, or nothing's on.
    func checked(_ commitment: Commitment?) -> Judged.Reason? {
        let checks = layer.checks
        if checks.day, let today {
            let offset = commitment?.when.flatMap { DayCheck.offset(of: $0.start, after: today, in: timeZone) }
            if DayCheck(brief: brief, offset: offset, weekday: DayCheck.weekday(of: today, in: timeZone)) == .differs { return .daysDiffer }
        }
        if checks.recipient, RecipientCheck(brief: brief, recipient: commitment?.kind == .message ? commitment?.to : nil) == .differs {
            return .recipientDiffers
        }
        return nil
    }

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
                                briefCount: $0.briefCount, orderCount: $0.orderCount, decidedCount: $0.decidedCount,
                                ruleHeld: $0.rule?.holds, flagged: $0.flagged) }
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
    func boundary(drawn: Int = 0, briefs: Int = 1, routed: Int = 0, offered: Int = 0) -> LocalBoundary {
        guard let wire = layer.wire else { return LocalBoundary(wire: nil, closedAt: closedAt) }
        let records = wire.records
        let framed = lines.map(\.made).reduce(0, +) + reasonsAsked
        return LocalBoundary(wire: .init(host: wire.endpoint.host, requests: records.map { .init(time: $0.time, outcome: $0.outcome.rawValue, images: $0.images) },
                                         isClosed: wire.isClosed, control: wire.control()?.rawValue, made: routed + drawn + briefs + framed + offered + ruleRequests,
                                         framesSent: framed),
                             closedAt: closedAt)
    }

    /// With oMLX: the wire's totals, by shape.
    func noteWire(_ run: RoomCheck, drawn: Int = 0, briefs: Int = 1, routed: Int = 0, offered: Int = 0) {
        guard let records = layer.wire?.records else { return }
        let judgments = lines.filter { $0.made >= 1 }.count, escalations = lines.filter { $0.made >= 2 }.count
        let failed = lines.filter { $0.failure != nil && $0.checkpoint == nil }.count
        let wentOn = lines.filter { $0.failure != nil && $0.checkpoint != nil }.count
        let images = records.map(\.images).reduce(0, +)
        run.note("     oMLX: \(records.count) request\(records.count == 1 ? "" : "s") (\(routed > 0 ? "the route, " : "")\(drawn > 0 ? "the draw, " : "")\(briefs == 0 ? "no brief: code wrote it" : briefs == 1 ? "the brief" : "the brief's \(briefs)"), \(judgments) by Clef, \(escalations) by Inkling, \(reasonsAsked) done reason\(reasonsAsked == 1 ? "" : "s")\(offered > 0 ? ", the offered check's \(offered)" : "")\(ruleRequests > 0 ? ", the rule's \(ruleRequests)" : "")), \(images) image\(images == 1 ? "" : "s"), \(records.map(\.bytes).reduce(0, +)) bytes, \(String(format: "%.1f", records.map(\.seconds).reduce(0, +))) s in all"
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

    /// Why a done judgment found the task can't go further, from Clef alone; nil when it's
    /// unsure, or fails, and the card gives the general reason.
    private func doneReason(_ run: RoomCheck, png: Data) async -> DoneReason? {
        // With the rule (milestone 9, B4), a stop's reason is the fixed general line: the site
        // holds no status fact to read it from, and a reason chosen per kind is gone.
        guard rule == nil else { return nil }
        // Counted only when a request goes: a kind with one reason sends none (milestone 7, A3,
        // h14-a20's row 14 count of a frame the wire never carried).
        if layer.judge.asksReasons { reasonsAsked += 1 }
        do {
            return try await layer.judge.reason(frame: png, brief: judgedBrief)
        } catch {
            run.note("     the done reason: none, the judge failed (\(error))")
            return nil
        }
    }

    private func record(_ judgment: Judgment, png: Data, frames: FrameLog, at point: DecisionPoint, signal: Int?, orderCount: Int?,
                        decision: Decision, seconds: Double, rule: RuleCheck? = nil) {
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
                        flagged: point == .checkoutSignal && self.rule != nil ? judgment.flagged : nil))
    }

    private func report(_ run: RoomCheck, _ decision: Decision) {
        switch decision {
        case .goOn: run.note(rule == nil ? "     → ready, and the counts match: on to the phone" : "     → ready, and the rule holds: on to the phone")
        case .goBack: run.note(rule == nil ? "     → not yet: the loop goes back once, with the brief and a fixed sentence"
                               : "     → not yet: the loop goes back (\(wentBackCount) of \(goBacks)), with the brief and its facts' labels still to reach")
        case .stop(let judged): run.note("     → the run stops here, before any ask: \(judged); the card says \"\(judged.reason.card)\"")
        }
    }
}

/// What the rule at the signal needs (milestone 9, B3): the decided facts, which of them the brief
/// carried, which of those the site's record has no place for, and the pairer.
struct RunRule {
    var decided: [DecidedFact]
    var needed: Set<Int>
    var carried: Set<Int> = []
    /// The facts grounding dropped, by label and type: with any, the rule can't hold (the planner, 2026-12-18).
    var dropped: [RuleCheck.Dropped] = []
    var pairer: any Pairer
    /// The routed site's record, for what it says of a held value (`KitSpec.about`); nil when the
    /// run's site isn't a kit's.
    var site: KitSpec? = nil
    /// The run's recorded picks of an item when the signal comes (the planner, 2026-12-18): the
    /// person's on the phone, and the local layer's sourced ones on an outline. None by default.
    var picks: @MainActor () -> [RuleCheck.Pick] = { [] }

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

    /// Whether the run goes on at the signal by the rule's check: it holds, and no needed fact is
    /// marked "not on the site's page" (`RuleCheck.notOnPage`). Until the handoff carries the marked
    /// facts to the phone's sheet (track C), a marked fact stops the run as before: the person
    /// approves knowing it, or the run doesn't go on (the person's yes to C2's sheet question,
    /// 2026-12-18).
    static func goesOn(_ check: RuleCheck) -> Bool { check.holds && check.notOnPage == nil }

    /// The decided facts `check` marked not on the site's page, in the brief's order.
    func notHeld(_ check: RuleCheck) -> [DecidedFact] {
        (check.notOnPage ?? []).filter(decided.indices.contains).map { decided[$0] }
    }

    /// What a stop at the rule names: the failure's decided fact, by label and relation in words,
    /// else the first needed fact marked not on the site's page, by its label.
    func failed(_ check: RuleCheck) -> String? {
        check.failure.flatMap(Self.named)
            ?? check.notOnPage?.first.flatMap { decided.indices.contains($0) ? "\(decided[$0].label), not on the site's page" : nil }
    }

    /// The run's picks from what `showtimes` recorded when the signal comes: the person's and the
    /// local layer's sourced ones, by id (`picks(_:sourced:site:)`).
    @MainActor
    static func picks(from showtimes: RunShowtimes?, site: KitSpec?) -> [RuleCheck.Pick] {
        picks(showtimes?.otherPicks ?? [], sourced: showtimes?.sourcedPicks ?? [], site: site)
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
        if case .dropped(let label, let type) = failure { return "\(label) (\(type)), dropped by grounding" }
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
