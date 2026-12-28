import Fields
import Foundation
import Local
import MockKit
import Outline
import Outlined

/// Threshold's check of the options a page offers against what the person decided (milestone 9,
/// C3; the planner, 2026-12-17), on Threshold's side of the outline, where the page's real values
/// are and the agent's list of words doesn't reach (decision 9: digits never). Each option is
/// typed by the site's own records, as the facts it alone would put in the commitment's record:
/// a slot's time, an item's name and address, a service's name and price, a form question's
/// answer. The decided facts are paired with those facts once for the group, by B3's pairing, and
/// each option is checked by the rule: by code for every type, a text or a party by meaning when
/// its words differ, judged in one request for the group. One option that holds is marked chosen;
/// several go to C3's choice path; none stops the run, naming the decided fact by its label and
/// relation. An answer to another of the site's own questions is that question's, on whatever page
/// it's asked, and never read against this group. Options the records don't type, or that nothing
/// decided compares with, go on as before. A new domain needs no code here: the template's sources
/// are its own data.
@MainActor
final class OfferedCheck {
    let decided: [DecidedFact]
    /// The places in `decided` of what no mark on a page may tell (milestone 9, F7): `quiet`, what was
    /// kept back on purpose (`RunBrief.quiet`), and `told`, what a health or circumstance note alone says, which
    /// a page's times may still be read against, as its brief line says it. Both still rule every option out.
    let quiet: Set<Int>
    let told: Set<Int>
    /// Under the sieve, whether what stays `quiet` is read apart: a mark comes from what the provider is told, and nothing
    /// held stands in the request it's made with (the planner, 2026-12-26).
    let apart: Bool
    /// The groups one of those was about, each by its question and options.
    private var quieted: [(heading: String, options: Set<String>)] = []
    /// The local layer's pairing, counted: row 14 reads the requests it made from here.
    let pairer: CountedPairer
    let spec: KitSpec
    /// The site's calendar as it runs: a slot's stated time is read on it.
    let calendar: KitCalendar
    /// The groups checked, and the requests they made of the pairing.
    private(set) var checked = 0
    var asked: Int { pairer.requests }
    /// The groups code didn't settle, narrowed to the options code didn't rule out and left to
    /// the chooser (or the agent): an outcome left to the judgment of meaning, or a value code
    /// can't compare (the planner, 2026-12-17: ardvane's Duration; the two weeks of C7's
    /// diagnostic 12). Each as its options left and offered, counts only.
    private(set) var narrowed: [(left: Int, of: Int)] = []
    var left: Int { narrowed.count }
    /// Every option's outcome against each paired decided fact, by kind, across the groups: counts
    /// only, so a stop or a group left to the pick reads from the run's record.
    private(set) var outcomes = (holds: 0, fails: 0, notSame: 0, incomparable: 0)

    /// The run's record of the check, counts only: "offered options checked against the decided
    /// facts (milestone 9, C3): 2 groups, 3 requests of the pairing; 1 not settled by code: left
    /// to the chooser (2 of 3 options); outcomes 4 hold, 1 fail by code, 2 not the same, 0 not
    /// comparable; paired Day → When by code, Time → When by meaning".
    var note: String {
        "offered options checked against the decided facts (milestone 9, C3): \(checked) group\(checked == 1 ? "" : "s"), "
            + "\(asked) request\(asked == 1 ? "" : "s") of the pairing" + (left > 0 ? "; \(left) not settled by code: left to the chooser (" + narrowed.map { "\($0.left) of \($0.of)" }.joined(separator: ", ") + " options)" : "")
            + (checked > 0 ? "; outcomes \(outcomes.holds) hold, \(outcomes.fails) fail by code, \(outcomes.notSame) not the same, \(outcomes.incomparable) not comparable" : "")
            + (paired.isEmpty ? "" : "; paired " + paired.joined(separator: ", "))
            + (leftOpen > 0 ? "; \(leftOpen) of the site's items left open: something decided its record doesn't hold" : "")
            + (leftApart.isEmpty ? "" : "; \(leftApart.count) answer\(leftApart.count == 1 ? "" : "s") left unmarked: the item open has that name")
    }

    /// Each decided fact's pairing with a group's label, by labels alone, each once in the order
    /// first seen, and whether it was read by code or left to meaning (milestone 9, C3; the
    /// planner, 2026-12-18): "Week → Appointment by code", "Availability → Appointment by meaning".
    private(set) var paired: [String] = []
    /// The labels of the options' facts something decided paired with, across the groups.
    private(set) var pairedLabels: Set<String> = []

    /// Whether the brief lost something the person decided (`RunBrief.droppedFacts`).
    private let lost: Bool
    /// What's open of what was decided, once it has been read (`whatsOpen`).
    private var open: Open?
    /// How many of the site's items code or the local layer would have marked, but for that.
    private(set) var leftOpen = 0
    /// The site's items picked so far, the person's pick or the local layer's, by id.
    private var picked: Set<String> = []
    /// Those picked by what an outside agent's brief says (`BriefOnly`), which may say less than the person did: one they
    /// named stands beside them.
    private var pickedByABrief: Set<String> = []
    /// Whether a name that's both one of the site's items and an answer on its form proves neither by itself
    /// (`Orchestrator.Options.namesApart`; milestone 9, the planner, 2026-12-25): the shift a person gives is
    /// not the one they take, though the site calls both by one name.
    let namesApart: Bool
    /// The item open, as the pages' own addresses say; kept over a page that names none, as a form's second.
    private(set) var opened: KitItem?
    /// The questions one of whose answers was left unmarked for naming the item open.
    private var leftApart: Set<String> = []

    init(decided: [DecidedFact], quiet: Set<Int> = [], told: Set<Int> = [], apart: Bool = false, pairer: any Pairer, spec: KitSpec, calendar: KitCalendar, lost: Bool = false, namesApart: Bool = false) {
        self.decided = decided
        self.apart = apart
        self.lost = lost
        self.namesApart = namesApart
        self.quiet = quiet
        self.told = told
        self.pairer = CountedPairer(pairer)
        self.spec = spec
        self.calendar = calendar
    }

    func check(_ choice: OutlineHandlers.Choice) async throws -> OutlineHandlers.Offered {
        guard !decided.isEmpty, let facts = Self.typed(choice, spec: spec, calendar: calendar) else { return .unchecked }
        checked += 1
        let held = Self.labels(facts)
        // A basket's items are paired with the whole record in view, and any group with the page's
        // other questions in view (the planner, 2026-12-22): a decided fact is checked here only
        // when it's about this group. An answer to another question is that group's, and the rest
        // of the record is the rule's, at the signal.
        let items = basketItems(choice)
        let others = choice.beside.compactMap { Self.typed($0, spec: spec, calendar: calendar) }.map(Self.labels)
        let whole = Self.labels([held] + (items ?? []).map { spec.beside($0, calendar: calendar) } + others)
        let scores = try await scores(whole)
        let pairs = Self.pairs(decided, held: whole, scores: scores).filter { pair in
            held.contains { $0.label == pair.label } && !answersAnother(decided[pair.decided], than: choice, held: held)
        }
        guard !pairs.isEmpty else { return .unchecked }
        pairedLabels.formUnion(pairs.map(\.label))
        var outcomes: [[Rule.Outcome?]] = facts.map { option in
            pairs.map { pair in option.first { $0.label == pair.label }.map { Rule.check(decided[pair.decided], against: $0.value) } }
        }
        var differing: [(option: Int, pair: Int)] = []
        for option in outcomes.indices {
            for pair in pairs.indices where outcomes[option][pair] == .textDiffers { differing.append((option, pair)) }
        }
        var byMeaning = outcomes.map { $0.map { _ in false } }
        if !differing.isEmpty {
            // An exclusion is asked whether the offered value is one of the excluded, and holds only
            // below the line, as the rule reads it at the signal (milestone 9, `RuleCheck.judgedAs`).
            let same = try await asked(differing, of: { pairs[$0.pair].decided }) { at in
                try await pairer.same(at.map { at in
                    (decided: RuleCheck.judgedAs(decided[pairs[at.pair].decided]), held: facts[at.option].first { $0.label == pairs[at.pair].label }!)
                })
            }
            for ((option, pair), score) in same {
                let excludes = decided[pairs[pair].decided].relation == .noneOf
                outcomes[option][pair] = RuleCheck.standsByMeaning(excludes: excludes, same: score) ? .holds : .fails
                byMeaning[option][pair] = true
            }
        }
        for option in outcomes.indices {
            for pair in pairs.indices {
                switch outcomes[option][pair] {
                case .holds?: self.outcomes.holds += 1
                case .fails? where byMeaning[option][pair]: self.outcomes.notSame += 1
                case .fails?, nil: self.outcomes.fails += 1
                case .incomparable?, .textDiffers?: self.outcomes.incomparable += 1
                }
            }
        }
        for (place, pair) in pairs.enumerated() {
            let line = "\(decided[pair.decided].label) → \(pair.label) " + (outcomes.indices.contains { byMeaning[$0][place] } ? "by meaning" : "by code")
            if !paired.contains(line) { paired.append(line) }
        }
        // What stays quiet marks nothing: the brief's other facts say what they can, and the person the rest.
        let silent = choice.kind == .dateAndTime ? quiet : quiet.union(told), spoken = pairs.indices.filter { !silent.contains(pairs[$0].decided) }
        func read(_ places: [Int], proves: Bool = true) -> OutlineHandlers.Offered {
            Self.verdict(outcomes.map { row in places.map { row[$0] } }, byMeaning: byMeaning.map { row in places.map { row[$0] } }, pairs: places.map { decided[pairs[$0].decided] }, proves: proves)
        }
        var verdict = read(Array(pairs.indices))
        if spoken.count < pairs.count {
            quieted.append((choice.heading, Set(choice.options)))
            if case .none = verdict { return verdict }
            // None of the options is the site's to keep as it set it: something decided is about them.
            verdict = spoken.isEmpty ? .narrowed(Array(facts.indices)) : read(spoken)
        }
        if case .one(let place) = verdict, let item = item(choice, at: place), try await !proves(item) { verdict = read(spoken, proves: false) }
        if case .one(let place) = verdict, answersWithTheOneOpen(choice, at: place) { verdict = .narrowed(Array(facts.indices)) }
        // No code picks among several it had to say nothing about.
        if spoken.count < pairs.count, case .several(let open) = verdict { verdict = .narrowed(open) }
        if case .narrowed(let open, _) = verdict { narrowed.append((open.count, facts.count)) }
        return verdict
    }

    /// What `ask` says of each of `all`, one request for them all; `apart`, one for what the provider is told and one for what it isn't, by
    /// each one's decided fact.
    private func asked<Item, Answer>(_ all: [Item], of fact: (Item) -> Int, _ ask: ([Item]) async throws -> [Answer]) async throws -> [(Item, Answer)] {
        let parts = apart ? [all.filter { !quiet.contains(fact($0)) }, all.filter { quiet.contains(fact($0)) }] : [all]
        var answers: [(Item, Answer)] = []
        for part in parts where !part.isEmpty { answers += zip(part, try await ask(part)) }
        return answers
    }

    /// Each decided fact's scores against `held`, by its place.
    private func scores(_ held: [Fact]) async throws -> [[Double]] {
        try await asked(Array(decided.indices), of: { $0 }) { try await pairer.pair($0.map { decided[$0] }, held: held) }.sorted { $0.0 < $1.0 }.map(\.1)
    }

    /// Whether something that stays quiet is about `choice`, or the group it's part of.
    func isQuiet(_ choice: OutlineHandlers.Choice) -> Bool { quieted.contains { $0.heading == choice.heading && $0.options.isSuperset(of: choice.options) } }

    /// Who's told of each page a run reads: the boxes' facts, and a check that tells names apart, to know the item open.
    static func onRead(_ facts: PageFacts?, _ check: OfferedCheck?) -> (@MainActor (PageRead) -> Void)? {
        guard let check, check.namesApart else { return facts?.read }
        return { page in
            facts?.read(page)
            check.read(page)
        }
    }

    /// A page the run has read: the item it's of is the one open.
    func read(_ page: PageRead) {
        switch spec.named(at: page.path, calendar: calendar) {
        case .item(let item), .service(let item, _): opened = item
        default: break
        }
    }

    /// Whether the option at `place` answers a question of the site's form with the name of the item that form
    /// is open for, and `namesApart` holds: the name was decided of one of the two, and nothing says which.
    private func answersWithTheOneOpen(_ choice: OutlineHandlers.Choice, at place: Int) -> Bool {
        guard namesApart, let opened, item(choice, at: place) == nil, Self.question(choice, spec: spec) != nil,
              Rule.folded(choice.options[place]) == Rule.folded(opened.name) else { return false }
        leftApart.insert(choice.heading)
        return true
    }

    /// The local layer's pick, unless it's of one of the site's items while something decided is open:
    /// then it's as if it had picked none, and the person is asked, but for an item they named (milestone
    /// 9; the planner, 2026-12-24). So is an answer that names the item open (`namesApart`). The words of a
    /// message aren't open to it: they're what's sent to the one picked, not about them, and it read them
    /// with the ask. Every other choice is its own to make.
    func stands(_ pick: OutlineHandlers.Pick, of choice: OutlineHandlers.Choice) async throws -> Bool {
        guard let item = item(choice, at: pick.index) else { return !answersWithTheOneOpen(choice, at: pick.index) }
        // An order of several lines names several.
        if spec.holdsLines ? named.contains(item.id) : named == [item.id] { return true }
        return try await !leavesOpen(but: .itsMessage)
    }

    /// Whether `item`, the one left that holds every decided fact here, is proven to be the one: never
    /// beside another already picked (milestone 9; the planner, 2026-12-24); always when the person named
    /// it and no other; in a basket only then; else when nothing decided is open.
    private func proves(_ item: KitItem) async throws -> Bool {
        guard picked.isEmpty || picked.contains(item.id) else { return false }
        if named == [item.id] { return true }
        guard pickedByABrief.isEmpty || pickedByABrief.contains(item.id) else { return false }
        if spec.holdsLines { return false }
        return try await !leavesOpen(but: .nothing)
    }

    /// `pick`, with the items it picks remembered: code proves no other after it, but where it's by a brief (`byABrief`) one the
    /// person named.
    func remembering(_ pick: @escaping @MainActor (OutlineHandlers.Choice) async throws -> OutlineHandlers.Pick?, byABrief: Bool = false) -> @MainActor (OutlineHandlers.Choice) async throws -> OutlineHandlers.Pick? {
        { [self] choice in
            let made = try await pick(choice)
            if let made, let item = item(choice, at: made.index) {
                if byABrief { pickedByABrief.insert(item.id) } else { picked.insert(item.id) }
            }
            return made
        }
    }

    /// What's open of what was decided: nothing; only what a message is to say; or something else.
    private enum Open: Int { case nothing, itsMessage, more }

    /// Whether more is open than `most`; counted when it is.
    private func leavesOpen(but most: Open) async throws -> Bool {
        guard try await whatsOpen().rawValue > most.rawValue else { return false }
        leftOpen += 1
        return true
    }

    /// What the brief lost of what the person decided is open, and what the site's record holds nothing
    /// it could be about: then nobody can say an item is what they asked for, though it holds all the rest, and
    /// nothing marks it for them (milestone 9; the planner, 2026-12-24: a needless question over a wrong
    /// mark). A fact about a time, a service or an answer asked for later is that one's, and the rule
    /// holds it at the signal. A box of words holds whatever is typed, so it says nothing. The same for
    /// the whole run, so it's asked once.
    private func whatsOpen() async throws -> Open {
        if lost { return .more }
        if let open { return open }
        let whole = Self.labels([spec.whole(calendar)])
        let scores = whole.isEmpty ? [] : try await scores(whole)
        let pairs = Self.pairs(decided, held: whole, scores: scores)
        let boxed = pairs.filter { pair in whole.first { $0.label == pair.label }?.value.words?.hasWords == false }
        let message = Set(spec.commitment.filter { $0.sources == ["text"] }.compactMap(\.label))
        let found: Open = pairs.count < decided.count || !boxed.allSatisfy { message.contains($0.label) } ? .more : boxed.isEmpty ? .nothing : .itsMessage
        open = found
        return found
    }

    /// The site's item the option at `place` leads to: its page, or where to write to it; or its times,
    /// where the others are other items' (who sees a reason). Nil for anything else, one item's own
    /// services among it.
    private func item(_ choice: OutlineHandlers.Choice, at place: Int) -> KitItem? {
        func named(_ place: Int) -> KitOffered? {
            guard choice.targets.indices.contains(place), let target = choice.targets[place] else { return nil }
            return spec.named(at: target, calendar: calendar)
        }
        switch named(place) {
        case .item(let item): return item
        case .service(let item, _):
            let items = Set(choice.targets.indices.compactMap { other in if case .service(let item, _) = named(other) { item.id } else { nil } })
            return items.count > 1 ? item : nil
        default: return nil
        }
    }

    /// Whether `fact` answers another of the choices the site's record says the person makes: it has
    /// that choice's label and one of its options, both the site's own, as `SiteChoices` decides
    /// them. The page's other groups are in view, but a form asked on a later page isn't, and its
    /// answer paired with the nearest thing at hand rules every option out ("What you're doing:
    /// Take this shift" against each shift's name; the planner, 2026-12-23, after tolliver-rota-a3).
    /// This group is that choice when the site's records type its options under that label, or,
    /// where only the page's words do, when it offers any of the choice's options.
    private func answersAnother(_ fact: DecidedFact, than choice: OutlineHandlers.Choice, held: [Fact]) -> Bool {
        let own = spec.choices.first { site in
            Rule.folded(site.label) == Rule.folded(fact.label) && !fact.values.isEmpty && fact.values.allSatisfy { value in
                value.words.map { words in site.options.contains { Rule.folded($0) == Rule.folded(words) } } ?? false
            }
        }
        guard let own else { return false }
        if held.contains(where: { Rule.folded($0.label) == Rule.folded(own.label) }) { return false }
        guard Self.recorded(choice, spec: spec, calendar: calendar) == nil else { return true }
        return Set(choice.options.map(Rule.folded)).isDisjoint(with: own.options.map(Rule.folded))
    }

    /// What the site's records name at `address`, for an agent that's held to what was picked (`PickedEntries`).
    static func thing(at address: String, spec: KitSpec, calendar: KitCalendar, check: OfferedCheck?) -> PickedEntries.Thing? {
        func thing(_ item: KitItem, _ isWhole: Bool) -> PickedEntries.Thing { PickedEntries.Thing(id: item.id, isWhole: isWhole, isAsked: check?.asksFor(item) ?? false) }
        return switch spec.named(at: address, calendar: calendar) ?? spec.named(at: String(address.prefix { $0 != "?" }), calendar: calendar) {
        case .item(let item): thing(item, true)
        case .service(let item, _): thing(item, false)
        default: nil
        }
    }

    /// Whether an errand for several of the site's items, which holds a line for each, has one decided fact that names this one and no other.
    private func asksFor(_ item: KitItem) -> Bool {
        spec.holdsLines && decided.contains { fact in fact.relation == .equal && spec.items.filter { Rule.check(fact, against: .text($0.name)) == .holds }.map(\.id) == [item.id] }
    }

    /// The items a choice's options lead to, on a site whose record is a basket's lines; nil for
    /// any other choice.
    private func basketItems(_ choice: OutlineHandlers.Choice) -> [KitItem]? {
        guard spec.holdsLines else { return nil }
        let items = choice.targets.compactMap { target in spec.items.first { spec.path(.item, item: $0.id) == target } }
        return items.count == choice.options.count ? items : nil
    }

    /// The site's items the decided facts name, by the rule's own comparison. Code proves a
    /// basket's item only when they name it and no other (the planner, 2026-12-22): an ask for two
    /// lines has no one item for its answer, and a price rules items out but never says which. With
    /// `namesApart`, a name the site's form offers as an answer too names no item by itself.
    private var named: Set<String> {
        let answers = namesApart ? Set(spec.questions.filter { $0.style == .choice }.flatMap { $0.choices ?? [] }.map(Rule.folded)) : []
        return Set(spec.items.filter { item in
            !answers.contains(Rule.folded(item.name)) && decided.indices.filter { !apart || !quiet.contains($0) }.map { decided[$0] }.contains { ($0.relation == .equal || $0.relation == .oneOf) && Rule.check($0, against: .text(item.name)) == .holds }
        }.map(\.id))
    }

    /// Each option's facts as the site's records type them, else as the page offers them (milestone
    /// 9, C3: an item's own options, a menu no record lists); nil when neither does.
    static func typed(_ choice: OutlineHandlers.Choice, spec: KitSpec, calendar: KitCalendar) -> [[Fact]]? {
        recorded(choice, spec: spec, calendar: calendar) ?? fromPage(choice)
    }

    /// Each option as the page offers it, when the site's records don't type the options (milestone
    /// 9, C3; the planner, 2026-12-18): the fact "question: option", the question as the page
    /// writes it (a legend, a menu's label, the heading above) and the option's own words, a
    /// choice's label as the site gives it. The rule compares a decided fact with it as with any
    /// held value: equal after folding, else by meaning for a decided text; no new comparison.
    /// Nil for a group with no question to name it by, or one of times or counts.
    static func fromPage(_ choice: OutlineHandlers.Choice) -> [[Fact]]? {
        let question = choice.heading.trimmingCharacters(in: .whitespacesAndNewlines)
        let options = choice.options.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard choice.kind == .choice, question.hasWords, !options.isEmpty, options.allSatisfy(\.hasWords) else { return nil }
        return options.map { [Fact(question, .option($0), origin: .site)] }
    }

    /// Each option's facts as the site's records type them, or nil when they don't type every
    /// option, or one types to nothing the record holds.
    static func recorded(_ choice: OutlineHandlers.Choice, spec: KitSpec, calendar: KitCalendar) -> [[Fact]]? {
        var all: [[Fact]] = []
        for place in choice.options.indices {
            guard let option = option(choice, at: place, spec: spec, calendar: calendar) else { return nil }
            let facts = spec.offered(option, calendar: calendar)
            guard !facts.isEmpty else { return nil }
            all.append(facts)
        }
        return all.isEmpty ? nil : all
    }

    /// What the site's records call the option at `place`: the time it states, the item or the
    /// service it links to, or an answer to the form question whose choices these are; nil for none.
    static func option(_ choice: OutlineHandlers.Choice, at place: Int, spec: KitSpec, calendar: KitCalendar) -> KitOffered? {
        if let when = choice.whens.indices.contains(place) ? choice.whens[place] : nil, let time = calendar.time(stated: when) { return .time(time) }
        if let target = choice.targets.indices.contains(place) ? choice.targets[place] : nil {
            if let item = spec.items.first(where: { spec.path(.item, item: $0.id) == target }) { return .item(item) }
            if let found = service(target, spec: spec) { return .service(found.item, found.service) }
        }
        return question(choice, spec: spec).map { .answer($0, choice.options[place]) }
    }

    /// What the site's records say of each of `choice`'s options, an item, a service or a time, less its own words; "" for one they
    /// don't name, and for an answer to a form's question, which is its words.
    static func says(_ choice: OutlineHandlers.Choice, spec: KitSpec, calendar: KitCalendar) -> [String] {
        choice.options.indices.map { place in
            let target = choice.targets.indices.contains(place) ? choice.targets[place] : nil
            guard let option = option(choice, at: place, spec: spec, calendar: calendar) ?? target.flatMap({ spec.named(at: $0, calendar: calendar) }) else { return "" }
            if case .answer = option { return "" }
            var lines = spec.offered(option, calendar: calendar).map { (label: $0.label, words: $0.value.shown) }
            if case .item(let item) = option {
                for fact in item.facts ?? [] where !lines.contains(where: { $0.label == fact.label }) { if case .held(let value) = fact.value { lines.append((fact.label, value.shown)) } }
            }
            return lines.filter { Rule.folded($0.words) != Rule.folded(choice.options[place]) }.map { "\($0.label): \($0.words)" }.joined(separator: "; ")
        }
    }

    /// The form question a choice is of (the planner, 2026-12-23): the one with these choices. Where
    /// the page's legend is a question's own label, by equality with the site's data after folding,
    /// it's that question or none: a form may ask yes or no twice, and the options one question has
    /// left may be all of another's. Nil for none or several: no record names the choice, and it
    /// goes on in the page's words.
    static func question(_ choice: OutlineHandlers.Choice, spec: KitSpec) -> KitQuestion? {
        let legend = Rule.folded(choice.heading)
        let labelled = spec.questions.filter { $0.style == .choice && Rule.folded($0.label) == legend }
        let asking = (labelled.isEmpty ? spec.questions : labelled).filter { $0.style == .choice && $0.choices == choice.options }
        return asking.count == 1 ? asking[0] : nil
    }

    /// The item and service a link to a service's times is for.
    static func service(_ target: String, spec: KitSpec) -> (item: KitItem, service: KitService)? {
        for item in spec.items {
            for service in item.services ?? [] where spec.path(.slots, item: item.id, service: service.id) == target { return (item, service) }
        }
        return nil
    }

    /// The group's facts by label, each label once, from the first option that has it: what the
    /// decided facts are paired with.
    static func labels(_ facts: [[Fact]]) -> [Fact] {
        var seen = Set<String>()
        return facts.flatMap { $0 }.filter { seen.insert($0.label).inserted }
    }

    /// Each decided fact with the label it pairs with, above the pairing's line and among the
    /// labels whose values the rule can compare with it; those that pair with none are left out.
    static func pairs(_ decided: [DecidedFact], held: [Fact], scores: [[Double]]) -> [(decided: Int, label: String)] {
        decided.indices.compactMap { index in
            let row = scores.indices.contains(index) ? scores[index] : []
            let candidates = row.indices.filter { $0 < held.count && Rule.check(decided[index], against: held[$0].value) != .incomparable }
            guard let best = candidates.max(by: { row[$0] < row[$1] }), row[best] > RuleCheck.pairLine else { return nil }
            return (index, held[best].label)
        }
    }

    /// The verdict from each option's outcome against each paired decided fact (nil: the option
    /// holds no fact of that label, so it doesn't hold). Code marks only what code proved: the
    /// options that hold every paired fact by code, one or several. Code stops only what code
    /// ruled out: every option failing a fact by its type (another day, a price over the limit),
    /// or holding no fact of the label; the stop names the first decided fact no option meets
    /// that code ruled on, or, when each holds somewhere but never together (a week and a clock
    /// limit), every fact code ruled on, "Day within with Time ≤". Anything else, an outcome left
    /// to the judgment of meaning or a value code can't compare, is narrowed to the options code
    /// didn't rule out, for the chooser: never a code pick, never a stop. A decided fact can pair
    /// with whatever label a group has (ardvane's Duration with its form, a fact of words with a
    /// time), and the rule at the signal stays the authority (the planner, 2026-12-17). A group
    /// nothing paired with never reaches here: it goes on unchecked. `proves` false: what code
    /// proved isn't the whole answer, so it only rules out.
    static func verdict(_ outcomes: [[Rule.Outcome?]], byMeaning: [[Bool]], pairs: [DecidedFact], proves: Bool = true) -> OutlineHandlers.Offered {
        let proven = !proves ? [] : outcomes.indices.filter { option in pairs.indices.allSatisfy { outcomes[option][$0] == .holds && !byMeaning[option][$0] } }
        switch proven.count {
        case 1: return .one(proven[0])
        case 2...: return .several(proven)
        default: break
        }
        func ruledOut(_ option: Int, _ pair: Int) -> Bool {
            switch outcomes[option][pair] {
            case .fails?: !byMeaning[option][pair]
            case nil: true
            case .holds?, .incomparable?, .textDiffers?: false
            }
        }
        let open = outcomes.indices.filter { option in !pairs.indices.contains { ruledOut(option, $0) } }
        if !open.isEmpty { return .narrowed(open, fits: open.filter { option in outcomes[option].allSatisfy { $0 == .holds } }) }
        let ruled = pairs.indices.filter { pair in outcomes.indices.contains { ruledOut($0, pair) } }
        if let unmet = ruled.first(where: { pair in !outcomes.contains { $0[pair] == .holds } }) { return .none(Self.named(pairs[unmet])) }
        return .none(ruled.map { Self.named(pairs[$0]) }.joined(separator: " with "))
    }

    /// A decided fact as a stop names it: its label and relation, never a value (the plan's B4).
    nonisolated static func named(_ fact: DecidedFact) -> String {
        "\(fact.label) \(fact.relation.symbol)"
    }
}

/// The decided facts as a page's boxes take them, a free field or a group of counts (milestone 9, C3;
/// the planner, 2026-12-24). A fact of a type a box takes isn't yet the box's: a child's age is a
/// number, and so is "For how many months?". So what a box asks for is always read from its label, with
/// one fact that fits or several: it's the one fact so labelled, by code, else the one the local layer
/// reads as its answer (`BoxSpec`), or none. A new domain needs no code here: no word is listed.
@MainActor
final class PageFacts {
    /// Without the act (`RunBrief.decidedForPages`), and with those the brief left out, so a box about
    /// one of them is known to be, and never handed what remains.
    let decided: [DecidedFact]
    /// The places in `decided` of those the brief left out; under the sieve, of those the provider isn't told, which a box filled by
    /// code would show it.
    let leftOut: Set<Int>
    private let ask: String
    private let chooser: RunChooser
    /// The page the boxes are on, as last read.
    private(set) var page: PageRead?
    /// The boxes the facts filled, each by its page's path, its kind and its fact's place: its label.
    private var filled: [Taking: String] = [:]
    private struct Taking: Hashable {
        var path: String, field: OutlineFieldKind, fact: Int
    }

    init(decided: [DecidedFact], leftOut: Set<Int> = [], ask: String, chooser: RunChooser) {
        self.decided = decided
        self.leftOut = leftOut
        self.ask = ask
        self.chooser = chooser
    }

    /// `atHome`: whether what fills these boxes is home's alone to see (`RunBrief.forPicks`).
    convenience init(_ brief: RunBrief, chooser: RunChooser, atHome: Bool = false) {
        // Under `ask-alone` a box is an option's equal (the planner, 2026-12-25): what the brief left out goes in one
        // where the site asks for it, but not what was kept back on purpose. Under the sieve only what the provider is told, where it sees the box.
        let places = brief.pagePlaces
        let leftOut = (atHome ? nil : brief.untold) ?? (brief.checks.contains(.askAlone) ? brief.keptBack : brief.leftOut)
        self.init(decided: places.map { brief.decided[$0] }, leftOut: Set(places.indices.filter { leftOut.contains(places[$0]) }), ask: brief.forPicks(atHome: atHome) ?? "", chooser: chooser)
    }

    func read(_ page: PageRead) { self.page = page }

    /// Goes on from the boxes `others` filled on the run's pages, so no fact fills another of the same page.
    func goOn(from others: PageFacts) {
        page = others.page
        for (taking, label) in others.filled {
            guard let fact = decided.firstIndex(of: others.decided[taking.fact]) else { continue }
            filled[Taking(path: taking.path, field: taking.field, fact: fact)] = label
        }
    }

    /// The fact a box of `field`'s kind labelled `label` takes, of those at `places`, which fit it. None
    /// when it has no label to read, or asks for none of them or for one it can't have: one that
    /// `gives` it nothing, one of `given`'s, or one that filled another box of the kind on the page
    /// (an instant's day and its time of day go in a date's box and a time's). Every fact that fits is
    /// in view of the reader, those too; with none the box could have, nothing is asked.
    func taken(by label: String, field: OutlineFieldKind, among places: [Int], where gives: (DecidedFact) -> Bool = { _ in true }) async throws -> DecidedFact? {
        func taking(_ place: Int) -> Taking { Taking(path: page?.path ?? "", field: field, fact: place) }
        func isOpen(_ place: Int) -> Bool {
            guard given(place, to: label, field: field).map(gives) == true else { return false }
            // The page's only box of its label is the box that took it, laid out again.
            return filled[taking(place)].map { taker in taker == label && boxes.count { $0.field == field && $0.label == label } == 1 } ?? true
        }
        guard label.hasWords, places.contains(where: isOpen) else { return nil }
        var place = labelled(label, among: places)
        if place == nil, let index = try await chooser.answer(to: label, ask: ask, others: others(than: label), facts: places.map { decided[$0] }), places.indices.contains(index) { place = places[index] }
        guard let place, isOpen(place) else { return nil }
        filled[taking(place)] = label
        return decided[place]
    }

    /// The page's boxes a decided fact could fill, in its order: each field for a number, a day or a time,
    /// and each group of counts, a number's box, by its legend.
    private var boxes: [(field: OutlineFieldKind, label: String)] {
        guard let page else { return [] }
        struct Group: Hashable { var legend: String?, group: Int? }
        let groups = Dictionary(grouping: page.elements.filter { $0.kind == .option }) { Group(legend: $0.structure.legend, group: $0.structure.group) }
        var met: Set<Group> = []
        return page.elements.compactMap { element in
            switch element.kind {
            case .field(let field) where [.number, .date, .time].contains(field): return (field, element.text)
            case .option:
                let group = Group(legend: element.structure.legend, group: element.structure.group)
                guard let legend = group.legend, met.insert(group).inserted,
                      groups[group]?.allSatisfy({ Int($0.text.trimmingCharacters(in: .whitespaces)) != nil }) == true else { return nil }
                return (.number, legend)
            default: return nil
            }
        }
    }

    /// The labels of the page's boxes, but the one labelled `label` that's being read.
    private func others(than label: String) -> [String] {
        var labels = boxes.map(\.label)
        if let own = labels.firstIndex(of: label) { labels.remove(at: own) }
        return labels.filter(\.hasWords)
    }

    /// The one of `places` whose fact is labelled as the box is, by its place in `decided`.
    private func labelled(_ label: String, among places: [Int]) -> Int? {
        let named = places.filter { Rule.folded(decided[$0].label) == Rule.folded(label) }
        return named.count == 1 ? named[0] : nil
    }

    /// The fact at `place`, picked for a box of `field`'s kind labelled `label`; none when the brief
    /// left it out (`leftOut`), since the site would learn it from the box, or when it's another box's, one the
    /// page labels as the fact is.
    private func given(_ place: Int, to label: String, field: OutlineFieldKind) -> DecidedFact? {
        guard !leftOut.contains(place), labelled(label, among: [place]) != nil || !boxes.contains(where: { $0.field == field && Rule.folded($0.label) == Rule.folded(decided[place].label) }) else { return nil }
        return decided[place]
    }
}

/// The value decider for a free field on an outline (milestone 9, C3; the planner, 2026-12-17,
/// 2026-12-18 and 2026-12-24): the decided fact for the field is the one of a type the field takes that
/// its label, as the page writes it, asks for (`PageFacts`). None that fits, none it asks for, or one
/// that measures something else than the field (`counts`) and isn't what it's labelled as: nil, and the
/// page keeps the site's value, an optional field is left empty, or the run stops there. Then by code:
/// "=" with one value of a type the field takes fills it, a number with a unit or a currency only in the
/// field's own, as the site's record has it (review 1's finding 2, 2026-12-23: "six weeks" went into a
/// box for months as 6); a count bounded at most, within or one of a few goes down the choice path;
/// anything else stops, naming the decided fact's label and relation and the field's type.
/// A new domain needs no code here: types, and the site's own record; no words.
enum FreeFields {
    /// The most options a bounded count sends down the choice path.
    static let most = 20

    /// What a number typed in a field of the site's form counts, by the site's own record.
    enum Measure: Equatable {
        case count
        case quantity(unit: String)
        case money(currency: String)
    }

    /// The measure of the form's one number field labelled `label`; nil when the record has none so
    /// labelled, or several.
    static func measure(_ label: String, spec: KitSpec) -> Measure? {
        let named = Rule.folded(label)
        var found = spec.questions.filter { Rule.folded($0.label) == named }.compactMap { question -> Measure? in
            switch question.style {
            case .count: .count
            case .quantity: question.unit.map { .quantity(unit: $0) }
            case .money: .money(currency: spec.currency)
            case .choice, .text, .date, .tick: nil
            }
        }
        if spec.holdsLines, Rule.folded(spec.basket[.count]) == named { found.append(.count) }
        return found.count == 1 ? found[0] : nil
    }

    static func decider(_ facts: PageFacts, zone: TimeZone, measure: @escaping @MainActor (String) -> Measure?)
        -> @MainActor (OutlineHandlers.Kind, OutlineFieldKind, String) async throws -> OutlineHandlers.FreeValue? {
        { _, field, label in
            let fitting = facts.decided.indices.filter { fits(facts.decided[$0], field: field) }, own = measure(label)
            // One that measures something else isn't the box's, whatever the reader says: four years
            // aren't how many cards. Labelled as the box is, it is, and what the box can't hold stops.
            let fact = try await facts.taken(by: label, field: field, among: fitting) { fact in
                field != .number || Rule.folded(fact.label) == Rule.folded(label) || fact.values.allSatisfy { counts($0, in: own) }
            }
            return try fact.map { try value($0, field: field, zone: zone, measure: own) }
        }
    }

    /// Whether every value of `fact` is of a type a field of `field`'s kind takes, whatever its
    /// relation: a count, a number, an amount or a quantity in a number field; a day or an instant
    /// in a date field; a time of day or an instant in a time field.
    static func fits(_ fact: DecidedFact, field: OutlineFieldKind) -> Bool {
        !fact.values.isEmpty && fact.values.allSatisfy { value in
            switch (field, value) {
            case (.number, .held(.count)), (.number, .held(.number)), (.number, .held(.quantity)), (.number, .held(.money)): true
            case (.date, .held(.date)), (.date, .held(.time)): true
            case (.time, .clock), (.time, .held(.time)): true
            default: false
            }
        }
    }

    /// Whether a number field of `measure` may be asking for a number like `value`: a length for a
    /// length, whatever the units, an amount for an amount, and a bare number for any but an amount.
    static func counts(_ value: DecidedFact.Value, in measure: Measure?) -> Bool {
        switch (value, measure) {
        case (.held(.quantity), .quantity?), (.held(.money), .money?): true
        case (.held(.quantity), _), (.held(.money), _), (_, .money?): false
        default: true
        }
    }

    /// What `fact` gives a field of `field`'s kind and `measure`, or the stop that ends the run.
    static func value(_ fact: DecidedFact, field: OutlineFieldKind, zone: TimeZone, measure: Measure?) throws -> OutlineHandlers.FreeValue {
        func stop() -> OutlineHandlers.Stop {
            OutlineHandlers.Stop(description: "the decided \(OfferedCheck.named(fact)) isn't a value Threshold fills in the \(words(field)) field")
        }
        if fact.relation == .equal, fact.values.count == 1, let words = filled(fact.values[0], field: field, zone: zone, measure: measure) {
            return .fill(words)
        }
        guard field == .number, let options = bounded(fact) else { throw stop() }
        return .choose(options)
    }

    /// A bounded count's options, in order: at most n from 1, within two counts, one of a few;
    /// nil for an open bound, one too wide, or any other type.
    static func bounded(_ fact: DecidedFact) -> [String]? {
        let counts = fact.values.compactMap { value -> Int? in if case .held(.count(let count)) = value { count } else { nil } }
        guard counts.count == fact.values.count, !counts.isEmpty else { return nil }
        let options: [Int]
        switch fact.relation {
        case .atMost where counts.count == 1 && counts[0] >= 1: options = Array(1...counts[0])
        case .within where counts.count == 2 && 0 <= counts[0] && counts[0] <= counts[1]: options = Array(counts[0]...counts[1])
        case .oneOf: options = counts
        default: return nil
        }
        guard (2...most).contains(options.count) else { return nil }
        return options.map(String.init)
    }

    /// One decided value as a field of `field`'s kind takes it, by code: a count or a number in a
    /// number field that holds no amount; an amount in one that holds its currency; a quantity in one
    /// that holds its unit, or one it converts to in whole (`Rule.converted`: 3.65 metres are 365 in a
    /// field for centimetres); a day in a date field; a time of day in a time field. Nil when the field
    /// takes no value of its type, or what its number counts isn't known.
    static func filled(_ value: DecidedFact.Value, field: OutlineFieldKind, zone: TimeZone, measure: Measure?) -> String? {
        let holdsMoney = if case .money? = measure { true } else { false }
        switch (field, value) {
        case (.number, .held(.count(let count))): return holdsMoney ? nil : "\(count)"
        case (.number, .held(.number(let number))): return holdsMoney ? nil : plain(number)
        case (.number, .held(.quantity(let number, let unit))):
            guard case .quantity(let own)? = measure, let converted = Rule.converted(number, from: unit, to: own) else { return nil }
            var (whole, exact) = (Decimal(), converted)
            NSDecimalRound(&whole, &exact, 0, .plain)
            return whole == converted ? plain(whole) : nil
        case (.number, .held(.money(let money))): return measure == .money(currency: money.currency) ? amount(money) : nil
        case (.date, .held(.date(let day))): return String(format: "%04d-%02d-%02d", day.year, day.month, day.day)
        case (.date, .held(.time(let instant, let named))): return stated(instant, zone: TimeZone(identifier: named) ?? zone, format: "yyyy-MM-dd")
        case (.time, .clock(let clock)): return String(format: "%02d:%02d", clock.minutes / 60, clock.minutes % 60)
        case (.time, .held(.time(let instant, let named))): return stated(instant, zone: TimeZone(identifier: named) ?? zone, format: "HH:mm")
        default: return nil
        }
    }

    static func plain(_ number: Decimal) -> String {
        NSDecimalNumber(decimal: number).description(withLocale: Locale(identifier: "en_US_POSIX"))
    }

    /// An amount as a form's field takes it: its currency's digits after the point, no symbol.
    static func amount(_ money: Money) -> String {
        let format = NumberFormatter()
        format.numberStyle = .currency
        format.currencyCode = money.currency
        let digits = format.maximumFractionDigits
        let plain = NumberFormatter()
        plain.locale = Locale(identifier: "en_US_POSIX")
        plain.numberStyle = .decimal
        plain.usesGroupingSeparator = false
        plain.minimumFractionDigits = digits
        plain.maximumFractionDigits = digits
        let number = Decimal(money.minorUnits) / pow(Decimal(10), digits)
        return plain.string(from: number as NSDecimalNumber) ?? "\(number)"
    }

    static func stated(_ instant: Date, zone: TimeZone, format: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = zone
        formatter.dateFormat = format
        return formatter.string(from: instant)
    }

    static func words(_ field: OutlineFieldKind) -> String {
        switch field {
        case .number: "number"
        case .date: "date"
        case .time: "time"
        case .text: "text"
        case .choice: "choice"
        case .file: "file"
        }
    }
}

extension OutlineHandlers.Deciders {
    /// What the site's own records name at an address: whether it's anything of the site's (`names`), and which of its things (`thing`).
    mutating func knows(_ spec: KitSpec, _ calendar: KitCalendar, check: OfferedCheck?) {
        names = { spec.named(at: $0, calendar: calendar) != nil }
        thing = { OfferedCheck.thing(at: $0, spec: spec, calendar: calendar, check: check) }
    }
}
