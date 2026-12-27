import Facts
import Foundation
import Handoff
import Local
import Loop
import MockKit
import Providers

/// The line of the last page that's off, as whoever judged it names it (milestone 9; the planner,
/// 2026-12-24: tracks A and C share this and nothing else of going back).
public struct OffLine: Sendable, Equatable {
    public enum Judge: String, Sendable {
        /// The rule's own code (`RuleCheck`), where it's firm.
        case code
        /// The local model that reads the whole ask beside the whole page.
        case reader
    }

    public var judge: Judge
    /// Its place among the commitment's facts at the signal.
    public var held: Int
    /// The decided fact it fails, by index: always with code, nil from the reader.
    public var decided: Int?
    /// The reader's words for what to look for. They stay on this Mac: no agent, log or report gets them.
    public var instead: String?

    public init(judge: Judge, held: Int, decided: Int? = nil, instead: String? = nil) {
        self.judge = judge
        self.held = held
        self.decided = decided
        self.instead = instead
    }

    /// The line `check` says is off: only where code is firm that a decided fact isn't met by the
    /// fact it pairs with, never where it can't tell.
    init?(_ check: RuleCheck) {
        guard !check.holds, !check.isUnconfirmed, case .decided(let index, _, _, paired: true)? = check.failure,
              let held = check.pairs.first(where: { $0.decided == index })?.held else { return nil }
        self.init(judge: .code, held: held, decided: index)
    }

    /// The line `reading` calls off. Nil unless it names exactly one of the page's: of two with one label,
    /// it can't say which.
    init?(_ reading: PageReading) {
        guard reading.answer == .different, reading.places.count == 1 else { return nil }
        self.init(judge: .reader, held: reading.places[0], instead: reading.instead)
    }
}

/// Going back to put the last page right (milestone 9; the planner, 2026-12-24, after the person's
/// "It needs to understand"): what else the site offers in the place of the line that's off, which of
/// those gives a page that holds all that was decided, and the words that tell the agent. Worked out
/// on this Mac from the site's own record before anything is sent. The page it comes to is judged from
/// the start like the first, and goes on only when the rule and a reader of the ask itself both say so
/// (`confirms`): a check that misread a right page would misread the page it's sent back for the same way.
///
/// A new site needs no code here: what's offered is its record's, and no label or kind of site is named.
struct RunReturn {
    /// The steps the second pass gets: back to the choice, and on to the last page again.
    static let steps = 15
    /// How long it gets. It's read between steps, so the step it falls in is finished.
    static let time: Duration = .seconds(300)
    /// The most pages worked out for one line. Each is a request to the local layer.
    static let most = 8

    /// What the agent is told to put right.
    enum Way: Equatable {
        /// One of the site's options is the one, by the site's own words for it.
        case option(label: String, words: String)
        /// The brief says what the line must be, and the site takes more than one that is: its label alone.
        case label(String)

        /// Whether it names an option.
        var names: Bool { if case .option = self { true } else { false } }
    }

    /// What to tell the agent, and the pages it was worked out from: the one the option gives, or two
    /// that hold where either would do. Kept on this Mac, for the measure of it.
    struct Plan: Equatable {
        var way: Way
        var pages: [[Fact]]
    }

    /// Why there's no going back: the run stops as it did.
    enum Refusal: String, CaseIterable, Error {
        case outlined = "its site is behind an outline"
        case released = "something was released already"
        case formRead = "what its form has set was read, and nothing goes back after that"
        case seats = "no second agent can be made for its seats"
        case noLine = "no line named"
        case notOurs = "the line is the site's own"
        case picked = "the person picked it"
        case basket = "it's in a basket"
        case notInBrief = "the brief left out what it rests on"
        case unsayable = "the site's words for the line can't be said"
        case nothingElse = "the site offers nothing else there"
        case noneHolds = "nothing else there gives a page that holds"
        case tooMany = "too many to work out"
        case notLeft = "the last page couldn't be left"
    }

    let rule: RunRule
    let answers: SiteAnswers
    /// What the site's record offers beside each of a page's facts, for the rule.
    let offers: @MainActor ([Fact]) -> [[Fact.Value]]
    let pairer: any Pairer

    /// What to tell the agent for `off`, on the page that holds `held`; `picked`, the places the
    /// person's own picks put there.
    @MainActor
    func plan(for off: OffLine?, held: [Fact], picked: Set<Int> = []) async throws -> Result<Plan, Refusal> {
        guard let off, held.indices.contains(off.held) else { return .failure(.noLine) }
        let line = held[off.held]
        guard line.origin == .chosen || line.origin == .entered || answers.names(off.held, in: held) else { return .failure(.notOurs) }
        guard !picked.contains(off.held) else { return .failure(.picked) }
        guard !answers.spec.holdsLines else { return .failure(.basket) }
        // The line's label is the site's text like an option's words, and every sentence has it.
        guard Self.canBeSaid(line.label) else { return .failure(.unsayable) }
        let pairs = try await rule.check(held, offers: offers(held), pairer: pairer).pairs.filter { $0.held != nil }
        // What the sentence rests on has to be in the brief already: else the option's name would tell it.
        // The reader names a line alone, so it's a decided fact the page paired with that line, one that
        // doesn't stand first; with none, nothing in the brief says what goes there.
        let said = pairs.filter { $0.held == off.held && rule.carries($0.decided) }
        guard let decided = off.decided ?? (said.first { !$0.stands } ?? said.first)?.decided, rule.carries(decided) else { return .failure(.notInBrief) }
        // All the brief says of the line stands, and it left something out: only that could be why the line
        // is off, and saying it's off would tell as much.
        let untold = rule.untold
        guard off.decided != nil || (untold.isEmpty && rule.limits.isEmpty) || !said.allSatisfy(\.stands) else { return .failure(.notInBrief) }
        guard let kind = answers.instead(at: off.held, in: held) else {
            // A box the agent typed in: the brief says what goes there, and only the page it gives is worked out.
            guard let typed = answers.typed(rule.decided[decided], at: off.held, in: held) else { return .failure(.nothingElse) }
            return try await holds(typed) ? .success(Plan(way: .label(line.label), pages: [typed])) : .failure(.noneHolds)
        }
        // Code alone rules out what fails a decided fact, before anything more is asked: the one that's
        // off, and each one the page paired with a line the option would change.
        func fitting(without out: Set<Int>) -> [SiteAnswers.Instead] {
            kind.filter { option in
                Rule.check(rule.decided[decided], against: option.page[off.held].value) != .fails && pairs.allSatisfy { pair in
                    guard !out.contains(pair.decided), let line = pair.held, option.page.indices.contains(line), option.page[line].label == held[line].label,
                          option.page[line] != held[line] else { return true }
                    return Rule.check(rule.decided[pair.decided], against: option.page[line].value) != .fails
                }
            }
        }
        let open = fitting(without: [])
        guard !open.isEmpty else { return .failure(kind.isEmpty ? .nothingElse : .noneHolds) }
        var found: SiteAnswers.Instead?
        for (place, option) in open.enumerated() {
            guard place < Self.most else { return .failure(.tooMany) }
            guard try await holds(option.page) else { continue }
            // Two will do, so which one is the agent's to choose from the brief, as it was the first time.
            if let found { return .success(Plan(way: .label(line.label), pages: [found.page, option.page])) }
            found = option
        }
        guard let found else { return .failure(.noneHolds) }
        // Its name is said only where what the brief says leaves it alone: where another would do as far as the
        // agent was told, the name would tell what was left out.
        var named = Self.canBeSaid(found.words)
        if named { named = try await isAlone(found, among: fitting(without: untold), without: untold) }
        return .success(Plan(way: named ? .option(label: line.label, words: found.words) : .label(line.label), pages: [found.page]))
    }

    /// Whether nothing else among `options` gives a page that holds, with the decided facts at `untold` not
    /// said. Too many to work out, or nothing said that's needed, and it isn't.
    @MainActor
    private func isAlone(_ found: SiteAnswers.Instead, among options: [SiteAnswers.Instead], without untold: Set<Int>) async throws -> Bool {
        guard !untold.isEmpty else { return true }
        let others = options.filter { $0 != found }
        guard !rule.needed.isSubset(of: untold), others.count < Self.most else { return false }
        let told = rule.without(untold)
        for option in others where try await told.check(option.page, offers: offers(option.page), pairer: pairer).holds { return false }
        return true
    }

    /// Whether the whole page `held` holds what was decided, by the same rule as at the signal.
    @MainActor
    private func holds(_ held: [Fact]) async throws -> Bool {
        try await rule.check(held, offers: offers(held), pairer: pairer).holds
    }

    /// Whether the site's words can stand in Threshold's own sentence: short, on one line and with no
    /// quotation mark to end the quotation, so nothing in them reads as a sentence of its own.
    static func canBeSaid(_ words: String) -> Bool {
        !words.isEmpty && words.count <= 80 && !words.contains { $0.isNewline || "\u{201C}\u{201D}\"".contains($0) }
    }

    /// The agent's brief for the second pass: its own, then one fixed sentence with the site's words.
    static func brief(_ brief: String, _ way: Way) -> String { brief + "\n\n" + said(way) }

    static func said(_ way: Way) -> String {
        switch way {
        case .option(let label, let words):
            "On the last page, \(quoted(label)) isn't what the task asks for. Go back to where it's chosen, choose \(quoted(words)) there, "
                + "choose everything else as you did before if the site still offers it, and go on to the last page again."
        case .label(let label):
            "On the last page, \(quoted(label)) isn't what the task asks for. Go back to where it's set, put it right, "
                + "choose everything else as you did before if the site still offers it, and go on to the last page again."
        }
    }

    private static func quoted(_ words: String) -> String { "\u{201C}\(words)\u{201D}" }
}

/// How a run that would have stopped at its last page went back (milestone 9), for the record.
public enum WentBack: Sendable, Equatable, Codable {
    /// It didn't, for this reason, in `RunReturn`'s own words.
    case refused(String)
    /// It did, and came to no other last page.
    case short
    /// The page it came to didn't hold either.
    case stopped
    /// The page it came to held, and no reader of the ask said so: it stopped there.
    case held
    /// The page it came to held, and the reader said so: on to the phone.
    case confirmed
}

/// The second pass of a run that went back (`RunReturn`): a new agent with a request log and a seal of
/// its own, since the first's closed at the signal and never opens. It starts from the site's own start,
/// with what the first was shown and did, in a room whose egress stays narrowed to the site from the
/// first signal on, and is sealed at the second. Threshold leaves the last page before its first step
/// (`LeavingThePage`): one press there could commit, and only the first's seal kept an agent from it.
@MainActor
struct SecondPass {
    let run: RoomCheck
    let endpoint: GroundEndpoint
    /// The watch whose signal the first pass came to.
    let checkout: CheckoutWatch
    let agent: RunAgent
    let gate: ProviderGate
    let frames: FrameLog

    /// Goes back once, told `brief`. The outcome's steps and requests go on from `first`'s. Nil, with its
    /// agent sealed and never asked, where the last page wasn't seen to go.
    func go(_ settings: TaskLoop.Settings, told brief: String, after first: TaskLoop.Outcome, screen: some Screen, held: HeldForms? = nil) async throws -> (outcome: TaskLoop.Outcome, watch: CheckoutWatch)? {
        // The next signal seals from here on, so any last page the way comes to is the end of it.
        guard let watch = checkout.next(), let start = settings.startURL else { return nil }
        watch.whenFired { [gate] in gate.seal() }
        guard try await left(screen, settle: settings.settle), !watch.fired else {
            gate.seal()
            return nil
        }
        endpoint.goBack()
        let acting: any Screen = if let held { try await held.screen(told: brief) } else { PageOnly(screen) }
        try await TaskLoop.open(start, screen: screen, settle: settings.settle)
        var again = settings
        // The first's plan, notes and overseer aren't the second's.
        (again.task, again.plan, again.note, again.checkpoint) = (brief, nil, nil, nil)
        again.maxSteps = first.lastStep + RunReturn.steps
        again.until = .now + RunReturn.time
        agent.requests.expect(brief: again.brief)
        let outcome = try await TaskLoop.run(again, screen: acting, provider: gate, checkout: watch, frames: frames, requests: agent.requests, continuing: first)
        Self.report(run, agent, endpoint, outcome, after: first)
        return (outcome, watch)
    }

    /// A key or a screenshot that fails is a page not left.
    private func left(_ screen: some Screen, settle: Duration) async throws -> Bool {
        do { return try await LeavingThePage.leave(screen, settle: settle) } catch where !(error is CancellationError) { return false }
    }

    /// Its steps, and that every request of its went between the two signals, one a step.
    static func report(_ run: RoomCheck, _ agent: RunAgent, _ endpoint: GroundEndpoint, _ outcome: TaskLoop.Outcome, after first: TaskLoop.Outcome) {
        for entry in outcome.history.dropFirst(first.history.count) { run.note("     step \(entry.step), gone back: \(entry.call) → \(entry.outcome)") }
        let records = agent.requests.records, signals = endpoint.signals.map(\.time), asked = records.filter { $0.retry != true }.map(\.step)
        let next = first.lastStep + 1, signalled = outcome.endState == .readyForAuthorization
        let inOrder = asked == Array(next ..< next + asked.count) && asked.count == outcome.requests - first.requests
        let after = signals.first.map { signal in records.allSatisfy { $0.time >= signal } } ?? false
        let before = !signalled || (signals.count == 2 && records.allSatisfy { $0.time < signals[1] })
        run.check(inOrder && after && before, "\(agent.name)'s request log: \(records.count) record\(records.count == 1 ? "" : "s"), one per step, in order, all after the first signal"
                  + (signalled ? " and before the second" : ""))
    }
}

extension RunRule {
    /// Whether the brief says the decided fact at `index`, in a line of its own or in the task's: never one
    /// code kept out of it, though the last page is held to that one too.
    /// Under the sieve, whether what the provider is told says it.
    func carries(_ index: Int) -> Bool {
        if let told { return told.contains(index) }
        return !withheld.contains(index) && (needed.contains(index) || telling.contains(index)) || (needs.indices.contains(index) && needs[index].answer == .taskLine)
    }

    /// The decided facts the brief doesn't say. The act is the task line itself.
    var untold: Set<Int> { Set(decided.indices.filter { decided[$0].source != .act && !carries($0) }) }

    /// The rule on a page that holds `held`, as it's read at the signal.
    @MainActor
    func check(_ held: [Fact], offers: [[Fact.Value]], pairer: any Pairer) async throws -> RuleCheck {
        try await RuleCheck.check(decided, needed: needed, carried: carried, held: held, offerings: site?.offerings(in: held) ?? [], items: site?.itemNames ?? [],
                                  about: about(held), offers: offers, totals: site?.totals(in: held) ?? [], action: site?.actionHeld(in: held), dropped: dropped,
                                  picks: picks(held), picked: picked(held), notes: notes, either: either, pairer: pairer)
    }
}

extension SiteAnswers {
    /// Another option the site offers in a line's place: its own words for it, and the whole page
    /// that choosing it would give, the rest of the page kept.
    struct Instead: Equatable {
        var words: String
        var page: [Fact]
    }

    /// Whether the line at `place` states an item's own name, and the page is that item's: the site
    /// says it, and choosing the item is what put it there. A price or a length only follows from it.
    func names(_ place: Int, in held: [Fact]) -> Bool {
        spec.items.contains { item in
            held[place].value.words == item.name && holds(Choice(words: item.name, facts: spec.offered(.item(item), calendar: calendar)), in: held)
        }
    }

    /// What else the record offers where the line at `place` was chosen, each with the page it would
    /// give. Nil where no choice of the site's put the line there; empty where nothing else can be
    /// chosen with the rest of the page kept.
    func instead(at place: Int, in held: [Fact]) -> [Instead]? {
        let items = spec.items.map { Choice(words: $0.name, facts: spec.offered(.item($0), calendar: calendar), item: $0) }
        let chosen = items.filter { holds($0, in: held) }
        let kinds = [items] + choices(of: chosen.compactMap(\.item), in: held)
        let label = held[place].label
        guard let kind = kinds.firstIndex(where: { kind in kind.contains { holds($0, in: held) && $0.facts.contains { $0.label == label } } }),
              let now = kinds[kind].first(where: { holds($0, in: held) && $0.facts.contains { $0.label == label } }) else { return nil }
        // What was chosen in every other kind, which another item has to offer still.
        let kept = kinds.indices.filter { $0 != kind && $0 > 0 }.compactMap { other in kinds[other].first { holds($0, in: held) }.map { (kind: other - 1, choice: $0) } }
        return kinds[kind].compactMap { option in
            guard let value = option.facts.first(where: { $0.label == label })?.value, !Self.alike(value, held[place].value) else { return nil }
            var page: [Fact]? = Self.changed(held, from: now.facts, to: option.facts)
            if let item = option.item { page = page.flatMap { keeping(kept, with: item, on: $0) } }
            guard let page, page.indices.contains(place), page[place].label == label else { return nil }
            return Instead(words: option.words, page: page)
        }
    }

    /// `page` with what else was chosen kept at another item, by the site's words for it and with that
    /// item's own price and length: nil where the item doesn't offer it. A time already taken there stays
    /// as it was: the agent has to choose another the brief allows, and the page it comes to is judged
    /// from the start.
    private func keeping(_ kept: [(kind: Int, choice: Choice)], with item: KitItem, on page: [Fact]) -> [Fact]? {
        var page = page
        for (kind, choice) in kept {
            guard let same = choices(of: [item], in: page)[kind].first(where: { $0.words == choice.words }) else {
                if kind == Self.times { continue }
                return nil
            }
            page = Self.changed(page, from: choice.facts, to: same.facts)
        }
        return page
    }

    /// The place of the times among the choices after the item.
    private static let times = 1

    /// The page with what the brief says typed at `place`, where the line answers a question the site
    /// takes typed words for and `decided` says one value of its type. Nil for any other.
    func typed(_ decided: DecidedFact, at place: Int, in held: [Fact]) -> [Fact]? {
        guard decided.relation == .equal, decided.values.count == 1, case .held(let value)? = decided.values.first, value.type == held[place].value.type,
              spec.questions.contains(where: { question in
                  question.choices == nil && spec.offered(.answer(question, held[place].value.shown), calendar: calendar).contains { $0.label == held[place].label }
              }) else { return nil }
        var page = held
        page[place].value = value
        return page
    }

    /// One of the site's options: its words, what choosing it puts on the page, and its item.
    private struct Choice {
        var words: String
        var facts: [Fact]
        var item: KitItem? = nil
    }

    private func holds(_ choice: Choice, in held: [Fact]) -> Bool {
        !choice.facts.isEmpty && choice.facts.allSatisfy { fact in held.contains { $0.label == fact.label && Self.alike($0.value, fact.value) } }
    }

    /// The choices after the item, of `items`, kind by kind.
    private func choices(of items: [KitItem], in held: [Fact]) -> [[Choice]] {
        let services = items.flatMap { item in (item.services ?? []).map { service in
            (item: item, service: service, choice: Choice(words: service.name, facts: spec.offered(.service(item, service), calendar: calendar)))
        } }
        let times = services.filter { holds($0.choice, in: held) }.flatMap { item, service, _ -> [KitCalendar.Time] in
            guard let hours = item.hours else { return [] }
            return calendar.times(hours, minutes: service.minutes).filter { !calendar.takenAlready($0, item: item.id, service: service.id, hours: hours) }
        }
        var kinds: [[Choice]] = [services.map(\.choice)]
        kinds.append(times.map { Choice(words: calendar.named(calendar.start($0)), facts: spec.offered(.time($0), calendar: calendar)) })
        kinds.append((spec.reasons?.reasons ?? []).map { Choice(words: $0.name, facts: spec.offered(.reason($0), calendar: calendar)) })
        for question in spec.questions {
            kinds.append((question.choices ?? []).map { Choice(words: $0, facts: spec.offered(.answer(question, $0), calendar: calendar)) })
        }
        return kinds
    }

    /// `held` with one option's facts in the place of another's, the rest as it was: a time keeps how
    /// long it lasts, and what the first put there and the second doesn't is gone.
    private static func changed(_ held: [Fact], from: [Fact], to: [Fact]) -> [Fact] {
        var page = held.filter { fact in !from.contains { $0.label == fact.label } || to.contains { $0.label == fact.label } }
        for fact in to {
            guard let place = page.firstIndex(where: { $0.label == fact.label }) else {
                page.append(fact)
                continue
            }
            if case .window(let start, let end, _) = page[place].value, case .window(let other, _, let zone) = fact.value {
                page[place].value = .window(from: other, to: other.addingTimeInterval(end.timeIntervalSince(start)), zone: zone)
            } else {
                page[place].value = fact.value
            }
        }
        return page
    }
}
