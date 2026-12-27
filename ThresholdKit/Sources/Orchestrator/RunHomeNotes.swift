import Facts
import Foundation
import Local
import MockKit

/// What a choice the first read leaves open is read against, and asked about, under `home-notes`
/// (milestone 9, B2, notes first and then ask; the planner, 2026-12-22): the notes the draw left at
/// home, and the site's own choices. An option or a service is one item's, so the item is settled
/// first (`SettledItem`), and a choice it doesn't have is never read or asked. A new site's items
/// and choices are its own data.
struct HomeRead: Sendable {
    var notes: HomeNotes
    var spec: KitSpec
    var calendar: KitCalendar
    /// Under `ask-private`, what the drawn health and circumstance notes answer (`Draw.told`); nil without it.
    var told: [SiteChoices.Told]?

    init(notes: HomeNotes, spec: KitSpec, calendar: KitCalendar, told: [SiteChoices.Told]? = nil) {
        self.notes = notes
        self.spec = spec
        self.calendar = calendar
        self.told = told
    }

    /// The notes the site's own question asks about, which no writer is given.
    var kept: [HomeNotes.Note] { notes.asked(in: told) }

    /// The choices this ask may have: its form's own questions, and the settled item's options and
    /// services, for which `settled` says how, if one needed settling. Which of the questions its
    /// answers bring on is `asked`'s to say. An item is settled only for a choice of its own that's
    /// still open, that a sent note decided and an ask-first one may not agree with, or that the ask
    /// answers `otherwise` than a note. An answer that isn't words (a day, a count) is the agent's to pick.
    @MainActor
    func choices(ask: String, decided: [DecidedFact], picks: SiteChoices.Decided, otherwise: [String] = [], facts: FactsLayer) async throws -> (choices: [SiteChoice], settled: SettledItem?) {
        let questions = spec.choices(of: []), form = Set(questions.map(\.label))
        let unsettled = picks.chosen.map(\.label).filter { label in
            guard !form.contains(label) else { return false }
            guard let fact = picks.facts.first(where: { $0.label == label }) else { return true }
            return fact.source.isANote && !notes.askFirst.isEmpty
        } + otherwise.filter { !form.contains($0) }
        var settled: SettledItem?
        if !unsettled.isEmpty {
            settled = try await SettledItem.settled(ask: ask, decided: decided, open: unsettled, spec: spec, calendar: calendar, pairer: facts.pairer, chooser: facts.chooser)
        }
        let items = settled?.items ?? []
        return ((items.isEmpty ? questions : spec.choices(of: items)).filter { choice in choice.values.allSatisfy { $0.words != nil } }, settled)
    }

    /// Of `choices`, those the site asks of someone who decided `facts`: every one but a question that
    /// follows an answer nobody gave. The answers so far bring on the next, as on the site's pages.
    func asked(_ choices: [SiteChoice], given facts: [DecidedFact]) -> [SiteChoice] {
        let labels = Dictionary(spec.questions.map { ($0.id, spec.label(of: $0)) }, uniquingKeysWith: { first, _ in first })
        let offered = spec.questions.flatMap { Set(($0.choices ?? []).map(Rule.folded)) }
        var given: [String: String] = [:]
        for question in spec.questions {
            given[question.id] = question.choices?.first { answer in
                let words = Rule.folded(answer), alone = offered.count { $0 == words } == 1
                // Words two questions offer ("Yes") answer the one whose label the fact has.
                return facts.contains { fact in
                    fact.relation == .equal && fact.values.compactMap(\.words).map(Rule.folded).contains(words) && (alone || Rule.folded(fact.label) == Rule.folded(labels[question.id] ?? ""))
                }
            }
        }
        let now = Set(spec.asked(given).joined().compactMap { labels[$0.id] })
        return choices.filter { now.contains($0.label) || !labels.values.contains($0.label) }
    }

    /// Whether the site lets the question of this label be left empty: then nobody is asked it.
    func mayBeLeft(_ label: String) -> Bool { spec.questions.contains { $0.optional == true && spec.label(of: $0) == label } }
}

extension KitSpec {
    /// What its record calls the answer to one of its form's questions.
    func label(of question: KitQuestion) -> String { commitment.first { $0.from == "answer:" + question.id }?.label ?? question.label }
}

extension DecidedFact.Source {
    /// Whether it's one of the person's notes.
    var isANote: Bool { if case .entry = self { true } else { false } }
}

/// What a run under `home-notes` read and asked, for its record: counts and labels, never a value.
public struct HomeChoices: Sendable, Equatable, Codable {
    /// How the item was settled (`SettledItem.How`); nil when none needed it or nothing settled it.
    public var settled: String?
    /// The requests settling it took, and those of the reads of the notes at home.
    public var requests = 0
    /// The choices of an item nothing settled: neither read again nor asked.
    public var unsettled: [String] = []
    /// The choices the first read left open, and those a sent note decided that an ask-first note at
    /// home doesn't agree with.
    public var open: [String] = []
    public var disagree: [String] = []
    /// The choices the ask's own words answer otherwise than a note's written fact.
    public var otherwise: [String] = []
    /// The open choices the site lets be left empty: nobody is asked them.
    public var left: [String] = []
    /// The notes at home whose answers were marked, by the choice: a plain one before an ask-first one.
    public var marked: [String: [UUID]] = [:]
    /// Whether there was a phone to ask, and the choices the person answered there.
    public var asked = false
    public var answered: [String] = []
    /// Whether a question passed its time with no answer and the run went on (`no-early-stop`); nil otherwise.
    public var unanswered: Bool?
    /// Of `marked`, by the choice, the note whose marked answer the person tapped: its words went
    /// nowhere, but its answer goes in the brief by their yes.
    public var tookTheMark: [String: UUID] = [:]
    /// Under `ask-private`: the choices the person was asked because a health or circumstance note answers
    /// them, and those where such a note says otherwise than the ask, which goes. Nil without it.
    public var told: [String]?
    public var toldOtherwise: [String]?
}

/// What the person answered before the start to a question of the site's. It goes before anything a model wrote, in what an agent outside
/// is told (`RunBrief.heed`) and in the site's forms (`RunHold.Home.given`; the planner, 2026-12-27).
struct Answered: Sendable, Equatable {
    /// The question as it was asked, and which of its answers the person gave.
    var choice: SiteChoice
    var option: Int
    /// What it may be called on the site's pages: the label its record has for it, and the page's own words.
    var names: [String]
    var words: String { choice.options[option] }

    /// Whether `fact` says anything else of that question than they did: another of its answers, or something of its label that's none of them.
    func isOtherwise(_ fact: DecidedFact, among choices: [SiteChoice]) -> Bool {
        let all = choices.contains { $0.label == choice.label } ? choices : choices + [choice], its = SiteChoices.options(of: choice, namedBy: fact, among: all)
        return its.isEmpty ? Rule.folded(fact.label) == Rule.folded(choice.label) : its != [option] || fact.relation != .equal
    }
    func isOtherwise(in text: String) -> Bool {
        let its = said(in: text)
        return !its.isEmpty && its != [option]
    }
    /// Whether a line of `text` is this question's own and says their answer. Words elsewhere in it may be of something else.
    func isTold(in text: String) -> Bool {
        let lines = Set(text.split(whereSeparator: \.isNewline).map { Rule.folded(String($0)) })
        return names.contains { lines.contains(Rule.folded("\($0): \(words)")) }
    }
    /// Which of its answers `text` says, word after word: "Not certified" doesn't say "Certified".
    func said(in text: String) -> [Int] {
        let its = choice.options.indices.filter { BoxPicks.stands(choice.options[$0], in: text) }
        return its.filter { one in !its.contains { $0 != one && BoxPicks.stands(choice.options[one], in: choice.options[$0]) } }
    }
}

/// The person stopped at a question before the run, or let it pass: the run stops there.
struct NoAnswer: Error {}

extension RunBrief {
    /// What the notes at home point to, then the question (`OpenChoice`), on a brief the check would
    /// send and that lost no written fact: never on a run that's already lost. `chooser` is the phone;
    /// with none the choices are counted, and nothing from a note at home reaches the brief. Throws
    /// `NoAnswer` when the person stops. With `byHand`, on an outlined page under `ask-alone`, Threshold enters
    /// every answer itself, so no line of the brief says one, whether a note pointed to it or not: only some of
    /// them silent would tell which. With `goesOn` (`no-early-stop`), a question nobody answers in its time leaves
    /// the rest as with no phone, and the brief names what the site needs that nothing settled.
    @MainActor
    mutating func askOpen(_ home: HomeRead, facts: FactsLayer, chooser: (any Chooser)?, byHand: Bool = false, goesOn: Bool = false) async throws {
        var chooser = chooser
        guard var made, refusal == nil, droppedFacts.allSatisfy({ $0.answer != nil }) else { return }
        var counts = made.home ?? HomeChoices(), done: Set<String> = []
        // A round for the questions the answers so far bring on, as the site's pages do.
        while true {
            // A choice such a note answers is asked even where the item it's of isn't settled.
            let known = made.homeChoices + made.toldChoices.filter { choice in made.told.contains { $0.label == choice.label } && !made.homeChoices.contains { $0.label == choice.label } }
            let choices = home.asked(known, given: made.said).filter { $0.options.count > 1 && !done.contains($0.label) }
            guard !choices.isEmpty else { break }
            done.formUnion(choices.map(\.label))
            let read = try await SiteChoices.marks(made.picks, choices: choices, ask: task, notes: home.notes, chooser: facts.chooser)
            counts.requests += read.requests
            let marked = Dictionary(grouping: read.marked, by: \.label)
            counts.marked.merge(marked.mapValues { $0.map(\.entry) }) { first, _ in first }
            var open: [OpenChoice] = []
            for choice in choices {
                // The ask names one answer and a note's fact another: the person says which, the note's marked.
                if let other = made.otherwise.first(where: { $0.label == choice.label }) {
                    let words = choice.options.map(Rule.folded)
                    guard let noted = words.firstIndex(of: Rule.folded(other.note)), words.contains(Rule.folded(other.ask)) else { continue }
                    counts.otherwise.append(choice.label)
                    open.append(OpenChoice(label: choice.label, options: choice.options, marks: [OpenChoice.Mark(option: noted, entry: other.entry)]))
                    continue
                }
                var marks = made.told.filter { $0.label == choice.label }.compactMap { told in choice.options.firstIndex(of: told.option).map { OpenChoice.Mark(option: $0, entry: told.entry) } }
                marks += (marked[choice.label] ?? []).filter { mark in !marks.contains { $0.option == mark.option } }.map { OpenChoice.Mark(option: $0.option, entry: $0.entry) }
                guard let fact = made.picks.facts.first(where: { $0.label == choice.label }) else {
                    // Never read, since the ask's own words name one of its options: nothing is open.
                    guard made.picks.chosen.contains(where: { $0.label == choice.label }) || zip(made.facts, made.needs).contains(where: { $0.label == choice.label && $1.held == true }) else { continue }
                    // One that may be left empty is asked only when a note has something to say of it.
                    if marks.isEmpty, home.mayBeLeft(choice.label) {
                        counts.left.append(choice.label)
                        continue
                    }
                    counts.open.append(choice.label)
                    open.append(OpenChoice(label: choice.label, options: choice.options, marks: marks))
                    continue
                }
                // A sent note decided it and an ask-first one at home says otherwise: both answers are
                // marked, the sent note's first.
                let decided = choice.values.firstIndex { fact.values == [.held($0)] }
                marks.removeAll { $0.option == decided }
                if !marks.isEmpty, fact.source == .ask, made.told.contains(where: { $0.label == choice.label }) { counts.toldOtherwise = (counts.toldOtherwise ?? []) + [choice.label] }
                guard !marks.isEmpty, case .entry(let entry) = fact.source, let option = decided else { continue }
                counts.disagree.append(choice.label)
                open.append(OpenChoice(label: choice.label, options: choice.options, marks: [OpenChoice.Mark(option: option, entry: entry)] + marks))
            }
            guard let phone = chooser, !open.isEmpty else { continue }
            if made.asksPrivate {
                let tellers = made.tellers.union((home.notes.plain + home.notes.askFirst).filter(\.tells).map(\.id))
                counts.told = (counts.told ?? []) + open.filter { $0.marks.contains { tellers.contains($0.entry) } }.map(\.label)
                if let told = counts.told, told.count > Self.mostPrivate { throw Refusal.asksTooMuch(told.count) }
            }
            counts.asked = true
            guard let answers = try await OpenChoice.ask(open, chooser: phone, task: task, spec: home.spec, goesOn: goesOn) else { throw NoAnswer() }
            if goesOn, phone.expired { (counts.unanswered, chooser) = (true, nil) }
            for answer in answers {
                guard let choice = choices.first(where: { $0.label == answer.label }), choice.values.indices.contains(answer.option) else { continue }
                made.answer(DecidedFact(choice.label, .equal, [choice.values[answer.option]], source: .person), to: choice, among: known, template: home.spec.holds, byHand: byHand)
                made.answered.removeAll { $0.choice.label == choice.label }
                made.answered.append(Answered(choice: choice, option: answer.option, names: home.spec.names(of: choice.label)))
                counts.answered.append(answer.label)
                counts.tookTheMark[answer.label] = made.told.first { $0.label == answer.label && $0.option == choice.options[answer.option] }?.entry ?? marked[answer.label]?.first { $0.option == answer.option }?.entry
            }
            // A note's answer to a question the person's own answers no longer bring on goes with it.
            let still = Set(home.asked(made.homeChoices, given: made.said).map(\.label)), gone = made.homeChoices.map(\.label).filter { !still.contains($0) }
            made.leave(notesOn: gone, template: home.spec.holds)
        }
        made.home = counts
        write(made)
        // By what the site needs alone: one it lets be left is open only when a note at home speaks of it.
        if goesOn { notSettled = counts.open.filter { !counts.answered.contains($0) && !home.mayBeLeft($0) } }
        names = leftAtHome(names)
        mend()
    }
}

extension RunBrief {
    /// For the person's card, by id, each once: the notes left at home whose marked answer they tapped.
    var usedFromHome: [UUID] {
        let tapped = (home?.answered ?? []).compactMap { home?.tookTheMark[$0] } + (who?.tookTheMark == true ? [who?.marked].compactMap(\.self) : [])
        // One the writer was given went with the draw's notes: the card has it there.
        let sent = made?.asksPrivate == true ? Set(made?.sent ?? []) : []
        return tapped.indices.filter { tapped.firstIndex(of: tapped[$0]) == $0 && !sent.contains(tapped[$0]) }.map { tapped[$0] }
    }

    /// What was read and asked, for the run's report: counts and the site's own labels, never a value.
    var homeSaid: String? {
        guard let home else { return nil }
        func named(_ labels: [String]) -> String { labels.isEmpty ? "none" : "\(labels.count) (\(labels.joined(separator: ", ")))" }
        return "notes left at home, then the question (`home-notes`): the item settled \(home.settled.map { "by " + $0 } ?? "by nothing, or none needed it")"
            + (home.unsettled.isEmpty ? "" : ", so not read again or asked: \(named(home.unsettled))")
            + "; open: \(named(home.open))\(home.left.isEmpty ? "" : ", and \(named(home.left)) the site lets be left empty"); a note at home marked an answer: \(named(home.marked.keys.sorted())); a sent note decided and an ask-first one says otherwise: \(named(home.disagree)); a note's fact says otherwise than the ask: \(named(home.otherwise))"
            + (home.asked ? "; answered on the phone: \(named(home.answered)), the marked answer on \(home.tookTheMark.count)" : "; nobody was asked") + (home.unanswered == true ? ", and no answer came in time to the last question, so the run went on with it open" : "")
            + (home.told.map { "; asked because a health or circumstance note answers it: \(named($0))" } ?? "") + (home.toldOtherwise.map { ", and one says otherwise than the ask, which goes: \(named($0))" } ?? "")
            + "; \(home.requests) more requests"
    }
}

extension RunBrief.Decided {
    /// The person's answer to `choice`, one of the site's `choices`: a fact of its own, which the brief
    /// always carries, in place of what a note said of the same choice, and of every fact that names
    /// one of its options, whoever said it and whatever its label (a note's "not rose" would stop the
    /// run at the rose they chose). The needs judge never reads it. With `byHand`, no line says it, and what the ask
    /// itself said stays: some questions are asked only because of a note, and its line leaving would tell.
    mutating func answer(_ fact: DecidedFact, to choice: SiteChoice, among choices: [SiteChoice], template: [Fact.Value]?, byHand: Bool = false) {
        leave(notesOn: [fact.label], template: template)
        leave(template: template) { fact in !(byHand && fact.source == .ask) && !SiteChoices.options(of: choice, namedBy: fact, among: choices).isEmpty }
        // Before the routed place, which is always the last.
        let place = routed ? facts.count - 1 : facts.count
        facts.insert(fact, at: place)
        needs.insert(byHand ? Need(line: 1, held: true, atHome: true) : 1, at: place)
        picks.facts.append(fact)
        carried = RuleCheck.carried(facts, template: template)
    }

    /// Without what the notes said of the choices of these labels.
    mutating func leave(notesOn labels: [String], template: [Fact.Value]?) {
        leave(template: template) { fact in fact.source.isANote && labels.contains { Rule.folded($0) == Rule.folded(fact.label) } }
    }

    /// Without the facts that go; never the routed place, which no choice answers and is always the last.
    private mutating func leave(template: [Fact.Value]?, where answered: (DecidedFact) -> Bool) {
        func goes(_ fact: DecidedFact) -> Bool { fact.source != .routed && answered(fact) }
        let kept = facts.indices.filter { !goes(facts[$0]) }
        (facts, needs) = (kept.map { facts[$0] }, kept.map { needs[$0] })
        picks.facts.removeAll(where: goes)
        carried = RuleCheck.carried(facts, template: template)
    }

    /// The facts but what waits for the person's tap: no question follows an answer nobody gave.
    var said: [DecidedFact] { zip(facts, needs).filter { !($0.1.held == true && $0.0.source.isANote) }.map(\.0) }

    func brief(site: String?, ending: String) -> Brief {
        FactBrief.brief(action: action, question: question, fixed: taskHeld ? FactBrief.fixedTask : nil, site: site, facts: facts, needs: needs, ending: ending)
    }
}

extension Orchestrator {
    /// What notes first and then the question make of an ask's choices, for a pass over labelled
    /// asks: the brief's own steps, so the pass reads what a run would and no copy of its code. The
    /// facts and answers are values, for the pass's own record only.
    public struct HomeBrief: Sendable {
        public var decided: [DecidedFact]
        /// The facts the brief carries, by their place in `decided`.
        public var needed: Set<Int>
        /// The site's choices as they were read, each by the read that decided it.
        public var chosen: [SiteChoices.Chosen]
        /// The choices this ask may have, once its item is settled.
        public var choices: [SiteChoice]
        public var home: HomeChoices
        /// Why the run would stop, before the question or after it: a reason and a count.
        public var refusal: String?
        /// What a refused run's record keeps of why: labels, types, counts and scores, never a value.
        public var refused: [String]
        public var dropped: Int
        public var requests: Int
        /// As the provider would get it, the facts code kept out of it, by their place in `decided`, and
        /// how many of those were lines the check refused.
        public var text = ""
        public var withheld: Set<Int> = []
        public var mended = 0
        /// What the notes the writer wasn't given rule out or require, in none of the above.
        public var limits = HeldLimits()
    }

    /// `notes` and `entries` are what the draw sends, `names` its screen's, `home` what it left at
    /// home; `chooser` is the phone's stand-in.
    /// `told`: what the draw's health and circumstance notes answer, under `ask-private` (`Draw.told`).
    public static func homeBrief(_ layer: LocalLayer, _ facts: FactsLayer, ask: String, notes: [String], entries: [UUID], names: [String], home: HomeNotes, told: [SiteChoices.Told]? = nil, spec: KitSpec,
                                 chooser: (any Chooser)?, today: Date, zone: TimeZone = .current) async throws -> HomeBrief {
        let home = HomeRead(notes: home, spec: spec, calendar: KitCalendar(today: today, timeZone: zone), told: told)
        var made = try await RunBrief.fromFacts(layer, facts, task: ask, notes: notes, entries: entries, names: names, register: spec.register, site: "\(spec.name): \(spec.tagline)",
                                                record: spec.recordLabels, form: spec.fields, choices: spec.choices, home: home, template: spec.holds, today: today, zone: zone)
        try await made.askOpen(home, facts: facts, chooser: chooser)
        try await made.heed(by: facts)
        try await made.hold(limitsOf: home.kept, facts: facts, site: NeedsSite(line: made.siteLine, record: spec.recordLabels, form: spec.fields), choices: spec.choices, commits: spec.register.commits, today: today, zone: zone)
        return HomeBrief(decided: made.decided, needed: made.needed.union(made.telling), chosen: made.chosen, choices: made.made?.homeChoices ?? [], home: made.home ?? HomeChoices(),
                         refusal: made.refusal?.description, refused: made.refusal == nil ? [] : made.refusedNotes, dropped: made.droppedFacts.count, requests: made.requests,
                         text: made.providerText, withheld: made.withheld, mended: made.mended, limits: made.limits)
    }
}
