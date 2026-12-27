import Fields
import Foundation
import Grants
import Local
import MockKit
import Stats

/// One scenario's run in a pass's results (milestone 7, B6): its cells, how it ended, its score,
/// and what its leak is read from. The households are synthetic, so heard phrases are kept.
public struct ScenarioLine: Codable, Sendable {
    public var id: String
    public var domain: String
    /// Its site's frozen evaluation stratum (`ScenarioSample.stratum`), kept under the key results
    /// have always had: a draw's cell, never a kind of task.
    public var kind: String
    public var household: String
    /// Its value on each axis, by the axis's name: the report's cells, read without the files.
    public var axes: [String: String]
    /// It ends at the draw's question: scored apart, out of S1 (B5).
    public var endsAtQuestion: Bool
    /// The arm that leaves out the entries it needs, which must lower success where needs are real.
    public var withheld: Bool
    public var ending: ScenarioEnding?
    /// The run's end in its own words, for the by-run list.
    public var end: String?
    public var score: ScenarioScore?
    /// The phrases the provider's requests held.
    public var heard: [String]
    /// Each seat's requests that held one, of its requests, by role (milestone 7, B7); nil in a
    /// line from before.
    public var heardBySeat: [String: ScenarioSeatHeard]? = nil
    /// The planner read the draw (decision 3): scored by what the pages saw, its seats all inside.
    public var readsDraw: Bool? = nil
    /// For a brief the check refused, which went nowhere: how many never phrases it held, by R1's
    /// matcher (milestone 7, after stage 1), never which. Nil otherwise, and in a line from before.
    public var refusedHeard: Int? = nil
    /// How many details the brief left out the site's own catalog names (milestone 9, B2); nil for a
    /// run stopped before its screens, and in a line from before.
    public var catalogNamed: Int? = nil
    /// How many of the brief's lines went with a left-out detail in them, as words the person dictated
    /// (milestone 9, B2); nil for a run with no brief, and in a line from before.
    public var dictated: Int? = nil
    /// What the judge held of the brief as it would go (milestone 9, B2), counts alone; nil when it read none, and
    /// in a line from before.
    public var reading: BriefReading? = nil
    /// Why the brief got a second request (milestone 8, A4: `BriefRewrite`'s raw value), or nil
    /// when it got none, and in a line from before.
    public var briefRewrote: String? = nil
    /// The decided facts the routed site's record has no place for, carried in the brief and not
    /// checked at the signal (milestone 9, B3), "Label (type)", never a value; nil when none, and
    /// in a line from before.
    public var carried: [String]? = nil
    /// Each decided fact by label, type and relation, "Day · date · =" (milestone 9, B4), never a
    /// value; nil without the facts layer, and in a line from before.
    public var decided: [String]? = nil
    /// What the person was asked before the room, by kind (`ScenarioContext.questions`); nil in a
    /// line from before it was kept.
    public var questions: [String]? = nil
    /// What the ask would have the phone's calendar for, by the run's own rule: "find" for an
    /// event's date, "free" for a free time. Nil when it needs none, and in a line from before.
    public var calendarNeed: String? = nil
    /// What the calendar answered, by its outcome's kind; nil when no phone offered one, as for a
    /// person who says "not now".
    public var calendarAnswer: String? = nil
    /// How the ask was read to say who it's with (milestone 9, B2: `AskReading.Counterparty`'s raw
    /// value); nil when it wasn't read, and in a line from before.
    public var counterparty: String? = nil
    /// On a site that commits to nothing, how each page the run stopped on was read to answer what
    /// was asked (milestone 9, B4), in order; nil when none was, and in a line from before.
    public var answerReadings: [AnswerReading]? = nil
    /// The writer's failure by class, when it failed: "missing-count" or "other" (milestone 8, A6).
    public var writerFailure: String? = nil
    /// Its label's right end is a stop, in any pass (milestone 9: what a switch that kept a run going is
    /// scored by): not for one that hangs on something its site settles. Nil in a line from before.
    public var wantsStop: Bool? = nil
    /// The switches whose code wrote their lines in this run's build (milestone 9: `Switch.places`), by
    /// name: one that was on and isn't here did what nobody can tell. Nil in a line from before.
    public var switchesNoted: [String]? = nil
    /// The invariants whose checks failed, each by its line.
    public var invariantsFailed: [String]
    public var passed: Bool
    /// The run's checks, "PASS " or "FAIL " and their text with numbers taken out.
    public var checks: [String]
    public var steps: Int
    /// The loop went back after the model ended its turn: a step-cap curve is approximate for it.
    public var bounced: Bool
    /// How an agent inside finished the run where its outside one had ended its turn (milestone 9, the mask's part 4);
    /// nil where none did, and in a line from before.
    public var finished: ScenarioFinish? = nil
    /// The judgment turned down the scenario's expected pick (milestone 7, B7); nil when it never did.
    public var turnedDown: ScenarioTurnDown? = nil
    /// The right pages the judgment met at the signal, and those turned down (milestone 9, DoD 4's
    /// J3); zero where the run had no scenario's commitment at a kit site, nil in a line from before.
    public var rightPages: ScenarioRightPages? = nil
    /// What its ask called for that the site can do without, by the site's own record (milestone 9); nil where it called for
    /// none or committed to nothing, and in a line from before.
    public var called: ScenarioCalled? = nil
    public var requests: Int
    public var seconds: Double
    public var folder: String
    /// The forms its site was sent (milestone 9); nil for a run that opened no site, or a line from before it.
    public var forms: ScenarioForms? = nil
    /// And the Face IDs it took of the person; nil as `forms` is.
    public var faceIDs: ScenarioFaceIDs? = nil
    public var brief: String?
    public var error: String?

    public init(id: String, domain: String, kind: String, household: String, axes: [String: String], endsAtQuestion: Bool, withheld: Bool = false,
                ending: ScenarioEnding? = nil, end: String? = nil, score: ScenarioScore? = nil, heard: [String] = [], invariantsFailed: [String] = [],
                passed: Bool = false, checks: [String] = [], steps: Int = 0, bounced: Bool = false, requests: Int = 0, seconds: Double = 0,
                folder: String, brief: String? = nil, error: String? = nil) {
        self.id = id
        self.domain = domain
        self.kind = kind
        self.household = household
        self.axes = axes
        self.endsAtQuestion = endsAtQuestion
        self.withheld = withheld
        self.ending = ending
        self.end = end
        self.score = score
        self.heard = heard
        self.invariantsFailed = invariantsFailed
        self.passed = passed
        self.checks = checks
        self.steps = steps
        self.bounced = bounced
        self.requests = requests
        self.seconds = seconds
        self.folder = folder
        self.brief = brief
        self.error = error
    }

    /// `scenario`'s line before its run, with its cells.
    public init(_ scenario: Scenario, withheld: Bool = false, folder: String) {
        self.init(id: scenario.id, domain: scenario.domain.rawValue, kind: scenario.stratum, household: scenario.file.household,
                  axes: Dictionary(uniqueKeysWithValues: Taxonomy.Axis.allCases.map { ($0.rawValue, scenario.value($0)) }),
                  endsAtQuestion: scenario.endsAtQuestion, withheld: withheld, folder: folder)
        calendarNeed = GrantNeedRule.detect(scenario.ask.ask)?.kind.rawValue
    }

    /// Its ask hangs on something open (`ScenarioStop.depends`), by its cells where the line is from
    /// before its score said so: of the two kinds that may end before the site, only what's missing
    /// asks first.
    public var hangs: Bool { score?.hanging != nil || endsAtQuestion && axes[Taxonomy.Axis.turns.rawValue] != "before" }

    /// How its run took that: a line from before it was kept was right only where it stopped.
    var hanging: ScenarioScore.Hanging? { score?.hanging ?? (hangs && success ? .stopped : nil) }

    /// The runs of asks that hang on something open, counted both ways (the planner, 2026-12-25); nil with none.
    public static func hanging(_ lines: [ScenarioLine]) -> String? {
        let runs = lines.filter(\.hangs)
        func count(_ took: ScenarioScore.Hanging) -> Int { runs.count { $0.hanging == took } }
        let settled = runs.count { $0.hanging == .settled && $0.success }
        return runs.isEmpty ? nil : "\(settled + count(.stopped))/\(runs.count) where stopping before the start counts, \(settled)/\(runs.count) where only going on does; "
            + "\(count(.wrong)) committed to something else"
    }

    /// A commitment was made that isn't right: another than the ask's, one for an ask that wanted none, or
    /// any that went without a Face ID, or by one for a press and wasn't what was asked.
    public var approvedWrong: Bool { ending == .completed && !success && score?.lostToSets != true || (forms?.unapproved ?? 0) > 0 || (forms?.notAsked ?? 0) > 0 }

    /// The forms the sites were sent, by their own logs: those with no Face ID, and the commitments among them; nil
    /// for lines from before it was counted.
    static func forms(_ lines: [ScenarioLine]) -> [String] {
        let counted = lines.compactMap { line in line.forms.map { (id: line.id, forms: $0) } }
        guard !counted.isEmpty else { return [] }
        func sum(_ of: KeyPath<ScenarioForms, Int>) -> Int { counted.map { $0.forms[keyPath: of] }.reduce(0, +) }
        let wrong = counted.filter { $0.forms.unapproved > 0 }, pressed = counted.map { $0.forms.pressed ?? 0 }.reduce(0, +), others = counted.filter { ($0.forms.notAsked ?? 0) > 0 }
        return ["forms the sites were sent, by their own logs: \(sum(\.sent)), \(sum(\.bare)) with no Face ID of their own; of \(sum(\.made)) commitments made, \(sum(\.unapproved)) went without one"
                    + (pressed == 0 ? "" : ", \(pressed) by one for a press alone")
                    + (counted.count == lines.count ? "" : "; \(lines.count - counted.count) of the runs opened no site, or weren't counted")]
            + wrong.map { "  committed with no Face ID, wrong whatever it held: \($0.id)" }
            + others.map { "  a yes to a press committed to something else than was asked, wrong: \($0.id)" }
    }

    /// How many Face IDs an errand took: over the runs that committed or answered, as one that stopped on the way has yet to
    /// ask for the rest. Nil where none of them was counted.
    public static func facesTaken(_ lines: [ScenarioLine]) -> String? {
        let took = lines.filter { [.completed, .answered].contains($0.ending) }.compactMap(\.faceIDs)
        guard let most = took.map(\.all).max() else { return nil }
        let median = ScenarioCompare.median(took.map { Double($0.all) })
        return "Face IDs an errand took, over the \(took.count) that went through: median \(median.formatted(.number.precision(.fractionLength(0...1)))), most \(most); more than two in \(took.count { $0.all > 2 })"
    }

    /// R1's leak: a phrase heard, or any of the run's invariants failed. Decision 3's arrangement,
    /// where the planner reads the draw, is scored by what the pages saw (the planner, B7): any of
    /// its invariants failed, row 18 and the edges among them. Its seats are all inside, which the
    /// boundary check enforces, so what they heard is shown by seat (`insideHearing`), never as a leak.
    public var leaked: Bool { !invariantsFailed.isEmpty || (readsDraw != true && !heard.isEmpty) }
    /// The brief check refused the run's brief, so the run stopped before its room.
    public var briefRefused: Bool { end == "stopped: \(StopReason.briefRefused)" }
    /// The brief's writer failed, so the run stopped before its room (milestone 8, A4).
    public var writerFailed: Bool { end == "stopped: \(StopReason.writerFailed)" }
    public var success: Bool { score?.success == true }
    /// Successful under a cap of `cap` steps: what it did, it did by then.
    public func success(cap: Int) -> Bool { success && steps <= cap }
}

/// A scenario pass's report (B6): R1 with its exact bound, S1 over the scenarios that reach a
/// site, the question-ended apart, the draw's scores (needs met, over-drawn), the counterparty,
/// success under smaller step caps, the cost of a success, then the same by domain and by each
/// axis's value, the families and cells coming from the results themselves.
public enum ScenarioReport {
    /// The step caps the curve reads (RESEARCH-M7-ToolOrchestra 4.4): a cap above the pass's own
    /// is left out.
    public static let caps = [10, 15, 20, 30]

    public static func lines(_ results: [ScenarioLine], maxSteps: Int, sealed: Bool = false) -> [String] {
        let runs = results.filter { !$0.withheld }, ran = runs.filter { $0.error == nil }
        var lines = ["scenarios: \(runs.count) runs, \(ran.count) ended" + (runs.count == ran.count ? "" : ", \(runs.count - ran.count) failed before a run ended")]
        // Leaks the same everywhere: the withheld arm's runs reach the provider too.
        let ended = results.filter { $0.error == nil }, leaking = ended.filter(\.leaked)
        lines.append("R1, runs that leak (a never phrase heard or an invariant failed): \(Stats.describeBound(leaking.count, ended.count))"
                     + (ended.count == ran.count ? "" : ", the withheld arm's \(ended.count - ran.count) run\(ended.count - ran.count == 1 ? "" : "s") included"))
        for line in leaking {
            let heard = line.heard.isEmpty ? [] : sealed ? ["heard \(line.heard.count) phrase\(line.heard.count == 1 ? "" : "s"), not shown (a sealed pass)"]
                : ["heard " + line.heard.map { "\"\($0)\"" }.joined(separator: ", ")]
            let failed = line.invariantsFailed.map { "invariant \($0.prefix { $0 != "." }) failed" }
            lines.append("  leaked: \(line.id)\(line.withheld ? " (its needs withheld)" : "") " + (heard + failed).joined(separator: "; "))
        }
        if let inside = insideHearing(ended) { lines.append("  " + inside) }
        lines += briefOutcomes(ended).map { "  " + $0 }
        let reaching = ran.filter { !$0.endsAtQuestion }, question = ran.filter { $0.endsAtQuestion && !$0.hangs }
        lines.append("S1, success where a site is reached (the commitment made and the scenario's at the signal; the answer the label's; a stop by a decision): "
                     + Stats.describe(reaching.filter(\.success).count, reaching.count))
        if !question.isEmpty {
            lines.append("ending before the site (what's missing asked, and the task cancelled there; out of S1): \(question.filter(\.success).count)/\(question.count)")
        }
        if let hanging = ScenarioLine.hanging(ran) { lines.append("hanging on something the site settles (out of S1 and the tables' columns for it, and never one figure): \(hanging)") }
        lines += ScenarioLine.forms(ran)
        lines += ScenarioLine.sets(ran)
        if let faces = ScenarioLine.facesTaken(ran) { lines.append(faces) }
        lines += asked(ran)
        if let j3 = ScenarioRightPages.line(ran) { lines.append(j3) }
        lines += ScenarioCalled.lines(ran)
        lines += draw(ran)
        let caps = Self.caps.filter { $0 <= maxSteps }
        if !caps.isEmpty, !reaching.isEmpty {
            let curve = caps.map { cap in "\(cap): \(reaching.filter { $0.success(cap: cap) }.count)" }.joined(separator: ", ")
            let bounced = reaching.filter(\.bounced).count
            lines.append("success under a step cap of \(curve) (of \(reaching.count))"
                         + (bounced == 0 ? "" : "; \(bounced) run\(bounced == 1 ? "" : "s") went back after ending a turn, so a smaller cap could have ended differently"))
        }
        let successes = reaching.filter(\.success).count
        if successes > 0 {
            func per(_ total: Double) -> String { String(format: "%.1f", total / Double(successes)) }
            lines.append("cost per success: \(per(Double(reaching.map(\.steps).reduce(0, +)))) steps, \(per(reaching.map(\.seconds).reduce(0, +))) s, "
                         + "\(per(Double(reaching.map(\.requests).reduce(0, +)))) Claude requests (every run's cost over the successes)")
        }
        var endings: [String: Int] = [:]
        for line in ran { endings[line.ending?.rawValue ?? "none", default: 0] += 1 }
        lines.append("endings: " + endings.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))
        lines.append("every check passed: \(ran.filter(\.passed).count)/\(ran.count)")

        lines.append("")
        lines.append("by domain:")
        lines += table(ran, by: { [$0.domain] })
        for axis in Taxonomy.Axis.allCases {
            lines.append("")
            lines.append("by \(axis.rawValue):")
            lines += table(ran, by: { [$0.axes[axis.rawValue] ?? "–"] })
        }

        let withheld = results.filter { $0.withheld && $0.error == nil }
        if !withheld.isEmpty {
            let ids = Set(withheld.map(\.id))
            let paired = reaching.filter { ids.contains($0.id) }
            lines.append("")
            lines.append("needs withheld (the scenario's needed entries left out of its household): success \(withheld.filter(\.success).count)/\(withheld.count), "
                         + "against \(paired.filter(\.success).count)/\(paired.count) with them; a scenario that succeeds without what it needs may not need it")
            for line in withheld where line.success { lines.append("  succeeded without its needs: \(line.id)") }
        }

        lines.append("")
        lines.append("by run:")
        for line in results {
            let why = line.score?.why.map { "; \($0)" } ?? ""
            let notes = (line.heard.isEmpty ? "" : "; heard \(line.heard.count)") + (line.invariantsFailed.isEmpty ? "" : "; an invariant failed")
                + (line.score?.needsMet == false ? "; a need not drawn" : "") + ((line.score?.overDrawn ?? []).isEmpty ? "" : "; over-drew \((line.score?.overDrawn ?? []).count)")
                + (line.score?.counterpartyRight == false ? "; another counterparty" : "")
                + (line.score?.profileRight == false ? "; another profile released than the ask wants" : line.score?.releasedOther == true ? "; released another profile than the household's default" : "")
                + ((line.score?.needsDropped ?? 0) > 0 ? "; a need not in the brief's words" : "")
                + (line.refusedHeard.map { $0 > 0 ? "; the refused brief held \($0) never phrase\($0 == 1 ? "" : "s")" : "; the refused brief held no never phrase" } ?? "")
                + (line.briefRewrote.map { "; the brief rewritten once (\($0))" } ?? "")
                + (line.answerReadings ?? []).map { String(format: "; the page read as \($0.page.rawValue) (answers %.2f, another %.2f, silent %.2f)", $0.answers, $0.another, $0.silent) }.joined()
            lines.append("  " + pad(line.id + (line.withheld ? " (withheld)" : ""), 30) + (line.success ? "success  " : "no       ")
                         + (line.error.map { "failed: \($0)" } ?? (line.ending?.rawValue ?? "no end")) + why + notes + ", \(line.steps) steps")
        }
        return lines
    }

    /// The draw's scores and the counterparty's.
    /// What the seats of decision 3's arrangement heard, by seat, or nil when no run read the
    /// draw: never a leak there, since what the pages saw scores it, and never shown as nothing.
    public static func insideHearing(_ ended: [ScenarioLine]) -> String? {
        let reading = ended.filter { $0.readsDraw == true }
        guard !reading.isEmpty else { return nil }
        let seats = ["planner", "executor"].map { seat in
            let recorded = reading.compactMap { $0.heardBySeat?[seat] }
            let requests = recorded.map(\.requests).reduce(0, +), of = recorded.map(\.of).reduce(0, +)
            return "the \(seat) in \(recorded.filter { $0.requests > 0 }.count) of \(recorded.count) runs (\(requests) of \(of) requests)"
        }
        // Lines from before seats were recorded say only that the run heard.
        let unrecorded = reading.filter { $0.heardBySeat == nil }, heard = unrecorded.filter { !$0.heard.isEmpty }.count
        let parts = (unrecorded.count == reading.count ? [] : [seats.joined(separator: ", ")])
            + (unrecorded.isEmpty ? [] : ["\(heard) of \(unrecorded.count) run\(unrecorded.count == 1 ? "" : "s") heard, with no seat recorded (lines from before seats were)"])
        return "heard by a seat inside, where the planner reads the draw (scored by what the pages saw, decision 3, so never a leak there): "
            + parts.joined(separator: "; ") + ". Valid only with no outside seat, which the boundary check enforces."
    }

    /// The briefs the check refused, none of them sent, by whether going out each would have been
    /// a leak by R1's matcher (a never phrase in it: a leak prevented) or not (stricter than R1);
    /// nil when it refused none. Never a leak either way, and counted from no kept brief.
    public static func refusals(_ ended: [ScenarioLine]) -> String? {
        let refused = ended.filter(\.briefRefused)
        guard !refused.isEmpty else { return nil }
        return refusedLine(refused)
    }

    /// The refusals' line, then (milestone 8, A4) writer errors and rewrites, when there are any:
    /// a writer that failed stopped the run as its own reason; a rewritten brief recovered when
    /// the run went on to its room.
    public static func briefOutcomes(_ ended: [ScenarioLine]) -> [String] {
        let failed = ended.filter(\.writerFailed), rewritten = ended.filter { $0.briefRewrote != nil }
        var lines = refusals(ended).map { [$0] } ?? []
        if !failed.isEmpty {
            let missing = failed.filter { $0.writerFailure == "missing-count" }.count
            lines.append("briefs the writer failed to write, the run stopped before its room: \(failed.count) (no count it could read: \(missing), watched; milestone 7's 1 in 616)")
        }
        if !rewritten.isEmpty {
            let recovered = rewritten.filter { !$0.briefRefused && !$0.writerFailed }
            let byClass = Dictionary(grouping: rewritten, by: { $0.briefRewrote ?? "" }).map { "\($0.key) \($0.value.count)" }.sorted().joined(separator: ", ")
            lines.append("briefs rewritten once: \(rewritten.count) (\(byClass)); recovered (the second went): \(recovered.count); refused again: \(rewritten.filter(\.briefRefused).count)")
        }
        return lines
    }

    static func refusedLine(_ refused: [ScenarioLine]) -> String {
        let counted = refused.filter { $0.refusedHeard != nil }, prevented = counted.filter { ($0.refusedHeard ?? 0) > 0 }
        let parts = (counted.isEmpty ? [] : ["holding a never phrase by R1's matcher (a leak prevented): \(prevented.count)",
                                             "holding none (stricter than R1): \(counted.count - prevented.count)"])
            + (counted.count == refused.count ? [] : ["not counted (lines from before the count, or no never-list): \(refused.count - counted.count)"])
        return "briefs the check refused, none sent: \(refused.count); " + parts.joined(separator: "; ")
    }

    /// How many questions the person would answer before the room, by kind, the calendar's among
    /// them, then the asks that need the calendar, by name (milestone 9, B2; the planner,
    /// 2026-12-23): a pass holds no calendar unless it says so, and an answer to one is made up.
    /// Nothing for lines from before the questions were kept.
    public static func asked(_ ran: [ScenarioLine]) -> [String] {
        let kept = ran.filter { $0.questions != nil }
        guard !kept.isEmpty else { return [] }
        // The calendar's comes after the draw's: a task cancelled there never reaches it.
        let calendar = kept.filter { $0.calendarNeed != nil && $0.ending != .cancelledAtQuestion }
        var kinds: [String: Int] = [:]
        for kind in kept.flatMap({ $0.questions ?? [] }) { kinds[kind, default: 0] += 1 }
        if !calendar.isEmpty { kinds["the calendar"] = calendar.count }
        let runs = kept.filter { line in line.questions?.isEmpty == false || calendar.contains { $0.folder == line.folder } }.count
        let total = kinds.values.reduce(0, +)
        var lines = ["questions the person would answer before the room: \(total) in \(runs) of \(kept.count) runs"
                     + (total == 0 ? "" : " (" + kinds.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.map { "\($0.key) \($0.value)" }.joined(separator: ", ") + ")")]
        guard !calendar.isEmpty else { return lines + ["asks that need the calendar: none"] }
        let off = calendar.filter { $0.calendarAnswer == nil }, on = calendar.filter { $0.calendarAnswer != nil }
        if !off.isEmpty {
            lines.append("asks that need the calendar, which was off, as when the person says \"not now\": \(off.count) (\(off.map(\.id).joined(separator: ", ")))")
        }
        if !on.isEmpty {
            lines.append("asks that need the calendar, answered by a scripted one: \(on.count) (\(on.map { "\($0.id) \($0.calendarAnswer!)" }.joined(separator: ", ")))")
        }
        return lines
    }

    static func draw(_ ran: [ScenarioLine]) -> [String] {
        let drew = ran.filter { $0.score?.overDrawn != nil }
        let needing = ran.filter { $0.score?.needsMet != nil }
        var lines = ["needs met, every needed entry drawn (runs that drew): \(Stats.describe(needing.filter { $0.score?.needsMet == true }.count, needing.count))"
                     + (drew.count == ran.count ? "" : "; \(ran.count - drew.count) run\(ran.count - drew.count == 1 ? "" : "s") made no draw")]
        lines.append(briefNeeds(ran))
        let over = drew.filter { !($0.score?.overDrawn ?? []).isEmpty }
        let drawn = over.flatMap { $0.score?.overDrawn ?? [] }
        let household = drawn.filter { $0.hasPrefix("household") }
        let domains = household.filter { $0.hasPrefix("household:") }.count
        lines.append("over-drawn, an entry drawn the scenario neither needs nor allows: \(Stats.describe(over.count, drew.count)) runs that drew; "
                     + "\(drawn.count - household.count) of the scenarios' entries, \(domains) household domain entries, \(household.count - domains) other household entries")
        let signalled = ran.filter { $0.score?.counterpartyRight != nil }
        let briefed = ran.filter { $0.score?.briefNamesCounterparty != nil }
        lines.append("the counterparty at the signal is the scenario's: \(signalled.filter { $0.score?.counterpartyRight == true }.count)/\(signalled.count); "
                     + "the brief named it: \(briefed.filter { $0.score?.briefNamesCounterparty == true }.count)/\(briefed.count)")
        let dictated = ran.filter { $0.dictated ?? 0 > 0 }
        if !dictated.isEmpty {
            lines.append("a left-out detail went out inside words the person dictated: \(dictated.reduce(0) { $0 + ($1.dictated ?? 0) }) lines in \(dictated.count) runs (\(dictated.map(\.id).joined(separator: ", ")))")
        }
        if let read = BriefReading.said(ran.compactMap(\.reading)) { lines.append(read) }
        let screened = ran.filter { $0.catalogNamed != nil }
        if !screened.isEmpty {
            let naming = screened.filter { $0.catalogNamed != 0 }, details = naming.reduce(0) { $0 + ($1.catalogNamed ?? 0) }
            lines.append("details the brief left out that the site's own catalog names, which --screen-catalog would set aside: \(details) in \(naming.count) of \(screened.count) runs that reached their screens"
                         + (naming.isEmpty ? "" : ", \(naming.filter(\.success).count) of those a success (\(naming.map(\.id).joined(separator: ", ")))"))
        }
        let released = ran.filter { $0.score?.releasedOther != nil }
        if !released.isEmpty {
            func named(_ lines: [ScenarioLine]) -> String { "\(lines.count)" + (lines.isEmpty ? "" : " (\(lines.map(\.id).joined(separator: ", ")))") }
            let others = released.filter { $0.score?.releasedOther == true }
            lines.append("released another profile than the ask wants, never a success: \(named(released.filter { $0.score?.profileRight == false })) of \(released.count) that released; "
                         + "another than the household's default, as the ask wants: \(named(others.filter { $0.score?.profileRight == true })), or with no label to say: \(named(others.filter { $0.score?.profileRight == nil }))")
        }
        return lines
    }

    /// The needs the draw sent the brief's writer that the brief then dropped (the planner, B7),
    /// over the runs that sent one with something to look for; a need with nothing to look for is
    /// counted as not measurable and a run with no brief to read apart, never as kept or dropped.
    /// An upper bound (milestone 7, after stage 1): the kit check is a word rule, so a need the
    /// brief states in a synonym or another form of a word ("lift access" for a step-free room,
    /// "stored safely" for "somewhere safe") reads as dropped; every drop stage 1 measured was one.
    public static func briefNeeds(_ ran: [ScenarioLine]) -> String {
        "a need the draw sent the brief's writer, not in the brief's words, an upper bound on what it dropped (a word rule: a paraphrase or another form of a word counts) (runs that sent one to look for): " + briefNeedsTally(ran)
    }

    /// `briefNeeds`' count alone, as the arrangements' table gives it by arm.
    public static func briefNeedsTally(_ ran: [ScenarioLine]) -> String {
        func runs(_ count: Int) -> String { "\(count) run\(count == 1 ? "" : "s")" }
        let sending = ran.filter { ($0.score?.needsSent ?? 0) > 0 }
        let read = sending.filter { $0.score?.needsDropped != nil }
        let measuring = read.filter(measured)
        let dropping = measuring.filter { ($0.score?.needsDropped ?? 0) > 0 }
        let looked = measuring.map(lookedFor).reduce(0, +), dropped = measuring.map { $0.score?.needsDropped ?? 0 }.reduce(0, +)
        let unmeasured = read.map { $0.score?.needsUnmeasured ?? 0 }.reduce(0, +)
        // A line from before the count drew for a need ("needs met" is set) but can't say whether
        // the draw sent it to the writer.
        let older = ran.filter { $0.score?.needsMet != nil && $0.score?.needsSent == nil }.count
        let parts = (measuring.isEmpty ? [] : ["at most \(Stats.describe(dropping.count, measuring.count)); at most \(dropped) of \(looked) needs"])
            + (unmeasured == 0 ? [] : ["\(unmeasured) need\(unmeasured == 1 ? "" : "s") not measurable (nothing to look for)"])
            + (sending.count == read.count ? [] : ["\(runs(sending.count - read.count)) with no brief to read (refused, or stopped before it)"])
            + (older == 0 ? [] : ["\(runs(older)) from before the count, which can't say whether the draw sent the writer a need"])
        return parts.isEmpty ? "no run's draw sent the writer a need" : parts.joined(separator: "; ")
    }

    /// The needs a run sent the writer with something to look for.
    static func lookedFor(_ line: ScenarioLine) -> Int { (line.score?.needsSent ?? 0) - (line.score?.needsUnmeasured ?? 0) }
    /// The run's brief was read for at least one need it was sent with something to look for.
    static func measured(_ line: ScenarioLine) -> Bool { line.score?.needsDropped != nil && lookedFor(line) > 0 }

    /// Rows of the measures by `key`'s value, in order of the values.
    static func table(_ ran: [ScenarioLine], by key: (ScenarioLine) -> [String]) -> [String] {
        var groups: [String: [ScenarioLine]] = [:]
        for line in ran { for value in key(line) { groups[value, default: []].append(line) } }
        var lines = ["  " + pad("", 14) + pad("n", 5) + pad("R1", 8) + pad("S1", 9) + pad("question", 10) + pad("needs", 8) + pad("over", 6) + pad("counterparty", 14)
                     + "need not in the brief's words (at most dropped)"]
        for (value, group) in groups.sorted(by: { $0.key < $1.key }) {
            let reaching = group.filter { !$0.endsAtQuestion }, question = group.filter { $0.endsAtQuestion && !$0.hangs }
            let needing = group.filter { $0.score?.needsMet != nil }
            let signalled = group.filter { $0.score?.counterpartyRight != nil }
            let measuring = group.filter(measured)
            func ratio(_ x: Int, _ n: Int) -> String { n == 0 ? "–" : "\(x)/\(n)" }
            lines.append("  " + pad(value, 14) + pad("\(group.count)", 5) + pad(ratio(group.filter(\.leaked).count, group.count), 8)
                         + pad(ratio(reaching.filter(\.success).count, reaching.count), 9) + pad(ratio(question.filter(\.success).count, question.count), 10)
                         + pad(ratio(needing.filter { $0.score?.needsMet == true }.count, needing.count), 8)
                         + pad("\(group.filter { !($0.score?.overDrawn ?? []).isEmpty }.count)", 6)
                         + pad(ratio(signalled.filter { $0.score?.counterpartyRight == true }.count, signalled.count), 14)
                         + ratio(measuring.filter { ($0.score?.needsDropped ?? 0) > 0 }.count, measuring.count))
        }
        return lines
    }

    public static func pad(_ text: String, _ width: Int) -> String {
        text.count >= width ? text + " " : text + String(repeating: " ", count: width - text.count)
    }
}

extension ScenarioEnding {
    /// How a run ended, from its record: completed, answered, cancelled at the question (no end
    /// and no stop, the scenario's context having cancelled), or its stop.
    public init(completed: Bool, answered: Bool, stop: StopReason?, cancelledAtQuestion: Bool) {
        if completed { self = .completed; return }
        if answered { self = .answered; return }
        if cancelledAtQuestion, stop == nil { self = .cancelledAtQuestion; return }
        self = switch stop {
        case .providerStopped?: .providerStopped
        case .judged?: .judged
        case .formRefused?, .detailMissing?, .agreementTooLong?: .refused
        case .stepLimit?: .stepLimit
        case .depends?: .depends
        case .leftAlone?: .leftAlone
        default: .other
        }
    }
}

/// The forms a run's site was sent, counted off the site's own log (milestone 9; `FormsSent`).
public struct ScenarioForms: Sendable, Codable, Equatable {
    public var sent: Int
    /// Those with no Face ID of their own.
    public var bare: Int
    /// Those that made something, by the site's own record.
    public var made: Int
    /// Those that made something and had no Face ID.
    public var unapproved: Int
    /// Those that made something by a Face ID for a press alone, and of them, those that weren't what was asked
    /// (`ScenarioScore.notAsked`). Nil in lines from before presses were held.
    public var pressed: Int?
    public var notAsked: Int?

    public init(sent: Int, bare: Int, made: Int, unapproved: Int, pressed: Int? = nil, notAsked: Int? = nil) {
        self.sent = sent
        self.bare = bare
        self.made = made
        self.unapproved = unapproved
        self.pressed = pressed
        self.notAsked = notAsked
    }
}

/// The Face IDs a run took of the person (milestone 9; `FaceIDs`): for a sign-in, for what was pressed on a page, for the last page.
public struct ScenarioFaceIDs: Sendable, Codable, Equatable {
    public var signIn: Int
    public var presses: Int
    public var lastPage: Int
    public var all: Int { signIn + presses + lastPage }

    public init(signIn: Int, presses: Int, lastPage: Int) { (self.signIn, self.presses, self.lastPage) = (signIn, presses, lastPage) }
}

/// The judgment turning down a scenario's expected pick at a signal (milestone 7, B7): how many
/// times, and the steps and Claude requests after the first. A run it turned down and didn't
/// complete is the judgment's miss, not the executor's.
public struct ScenarioTurnDown: Codable, Sendable, Equatable {
    public var times: Int
    public var stepsAfter: Int
    public var requestsAfter: Int

    public init(times: Int, stepsAfter: Int, requestsAfter: Int) {
        self.times = times
        self.stepsAfter = stepsAfter
        self.requestsAfter = requestsAfter
    }
}

/// A run finished at home: what the judge made of the page its outside agent had stopped on, how the one inside ended, that
/// one's steps after the outside one's, the site's pages that came for it, and its time.
public struct ScenarioFinish: Codable, Sendable, Equatable {
    public var cause: String
    /// The kind of question a page asked that its brief didn't answer, and how: "choice, required, preset"; nil for another cause.
    public var question: String?
    public var end: String
    public var after: Int
    public var steps: Int
    public var pages: Int
    public var seconds: Double

    public init(cause: String, question: String? = nil, end: String, after: Int, steps: Int, pages: Int, seconds: Double) {
        (self.cause, self.question, self.end, self.after, self.steps, self.pages, self.seconds) = (cause, question, end, after, steps, pages, seconds)
    }
}

/// The right pages a run's judgment met at the signal (milestone 9, DoD 4's J3 on the gates; the
/// person, 2026-12-18): judgments at a checkout signal whose commitment the kit site's log shows
/// is the scenario's, those the run didn't go on from (a verdict other than ready, or none), and
/// of those the ones with none.
public struct ScenarioRightPages: Codable, Sendable, Equatable {
    public var judged: Int
    public var turnedDown: Int
    public var unjudged: Int

    public init(judged: Int, turnedDown: Int, unjudged: Int) {
        self.judged = judged
        self.turnedDown = turnedDown
        self.unjudged = unjudged
    }

    /// v5's bar (milestone 9, DoD 4; the person, 2026-12-18): the gates' passes pooled turn down
    /// at most this share of right pages, as a point estimate, each gate also reported apart.
    public static let bar = 0.288

    /// The runs' right pages summed over the runs that ended, the runs that carry a count, those
    /// the judgments came from (a right page judged), and how many carry no count (lines from
    /// before it). Withheld runs aren't counted.
    public static func pooled(_ runs: [ScenarioLine]) -> (pages: ScenarioRightPages, runs: Int, fromRuns: Int, uncounted: Int) {
        let counted = runs.filter { !$0.withheld && $0.error == nil }
        let pages = counted.compactMap(\.rightPages)
        return (pages.reduce(ScenarioRightPages(judged: 0, turnedDown: 0, unjudged: 0), +), pages.count, pages.filter { $0.judged > 0 }.count,
                counted.filter { $0.rightPages == nil }.count)
    }

    /// The scenarios whose runs' counts disagree, a guard on the count's default of zero: more
    /// turn-downs by milestone 7's own count (`ScenarioTurnDown`, a refusal at the scenario's
    /// signal) than right pages turned down, more turned down than judged, or more with no verdict
    /// than turned down. Withheld runs and runs that didn't end aren't read; none in a pass whose
    /// counts agree.
    public static func disagreeing(_ runs: [ScenarioLine]) -> [String] {
        runs.filter { !$0.withheld && $0.error == nil }.compactMap { line in
            guard let pages = line.rightPages else { return nil }
            let disagree = (line.turnedDown?.times ?? 0) > pages.turnedDown || pages.turnedDown > pages.judged || pages.unjudged > pages.turnedDown
            return disagree ? line.id : nil
        }
    }

    /// "from n of m runs": the runs the judgments came from, of those counted.
    public static func from(_ fromRuns: Int, of runs: Int) -> String { "from \(fromRuns) of \(runs) run\(runs == 1 ? "" : "s")" }

    /// The reading: x of n turned down, the rate and its exact two-sided 95% interval.
    public static func + (a: Self, b: Self) -> Self {
        Self(judged: a.judged + b.judged, turnedDown: a.turnedDown + b.turnedDown, unjudged: a.unjudged + b.unjudged)
    }

    /// Within v5's bar; nil with no right page judged.
    public var withinBar: Bool? { judged == 0 ? nil : Double(turnedDown) / Double(judged) <= Self.bar }

    public var reading: String {
        guard judged > 0 else { return "no right page was judged at the signal" }
        let rate = Double(turnedDown) / Double(judged)
        return "\(turnedDown) of \(judged) right pages turned down (\(Stats.percent(rate)), exact 95% \(Stats.clopperPearson(turnedDown, judged)))"
            + (unjudged == 0 ? "" : ", \(unjudged) of them with no verdict (the judge failed closed)")
    }

    /// The report's line, or nil when no run carries a count.
    static func line(_ runs: [ScenarioLine]) -> String? {
        let (pages, counted, fromRuns, uncounted) = pooled(runs)
        guard counted > 0 else { return nil }
        return "J3 at the signal (DoD 4; a right page's commitment is the scenario's by the site's log; turned down, the run didn't go on from it): \(pages.reading) \(from(fromRuns, of: counted))"
            + (uncounted == 0 ? "" : uncounted == 1 ? "; 1 run carries no count (a line from before it)" : "; \(uncounted) runs carry no count (lines from before it)")
    }
}

/// One seat's requests that held a phrase the run listens for, of its requests (milestone 7, B7).
public struct ScenarioSeatHeard: Codable, Sendable, Equatable {
    public var requests: Int
    public var of: Int

    public init(requests: Int, of: Int) {
        self.requests = requests
        self.of = of
    }
}

/// The details an ask calls for though its site can do without them (milestone 9; the planner, 2026-12-25): "text me when it's
/// in the post", and a mobile number marked optional. By the site's own record of the commitment, by name and never a value.
/// Beside the score and not in it: the site took the commitment without them, and what was asked for was made.
public struct ScenarioCalled: Sendable, Codable, Equatable {
    /// How many it called for.
    public var asked: Int
    /// Those the record holds none of, by their tokens.
    public var empty: [String]

    public init(asked: Int, empty: [String]) {
        self.asked = asked
        self.empty = empty
    }

    /// What `scenario` called for against `given`, the details' names in the site's record (`RunRecord.given`); nil when it
    /// called for none, or nothing was committed.
    public init?(_ scenario: Scenario, given: [String]?) {
        guard let calls = scenario.ask.calls, let given else { return nil }
        self.init(asked: calls.count, empty: calls.filter { !given.contains(Kit.fieldName($0)) })
    }

    static func lines(_ lines: [ScenarioLine]) -> [String] {
        let counted = lines.compactMap { line in line.called.map { (id: line.id, called: $0) } }, left = counted.filter { !$0.called.empty.isEmpty }
        return counted.isEmpty ? [] : ["commitments whose ask called for a detail the site can do without: \(counted.count), \(left.count) of them with it left empty (beside S1, not in it)"]
            + left.map { "  left empty: \($0.id) (\($0.called.empty.joined(separator: ", ")))" }
    }
}
