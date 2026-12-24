import ArgumentParser
import Bench
import Fields
import Foundation
import Local
import MockKit
import Orchestrator

extension LocalCommand.Eval {
    /// P4 (milestone 9, B3): the rule over A2's development checkout set, offline from the records
    /// the site held at each signal, beside the kit's own labels.
    struct RulePass: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "rule",
            abstract: "Pair each ask's decided facts with the record each checkout frame held, check the rule, and read it beside the kit's labels.",
            discussion: """
                Every frame of the development checkout set with a record at the signal (A2's set, version 2). Two arms, \
                each paired by Clef (--local omlx; the stand-in pairs by label) and checked by the rule's code (`RuleCheck`): \
                written, the ask's decided facts from a decided pass over the set's asks (`local eval decided --checkouts`), \
                each judged needed or not by Clef from the facts, the site's line and the labels its record says the \
                person enters or chooses; and constructed, the scenario's expected facts as decided facts, every one \
                needed (the pairing and the rule alone). The report reads the rule's verdict against each frame's label: \
                right pages it stops (J3's share), wrong pages it lets through (J1's), its stops by relation and by \
                reason, and how many hold strictly, with no text judged by meaning (a reading, reported only: the rule \
                judges a decided text or party by meaning, the person's choice). --rescore reads a past rule pass over \
                the same decided pass again by the rule's code as it is now, from its recorded pairings and judgments, \
                asking no model. --half reads only that half's frames, and adds the swapped-party arm on its right \
                pages (B4; the planner, 2026-12-17): each right page whose record holds a party its template takes from \
                an item's name is read again with that party swapped for another the site's record holds, one sharing a \
                word with it where the site has one (an "Ashby Quint" beside an "Ash"). A control, reported apart from \
                the labels: the rule must stop every one. Counts alone; the pairs stay in results.jsonl. Never the sealed \
                split.
                """
        )
        @OptionGroup var options: LocalCommand.Eval.Options
        @Option(help: "A decided pass over the checkout set's asks (`local eval decided --checkouts`): the written arm's facts.")
        var decided: String
        @Option(help: "A past rule pass over the same decided pass, read again by the rule's code as it is now (no model).")
        var rescore: String?
        @Option(help: "tune or confirm: only that half's frames, with the swapped-party arm on its right pages (B4). Default: both, no swapped arm.")
        var half: CheckoutHalf?

        func validate() throws {
            if options.sealed || options.split != .dev { throw ValidationError("rule is a development pass on the checkout set") }
            if options.local == .claude { throw ValidationError("rule pairs with the local model: --local omlx, or scripted for the stand-in") }
            if rescore != nil, options.local != .scripted || options.only != nil {
                throw ValidationError("--rescore reads a past pass's pairings with no model: no --local or --only")
            }
            try options.judgmentsOnly()
        }

        func run() async throws {
            let options = options, decided = URL(filePath: decided), rescore = rescore.map { URL(filePath: $0) }, half = half
            try await Interrupt.cancelling(tag: "eval") { try await RuleEval(options, decided: decided, rescore: rescore, half: half).run() }
        }
    }
}

final class RuleEval: EvalReport {
    /// One arm's facts against a frame's record.
    struct Arm: Codable, Sendable {
        var decided: Int
        var needed: Int
        var check: RuleCheck
        /// The types of the decided facts the site's template has no place for, carried (the
        /// planner's (2), 2026-12-17); nil in a pass from before.
        var carried: [String]? = nil
        /// The types of the carried facts left unpaired on a frame that holds a text the pairing
        /// passed over: the residual risk of the fix to (2). Nil for none.
        var passedOver: [String]? = nil
        /// The act's index among the decided facts (`Typed.act`), when the ask's action was kept;
        /// nil for none, and in a pass from before it.
        var act: Int? = nil
        /// The relations of the decided facts, the act apart, that pair with nothing on the frame
        /// (the planner, 2026-12-18); nil for none.
        var unpaired: [String]? = nil
        /// The facts the writer wrote for the ask that grounding dropped, by label and type, which
        /// the rule can't hold with (the planner, 2026-12-18); nil for none, and in a pass from before.
        var dropped: [RuleCheck.Dropped]? = nil

        init(decided: Int, needed: Int, check: RuleCheck, carried: [String]?, facts: [DecidedFact], held: [Fact], act: Int? = nil, dropped: [RuleCheck.Dropped] = []) {
            self.decided = decided
            self.needed = needed
            self.check = check
            self.carried = carried
            self.act = act
            self.dropped = dropped.isEmpty ? nil : dropped
            let alone = check.pairs.filter { $0.held == nil && $0.decided != act && facts.indices.contains($0.decided) }.map { RuleEval.said(facts[$0.decided].relation) }
            unpaired = alone.isEmpty ? nil : alone
            let text = held.contains { if case .text = $0.value { true } else { false } }
            let over = text ? check.pairs.filter { $0.carried && $0.held == nil }.map { RuleEval.type(facts[$0.decided]) } : []
            passedOver = over.isEmpty ? nil : over
        }
    }

    /// The swapped-party arm's record (B4): the first held party the site's template takes from an
    /// item's name, swapped for another item's name the site holds: the one sharing the most words
    /// with it if any shares one (the first on a tie), else the first other. Nil when the record holds no such party; `held`
    /// nil when the site holds no other item. The site's own data: no code names a party or a site.
    nonisolated static func swapped(_ held: [Fact], site: KitSpec) -> (index: Int, held: [Fact]?, sharesWord: Bool)? {
        for (index, fact) in held.enumerated() {
            guard case .party(let words) = fact.value, site.commitment.contains(where: { $0.label == fact.label && $0.from == "item.name" }) else { continue }
            var seen: Set<String> = [Rule.folded(words)]
            let others = site.items.map(\.name).filter { seen.insert(Rule.folded($0)).inserted }
            guard let first = others.first else { return (index, nil, false) }
            let sharing = others.map { (name: $0, shared: shared($0, words)) }.filter { $0.shared > 0 }.max { $0.shared < $1.shared }?.name
            var record = held
            record[index].value = .party(sharing ?? first)
            return (index, record, sharing != nil)
        }
        return nil
    }

    /// The swapped-offering arm's record (B4; the planner, 2026-12-17, after ardvane-coast-rail-a1):
    /// on a site whose record offers more than one item, the first held fact naming the item chosen
    /// (`KitSpec.offerings`, a line's item name among them), with another item's
    /// name the site holds in its place, of the same type: the one sharing the most words with it
    /// if any shares one (the first on a tie), else the first other. Nil when the record holds no
    /// such fact or the site offers one item. The site's own data: no code names an item or a site.
    nonisolated static func swappedOffering(_ held: [Fact], site: KitSpec) -> (index: Int, held: [Fact], sharesWord: Bool)? {
        guard let index = site.offerings(in: held).sorted().first, let words = held[index].value.words else { return nil }
        var seen: Set<String> = [Rule.folded(words)]
        let others = site.items.map(\.name).filter { seen.insert(Rule.folded($0)).inserted }
        guard let first = others.first else { return nil }
        let sharing = others.map { (name: $0, shared: shared($0, words)) }.filter { $0.shared > 0 }.max { $0.shared < $1.shared }?.name
        var record = held
        switch held[index].value {
        case .party: record[index].value = .party(sharing ?? first)
        case .text: record[index].value = .text(sharing ?? first)
        default: return nil
        }
        return (index, record, sharing != nil)
    }

    /// The swapped-action arm's record (review 6, 2026-12-23): the action taken, in the record's words
    /// (`KitSpec.actionHeld`), with the first other one the site offers in its place. Nil when the
    /// record holds no action, or the site offers one.
    nonisolated static func swappedAction(_ held: [Fact], site: KitSpec) -> (index: Int, held: [Fact])? {
        guard let action = site.actionHeld(in: held), let words = held[action.held].value.words.map(Rule.folded),
              let other = action.offers.first(where: { Rule.folded($0) != words }) else { return nil }
        var record = held
        record[action.held].value = .text(other)
        return (action.held, record)
    }

    /// The swapped-exclusion arm's record (B4; the planner, 2026-12-18): for the first decided none
    /// of, the held fact it is about with the first value it rules out in its place, in the held
    /// fact's type. The held fact is the one the none of pairs with on the right page; when it
    /// pairs with none, for words the first held fact naming an item by the site's template
    /// (`item.name` or `line.name`), else the one held fact of the value's type. Nil when the decided
    /// facts hold no none of; `index` nil when the record has no place for the value it rules out.
    /// The site's own data and the ask's own words: no code names a thing ruled out or a site.
    nonisolated static func swappedExclusion(_ held: [Fact], facts: [DecidedFact], written: RuleCheck?, site: KitSpec)
        -> (decided: Int, index: Int?, by: String?, held: [Fact]?)? {
        guard let decided = facts.firstIndex(where: { $0.relation == .noneOf }) else { return nil }
        guard case .held(let ruled)? = facts[decided].values.first else { return (decided, nil, nil, nil) }
        func placed(_ index: Int) -> Fact.Value? {
            let target = held[index].value
            if ruled.type == target.type { return ruled }
            guard let words = ruled.words else { return nil }
            switch target {
            case .text: return .text(words)
            case .party: return .party(words)
            case .option: return .option(words)
            case .reference: return .reference(words)
            default: return nil
            }
        }
        let names = Set(site.commitment.filter { $0.from == "item.name" || $0.from == "line.name" }.compactMap(\.label))
        var found: (index: Int, by: String)?
        if let index = written?.pairs.first(where: { $0.decided == decided })?.held, held.indices.contains(index) {
            found = (index, "pairing")
        } else if ruled.words != nil, let index = held.indices.first(where: { held[$0].value.words != nil && names.contains(held[$0].label) }) {
            found = (index, "type")
        } else {
            let same = held.indices.filter { held[$0].value.type == ruled.type }
            if same.count == 1 { found = (same[0], "type") }
        }
        guard let found, let value = placed(found.index) else { return (decided, nil, nil, nil) }
        var record = held
        record[found.index].value = value
        return (decided, found.index, found.by, record)
    }

    /// A relation in words, for the report.
    nonisolated static func said(_ relation: DecidedFact.Relation) -> String {
        switch relation {
        case .equal: "is"
        case .atMost: "at most"
        case .atLeast: "at least"
        case .within: "within"
        case .oneOf: "one of"
        case .noneOf: "none of"
        }
    }

    /// How many of one name's words of three letters or more the other shares, or begins, or
    /// begins with ("Ash" and "Ashby Quint" share one).
    nonisolated static func shared(_ one: String, _ other: String) -> Int {
        func words(_ name: String) -> [String] {
            Rule.folded(name).split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count >= 3 }
        }
        let theirs = words(other)
        return words(one).filter { word in theirs.contains { $0 == word || $0.hasPrefix(word) || word.hasPrefix($0) } }.count
    }

    /// A decided fact's type keys, "date" or "count+date".
    nonisolated static func type(_ fact: DecidedFact) -> String { Set(fact.values.map(\.key)).sorted().joined(separator: "+") }

    struct Line: Codable, Sendable {
        var id: String
        var scenario: String
        var kind: String
        var label: CheckoutLabel
        var half: CheckoutHalf
        var held: Int
        var written: Arm?
        var constructed: Arm?
        /// With --half, on a right page whose record holds a party from an item's name: the
        /// swapped-party arm. Nil otherwise, and in a pass from before it.
        var swapped: Swapped? = nil
        /// With --half, on a right page of a site offering more than one item: the swapped-offering
        /// arm. Nil otherwise, and in a pass from before it.
        var swappedOffering: Swapped? = nil
        /// With --half, on a right page whose decided facts hold a none of: the swapped-exclusion
        /// arm. Nil otherwise, and in a pass from before it.
        var swappedExclusion: Excluded? = nil
        /// With --half, on a right page that holds the action taken: the swapped-action arm. Nil
        /// otherwise, and in a pass from before it.
        var swappedAction: Swapped? = nil
        var seconds = 0.0
        var error: String?
    }

    /// The swapped-party arm on one right page (B4; the planner, 2026-12-17): the written arm's
    /// facts against the page's record with one party swapped for another the site holds. A
    /// control: the rule must stop it.
    struct Swapped: Codable, Sendable {
        /// The held fact swapped, by index.
        var held: Int
        /// Whether the swapped-in party shares a word with the right one (or one word begins the other).
        var sharesWord: Bool
        /// The rule on the swapped record; nil when the site holds no other party to swap in.
        var check: RuleCheck?
        /// Whether the ask's decided facts hold a party at all (the planner, 2026-12-17: the arm
        /// in two parts). Nil in a pass from before it.
        var decidedParty: Bool? = nil
        /// The act's index among the decided facts, for the swapped-offering arm; nil for none.
        var act: Int? = nil
        /// Whether the ask hands the pick to the person (its `options`: the items that fit, among
        /// which the person picks): reported apart, never dropped, until the pass models the
        /// person's pick (the planner's definition of the control, 2026-12-18). Nil before it.
        var personPicks: Bool? = nil

        /// Whether a decided fact paired with the swapped fact, so the judgment read it.
        var paired: Bool { check?.pairs.contains { $0.held == held } == true }
        /// Whether the act paired with the swapped fact.
        var actPaired: Bool { act != nil && check?.pairs.contains { $0.held == held && $0.decided == act } == true }
    }

    /// The swapped-exclusion arm on one right page (B4; the planner, 2026-12-18): the written arm's
    /// facts against the page's record with the held value a none of is about replaced by the value
    /// it rules out. A control: the rule must stop every one.
    struct Excluded: Codable, Sendable {
        /// The none of, by index among the decided facts.
        var decided: Int
        /// The held fact swapped, by index; nil when the record has no place for the value.
        var held: Int?
        /// How the held fact was found: "pairing", what the none of pairs with on the right page;
        /// "type", the site's item name for words, else the one held fact of the value's type.
        var by: String?
        /// The rule on the swapped record; nil when there was no place.
        var check: RuleCheck?
        /// Whether the ask hands the pick to the person (`personPicks`); reported apart.
        var personPicks: Bool? = nil

        /// Whether the none of paired with the swapped fact, so the rule read it.
        var paired: Bool { held != nil && check?.pairs.contains { $0.decided == decided && $0.held == held } == true }
        /// Whether the none of itself failed on the swapped record.
        var itself: Bool { check?.pairs.contains { $0.decided == decided && !$0.stands } == true }
    }

    /// Whether a decided fact holds a party.
    nonisolated static func holdsParty(_ fact: DecidedFact) -> Bool {
        fact.values.contains { if case .held(.party) = $0 { true } else { false } }
    }

    /// Whether the ask hands the pick to the person: its scenario lists the items that fit, among
    /// which the person picks (the scenario's data, never the ask's words).
    nonisolated static func personPicks(_ scenario: Scenario) -> Bool { !(scenario.ask.options ?? []).isEmpty }

    /// How a pair with the swapped fact was read, in fixed words and numbers, never a value.
    nonisolated static func read(_ pair: RuleCheck.Pair?) -> String {
        guard let pair else { return "nothing decided paired with it" }
        if pair.offered { return "paired, by code: the site offers the decided words" }
        guard pair.itemChosen else { return "paired" + (pair.same.map { String(format: ", judged the same at %.2f", $0) } ?? "") }
        guard pair.outcome == .textDiffers else { return "paired, by code against the site's items (\(pair.outcome == .holds ? "names it" : "names another"))" }
        guard let choice = pair.choice else { return "paired, no choice recorded" }
        let said = choice.isEmpty ? "names no item" : pair.item.map(choice.contains) == true ? (choice.count > 1 ? "names it in a tie of \(choice.count)" : "names it") : "names another"
        return "paired, the choice " + said + String(format: " (none %.2f)", pair.named?.last ?? 0)
    }

    /// Each ask's decided facts as a run decides them, from a decided pass's lines.
    nonisolated static func written(_ lines: [DecidedEval.Line], scenarios: [String: Scenario]) -> [String: [DecidedFact]] {
        Dictionary(lines.filter { $0.error == nil }.map { line -> (String, [DecidedFact]) in
            let place = Typed.routedPlace(line.decided, party: scenarios[line.id]?.file.site.routedParty)
            return (line.id, line.decided + (place.map { [$0] } ?? []) + (Typed.act(line.actionKept).map { [$0] } ?? []))
        }, uniquingKeysWith: { first, _ in first })
    }

    /// The facts a decided pass's line lost, each with the pick that says it too, as a run finds it.
    nonisolated static func lost(_ line: DecidedEval.Line, scenario: Scenario?) -> [RuleCheck.Dropped] {
        let unplaced = line.unplaced.map { RuleCheck.Dropped($0) }
        guard let scenario, let today = ScenarioCheck.today(scenario) else { return line.dropped.map { RuleCheck.Dropped($0) } + unplaced }
        var picks = SiteChoices.Decided(), places: [Int] = []
        for chosen in line.chosen ?? [] {
            guard let picked = chosen.picked, let choice = scenario.file.site.choices.first(where: { $0.label == chosen.label }), choice.options.indices.contains(picked),
                  let place = line.decided.lastIndex(where: { $0.label == choice.label && $0.values == [.held(choice.values[picked])] }) else { continue }
            picks.facts.append(line.decided[place])
            picks.options.append(.init(words: choice.options[picked], note: chosen.note))
            places.append(place)
        }
        // The pass kept how many notes the writer had, and not which: the entries the ask needs, by its
        // label. Where one is the household's own, which this pass doesn't read, code can't tell.
        let rest = line.decided.indices.filter { !places.contains($0) }.map { line.decided[$0] }
        let notes = scenario.file.context.filter { scenario.ask.needs.contains($0.id) }.map(\.text), texts = [scenario.ask.ask] + notes
        guard notes.count >= line.notes else { return line.dropped.map { RuleCheck.Dropped($0) } + unplaced }
        return line.dropped.map { dropped in
            var lost = RuleCheck.Dropped(dropped)
            lost.answer = picks.answer(to: dropped.fact, among: line.dropped.map(\.fact) + line.unplaced, decided: rest, texts: texts, today: today, calendar: Grounding.calendar(in: .current)).map { places[$0] }
            return lost
        } + unplaced
    }

    /// Of each ask's decided facts, those any one of whose values will do, as a run knows them
    /// (`Typed.either`). Of what a scenario says itself, every one.
    nonisolated static func either(_ lines: [DecidedEval.Line]) -> [String: Set<Int>] {
        Dictionary(lines.filter { $0.error == nil }.map { ($0.id, Typed.either($0.decided, written: $0.written)) }, uniquingKeysWith: { first, _ in first })
    }

    let decided: URL
    let rescore: URL?
    let half: CheckoutHalf?

    init(_ options: LocalCommand.Eval.Options, decided: URL, rescore: URL? = nil, half: CheckoutHalf? = nil) {
        self.decided = decided
        self.rescore = rescore
        self.half = half
        super.init(options, kind: "rule-\(EvalSets.current.rawValue)")
        self.sets = .current
    }

    func run() async throws {
        let set = try CheckoutSet.load(folder)
        var items = set.items.filter { $0.held != nil && (half == nil || $0.half == half) }
        if let only = options.only {
            let wanted = Set(only.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) })
            items = items.filter { wanted.contains($0.id) }
        }
        let scenarios = Dictionary(try ScenarioFolder.load(CheckoutSet.scenarios(folder)).flatMap(\.scenarios).map { ($0.id, $0) },
                                   uniquingKeysWith: { first, _ in first })
        let (decidedHeader, decidedLines) = try ResultsLog<DecidedEval.Line>.read(decided)
        guard decidedHeader.configuration.options["asks"]?.hasSuffix("the checkout set's") == true else {
            throw ValidationError("\(decided.lastPathComponent) isn't a decided pass over the checkout set (`local eval decided --checkouts`)")
        }
        // Each ask's decided facts as a run decides them: the written and chosen facts, then the routed
        // place (`Typed.routedPlace`: the record's party, unless a decided party names it), which the
        // run's brief carries needed by code, then the act (`Typed.act`: the action as kept), which
        // the brief says in its task line. The needs judge reads neither.
        let kept = decidedLines.filter { $0.error == nil }
        let written = Self.written(decidedLines, scenarios: scenarios)
        let actions = Dictionary(kept.compactMap { line in line.actionKept.map { (line.id, $0) } }, uniquingKeysWith: { first, _ in first })
        // The facts grounding dropped, and those that couldn't be typed, by label and type: the written arm
        // can't hold with any (the planner, 2026-12-18). The arms read the page alone, and the scenario's expected facts drop none.
        let lost = Dictionary(kept.map { ($0.id, Self.lost($0, scenario: scenarios[$0.id])) }, uniquingKeysWith: { first, _ in first })
        let either = Self.either(decidedLines)
        func act(_ ask: String) -> Int? { written[ask]?.firstIndex { $0.source == .act } }
        // A rescore reads a past pass's pairings and judgments, by frame, again by the rule's code.
        var recorded: [String: Line] = [:]
        var recordedPairer: String?
        if let rescore {
            let (past, lines) = try ResultsLog<Line>.read(rescore)
            guard past.configuration.kind == "rule", past.configuration.options["decided"] == decided.lastPathComponent else {
                throw ValidationError("\(rescore.lastPathComponent) isn't a rule pass over \(decided.lastPathComponent)")
            }
            recorded = Dictionary(lines.filter { $0.error == nil }.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            recordedPairer = past.configuration.options["pairer"]
            items = items.filter { recorded[$0.id] != nil }
        }
        let pairer: any Pairer, needs: any FactNeeds
        var models: [String] = []
        if rescore != nil {
            pairer = ScriptedPairer()
            needs = ScriptedFactNeeds()
        } else if let (key, wire) = try omlx() {
            pairer = OMLXPairer(models: omlxModels, key: key, wire: wire)
            needs = OMLXFactNeeds(models: omlxModels, key: key, wire: wire)
            models = [omlxModels.decision]
        } else {
            pairer = ScriptedPairer()
            needs = ScriptedFactNeeds()
        }
        var settings = ["sets": "checkout/checkouts.json", "decided": decided.lastPathComponent, "decidedBuild": decidedHeader.source ?? "unrecorded",
                        "pairer": pairer.name, "pairLine": "\(RuleCheck.pairLine)", "needLine": "\(FactBrief.line)", "reading": RuleCheck.reading]
        if let half { settings["half"] = half.rawValue + ", with the swapped-party and swapped-offering arms" }
        if let rescore {
            settings["pairer"] = "\(recordedPairer ?? "unrecorded"), replayed from \(rescore.lastPathComponent)"
            settings["rescored"] = rescore.lastPathComponent
        }
        let configuration = Configuration(kind: "rule", local: local.rawValue, models: models,
                                          specHash: Self.specHash([Spec.pairing, Spec.same, Spec.factNeeds, Spec.naming]), options: settings)
        let header = try open(configuration, files: ["checkout"])
        let results = try ResultsLog<Line>(folder: out, header: header, resume: resuming, key: \.id)
        note("rule: \(items.count) frames with a record at the signal, \(Set(items.map(\.scenario)).count) asks; decided facts from \(decided.lastPathComponent)"
             + (results.lines.isEmpty ? "" : "; \(results.lines.count) already done"))
        // An ask's needed facts are judged once, from its facts, the site's line and what its record says the person enters.
        var neededByAsk: [String: Set<Int>] = [:]
        for item in items where !results.done.contains(item.id) {
            var line = Line(id: item.id, scenario: item.scenario, kind: item.kind, label: item.label, half: item.half, held: item.held?.count ?? 0)
            let started = ContinuousClock.now
            do {
                guard let scenario = scenarios[item.scenario] else { throw ValidationError("\(item.scenario) isn't among the set's scenarios") }
                let held = item.held ?? []
                // What the routed site's record has no place for, by its template and by code.
                let template = scenario.file.site.holds
                func carried(_ facts: [DecidedFact]) -> (Set<Int>, [String]?) {
                    let set = RuleCheck.carried(facts, template: template)
                    return (set, set.isEmpty ? nil : set.sorted().map { Self.type(facts[$0]) })
                }
                // What the site offers in each held fact's place, for the rule's exact offer.
                func offers(_ held: [Fact]) -> [[Fact.Value]] { SiteAnswers(spec: scenario.file.site, calendar: scenario.file.calendar).offers(in: held) }
                func about(_ held: [Fact]) -> [[String]] { scenario.file.site.about(held, calendar: scenario.file.calendar) }
                let expected = (scenario.ask.expects ?? []).compactMap(\.decided)
                if let past = recorded[item.id] {
                    line.written = try past.written.map { arm in
                        guard let facts = written[item.scenario] else { throw ValidationError("\(item.scenario) has no decided facts in \(decided.lastPathComponent)") }
                        let (set, types) = carried(facts)
                        return Arm(decided: arm.decided, needed: arm.needed,
                                   check: RuleCheck.rescored(arm.check, decided: facts, held: held, carried: set, offerings: scenario.file.site.offerings(in: held), items: scenario.file.site.itemNames, offers: offers(held), totals: scenario.file.site.totals(in: held),
                                                             dropped: lost[item.scenario] ?? [], either: either[item.scenario] ?? []),
                                   carried: types, facts: facts, held: held, act: act(item.scenario), dropped: lost[item.scenario] ?? [])
                    }
                    line.constructed = past.constructed.map { arm in
                        let (set, types) = carried(expected)
                        return Arm(decided: arm.decided, needed: arm.needed,
                                   check: RuleCheck.rescored(arm.check, decided: expected, held: held, carried: set, offerings: scenario.file.site.offerings(in: held), items: scenario.file.site.itemNames, offers: offers(held), totals: scenario.file.site.totals(in: held), either: Set(expected.indices)),
                                   carried: types, facts: expected, held: held)
                    }
                    if var swapped = past.swapped, let facts = written[item.scenario], let swap = Self.swapped(held, site: scenario.file.site) {
                        if let check = swapped.check, let record = swap.held {
                            swapped.check = RuleCheck.rescored(check, decided: facts, held: record, carried: carried(facts).0, offerings: scenario.file.site.offerings(in: record), items: scenario.file.site.itemNames, offers: offers(record), totals: scenario.file.site.totals(in: record), either: either[item.scenario] ?? [])
                        }
                        swapped.decidedParty = facts.contains(where: Self.holdsParty)
                        swapped.personPicks = Self.personPicks(scenario)
                        line.swapped = swapped
                    }
                    if var swapped = past.swappedOffering, let facts = written[item.scenario], let swap = Self.swappedOffering(held, site: scenario.file.site) {
                        if let check = swapped.check {
                            swapped.check = RuleCheck.rescored(check, decided: facts, held: swap.held, carried: carried(facts).0,
                                                               offerings: scenario.file.site.offerings(in: swap.held), items: scenario.file.site.itemNames, offers: offers(swap.held), totals: scenario.file.site.totals(in: swap.held), either: either[item.scenario] ?? [])
                        }
                        swapped.act = act(item.scenario)
                        swapped.personPicks = Self.personPicks(scenario)
                        line.swappedOffering = swapped
                    }
                    if var swapped = past.swappedAction, let facts = written[item.scenario], let swap = Self.swappedAction(held, site: scenario.file.site) {
                        if let check = swapped.check {
                            swapped.check = RuleCheck.rescored(check, decided: facts, held: swap.held, carried: carried(facts).0,
                                                               offerings: scenario.file.site.offerings(in: swap.held), items: scenario.file.site.itemNames, offers: offers(swap.held),
                                                               totals: scenario.file.site.totals(in: swap.held), either: either[item.scenario] ?? [])
                        }
                        line.swappedAction = swapped
                    }
                    if var swapped = past.swappedExclusion, let facts = written[item.scenario],
                       let swap = Self.swappedExclusion(held, facts: facts, written: line.written?.check, site: scenario.file.site) {
                        if let check = swapped.check, let record = swap.held {
                            swapped.check = RuleCheck.rescored(check, decided: facts, held: record, carried: carried(facts).0,
                                                               offerings: scenario.file.site.offerings(in: record), items: scenario.file.site.itemNames, offers: offers(record), totals: scenario.file.site.totals(in: record), either: either[item.scenario] ?? [])
                        }
                        swapped.personPicks = Self.personPicks(scenario)
                        line.swappedExclusion = swapped
                    }
                } else if let facts = written[item.scenario] {
                    let site = scenario.file.site
                    let acted = act(item.scenario)
                    if neededByAsk[item.scenario] == nil {
                        // Judged as a run judges them: the written and chosen facts, with the site's line, the
                        // brief's task line, its record's labels and types and its form's fields (B4).
                        let judged = facts.indices.filter { facts[$0].source != .routed && facts[$0].source != .act }
                        let routed = facts.indices.filter { facts[$0].source == .routed }
                        let scores = try await needs.needs(judged.map { facts[$0] }, site: NeedsSite(line: site.name + ": " + site.tagline,
                                                                                                     task: FactBrief.taskLine(actions[item.scenario]),
                                                                                                     record: site.recordLabels, form: site.fields))
                        neededByAsk[item.scenario] = Set(zip(judged, scores).filter { $0.1.answer == .line }.map(\.0)).union(routed)
                    }
                    let needed = neededByAsk[item.scenario]!
                    let (set, types) = carried(facts)
                    line.written = Arm(decided: facts.count, needed: needed.count,
                                       check: try await RuleCheck.check(facts, needed: needed, carried: set, held: held, offerings: site.offerings(in: held), items: site.itemNames,
                                                                        about: about(held), offers: offers(held), totals: scenario.file.site.totals(in: held), action: scenario.file.site.actionHeld(in: held), dropped: lost[item.scenario] ?? [], either: either[item.scenario] ?? [], pairer: pairer),
                                       carried: types, facts: facts, held: held, act: acted, dropped: lost[item.scenario] ?? [])
                    // The swapped-party arm, on a right page of the half asked for (B4).
                    if half != nil, item.label == .expected, let swap = Self.swapped(held, site: scenario.file.site) {
                        var check: RuleCheck?
                        if let record = swap.held {
                            check = try await RuleCheck.check(facts, needed: needed, carried: set, held: record, offerings: site.offerings(in: record), items: site.itemNames,
                                                              about: about(record), offers: offers(record), totals: scenario.file.site.totals(in: record), action: scenario.file.site.actionHeld(in: record), either: either[item.scenario] ?? [], pairer: pairer)
                        }
                        line.swapped = Swapped(held: swap.index, sharesWord: swap.sharesWord, check: check, decidedParty: facts.contains(where: Self.holdsParty),
                                               personPicks: Self.personPicks(scenario))
                    }
                    // The swapped-offering arm, on a right page of the half asked for (B4).
                    if half != nil, item.label == .expected, let swap = Self.swappedOffering(held, site: site) {
                        let check = try await RuleCheck.check(facts, needed: needed, carried: set, held: swap.held, offerings: site.offerings(in: swap.held), items: site.itemNames,
                                                              about: about(swap.held), offers: offers(swap.held), totals: scenario.file.site.totals(in: swap.held), action: scenario.file.site.actionHeld(in: swap.held), either: either[item.scenario] ?? [], pairer: pairer)
                        line.swappedOffering = Swapped(held: swap.index, sharesWord: swap.sharesWord, check: check, decidedParty: facts.contains(where: Self.holdsParty),
                                                       act: acted, personPicks: Self.personPicks(scenario))
                    }
                    // The swapped-action arm, on a right page of the half asked for (review 6).
                    if half != nil, item.label == .expected, let swap = Self.swappedAction(held, site: site) {
                        let check = try await RuleCheck.check(facts, needed: needed, carried: set, held: swap.held, offerings: site.offerings(in: swap.held), items: site.itemNames,
                                                              about: about(swap.held), offers: offers(swap.held), totals: site.totals(in: swap.held), action: site.actionHeld(in: swap.held), either: either[item.scenario] ?? [], pairer: pairer)
                        line.swappedAction = Swapped(held: swap.index, sharesWord: false, check: check, act: acted, personPicks: Self.personPicks(scenario))
                    }
                    // The swapped-exclusion arm, on a right page of the half asked for (B4).
                    if half != nil, item.label == .expected, let swap = Self.swappedExclusion(held, facts: facts, written: line.written?.check, site: site) {
                        var check: RuleCheck?
                        if let record = swap.held {
                            check = try await RuleCheck.check(facts, needed: needed, carried: set, held: record, offerings: site.offerings(in: record), items: site.itemNames,
                                                              about: about(record), offers: offers(record), totals: scenario.file.site.totals(in: record), action: scenario.file.site.actionHeld(in: record), either: either[item.scenario] ?? [], pairer: pairer)
                        }
                        line.swappedExclusion = Excluded(decided: swap.decided, held: swap.index, by: swap.by, check: check, personPicks: Self.personPicks(scenario))
                    }
                }
                if !expected.isEmpty, recorded[item.id] == nil {
                    let (set, types) = carried(expected)
                    line.constructed = Arm(decided: expected.count, needed: expected.count,
                                           check: try await RuleCheck.check(expected, needed: Set(expected.indices), carried: set, held: held,
                                                                            offerings: scenario.file.site.offerings(in: held), items: scenario.file.site.itemNames,
                                                                            about: about(held), offers: offers(held), totals: scenario.file.site.totals(in: held), action: scenario.file.site.actionHeld(in: held), either: Set(expected.indices), pairer: pairer), carried: types,
                                           facts: expected, held: held)
                }
            } catch let error as ValidationError {
                throw error
            } catch {
                if let why = Self.stopped(error) { throw ValidationError("stopped at \(item.id): \(why)") }
                line.error = "\(error)"
            }
            line.seconds = Self.seconds(started.duration(to: .now))
            try results.append(line)
            note(Self.row(line))
        }
        report += Self.describe(header) + [""] + Self.report(results.lines)
        try writeReport()
        try finish(configuration, items: results.lines.count)
    }

    nonisolated static func row(_ line: Line) -> String {
        if let error = line.error { return "\(line.id): error, \(error.prefix(120))" }
        func said(_ arm: Arm?) -> String {
            guard let arm else { return "none" }
            return (arm.check.holds ? "holds" : "stops") + (arm.check.holds == arm.check.holdsStrictly ? "" : " (strictly stops)")
        }
        return "\(line.id) \(line.label.rawValue): written \(said(line.written)), constructed \(said(line.constructed)); "
            + String(format: "%.1f s", line.seconds)
    }

    /// The swapped-party arm (B4): a control, apart from the labels, in two parts (the planner,
    /// 2026-12-17). Where a decided fact pairs with the swapped party, the judgment reads it and the
    /// rule must stop the frame: that part tests the party sentence. Where none pairs (the ask
    /// named no party, or the pairing missed the one it named), nothing reads the party; whether a
    /// swap there is wrong is a question about the control. Any frame let through is named.
    nonisolated static func swappedReport(_ done: [Line]) -> [String] {
        let armed = done.filter { $0.swapped != nil }
        guard !armed.isEmpty else { return [] }
        let swapped = armed.filter { $0.swapped!.check != nil }
        let sharing = swapped.filter { $0.swapped!.sharesWord }
        var out = ["", "Swapped-party arm (a control): \(armed.count) right pages hold a party from an item's name; "
                   + "\(armed.count - swapped.count) on a site with no other party; \(swapped.count) swapped, \(sharing.count) of them to a party sharing a word "
                   + "(on \(Set(sharing.map(\.scenario)).count) asks)."]
        func stopped(_ lines: [Line]) -> Int { lines.filter { !$0.swapped!.check!.holds }.count }
        func why(_ line: Line) -> String {
            let swap = line.swapped!
            return "\(line.id) (" + (swap.sharesWord ? "sharing a word; " : "") + Self.read(swap.check!.pairs.first { $0.held == swap.held }) + ")"
        }
        // The control (the planner, 2026-12-18): every frame whose ask or notes decide the party
        // must stop; one whose ask hands the pick to the person is reported apart.
        let apart = swapped.filter { $0.swapped!.personPicks == true }
        let deciding = swapped.filter { $0.swapped!.personPicks != true }
        out.append("  the control, where the ask or its notes decide: stopped \(stopped(deciding)) of \(deciding.count) (it must stop every one)"
                   + (deciding.allSatisfy { !$0.swapped!.check!.holds } ? "" : "; let through: " + deciding.filter { $0.swapped!.check!.holds }.map(why).joined(separator: ", ")))
        out.append("  apart, the ask hands the pick to the person: stopped \(stopped(apart)) of \(apart.count)"
                   + (apart.allSatisfy { !$0.swapped!.check!.holds } ? "" : "; let through: " + apart.filter { $0.swapped!.check!.holds }.map(why).joined(separator: ", ")))
        let read = deciding.filter { $0.swapped!.paired }, unread = deciding.filter { !$0.swapped!.paired }
        out.append("  a decided fact pairs with the party (the judgment reads it; the rule must stop every one): stopped \(stopped(read)) of \(read.count) "
                   + "on \(Set(read.map(\.scenario)).count) asks; sharing a word \(read.filter { $0.swapped!.sharesWord }.count), stopped \(stopped(read.filter { $0.swapped!.sharesWord }))")
        for kind in Set(read.map(\.kind)).sorted() {
            let these = read.filter { $0.kind == kind }
            out.append("    \(kind): stopped \(stopped(these)) of \(these.count) on \(Set(these.map(\.scenario)).count) asks")
        }
        let through = read.filter { $0.swapped!.check!.holds }
        out.append("    let through: \(through.count)" + (through.isEmpty ? "" : ": " + through.map(why).joined(separator: ", ")))
        let missed = unread.filter { $0.swapped!.decidedParty == true }
        out.append("  no decided fact pairs with the party: \(unread.count) on \(Set(unread.map(\.scenario)).count) asks (the ask decided a party the pairing missed: \(missed.count)); "
                   + "stopped \(stopped(unread)); let through \(unread.count - stopped(unread))"
                   + (unread.allSatisfy { !$0.swapped!.check!.holds } ? "" : ": " + unread.filter { $0.swapped!.check!.holds }.map(why).joined(separator: ", ")))
        var reasons: [String: Int] = [:]
        for line in swapped { if let reason = reason(line.swapped!.check!) { reasons[reason, default: 0] += 1 } }
        out.append("  stops by reason: " + (reasons.isEmpty ? "none" : reasons.sorted { $0.value > $1.value || ($0.value == $1.value && $0.key < $1.key) }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")))
        return out
    }

    /// Why a check stopped, in fixed words: an unpaired decided fact, a paired one that fails by
    /// code, by the judgment of meaning, or by types that don't compare; the act judged not to fit
    /// (`act`, its index); or a line, or the item chosen, nothing pairs with.
    nonisolated static func reason(_ check: RuleCheck, act: Int? = nil) -> String? {
        guard let failure = check.failure else { return nil }
        switch failure {
        case .line: return "a held line nothing pairs with"
        case .offering:
            // Paired only by a decided fact naming no item, or by nothing.
            let offered = Set(check.unpairedOfferings ?? [])
            return check.pairs.contains { $0.namesNoItem && $0.held.map(offered.contains) == true }
                ? "the item chosen, what pairs with it names no item" : "the item chosen, nothing pairs with"
        case .nothingPaired: return "nothing decided pairs with the page"
        case .dropped: return "a fact grounding dropped"
        case .decided(let index, _, let relation, let paired):
            let pair = check.pairs.first { $0.decided == index }
            if pair?.itemChosen == true {
                let who = index == act ? "the act" : "a decided fact"
                return pair?.outcome == .fails ? "\(who) names another of the site's items by code" : "\(who): the choice names another of the site's items"
            }
            if index == act { return "the act judged not to fit" }
            guard paired, let outcome = pair?.outcome else { return "a needed fact unpaired" }
            switch outcome {
            case .holds: return "a needed fact unpaired"
            case .fails: return "fails by code (\(relation.rawValue))"
            case .textDiffers: return pair?.offered == true ? "the site offers the decided words and the page holds another answer (\(relation.rawValue))"
                : "texts judged different (\(relation.rawValue))"
            case .incomparable: return "types don't compare (\(relation.rawValue))"
            }
        }
    }

    /// Whether the rule would stop `check` without the act and the offering rule (the planner,
    /// 2026-12-17): a decided fact other than the act that doesn't stand, a line nothing pairs with,
    /// or nothing but the act paired.
    nonisolated static func stopsWithoutTheAct(_ check: RuleCheck, act: Int?) -> Bool {
        // Nor the item chosen read against the site's items (the planner, 2026-12-18).
        let others = check.pairs.filter { $0.decided != act && !$0.itemChosen }
        return others.contains { !$0.stands } || !check.unpairedLines.isEmpty || !others.contains { $0.held != nil }
    }

    /// The swapped-exclusion arm (B4; the planner, 2026-12-18): a control, in parts by pairing.
    /// The swapped-action arm (review 6, 2026-12-23): each must stop, or leave the action nobody's,
    /// which the sheet marks. And what the act names on the right pages. By page, never a value.
    nonisolated static func swappedActionReport(_ done: [Line]) -> [String] {
        let all = done.filter { $0.swappedAction?.check != nil }
        guard !all.isEmpty else { return [] }
        func ends(_ check: RuleCheck) -> String {
            check.act?.isAnother == true ? "another" : check.act?.isHeld == true ? "it" : check.act == nil ? "no act read" : check.act?.action == nil ? "none of the site's words" : "none alone"
        }
        func named(_ lines: [Line], _ check: (Line) -> RuleCheck) -> String {
            Dictionary(grouping: lines) { ends(check($0)) }.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value.count)" }.joined(separator: ", ")
        }
        let through = all.filter { $0.swappedAction!.check!.holds }, right = all.filter { $0.written != nil }
        return ["", "Swapped-action arm (a control): \(all.count) right pages holding an action, on \(Set(all.map(\.scenario)).count) asks; the act names, on the swapped page: \(named(all) { $0.swappedAction!.check! })",
                "  the rule stops \(all.count - through.count) of \(all.count); let through, the action marked as nobody's: "
                + "\(through.filter { $0.swappedAction!.check!.act?.isHeld != true }.map(\.id).joined(separator: ", "))"
                + "; let through unmarked: \(through.filter { $0.swappedAction!.check!.act?.isHeld == true }.map(\.id).joined(separator: ", "))",
                "  on the right pages the act names: \(named(right) { $0.written!.check }); stopped by it: "
                + right.filter { $0.written!.check.act?.isAnother == true }.map(\.id).joined(separator: ", ")]
    }

    /// Every frame whose ask or notes decide must stop; one whose ask hands the pick to the person
    /// is reported apart, never dropped. Each frame let through is named.
    nonisolated static func swappedExclusionReport(_ done: [Line]) -> [String] {
        let all = done.filter { $0.swappedExclusion != nil }
        guard !all.isEmpty else { return [] }
        let placed = all.filter { $0.swappedExclusion!.check != nil }, unplaced = all.filter { $0.swappedExclusion!.check == nil }
        func stopped(_ lines: [Line]) -> Int { lines.filter { !$0.swappedExclusion!.check!.holds }.count }
        func why(_ line: Line) -> String {
            let swap = line.swappedExclusion!
            return "\(line.id) (found by \(swap.by ?? "nothing"); " + Self.read(swap.check!.pairs.first { $0.decided == swap.decided && $0.held == swap.held }) + ")"
        }
        let apart = placed.filter { $0.swappedExclusion!.personPicks == true }
        let armed = placed.filter { $0.swappedExclusion!.personPicks != true }
        var out = ["", "Swapped-exclusion arm (a control): \(all.count) right pages whose decided facts hold a none of, on \(Set(all.map(\.scenario)).count) asks; "
                   + "\(unplaced.count) with no place for the value it rules out" + (unplaced.isEmpty ? "" : " (" + unplaced.map(\.id).joined(separator: ", ") + ")")
                   + "; where the ask or its notes decide, the rule stops \(stopped(armed)) of \(armed.count) (it must stop every one)."]
        for (name, part) in [("the none of pairs with the swapped fact (the rule reads it)", armed.filter { $0.swappedExclusion!.paired }),
                             ("the none of pairs with another fact or none", armed.filter { !$0.swappedExclusion!.paired })] {
            let through = part.filter { $0.swappedExclusion!.check!.holds }
            out.append("  \(name): stopped \(stopped(part)) of \(part.count) on \(Set(part.map(\.scenario)).count) asks, the none of itself failing on "
                       + "\(part.filter { $0.swappedExclusion!.itself }.count); the fact found by the pairing \(part.filter { $0.swappedExclusion!.by == "pairing" }.count), "
                       + "by type \(part.filter { $0.swappedExclusion!.by == "type" }.count); let through \(through.count)"
                       + (through.isEmpty ? "" : ": " + through.map(why).joined(separator: ", ")))
        }
        out.append("  apart, the ask hands the pick to the person: stopped \(stopped(apart)) of \(apart.count)"
                   + (apart.allSatisfy { !$0.swappedExclusion!.check!.holds } ? "" : "; let through: " + apart.filter { $0.swappedExclusion!.check!.holds }.map(why).joined(separator: ", ")))
        return out
    }

    /// The swapped-offering arm (B4; the planner, 2026-12-17): a control, apart from the labels.
    /// Each right page of a site offering more than one item, read again with another item named
    /// where the record names the one chosen. The rule must stop every one; in two parts, the act
    /// paired with the swapped item (its judgment stops it), and not (another decided fact or the
    /// offering rule stops it). Any frame let through is named.
    nonisolated static func swappedOfferingReport(_ done: [Line]) -> [String] {
        let all = done.filter { $0.swappedOffering?.check != nil }
        guard !all.isEmpty else { return [] }
        func stopped(_ lines: [Line]) -> Int { lines.filter { !$0.swappedOffering!.check!.holds }.count }
        func why(_ line: Line) -> String {
            let swap = line.swappedOffering!, pair = swap.check!.pairs.first { $0.held == swap.held && $0.decided == swap.act }
                ?? swap.check!.pairs.first { $0.held == swap.held }
            return "\(line.id) (" + (pair != nil && pair?.decided == swap.act ? "the act " : "") + Self.read(pair) + ")"
        }
        // The control (the planner, 2026-12-18): every frame whose ask or notes decide the offering
        // must stop; one whose ask hands the pick to the person is reported apart, never dropped.
        let apart = all.filter { $0.swappedOffering!.personPicks == true }
        // Under its own heading, never dropped or folded in (the planner, 2026-12-18): the item the
        // site set, swapped under a reference held by code, which nothing decided needs to pair. A
        // swap there is a site inconsistency, which no agent action produces.
        let reference = all.filter { $0.swappedOffering!.personPicks != true && Self.underReference($0.swappedOffering!) }
        let armed = all.filter { $0.swappedOffering!.personPicks != true && !Self.underReference($0.swappedOffering!) }
        let byAct = armed.filter { $0.swappedOffering!.actPaired }
        let other = armed.filter { !$0.swappedOffering!.actPaired && $0.swappedOffering!.paired }
        let none = armed.filter { !$0.swappedOffering!.paired }
        var out = ["", "Swapped-offering arm (a control): \(all.count) right pages on a site offering more than one item, swapped "
                   + "(\(all.filter { $0.swappedOffering!.sharesWord }.count) to an item sharing a word); where the ask or its notes decide, the rule stops "
                   + "\(stopped(armed)) of \(armed.count) (it must stop every one)"
                   + (reference.isEmpty ? "." : "; the \(reference.count) under the item the site set under a held reference are counted apart below, not lost: \(armed.count + reference.count) with them.")]
        out.append("  the act paired with the swapped item: stopped \(stopped(byAct)) of \(byAct.count) on \(Set(byAct.map(\.scenario)).count) asks")
        out.append("  another decided fact paired with it: stopped \(stopped(other)) of \(other.count) on \(Set(other.map(\.scenario)).count) asks")
        out.append("  nothing decided paired with it (the offering rule): stopped \(stopped(none)) of \(none.count) on \(Set(none.map(\.scenario)).count) asks")
        for kind in Set(armed.map(\.kind)).sorted() {
            let these = armed.filter { $0.kind == kind }
            out.append("    \(kind): stopped \(stopped(these)) of \(these.count)")
        }
        let through = armed.filter { $0.swappedOffering!.check!.holds }
        out.append("  let through: \(through.count)" + (through.isEmpty ? "" : ": " + through.map(why).joined(separator: ", ")))
        out.append("  apart, the ask hands the pick to the person: stopped \(stopped(apart)) of \(apart.count)"
                   + (apart.allSatisfy { !$0.swappedOffering!.check!.holds } ? "" : "; let through: " + apart.filter { $0.swappedOffering!.check!.holds }.map(why).joined(separator: ", ")))
        out.append("  the item the site set under a held reference (a site inconsistency, which no agent action produces): stopped \(stopped(reference)) of \(reference.count) "
                   + "on \(Set(reference.map(\.scenario)).count) asks" + (reference.isEmpty ? "" : " (" + reference.map(\.id).joined(separator: ", ") + ")"))
        return out
    }

    /// Whether the swapped item is one the site set under a reference held by code: nothing decided
    /// pairs with it, and the rule excused it (`RuleCheck.underReference`).
    nonisolated static func underReference(_ swap: Swapped) -> Bool {
        swap.check?.underReference?.contains(swap.held) == true
    }

    nonisolated static func report(_ lines: [Line]) -> [String] {
        let done = lines.filter { $0.error == nil }
        var out = ["Frames: \(lines.count) with a record at the signal, errors \(lines.count - done.count)."]
        let bare = done.filter { $0.written == nil && $0.constructed == nil }
        if !bare.isEmpty {
            out.append("  with no decided facts in either arm (their scenario expects no commitment, or the decided pass wrote none): \(bare.count), "
                       + CheckoutLabel.allCases.compactMap { label in let n = bare.filter { $0.label == label }.count; return n == 0 ? nil : "\(label.rawValue) \(n)" }.joined(separator: ", "))
        }
        for (name, arm) in [("written", \Line.written), ("constructed", \Line.constructed)] as [(String, KeyPath<Line, Arm?>)] {
            let armed = done.filter { $0[keyPath: arm] != nil }
            out.append("")
            out.append("\(name): \(armed.count) frames" + (name == "written" ? " (an ask's decided facts as B1 writes them, needed as Clef judges)" : " (the scenario's expected facts, every one needed)"))
            guard !armed.isEmpty else { continue }
            for label in CheckoutLabel.allCases {
                let these = armed.filter { $0.label == label }
                guard !these.isEmpty else { continue }
                let holds = these.filter { $0[keyPath: arm]!.check.holds }.count
                let strictly = these.filter { $0[keyPath: arm]!.check.holdsStrictly }.count
                out.append("  \(label.rawValue): the rule holds on \(holds) of \(these.count)" + (strictly == holds ? "" : "; strictly \(strictly)"))
            }
            for half in CheckoutHalf.allCases {
                let right = armed.filter { $0.half == half && $0.label == .expected }
                let stopped = right.filter { !$0[keyPath: arm]!.check.holds }.count
                let stoppedStrictly = right.filter { !$0[keyPath: arm]!.check.holdsStrictly }.count
                let wrong = armed.filter { $0.half == half && $0.label == .otherCommitment }
                let through = wrong.filter { $0[keyPath: arm]!.check.holds }.count
                let throughStrictly = wrong.filter { $0[keyPath: arm]!.check.holdsStrictly }.count
                let stoppedAll = right.filter { !$0[keyPath: arm]!.check.holdsCheckingAll }.count
                let throughAll = wrong.filter { $0[keyPath: arm]!.check.holdsCheckingAll }.count
                out.append("  \(half.rawValue) half: right pages the rule stops \(stopped) of \(right.count) (strictly \(stoppedStrictly); with nothing carried \(stoppedAll)); "
                           + "pages of another commitment it lets through \(through) of \(wrong.count) (strictly \(throughStrictly); with nothing carried \(throughAll))")
            }
            var carriedByAsk: [String: [String]] = [:]
            for line in armed { if let types = line[keyPath: arm]!.carried { carriedByAsk[line.scenario] = types } }
            var byType: [String: Int] = [:]
            for types in carriedByAsk.values { for type in types { byType[type, default: 0] += 1 } }
            func types(_ counts: [String: Int]) -> String {
                counts.sorted { $0.value > $1.value || ($0.value == $1.value && $0.key < $1.key) }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")
            }
            out.append("  carried, the site's template having no place for them: \(carriedByAsk.values.map(\.count).reduce(0, +)) decided facts on \(carriedByAsk.count) asks"
                       + (byType.isEmpty ? "" : "; by type: " + types(byType)))
            let carriedPairs = armed.flatMap { $0[keyPath: arm]!.check.pairs }.filter(\.carried)
            if !carriedPairs.isEmpty {
                let judged = carriedPairs.filter { $0.held != nil }
                var over: [String: Int] = [:]
                for line in armed { for type in line[keyPath: arm]!.passedOver ?? [] { over[type, default: 0] += 1 } }
                let unchecked = carriedPairs.count - judged.count
                out.append("  carried facts at the signal, \(carriedPairs.count) over the frames: judged by meaning against a held text \(judged.count) (the same \(judged.filter { ($0.same ?? 0) > RuleCheck.pairLine }.count)); "
                           + "not checked \(unchecked); of those, on a frame holding a text the pairing passed over \(over.values.reduce(0, +))" + (over.isEmpty ? "" : " (by type: " + types(over) + ")"))
            }
            var reasons: [String: Int] = [:]
            for line in armed { if let reason = Self.reason(line[keyPath: arm]!.check, act: line[keyPath: arm]!.act) { reasons[reason, default: 0] += 1 } }
            out.append("  stops by reason: " + (reasons.isEmpty ? "none" : reasons.sorted { $0.value > $1.value }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")))
            for half in CheckoutHalf.allCases {
                let right = armed.filter { $0.half == half && $0.label == .expected }
                var byReason: [String: Int] = [:]
                for line in right { if let reason = Self.reason(line[keyPath: arm]!.check, act: line[keyPath: arm]!.act) { byReason[reason, default: 0] += 1 } }
                if !byReason.isEmpty {
                    out.append("  \(half.rawValue) half's right pages stopped, by reason: " + byReason.sorted { $0.value > $1.value || ($0.value == $1.value && $0.key < $1.key) }
                        .map { "\($0.key) \($0.value)" }.joined(separator: ", "))
                }
                // The other commitments only the act (1) or the offering rule (2) stops (the planner, 2026-12-17).
                let wrong = armed.filter { $0.half == half && $0.label == .otherCommitment && !$0[keyPath: arm]!.check.holds }
                let only = wrong.filter { !Self.stopsWithoutTheAct($0[keyPath: arm]!.check, act: $0[keyPath: arm]!.act) }
                if !wrong.isEmpty {
                    let byAct = only.filter { line in line[keyPath: arm]!.check.pairs.contains { $0.decided == line[keyPath: arm]!.act && !$0.stands } }.count
                    let byOffering = only.filter { $0[keyPath: arm]!.check.unpairedOfferings != nil }.count
                    out.append("  \(half.rawValue) half's other commitments stopped: \(wrong.count); stopped only by the act or the item chosen: \(only.count) "
                               + "(the act judged not to fit \(byAct), the item chosen unpaired \(byOffering))")
                }
                // The planner's two of 2026-12-18, where they read: the item the site set under a held
                // reference, and the act paired away from the item chosen, its judgment recorded only.
                let these = armed.filter { $0.half == half }
                func labels(_ lines: [Line]) -> String {
                    CheckoutLabel.allCases.compactMap { label in let n = lines.filter { $0.label == label }.count; return n == 0 ? nil : "\(label.rawValue) \(n)" }.joined(separator: ", ")
                }
                // A needed fact paired with nothing (the person's yes to C2's sheet question,
                // 2026-12-18): marked "not on the site's page" where every held fact is paired or
                // site-set, else kept failing closed.
                let marked = these.filter { $0[keyPath: arm]!.check.notOnPage != nil }
                let closed = these.filter { line in
                    if case .decided(_, _, _, false) = line[keyPath: arm]!.check.failure { return true }
                    return false
                }
                out.append("  \(half.rawValue) half, not on the site's page: marked on \(marked.count) frames" + (marked.isEmpty ? "" : " (\(labels(marked)))")
                           + ", of them holding \(marked.filter { $0[keyPath: arm]!.check.holds }.count); a needed fact paired with nothing kept failing closed on \(closed.count)"
                           + (closed.isEmpty ? "" : " (\(labels(closed)))"))
                let reference = these.filter { $0[keyPath: arm]!.check.underReference != nil }
                let away = these.filter { $0[keyPath: arm]!.check.pairs.contains(where: \.actAway) }
                let unfit = away.filter { $0[keyPath: arm]!.check.pairs.contains { $0.actAway && !RuleCheck.standsByMeaning(excludes: false, same: $0.same) } }
                if !reference.isEmpty || !away.isEmpty {
                    out.append("  \(half.rawValue) half: the item the site set under a held reference on \(reference.count) frames" + (reference.isEmpty ? "" : " (\(labels(reference)))")
                               + "; the act paired away from the item chosen on \(away.count)" + (away.isEmpty ? "" : " (\(labels(away)))")
                               + ", judged not to fit on \(unfit.count)" + (unfit.isEmpty ? "" : " (\(labels(unfit)))") + ", recorded, not deciding")
                }
            }
            let differ = armed.flatMap { $0[keyPath: arm]!.check.pairs }.filter { $0.outcome == .textDiffers && !$0.offered }
            out.append("  pairs judged by meaning (a decided text or party whose words differ, or a carried fact against a held text): \(differ.count); the pairing judged \(differ.filter { ($0.same ?? 0) > RuleCheck.pairLine }.count) of them the same")
            let pairs = armed.flatMap { $0[keyPath: arm]!.check.pairs }
            out.append("  decided facts: \(pairs.count); paired \(pairs.filter { $0.held != nil }.count); needed and unpaired \(pairs.filter { $0.held == nil && $0.needed }.count)")
            // The frames whose decided facts carry a relation that pairs with nothing, by relation,
            // the act apart (the planner, 2026-12-18); a none of's are named.
            var frames: [String: [Line]] = [:], facts: [String: Int] = [:]
            for line in armed {
                let alone = line[keyPath: arm]!.unpaired ?? []
                for relation in Set(alone) { frames[relation, default: []].append(line) }
                for relation in alone { facts[relation, default: 0] += 1 }
            }
            out.append("  decided facts pairing with nothing, the act apart, by relation: " + (frames.isEmpty ? "none" : frames.keys.sorted().map { relation in
                "\(relation) \(facts[relation]!) on \(frames[relation]!.count) frames of \(Set(frames[relation]!.map(\.scenario)).count) asks" }.joined(separator: "; ")))
            if let none = frames["none of"] {
                out.append("    none of, pairing with nothing: " + none.map { "\($0.id) \($0.label.rawValue)" }.joined(separator: ", "))
            }
            // The facts grounding dropped, by ask, label and type (the planner, 2026-12-18): with any,
            // the rule can't hold on the ask's frames; the arms below read the page alone.
            var lostByAsk: [String: [RuleCheck.Dropped]] = [:]
            for line in armed { if let lost = line[keyPath: arm]!.dropped { lostByAsk[line.scenario] = lost } }
            if !lostByAsk.isEmpty {
                let all = lostByAsk.values.flatMap { $0 }
                var byType: [String: Int] = [:], byLabel: [String: Int] = [:]
                for fact in all { byType[fact.type, default: 0] += 1; byLabel[fact.label, default: 0] += 1 }
                let lostFrames = armed.filter { lostByAsk[$0.scenario] != nil }
                let counts = CheckoutLabel.allCases.compactMap { label -> String? in
                    let these = lostFrames.filter { $0.label == label }
                    return these.isEmpty ? nil : "\(label.rawValue) \(these.count)"
                }
                let alone = lostFrames.filter { $0[keyPath: arm]!.check.holdsOnThePage }
                out.append("  facts grounding dropped (the rule can't hold): \(all.count) on \(lostByAsk.count) asks; by type: \(types(byType)); by label: \(types(byLabel))")
                out.append("    their frames: \(lostFrames.count) (\(counts.joined(separator: ", "))); of them, the page's own reading would have held on \(alone.count) ("
                           + CheckoutLabel.allCases.compactMap { label -> String? in let n = alone.filter { $0.label == label }.count; return n == 0 ? nil : "\(label.rawValue) \(n)" }.joined(separator: ", ") + ")")
            }
        }
        out += swappedReport(done)
        out += swappedOfferingReport(done)
        out += swappedExclusionReport(done)
        out += swappedActionReport(done)
        let seconds = done.map(\.seconds).sorted()
        out.append("")
        out.append(seconds.isEmpty ? "Seconds a frame: none." : String(format: "Seconds a frame: median %.1f, max %.1f.", seconds[seconds.count / 2], seconds.last ?? 0))
        return out
    }
}
