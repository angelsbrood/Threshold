import Facts
import Fields
import Foundation
import Handoff
import Local
import Loop
import MockKit
import Outlined
import Providers

/// Going back once from the last page by home alone (milestone 9; the planner, 2026-12-27), behind `Options.homePutsRight`. In the 50 with
/// Claude the page's reader turned down six wrong last pages and named rightly, each time, what should have stood in the one line that was off.
/// Here that line is put right by an agent inside, on an outline and on an open page alike, after every agent outside has shut for good:
/// nothing the reader said goes to one, to a report or to a log.
///
/// What the reader said is never typed anywhere. It only picks among the site's own options for that line, by code where it says one of them,
/// else by the local layer's chooser, and with none there's no going back.
///
/// The page it comes to is held to the first by code (`changes`): the line says the option that was picked, everything else somebody chose or
/// typed is as it was, and what changed besides is the site's own, which stands marked on the sheet. Then the rule and two readings judge it
/// like any last page, and neither is told that anybody went back. Anything else ends the run as the first page would have, and it's never
/// done twice.
///
/// A new site needs no code here: the options are the site's own as its pages show them, and no label, item or kind of site is named.
@MainActor
struct HomeReturn {
    /// Why there's no going back, in words that say nothing of the page: the run stops as it did.
    enum Refusal: String, CaseIterable, Error {
        case noLine = "the reader of the page named no one line of it with what should stand there"
        case notChosen = "nobody chose that line"
        case theirs = "the person chose it"
        case basket = "it's in a basket"
        case unsayable = "the site's words for the line can't be said"
        case notShown = "no one list the site showed has what stands there"
        case noneFits = "none of the site's own answers there is the one"
        case gone = "something that can't be taken back went already"
        case notShut = "an agent outside hasn't shut"
        case notLeft = "the last page couldn't be left"
    }

    /// Why the page it came to doesn't go on, before anybody reads it.
    enum Unlike: String, CaseIterable, Error {
        case line = "the line doesn't say what was picked"
        case others = "something else that was chosen or typed isn't as it was"
    }

    /// What's put right.
    struct Plan: Equatable {
        /// The line's label on the last page, and what stood there.
        var label: String
        var was: String
        /// What the line may say, the site's own words, and the place of the one it's to say.
        var says: [String]
        var place: Int
        /// The question on the outline that's answered another way; nil on an open page.
        var putRight: OutlineHandlers.PutRight?

        var words: String { putRight.map { $0.shown.asked.options[$0.place] } ?? says[place] }
    }

    /// Whether home may go back at all, before anything the reader said is used: every agent outside has shut, and nothing went by a yes of
    /// the person's, a form or a press, which can't be taken back.
    static func refusal(outsideHasShut: Bool, yeses: Int) -> Refusal? { !outsideHasShut ? .notShut : yeses > 0 ? .gone : nil }

    /// A pick of home's own that it takes back, for the run's record: the last page's line, who picked first and what that's taken back for, and
    /// both options by their place among the site's own, as home listed them. Never a word of either.
    struct TakenBack: Sendable, Equatable, Codable {
        var line: String
        var first: Int
        var by = "the local layer, from the ask"
        var because = "the page's reader called the line another"
        var second: Int
        var options: Int

        init(_ plan: Plan) {
            (line, second, options) = (plan.label, plan.place, plan.says.count)
            first = HomeReturn.place(of: plan.was, in: plan.says) ?? 0
        }

        var said: String {
            "home's own pick is taken back: \"\(line)\", option \(first + 1) of \(options), picked by \(by); \(because); option \(second + 1) picked instead"
        }
    }

    /// The options in `picks` that a model of home's took for `line` from the ask, unless code finds the option's own words in `ask`, as
    /// row 18 finds a detail: then it's what the person said, and like what they answered, tapped or wrote in a note it's never taken back.
    static func own(_ line: Fact, picks: SiteChoices.Decided, ask: String) -> Set<DecidedFact> {
        Set(zip(picks.facts, picks.options).compactMap { fact, option in
            guard fact.source == .ask, Rule.folded(fact.label) == Rule.folded(line.label), picks.chosen.contains(where: { $0.label == fact.label && $0.from == "ask" }),
                  !isSaid(option.words, in: ask) else { return nil }
            return fact
        })
    }

    /// Whether the ask says an option's words, or those before what the option says of itself after a mark, as its price.
    static func isSaid(_ option: String, in ask: String) -> Bool {
        let ask = SentText(ask), name = option.indices.dropFirst().first { option[$0...].dropFirst().first?.isWhitespace == true && !option[$0].isLetter && !option[$0].isNumber && !option[$0].isWhitespace }
        return ask.says(option) || name.map { ask.says(String(option[..<$0])) } == true
    }

    let answers: SiteAnswers
    /// Which of a line's options some words name, by their place: the words, the line's label, and its options.
    let named: @MainActor (_ words: String, _ label: String, _ options: [String]) async throws -> Int?

    /// What to put right for `off` on the page that holds `held`. `theirs`: the places of the lines the person chose or answered themself.
    /// `shown`: the site's questions as the outline had them, nil on an open page.
    func plan(for off: OffLine?, held: [Fact], theirs: Set<Int>, shown: [OutlineHandlers.Shown]?) async throws -> Result<Plan, Refusal> {
        guard let off, off.judge == .reader, held.indices.contains(off.held), let words = off.instead?.trimmingCharacters(in: .whitespacesAndNewlines), !words.isEmpty,
              Self.lines(held).filter({ $0.key.label == Rule.folded(held[off.held].label) }).count == 1 else { return .failure(.noLine) }
        let line = held[off.held], was = line.value.shown
        guard line.origin == .chosen || line.origin == .entered || answers.names(off.held, in: held) else { return .failure(.notChosen) }
        guard !theirs.contains(off.held) else { return .failure(.theirs) }
        guard line.group == nil, !answers.spec.holdsLines else { return .failure(.basket) }
        guard let shown else {
            let others = answers.instead(at: off.held, in: held) ?? []
            guard !others.isEmpty else { return .failure(.notShown) }
            let says = [was] + others.map { $0.page[off.held].value.shown }
            guard RunReturn.canBeSaid(line.label), says.allSatisfy(RunReturn.canBeSaid) else { return .failure(.unsayable) }
            guard let place = try await pick(words, for: line.label, among: says), place != 0 else { return .failure(.noneFits) }
            return .success(Plan(label: line.label, was: was, says: says, place: place, putRight: nil))
        }
        let lists = Self.lists(for: line.label, saying: was, in: shown)
        guard !lists.isEmpty else { return .failure(.notShown) }
        // One list may have been shown on several pages, each with some of its things: each thing once, from where it was shown last.
        var options: [(words: String, right: OutlineHandlers.PutRight)] = []
        for list in lists.reversed() {
            for (place, words) in list.asked.options.enumerated() where !words.isEmpty && !options.contains(where: { Rule.folded($0.words) == Rule.folded(words) }) {
                options.append((words, OutlineHandlers.PutRight(list, place: place)))
            }
        }
        let says = options.map(\.words)
        guard RunReturn.canBeSaid(line.label), RunReturn.canBeSaid(was) else { return .failure(.unsayable) }
        guard let place = try await pick(words, for: line.label, among: says), place != Self.place(of: was, in: says) else { return .failure(.noneFits) }
        guard RunReturn.canBeSaid(says[place]) else { return .failure(.unsayable) }
        return .success(Plan(label: line.label, was: was, says: says, place: place, putRight: options[place].right))
    }

    private func pick(_ words: String, for label: String, among options: [String]) async throws -> Int? {
        if let place = Self.place(of: words, in: options) { return place }
        guard let place = try await named(words, label, options), options.indices.contains(place) else { return nil }
        return place
    }

    /// The lists `label`'s line was chosen from: those the site calls by that name, else those of links, which are the site's things, else the
    /// one question that has it. None where two questions could be it.
    static func lists(for label: String, saying was: String, in shown: [OutlineHandlers.Shown]) -> [OutlineHandlers.Shown] {
        let having = shown.filter { place(of: was, in: $0.asked.options) != nil }, called = having.filter { Rule.folded($0.asked.heading) == Rule.folded(label) }
        if !called.isEmpty { return called }
        let links = having.filter { $0.asked.targets.contains { $0 != nil } }
        if !links.isEmpty { return links }
        return Set(having.map { Rule.folded($0.asked.heading) }).count == 1 ? having : []
    }

    /// The one option that says `words`, or else the one that begins with them, as an option with its price does. Nil where none or several do.
    nonisolated static func place(of words: String, in options: [String]) -> Int? {
        let its = options.map(Rule.folded), words = Rule.folded(words)
        guard !words.isEmpty else { return nil }
        let same = its.indices.filter { HoldAct.isSame(.text(options[$0]), .text(words)) }, found = same.isEmpty ? its.indices.filter { begins(its[$0], with: words) } : same
        return Set(found.map { its[$0] }).count == 1 ? found.first : nil
    }

    /// Whether `text` is `words` with something more after them, as what a thing costs: past a space, or a mark and a space, so that no word
    /// and no number of theirs is part of a longer one. Both folded.
    nonisolated static func begins(_ text: String, with words: String) -> Bool {
        guard text.hasPrefix(words) else { return false }
        let rest = text.dropFirst(words.count)
        return rest.first?.isWhitespace == true || rest.first.map { !$0.isLetter && !$0.isNumber } == true && rest.dropFirst().first?.isWhitespace == true
    }

    // MARK: The page it comes to

    private struct Key: Hashable { var label: String, nth: Int }

    private static func lines(_ facts: [Fact]) -> [(key: Key, fact: Fact)] {
        var seen: [String: Int] = [:]
        return facts.map { fact in
            let label = Rule.folded(fact.label)
            defer { seen[label, default: 0] += 1 }
            return (Key(label: label, nth: seen[label, default: 0]), fact)
        }
    }

    /// What the site itself changed beside the line that was put right, from the first page's lines to this one's, for the top of the sheet.
    /// `last`: the lines once home has taken something out on the page it came to; the line has to say what was picked there too, and what the
    /// site changed is said as it stands by then.
    static func changes(_ plan: Plan, from first: [Fact], to now: [Fact], last: [Fact]? = nil) -> Result<[SheetLines.Entered], Unlike> {
        let before = lines(first), after = lines(now), atLast = lines(last ?? now), named = Rule.folded(plan.label)
        for page in [after, atLast] {
            let its = page.filter { $0.key.label == named }
            guard its.count == 1, place(of: its[0].fact.value.shown, in: plan.says) == plan.place else { return .failure(.line) }
        }
        // A line more or a line less was never on the page that was judged, whoever set it: nothing says what it stands for.
        guard Set(before.map(\.key)) == Set(after.map(\.key)) else { return .failure(.others) }
        var changed: [SheetLines.Entered] = []
        for (key, fact) in after where key.label != named {
            guard let was = before.first(where: { $0.key == key })?.fact, was.value != fact.value || was.origin != fact.origin else { continue }
            guard was.origin == .site, fact.origin == .site else { return .failure(.others) }
            // Gone since, or as it was at first again: nothing to say.
            guard let stands = atLast.first(where: { $0.key == key })?.fact.value.shown, stands != was.value.shown else { continue }
            changed.append(.init(fact.label, stands, .changed, was: was.value.shown))
        }
        return .success(changed)
    }

    /// The page home came to: what was put right on the first one, the lines of both, and what the first would have ended the run with.
    struct Second {
        var plan: Plan
        var first: [Fact]
        var second: [Fact]
        var judged: Judged

        /// How the run goes on from it. `stopped`: what it was stopped with, nil where it wasn't. `last`: its lines as they stand by now.
        /// It goes on only where they're held to the first page's once more and each reading of it called it what was asked for
        /// (`isAskedEachTime`); else the run ends for what was wrong with the first.
        @MainActor func ends(stopped: Judged?, last: [Fact], isAskedEachTime: Bool) -> (wentBack: WentBack, judged: Judged?, changed: [SheetLines.Entered]) {
            guard stopped == nil else { return (.stopped, judged, []) }
            guard isAskedEachTime, case .success(let changed) = changes(plan, from: first, to: second, last: last) else { return (.held, judged, []) }
            return (.confirmed, nil, changed)
        }
    }

    // MARK: What the agent inside is told

    /// One fixed sentence with the site's own words in it, after everything it's told of the ask.
    static func said(_ plan: Plan) -> String {
        "On the site's last page, \(quoted(plan.label)) said \(quoted(plan.was)), and that isn't what the person asked for: it has to be \(quoted(plan.words)). "
            + (plan.putRight == nil ? "The site is open again from its start. Choose that one there" : "The page where it's chosen is open again. Where that one is marked as chosen, go on with it")
            + ", leave or choose everything else as it was, and go on to the last page again."
    }

    private static func quoted(_ words: String) -> String { "\u{201C}\(words)\u{201D}" }
}

/// The way back itself: a new agent inside with a request log and a seal of its own, since the one before shut at the signal and never opens. It
/// gets `RunReturn`'s steps and time, and goes on from the page Threshold opens for it, which it does before its first step: one press on the
/// last page could commit.
@MainActor
struct HomePass {
    let run: RoomCheck
    let endpoint: GroundEndpoint
    /// The watch whose signal the run went back from.
    let checkout: CheckoutWatch
    let agent: RunAgent
    let gate: ProviderGate
    let frames: FrameLog

    /// Goes back once, told what `told` says by each step. `opens` leaves the last page for the one to go on from, says so when it's gone, and
    /// gives the agent's screen; nil: it couldn't be left. Nil, with the agent shut and never asked, for that too.
    func go(_ settings: TaskLoop.Settings, told: @escaping @MainActor @Sendable () -> String, after first: TaskLoop.Outcome, history: [HistoryEntry],
            opens: (_ left: @MainActor () -> Void) async throws -> (any Screen)?) async throws -> (outcome: TaskLoop.Outcome, watch: CheckoutWatch)? {
        guard let watch = checkout.next() else { return nil }
        watch.whenFired { [gate] in gate.seal() }
        var isLeft = false
        let screen: (any Screen)?
        do { screen = try await opens { isLeft = true; endpoint.goBack() } } catch where !(error is CancellationError) && !isLeft { screen = nil }
        guard let screen, isLeft, !watch.fired else {
            gate.seal()
            return nil
        }
        var its = settings
        // The outside agent's plan, notes and overseer aren't this one's, nor is what ended its part.
        (its.plan, its.note, its.checkpoint, its.ends) = (nil, nil, nil, nil)
        (its.task, its.taskNow) = (told(), told)
        its.maxSteps = first.lastStep + RunReturn.steps
        its.until = .now + RunReturn.time
        agent.requests.expect(brief: its.brief)
        var outcome = first
        outcome.history = history
        // One that ends its turn before the last page is told the same once more.
        for _ in 0..<2 {
            outcome = try await TaskLoop.run(its, screen: screen, provider: gate, checkout: watch, frames: frames, requests: agent.requests, continuing: outcome)
            guard case .modelEnded = outcome.endState, outcome.lastStep < its.maxSteps else { break }
        }
        outcome.history = first.history + outcome.history.dropFirst(history.count)
        SecondPass.report(run, agent, endpoint, outcome, after: first)
        return (outcome, watch)
    }
}

extension RunJudgment {
    /// The lines among `held` that the person chose or answered themself, by place: what they picked on the phone (`picked`), what they
    /// answered before the start (`RunPageCheck.answered`), and what they tapped on the site's pages.
    func theirs(in held: [Fact], picked: Set<Int>, answered decided: [DecidedFact]) -> Set<Int> {
        picked.union(RunPageCheck.answered(decided, in: held)).union(held.indices.filter { place in
            decidedLines.contains { line in
                line.by == .person && HomeReturn.place(of: held[place].value.shown, in: [line.answer]) != nil
                    && (line.question.isEmpty || Rule.folded(line.question) == Rule.folded(held[place].label) || held.count { HomeReturn.place(of: $0.value.shown, in: [line.answer]) != nil } == 1)
            }
        })
    }

    /// Whether the line that says `line` was picked on an outline by home's local layer from the ask, whose words don't say it (`HomeReturn.own`).
    func isOwn(_ line: Fact, ask: String) -> Bool {
        decidedLines.contains { its in
            its.isFromAsk && HomeReturn.place(of: line.value.shown, in: [its.answer]) != nil && !HomeReturn.isSaid(its.answer, in: ask)
                && (its.question.isEmpty || Rule.folded(its.question) == Rule.folded(line.label))
        }
    }

    /// Whether the page at the signal goes on as it now stands and each reading of it calls it what was asked for: what a page that home
    /// went back for goes on by.
    var isAskedEachTime: Bool {
        guard let line = lines.last(where: { $0.point == .checkoutSignal }) else { return false }
        return line.verdict == .ready && Line.Reading.allAsked(line.readings)
    }
}
