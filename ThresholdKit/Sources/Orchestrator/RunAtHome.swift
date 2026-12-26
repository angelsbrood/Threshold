import Facts
import Foundation
import Local
import Providers

// Milestone 9, the mask (the planner, 2026-12-25): under `ask-alone` the brief is written from the ask and the
// site, and stands as it is. Only then are the notes the draw picked read, for Threshold's own use: its hand on
// an outlined page, and the last page, which is held to what they say as if the brief had said it.

extension RunBrief {
    /// What `notes` say of the errand beside what's decided, added as facts kept at home: written, grounded and
    /// typed as the ask's are, then judged by themselves for whether the site needs them. Where the ask, or the
    /// person's tap, already says a thing, theirs stands and the note's goes. The brief isn't written again, so
    /// not a word of it can come from here. A fact a note says that grounding loses stops the run at the last page,
    /// as one of the ask's does. What a note rules out joins `limits`. `asked`: whether the site's choices were put to the person, so that none is read
    /// from a note here. `granted`: what the calendar gave, read with them (the planner, 2026-12-25).
    mutating func keep(atHome notes: [HomeNotes.Note], granted: [String] = [], facts: FactsLayer, site: NeedsSite, choices: [SiteChoice], asked: Bool, template: [Fact.Value]?, today: Date, zone: TimeZone = .current) async throws {
        guard !notes.isEmpty || !granted.isEmpty, refusal == nil, var made else { return }
        let words = notes.map(\.words) + granted, entries = notes.map(\.id), granted = Self.granted(words, entries: entries), calendar = Grounding.calendar(in: zone), before = made.facts
        let written = try await facts.decided.decide(ask: task, notes: words, today: today, site: site.line, commits: register.commits, calendar: calendar).facts
        var grounded = Grounding.ground(written, ask: task, notes: words, today: today, calendar: calendar), periods = 0
        grounded.kept.removeAll { $0.note == nil }
        if register.commits { (grounded.kept, periods) = try await facts.periods.settled(grounded.kept, ask: task, notes: words, today: today, calendar: calendar) }
        let typed = Typed.decided(grounded.kept, entries: entries, granted: granted, zone: zone, options: template == nil ? nil : choices.flatMap(\.options))
        // What's decided already, by its label or by the choice of the site's it answers.
        func isNamed(_ label: String) -> Bool { before.contains { Rule.folded($0.label) == Rule.folded(label) } }
        func isAnswered(_ choice: SiteChoice) -> Bool { isNamed(choice.label) || before.contains { !SiteChoices.options(of: choice, namedBy: $0, among: choices).isEmpty } }
        var kept = SiteChoices.asOffered(typed.decided, by: choices).filter { fact in
            !isNamed(fact.label) && !choices.contains { isAnswered($0) && !SiteChoices.options(of: $0, namedBy: fact, among: choices).isEmpty }
        }
        var picked = SiteChoices.Decided()
        if !asked { picked = try await SiteChoices.decide(choices, ask: task, notes: words, entries: entries, granted: granted, decided: before + kept, chooser: facts.chooser) }
        kept += picked.facts.filter { $0.source.isANote || $0.source == .granted }
        // Judged with no task line, since nothing here can be the agent's to read there.
        let read = NeedsSite(line: site.line, record: site.record, form: site.form)
        var needs = kept.isEmpty ? [] : try await facts.needs.judged(kept, site: read)
        // What a note rules out or requires is a limit: a last page that says nothing of it goes against none (`HeldLimits`), and
        // Threshold's hand goes by it as by any other. What it answers, the page is held to as if the brief had said it.
        let isLimit = kept.map { $0.source.isANote && $0.relation != .equal }
        for index in needs.indices {
            needs[index].atHome = true
            if needs[index].answered != .left, !isLimit[index] { needs[index].held = true }
        }
        if register.commits { limits.facts += kept.indices.filter { isLimit[$0] }.map { kept[$0] } }
        atHomeRequests = 1 + periods + picked.requests + read.requests(kept.count)
        // Before the routed place, which is always the last.
        let place = made.routed ? made.facts.count - 1 : made.facts.count
        made.facts.insert(contentsOf: kept, at: place)
        made.needs.insert(contentsOf: needs, at: place)
        made.either.formUnion(Typed.either(kept, written: written).map { $0 + place })
        made.carried = RuleCheck.carried(made.facts, template: template)
        // Lost facts stand in their two groups: what grounding dropped, then what couldn't be typed.
        let lost = grounded.dropped.map(\.fact).filter { $0.source != "ask" && !isNamed($0.label) }, untyped = typed.unplaced
        made.dropped.insert(contentsOf: lost.map { RuleCheck.Dropped($0) }, at: made.dropped.count - made.untyped)
        made.dropped += untyped.map { RuleCheck.Dropped($0) }
        made.untyped += untyped.count
        made.unplaced += untyped.count + picked.unplaced
        made.given += entries.map(Optional.some)
        if made.asksPrivate { made.tellers.formUnion(notes.filter(\.tells).map(\.id)) }
        carry(made)
        droppedAtHome = lost.count + untyped.count
        // What a note settles after all isn't open (`no-early-stop`).
        notSettled.removeAll { label in kept.contains { Rule.folded($0.label) == Rule.folded(label) } }
    }

    /// Of what the brief left out, the facts Threshold's own hand may use on a page: those kept at home that the
    /// site needs, but, under `ask-private`, what a health or circumstance note alone says.
    var byHand: Set<Int> {
        leftOut.filter { needs[$0].atHome == true && needs[$0].answered != .left && !tellingNotes.contains($0) }
    }

    /// The words of what's kept at home, which the run's screens look for as for any detail left out, but for one
    /// the agent is told anyway: the brief was written without them, so it has such a word from the ask.
    var wordsAtHome: [String] {
        zip(decided, needs).filter { $0.1.atHome == true }.flatMap { $0.0.values.compactMap(\.words) }.compactMap(Phrase.detail).filter { !Phrase.words($0, in: providerText) }
    }

    /// Whether `word` is one of the site's own options, which no request can be kept from (`siteWords`).
    func isSiteWord(_ word: String) -> Bool { siteWords.contains { Rule.folded($0) == Rule.folded(word) } }
    /// Whether those are row 18's to look for: under `ask-alone`, and under the sieve on a site's own pages too, where that switch is off.
    var leavesSiteWords: Bool { checks.contains(.askAlone) || told != nil }

    /// Whether something the ask itself said was lost, whatever a note read at home did.
    var lostOfTheAsk: Bool { droppedFacts.count > droppedAtHome }

    /// What the brief says of what's decided, by place, which is what whoever has it may be shown to know. Under `ask-alone` it's the same
    /// whatever is at home. A brief by code says none of it. Under the sieve what the provider was told (`Told`).
    /// Nothing of what hangs on something (`hanging`), which no option or box is settled by.
    var saidPlaces: Set<Int> { !fromFacts ? [] : (toldPlaces ?? unsaidPlaces.subtracting(leftOut)).subtracting(hanging) }

    /// The words of what Threshold's own hand may enter where the site asks for it: all the brief left out, but
    /// what was kept back on purpose, which needs the person's own tap (the planner, 2026-12-25). A brief by code left out all
    /// that's decided, and under the sieve what the brief says and the provider isn't told is left out too.
    var enterable: [String] { words(of: Set(enterablePlaces)) }
    /// Their places among the decided facts.
    var enterablePlaces: [Int] { (saysNothing ? unsaidPlaces : leftOut.union(untold ?? [])).subtracting(keptBack).subtracting(hanging).sorted() }
    /// Of those, the ones an agent inside hasn't from its own brief (`homeText`).
    var besideHomeText: [Int] { saysNothing ? enterablePlaces : enterablePlaces.filter(leftOut.contains) }

    /// Of those, what an agent inside is told, which with the ask is all it may type (`saidInside`): not what was kept at home and
    /// that this errand was judged not to need, which is told to nobody (the planner, 2026-12-26). Only Threshold's own hand enters
    /// that, where the site's own question turns out to ask for it.
    var placesInside: [Int] { enterablePlaces.filter { needs[$0].atHome != true || needs[$0].answered != .left } }
    /// What an agent inside may say where the site asks: the words of what it's told, and the ask, whatever a note says too. An
    /// aside of the ask's is counted (`asideWords`).
    var saidInside: [String] { words(of: Set(placesInside)) + [task] }
    /// For a report's control: what Threshold's own hand may enter and an agent inside may not say.
    var untoldInside: [String] {
        let said = SentText(saidInside.joined(separator: "\n"))
        return words(of: Set(enterablePlaces).subtracting(placesInside)).filter { !said.says($0) }
    }
    private func words(of places: Set<Int>) -> [String] { places.sorted().flatMap { decided[$0].values.compactMap(\.words) } }

    /// The words of the ask that tell of something and that neither a fact it may enter nor the brief says: what nobody took, such as
    /// an aside; a number in digits. An agent inside is told them with the whole ask, and row 18 counts each box they went into.
    var asideWords: [String] {
        let facts = Set(decided.indices).subtracting(enterablePlaces).union(placesInside).map { decided[$0] }
        let known = ToldText((facts.flatMap { $0.values.compactMap(\.words) + [$0.label] } + [providerText, homeText]).joined(separator: "\n"))
        return ToldText.telling(task).filter { !known.tells($0) }
    }

    /// For a report's control: words no hand enters without the person's tap. Those of what was kept back on purpose, and of
    /// `names`, the draw's, that nothing else decided says.
    func barred(names: [String]) -> [String] {
        let others = SentText(words(of: Set(decided.indices).subtracting(keptBack)).joined(separator: "\n"))
        return (words(of: keptBack) + names).filter { !others.holds($0) }
    }

    /// Whether it's the brief by code, one fixed sentence that says none of what's decided (`byCode`).
    var saysNothing: Bool { writer == Self.code && !fromFacts }
    /// All that's decided, which that brief leaves out, by place. Never the act.
    var unsaidPlaces: Set<Int> { Set(decided.indices.filter { decided[$0].source != .act }) }
    /// Under that brief, the words of all that's decided, whatever the judge of needs would have had a brief carry: row 18
    /// looks for them on the site's pages as for any detail left out (the planner, 2026-12-25).
    var unsaid: [String] {
        guard saysNothing else { return [] }
        return unsaidPlaces.sorted().flatMap { decided[$0].values.compactMap(\.words) }.compactMap(Phrase.detail).filter { !Phrase.words($0, in: providerText) }
    }

    /// What was kept at home, for the run's report: counts and labels, never a value.
    var atHomeSaid: String? {
        let kept = zip(decided, needs).filter { $0.1.atHome == true }.map(\.0)
        guard atHomeRequests > 0 || !kept.isEmpty else { return nil }
        func named(_ facts: [DecidedFact]) -> String { facts.isEmpty ? "none" : "\(facts.count) (\(facts.map(\.label).joined(separator: ", ")))" }
        return "kept at home, in no line of the brief (`ask-alone`): facts only a note says: \(named(kept.filter(\.source.isANote))); answers of the person's that Threshold enters itself: "
            + "\(named(kept.filter { $0.source == .person }))"
            + (decided.contains { $0.source == .granted } ? "; from the calendar: \(named(kept.filter { $0.source == .granted }))" : "") + "; \(atHomeRequests) more requests"
    }
}
