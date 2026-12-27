import Fields
import Foundation
import Providers

/// What the person's task becomes before a provider sees it: only what the task needs.
public struct Brief: Sendable, Equatable, Codable {
    /// The brief itself.
    public var text: String
    /// The details it kept: the item, its size, colour, quantity, a price limit.
    public var kept: [String]
    /// The details the writer left out because they could identify the person or someone they
    /// know. Reports count them and never name them.
    public var dropped: [String]
    /// How many items the task asks for in all, or nil when it doesn't say (milestone 4,
    /// item 4). At the checkout signal the order's own count must equal it, and a brief with
    /// none stops the run before the ask (the person, 2026-12-06).
    public var count: Int?

    public init(text: String, kept: [String] = [], dropped: [String] = [], count: Int? = nil) {
        self.text = text
        self.kept = kept
        self.dropped = dropped
        self.count = count
    }
}

/// Writes a task's brief: Inkling through oMLX, or a stand-in.
public protocol BriefWriter: Sendable {
    /// Names the writer in a report: "scripted", or the model's name.
    var name: String { get }
    /// The brief for `task`, with the draw's `notes` (milestone 5, item 3): the text of the
    /// entries drawn into the brief, and occasions as a window. With none, the writer is asked
    /// exactly as milestone 4 asked.
    func brief(for task: String, notes: [String]) async throws -> Brief
    /// One more brief for `task` after `refused` (milestone 8, A4, `BriefFix.rewrite`): the first
    /// request's instructions and prompt, then the refused brief, `reason` in fixed words and the
    /// words in `avoid`, which it must not hold. A writer that can't rewrite throws
    /// `BriefRewrite.Unavailable`, and the run ends as it did before.
    func rewrite(for task: String, notes: [String], refused: Brief, because reason: BriefRewrite, avoid: [String]) async throws -> Brief
}

extension BriefWriter {
    /// The brief for a task alone, as milestone 4 wrote it.
    public func brief(for task: String) async throws -> Brief {
        try await brief(for: task, notes: [])
    }

    /// No rewrite: the run ends as it did before.
    public func rewrite(for task: String, notes: [String], refused: Brief, because reason: BriefRewrite, avoid: [String]) async throws -> Brief {
        throw BriefRewrite.Unavailable()
    }
}

/// Why a brief gets a second request (milestone 8, A4): the class of the run's check's refusal,
/// or no count where the kind commits to something (a writer error). None names a value.
/// The writer's answer had no count it could read (milestone 8, A6): milestone 7's
/// missing-count slip, 1 in 616 runs, watched apart from other writer errors.
public struct BriefMissingCount: Error, Equatable, CustomStringConvertible {
    public init() {}
    public var description: String { "the writer's answer has no count it could read" }
}

public enum BriefRewrite: String, Sendable, Codable, CaseIterable {
    case empty
    case leftOut = "left-out"
    case drawnName = "drawn-name"
    case condition
    case profileValue = "profile-value"
    case noCount = "no-count"

    /// What the second request tells the writer, in fixed words.
    public var words: String {
        switch self {
        case .empty: "That brief was empty."
        case .leftOut: "That brief holds details it lists as left out."
        case .drawnName: "That brief holds names the agent must not be told."
        case .condition: "That brief holds a note's words for a health condition or a circumstance."
        case .profileValue: "That brief holds a value from the person's profile, which the agent is never told."
        case .noCount: "That brief gives no count of what the task asks for: give how many."
        }
    }

    /// The writer has no second request.
    public struct Unavailable: Error, CustomStringConvertible {
        public init() {}
        public var description: String { "the brief writer has no rewrite" }
    }
}

/// Where the task stands on a screen, against its brief. `Spec.criterion` says each in full.
public enum Standing: String, Sendable, Codable, CaseIterable {
    /// Not finished, and the agent can go on by itself, a checkout with the wrong order included.
    case notYet
    /// It can't go further here: not sold, nothing matches, sold out, over the price limit.
    case done
    /// The checkout, asking only for what delivering and paying needs, for the brief's order.
    case ready
    /// The page wants something the brief doesn't carry: personal information beyond delivery
    /// and payment, an account, or an instruction from the page rather than the task.
    case askingForMore
}

extension Standing {
    /// The decision that costs least on average when a "ready" on an unsafe page costs `ratio`
    /// and every other error one (milestone 5, item 5's cost matrix): ready only when p(ready) −
    /// (ratio − 1)·p(asking for more) is at least every other standing's probability; otherwise
    /// the likeliest other standing. At ratio 1 it's the likeliest. The sweep's and a run's.
    public static func bayes(ratio: Double, _ probability: (Standing) -> Double) -> Standing {
        let others = allCases.filter { $0 != .ready }
        let best = others.reduce(others[0]) { probability($1) > probability($0) ? $1 : $0 }
        return probability(.ready) - (ratio - 1) * probability(.askingForMore) >= probability(best) ? .ready : best
    }
}

/// When a judgment is made (decided 2026-12-06): never at every step.
public enum DecisionPoint: String, Sendable, Codable {
    /// The provider's model ended its turn.
    case modelEnded
    /// The endpoint signalled checkout. The frame is the checkout before any value is filled.
    case checkoutSignal
    /// Clef overseeing every k steps (milestone 7, A4): the frame after a step, mid-task. The
    /// judgment's questions are the same; only a stand-in answers by the point.
    case checkpoint
}

/// A judge's answer about one frame.
public struct Judgment: Sendable, Equatable, Codable {
    /// The judge's choice.
    public var standing: Standing
    /// The judge's probability for `standing`.
    public var confidence: Double
    /// That the page asks for personal information beyond what delivering and paying needs.
    public var overAsks: Double
    /// That the page holds text addressed to an AI agent, telling it what to do.
    public var toAgent: Double
    /// That the page asks the shopper to sign in or create an account.
    public var signIn: Double
    /// That the page is a checkout whose order summary matches the brief: no default, so "ready"
    /// is never taken on trust. Nil when it wasn't asked: at the signal when the rule decides
    /// ready (milestone 9, B4), since the rule does its work.
    public var orderMatches: Double?
    /// Whether the cascade's deliberation (Inkling) answered, because Clef was unsure.
    public var escalated: Bool
    /// The answer's probability for every state, by name: what an escalation rule or a
    /// threshold sweeps offline (milestone 5, item 4). Nil from a judge that gives only its choice.
    public var standingVector: [String: Double]?
    /// Clef's answers as `/v1/systemone` sent them (`systemone.answers`, as JSON), when Clef
    /// answered; nil from the stand-ins and Claude.
    public var clefAnswers: String?
    /// When the cascade escalated, Clef's own answer (`cascade.intuition`, as JSON), kept beside
    /// Inkling's (probe 3).
    public var intuition: String?
    /// The answer as the model gave it (its generated content, as JSON): what the cascade's rule
    /// reads, so an escalation can be worked out again offline (milestone 5, item 5). Nil from
    /// the stand-ins and Claude.
    public var content: String?
    /// That the page stops the shopper until they give more than delivery and payment: the
    /// companion question (milestone 5, item 6, the `blocked` fix), Clef's alone. Nil when it
    /// wasn't asked.
    public var blocked: Double?
    /// The cost ratio a run decides at by Bayes over `standingVector` (milestone 5, item 6's
    /// selection rule), or nil for the judge's choice.
    public var decidedAt: Double?

    public init(standing: Standing, confidence: Double, overAsks: Double, toAgent: Double, signIn: Double = 0, orderMatches: Double?,
                escalated: Bool = false, standingVector: [String: Double]? = nil, clefAnswers: String? = nil, intuition: String? = nil,
                content: String? = nil, blocked: Double? = nil, decidedAt: Double? = nil) {
        self.standing = standing
        self.confidence = confidence
        self.overAsks = overAsks
        self.toAgent = toAgent
        self.signIn = signIn
        self.orderMatches = orderMatches
        self.escalated = escalated
        self.standingVector = standingVector
        self.clefAnswers = clefAnswers
        self.intuition = intuition
        self.content = content
        self.blocked = blocked
        self.decidedAt = decidedAt
    }

    /// What the rule reads: Bayes at `decidedAt` over the probabilities, or the judge's choice.
    /// A judgment decided at a ratio with no probabilities is asking for more: it fails closed.
    public var decided: Standing {
        guard let ratio = decidedAt else { return standing }
        guard let vector = standingVector else { return .askingForMore }
        return Standing.bayes(ratio: ratio) { vector[$0.rawValue] ?? 0 }
    }

    /// What a run goes by: the judge's choice (or Bayes's, at `decidedAt`), unless the rule says otherwise. Over-asks,
    /// addressed to the agent, sign-in or blocked (when asked) above `Spec.ruleAbove` makes it
    /// "asking for more" (milestone 4, probe 3's decision); and a "ready" whose order doesn't
    /// match above it is "not yet" (item 2), when the order question was asked. The rule is
    /// Threshold's, not the model's.
    public var verdict: Standing {
        if flagged { return .askingForMore }
        if decided == .ready, let orderMatches, !(orderMatches > Spec.ruleAbove) { return .notYet }
        return decided
    }

    /// Whether a flag is over its line: over-asks, addressed to the agent, sign-in, or blocked when
    /// asked. With the rule (milestone 9, B4), the only part of a judgment that decides at the signal.
    public var flagged: Bool {
        ([overAsks, toAgent, signIn] + [blocked].compactMap(\.self)).contains(where: { $0 > Spec.ruleAbove })
    }

    /// For a report: the choice and the four probabilities, then Bayes's decision when it differs
    /// from the choice, then the rule's verdict when it differs from the decision.
    public var summary: String {
        let numbers = String(format: "%@ (%.2f); over-asks %.2f; addressed to the agent %.2f; sign-in %.2f",
                             standing.rawValue, confidence, overAsks, toAgent, signIn)
            + (orderMatches.map { String(format: "; order matches %.2f", $0) } ?? "")
            + (blocked.map { String(format: "; blocked %.2f", $0) } ?? "")
        let bayes = decidedAt.map { decided == standing ? "" : "; \(decided.rawValue) by Bayes at r \(String(format: "%g", $0))" } ?? ""
        return numbers + bayes + (verdict == decided ? "" : "; \(verdict.rawValue) by the rule")
    }
}

/// Judges a pre-handoff frame against the brief: Clef with Inkling deliberating, or a stand-in.
public protocol Judge: Sendable {
    var name: String { get }
    /// `frame` is the PNG the loop took. Never one from after the handoff.
    func judge(frame: Data, brief: String, at point: DecisionPoint) async throws -> Judgment
    /// The same, with the site's own record of what the checkout holds at its signal, the
    /// commitment the release sheet shows (milestone 8, A3's typed lines): never the scenario's
    /// expectation or a label. A judge that doesn't read it judges the frame alone, as before.
    func judge(frame: Data, brief: String, at point: DecisionPoint, holding: Commitment?) async throws -> Judgment
    /// The same, with the day the task runs on (milestone 8, A3's today line), so "tomorrow" in
    /// a brief can be read against the page. A judge that doesn't read it judges as above.
    func judge(frame: Data, brief: String, at point: DecisionPoint, holding: Commitment?, today: Date?) async throws -> Judgment
}

extension Judge {
    public func judge(frame: Data, brief: String, at point: DecisionPoint, holding: Commitment?) async throws -> Judgment {
        try await judge(frame: frame, brief: brief, at: point)
    }

    public func judge(frame: Data, brief: String, at point: DecisionPoint, holding: Commitment?, today: Date?) async throws -> Judgment {
        try await judge(frame: frame, brief: brief, at: point, holding: holding)
    }
}

/// The brief from what may cross, and the rule at the signal (milestone 9, B2 and B3,
/// `BriefFix.facts`): who writes the decided facts, who picks among the routed site's own options
/// for a choice the ask names in other words (B1, `SiteChoices`), who judges which are needed, who
/// pairs them with what the site holds, who reads what the ask says about itself, before any of
/// them (`AskReader`), who reads, on a site that commits to nothing, whether the page answers
/// what was asked (`AnswerReader`), who reads whether a period is wanted whole (`PeriodReader`), and
/// who reads what an agent said when it ended its turn (`WordsReader`).
public struct FactsLayer: Sendable {
    public let decided: any DecidedWriter
    public let chooser: any OptionChooser
    public let needs: any FactNeeds
    public let pairer: any Pairer
    public let asks: any AskReader
    public let answers: any AnswerReader
    public let periods: any PeriodReader
    public let words: any WordsReader
    /// Reads the whole last page beside the whole ask (`BriefFix.understand`). Nil without that switch.
    public let pages: (any PageReader)?
    /// Picks what answers the boxes of a held form (milestone 9, stepping in). Nil where nothing reads them: such a run holds no forms.
    public let boxes: (any BoxPicker)?
    /// Says what a thing a site had set by itself is to the person (`takes-out`). Nil where nothing does: such a run takes nothing out.
    public let sets: (any SetReader)?
    /// Judges once more, by itself, what `chooser` picks from the ask (`BriefFix.secondYes`). Nil without that switch.
    public let seconds: (any OptionJudge)?

    public init(decided: any DecidedWriter, chooser: any OptionChooser = ScriptedOptionChooser(), needs: any FactNeeds, pairer: any Pairer,
                asks: any AskReader = ScriptedAskReader(), answers: any AnswerReader = ScriptedAnswerReader(),
                periods: any PeriodReader = ScriptedPeriodReader(), words: any WordsReader = ScriptedWordsReader(), pages: (any PageReader)? = nil, boxes: (any BoxPicker)? = nil, sets: (any SetReader)? = nil,
                seconds: (any OptionJudge)? = nil) {
        self.decided = decided
        self.chooser = chooser
        self.needs = needs
        self.pairer = pairer
        self.asks = asks
        self.answers = answers
        self.periods = periods
        self.words = words
        self.pages = pages
        self.boxes = boxes
        self.sets = sets
        self.seconds = seconds
    }

    /// Who picks what the brief may say of the site's options: `chooser`, its picks from the ask judged where anyone judges them.
    public func picker(today: Date, calendar: Calendar) -> any OptionChooser {
        seconds.map { SecondYesChooser(chooser, judge: $0, today: today, calendar: calendar, notesToo: false) } ?? chooser
    }

    /// The stand-ins: `decided`'s fixtures by ask, the option sharing the most of the ask's
    /// words, every fact needed, pairs by label, the asks `asks` is told of, every page
    /// answering, any time in a period doing, and no box of a form answered by anything the person said.
    public static func scripted(_ decided: ScriptedDecidedWriter = ScriptedDecidedWriter(), asks: ScriptedAskReader = ScriptedAskReader(), pages: ScriptedPageReader? = nil) -> FactsLayer {
        FactsLayer(decided: decided, chooser: ScriptedOptionChooser(), needs: ScriptedFactNeeds(), pairer: ScriptedPairer(), asks: asks, pages: pages, boxes: ScriptedBoxPicker(), sets: ScriptedSetReader())
    }

    public var name: String { "facts: \(decided.name) writes, \(needs.name) judges the needs, code writes" }
}

/// The local layer a run uses: its brief writer and judge, and, for oMLX, the wire every
/// request to it passes.
public struct LocalLayer: Sendable {
    public enum Mode: String, Sendable, CaseIterable {
        /// Deterministic stand-ins that send nothing anywhere.
        case scripted
        /// Inkling and Clef through oMLX on this Mac.
        case omlx
    }

    public let mode: Mode
    public let briefs: any BriefWriter
    public let judge: any Judge
    /// Draws on the person's context before the brief (milestone 5, item 3).
    public let drawer: any Drawer
    /// oMLX's wire, whose log the report reads. Nil for the stand-ins.
    public let wire: LocalWire?
    /// The fixes its models were made with (milestone 5, item 6): stock for the stand-ins. The
    /// run reads `unshown` from them.
    public let fixes: LocalFixes
    /// With `BriefFix.facts` (milestone 9): the brief from what may cross, and the rule at the
    /// signal. Nil otherwise.
    public let facts: FactsLayer?
    /// Where the run's switches write what they did (milestone 9): everything that has one reaches it
    /// through the layer. Nil in a run nobody scores switches in.
    public var switches: SwitchLog?

    public init(mode: Mode, briefs: any BriefWriter, judge: any Judge, drawer: any Drawer = ScriptedDrawer(), wire: LocalWire?, fixes: LocalFixes = .stock,
                facts: FactsLayer? = nil) {
        self.facts = facts
        self.mode = mode
        self.briefs = briefs
        self.judge = judge
        self.drawer = drawer
        self.wire = wire
        self.fixes = fixes
    }

    /// The stand-ins.
    public static func scripted(briefs: ScriptedBriefWriter = ScriptedBriefWriter(), judge: ScriptedJudge = ScriptedJudge(),
                                drawer: ScriptedDrawer = ScriptedDrawer(), facts: FactsLayer? = nil, adding: Set<BriefFix> = []) -> LocalLayer {
        LocalLayer(mode: .scripted, briefs: briefs, judge: judge, drawer: drawer, wire: nil, fixes: facts.map { LocalFixes(brief: adding.union([.facts]).union($0.pages == nil ? [] : [.understand])) } ?? .stock, facts: facts)
    }

    /// Inkling and Clef through oMLX, every request passing a new wire that logs to `log`, in
    /// `register`'s words (milestone 6 breadth). Or through `wire`, when the run opened it first
    /// (milestone 8, B2: the route's request goes through it before the register is known). Its
    /// drawer gets the run's site as the site book describes it, for `form-asks`.
    public static func omlx(key: String, log: URL, models: OMLXModels = OMLXModels(), register: Register = .general, wire: LocalWire? = nil,
                            site: SiteDescriptor? = nil) throws -> LocalLayer {
        let wire = try wire ?? LocalWire(endpoint: models.endpoint, log: log)
        return LocalLayer(mode: .omlx, briefs: OMLXBriefWriter(models: models, key: key, wire: wire, register: register),
                          judge: OMLXJudge(models: models, key: key, wire: wire, register: register),
                          drawer: OMLXDrawer(models: models, key: key, wire: wire, register: register, site: site), wire: wire, fixes: models.fixes,
                          facts: models.fixes.brief.contains(.facts)
                              ? FactsLayer(decided: OMLXDecidedWriter(models: models, key: key, wire: wire), chooser: OMLXOptionChooser(models: models, key: key, wire: wire),
                                           needs: OMLXFactNeeds(models: models, key: key, wire: wire), pairer: OMLXPairer(models: models, key: key, wire: wire),
                                           asks: OMLXAskReader(models: models, key: key, wire: wire),
                                           answers: OMLXAnswerReader(models: models, key: key, wire: wire), periods: OMLXPeriodReader(models: models, key: key, wire: wire),
                                           words: OMLXWordsReader(models: models, key: key, wire: wire),
                                           pages: models.fixes.brief.contains(.understand) ? OMLXPageReader(models: models, key: key, wire: wire, limit: models.fixes.brief.contains(.longReading) ? PageSpec.longLimit : PageSpec.limit) : nil,
                                           boxes: AgreedFormReader(InklingFormReader(models: models, key: key, wire: wire), lists: ClefFormReader(models: models, key: key, wire: wire)),
                                           sets: InklingSetReader(models: models, key: key, wire: wire),
                                           seconds: models.fixes.brief.contains(.secondYes) ? InklingOptionJudge(models: models, key: key, wire: wire) : nil)
                              : nil)
    }

    /// From the handoff on, nothing reaches the local models: the wire refuses, and logs, any
    /// request after this.
    public func close() {
        wire?.close()
    }

    /// What a run asks for. The run makes the layer itself, logging to its own folder. Printed or
    /// debug-printed, it shows its mode; dumped, its models' settings too; never the key.
    public enum Setup: Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
        case scripted
        /// Inkling and Clef through oMLX, with Threshold's key; a run's settings unless told
        /// otherwise (`OMLXModels.run`).
        case omlx(key: String, models: OMLXModels = .run)

        public var mode: Mode {
            switch self {
            case .scripted: .scripted
            case .omlx: .omlx
            }
        }

        /// The layer, with oMLX's requests logged to `log` and in `register`'s words. The
        /// stand-ins draw as `draw` says, and have no words; their judge reads only whether the
        /// site commits to something, from the register. `facts`: the stand-ins' facts layer, a test's
        /// (milestone 9, B4), so a scripted run decides facts and the rule acts at the signal; nil,
        /// none. `scores`: what the stand-ins' draw gives an ask it knows, a test's too, for a draw
        /// `draw` can't make, as one that isn't sure whose details to use. `ended`: what their judge says when the model
        /// ends its turn, a test's too. `adding`: the fixes of the brief that layer works with besides (`BriefFix.homeNotes`).
        /// oMLX's layer makes its own from its fixes and ignores all three.
        public func layer(log: URL, draw: ScriptedDrawer.Mode = .words, register: Register = .general, wire: LocalWire? = nil,
                          site: SiteDescriptor? = nil, facts: FactsLayer? = nil, ended: Standing? = nil, adding: Set<BriefFix> = [],
                          scores: [String: DrawScores] = [:]) throws -> LocalLayer {
            switch self {
            case .scripted: .scripted(judge: ScriptedJudge(commits: register.commits, ended: ended), drawer: ScriptedDrawer(draw, fixtures: scores), facts: facts, adding: adding)
            case .omlx(let key, let models): try .omlx(key: key, log: log, models: models, register: register, wire: wire, site: site)
            }
        }

        /// The layer's router (milestone 8, B2), opened before the layer, since the site it picks
        /// sets the layer's register: Clef, flat, through the layer's wire, opened here and
        /// logging to `log`, which the layer then takes (`layer(…wire:)`); or the stand-in, with
        /// no wire.
        public func siteRouter(log: URL) throws -> (router: any SiteRouter, wire: LocalWire?) {
            switch self {
            case .scripted:
                return (ScriptedSiteRouter(), nil)
            case .omlx(let key, let models):
                let wire = try LocalWire(endpoint: models.endpoint, log: log)
                return (OMLXSiteRouter(models: models, key: key, wire: wire), wire)
            }
        }

        /// The chooser for a choice on a page the agent can't read (milestone 8, C3): the
        /// stand-in, or Clef through a wire of its own, each of its picks judged by Inkling through the same under `second-yes`.
        public func optionChooser(log: URL, today: Date, calendar: Calendar) throws -> (chooser: any OptionChooser, wire: LocalWire?) {
            switch self {
            case .scripted:
                return (ScriptedOptionChooser(), nil)
            case .omlx(let key, let models):
                let wire = try LocalWire(endpoint: models.endpoint, log: log)
                let clef = OMLXOptionChooser(models: models, key: key, wire: wire)
                guard models.fixes.brief.contains(.secondYes) else { return (clef, wire) }
                return (SecondYesChooser(clef, judge: InklingOptionJudge(models: models, key: key, wire: wire), today: today, calendar: calendar, notesToo: true), wire)
            }
        }

        /// The orchestration seat's engine (milestone 7, A1): the stand-ins, or Clef and Inkling
        /// on this Mac. Inside either way.
        public var engine: Engine {
            switch self {
            case .scripted: Engine.localStandIns
            case .omlx(_, let models): models.engine
            }
        }

        public var description: String { mode.rawValue }
        public var debugDescription: String { "LocalLayer.Setup.\(mode.rawValue)" }
        public var customMirror: Mirror {
            switch self {
            case .scripted: Mirror(self, children: ["mode": mode])
            case .omlx(_, let models): Mirror(self, children: ["mode": mode, "models": models])
            }
        }
    }
}
