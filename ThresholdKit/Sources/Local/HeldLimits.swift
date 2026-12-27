import Facts
import Fields
import Foundation

// Milestone 9, F7's last part (the planner, 2026-12-25). A note the site's own question asks about never
// reaches the brief's writer (`Draw.told`), and until now what else it says went with it: "so no bleach or
// strong sprays", on nine of thirty practice asks. A guard lost in silence is worse than a needless question.

/// What the person's notes that no writer is given rule out or require for an errand. They're read at home
/// once the brief stands, so no word of a brief can come from them, and the last page is held to them apart
/// from what was decided: no brief, mark, way back or sheet reads this, so none can tell it. It needs no
/// yes, since nothing of it leaves this Mac. What a note answers isn't here: that's the person's to give.
/// A new kind of note or site needs no code: a limit is told by its relation, never by a word.
public struct HeldLimits: Sendable, Equatable {
    /// Each with its note's entry as its source.
    public var facts: [DecidedFact]
    /// How many more were written and lost both times, by grounding or for want of a type. Code can't hold a
    /// page to them, so no page is known to fit until the page's reader has read it beside `unread`.
    public var lost: Int
    /// The notes those came from, as they stand, for that reader alone. It's on this Mac, and nothing else is
    /// given one.
    public var unread: [HomeNotes.Note]
    /// Every note that was read for them, as they stand, whether it gave a limit or not: for the same reader, with the switch `whole-notes`.
    public var notes: [HomeNotes.Note]
    /// The requests reading them made (section 6's row 14).
    public var requests: Int

    public init(facts: [DecidedFact] = [], lost: Int = 0, unread: [HomeNotes.Note] = [], notes: [HomeNotes.Note] = [], requests: Int = 0) {
        (self.facts, self.lost, self.unread, self.notes, self.requests) = (facts, lost, unread, notes, requests)
    }

    public var isEmpty: Bool { facts.isEmpty && lost == 0 }

    /// Each as a line, for the reader of the last page, which stays on this Mac (`PageQuestion.notes`).
    public var lines: [String] { facts.map(FactLines.line) }

    /// What `notes` rule out or require for `ask` on `site`: written, grounded and typed as the ask's own
    /// facts are. What one only says of the person is left to the judge of needs, as in a brief. Where a limit
    /// is lost the notes are read once more, by the same request; a note that then gives no fewer limits than it
    /// was read to have, and loses none, is settled by that, and any other is `unread`.
    public static func read(_ notes: [HomeNotes.Note], ask: String, site: NeedsSite, choices: [SiteChoice], facts layer: FactsLayer, today: Date, zone: TimeZone = .current) async throws -> HeldLimits {
        guard !notes.isEmpty else { return HeldLimits() }
        let first = try await drawn(notes, ask: ask, site: site, choices: choices, facts: layer, today: today, zone: zone)
        guard !first.lost.isEmpty else { return HeldLimits(facts: first.facts, notes: notes, requests: first.requests) }
        let again = try await drawn(notes, ask: ask, site: site, choices: choices, facts: layer, today: today, zone: zone)
        var facts = first.facts, unread: [HomeNotes.Note] = [], places: Set<Int?> = [nil]
        // A limit that names no note of these can't be laid to one, so each of them may be its own.
        for (place, note) in notes.enumerated() where first.lost.contains(place) || first.lost.contains(nil) {
            func held(_ draw: Draw) -> [DecidedFact] { draw.facts.filter { $0.source == .entry(note.id) } }
            let more = held(again).filter { !facts.contains($0) }, wanted = held(first).count + first.lost.count { $0 == place || $0 == nil }
            facts += more
            guard again.lost.contains(place) || again.lost.contains(nil) || held(again).count < wanted else { continue }
            unread.append(note)
            places.insert(place)
        }
        return HeldLimits(facts: facts, lost: unread.isEmpty ? 0 : first.lost.count(where: places.contains), unread: unread, notes: notes, requests: first.requests + again.requests)
    }

    /// One reading of the notes: the limits held, and for each one lost, the place of the note it names.
    private struct Draw {
        var facts: [DecidedFact]
        var lost: [Int?]
        var requests: Int
    }

    private static func drawn(_ notes: [HomeNotes.Note], ask: String, site: NeedsSite, choices: [SiteChoice], facts layer: FactsLayer, today: Date, zone: TimeZone) async throws -> Draw {
        let words = notes.map(\.words), calendar = Grounding.calendar(in: zone)
        let written = try await layer.decided.decide(ask: ask, notes: words, today: today, site: site.line, commits: true, calendar: calendar).facts
        let grounded = Grounding.ground(written, ask: ask, notes: words, today: today, calendar: calendar)
        let (kept, periods) = try await layer.periods.settled(grounded.kept.filter { $0.note != nil }, ask: ask, notes: words, today: today, calendar: calendar)
        let typed = Typed.decided(kept, entries: notes.map(\.id), zone: zone, options: choices.flatMap(\.options))
        var limits = among(SiteChoices.asOffered(typed.decided, by: choices), choices: choices)
        let plain = limits.filter { $0.relation == .equal }, needs = plain.isEmpty ? [] : try await layer.needs.judged(plain, site: site)
        let needless = zip(plain, needs).filter { $1.answer != .line }.map(\.0)
        limits.removeAll(where: needless.contains)
        let lost = (grounded.dropped.map(\.fact).filter { $0.source != "ask" } + typed.unplaced).filter { $0.relation != .equal }
            .map { fact in Grounding.note(fact.source).flatMap { notes.indices.contains($0) ? $0 : nil } }
        return Draw(facts: limits, lost: lost, requests: 1 + periods + (plain.isEmpty ? 0 : site.requests(plain.count)))
    }

    /// Of `said`, what's decided of an errand, the notes' own facts that are limits: every one but a plain
    /// answer to one of the site's `choices`, which waits for the person's tap.
    public static func among(_ said: [DecidedFact], choices: [SiteChoice]) -> [DecidedFact] {
        said.filter { fact in
            guard case .entry = fact.source else { return false }
            return fact.relation != .equal || !choices.contains { !SiteChoices.options(of: $0, namedBy: fact, among: choices).isEmpty }
        }
    }

    /// A limit something on a page goes against, both by index.
    public struct Broken: Sendable, Equatable {
        public var limit: Int
        public var held: Int

        public init(limit: Int, held: Int) { (self.limit, self.held) = (limit, held) }
    }

    /// The limits that `held`, a page's facts or a form's boxes, go against, none where nothing does. What's
    /// ruled out is looked for in everything chosen or typed there and in the item chosen (`offerings`), by code and
    /// then by the judgment of meaning, since it can stand under any label; a limit of any other kind is
    /// read against the one fact it's about, as the rule reads it. A page that says nothing of a limit goes
    /// against none. `set`: the places the form already had set, which go as if chosen. `theirs`: those the
    /// person gave themself, which win over a note.
    public func broken(by held: [Fact], theirs: Set<Int> = [], offerings: Set<Int> = [], set: Set<Int> = [], items: [String] = [], about: [[String]] = [], totals: Set<Int> = [],
                       pairer: any Pairer) async throws -> [Broken] {
        var broken: [Broken] = [], unsure: [Broken] = []
        // A box that's ticked chooses what its label says, and one that isn't chooses nothing.
        let chosen = held.map { fact in
            guard case .yesNo(let ticked) = fact.value else { return fact as Fact? }
            return ticked ? Fact(fact.label, .text(fact.label), origin: fact.origin, group: fact.group) : nil
        }
        let places = held.indices.filter { !theirs.contains($0) && chosen[$0] != nil && ([.chosen, .entered].contains(held[$0].origin) || offerings.contains($0) || set.contains($0)) }
        // One of the site's own options ruled out is read as words: "not gel" is about "Gel polish" too.
        let ruledOut = facts.map { fact in
            var fact = fact
            fact.values = fact.values.map { if case .held(.option(let words)) = $0 { .held(.text(words)) } else { $0 } }
            return fact
        }
        for limit in facts.indices where facts[limit].relation == .noneOf {
            for place in places {
                switch Rule.check(ruledOut[limit], against: chosen[place]!.value) {
                case .fails: broken.append(Broken(limit: limit, held: place))
                case .textDiffers: unsure.append(Broken(limit: limit, held: place))
                case .holds, .incomparable: break
                }
            }
        }
        if !unsure.isEmpty {
            let same = try await pairer.same(unsure.map { (RuleCheck.judgedAs(ruledOut[$0.limit]), chosen[$0.held]!) }, about: unsure.map { about.indices.contains($0.held) ? about[$0.held] : [] })
            broken += unsure.indices.filter { !RuleCheck.standsByMeaning(excludes: true, same: same.indices.contains($0) ? same[$0] : nil) }.map { unsure[$0] }
        }
        let others = facts.indices.filter { facts[$0].relation != .noneOf }
        if !others.isEmpty {
            let check = try await RuleCheck.check(others.map { facts[$0] }, needed: [], held: held, offerings: offerings, items: items, about: about, totals: totals,
                                                  notes: .none, either: Set(others.indices), pairer: pairer)
            broken += check.pairs.filter { !$0.stands }.compactMap { pair in (pair.overTotal ?? pair.held).map { Broken(limit: others[pair.decided], held: $0) } }.filter { !theirs.contains($0.held) }
        }
        return broken.sorted { ($0.limit, $0.held) < ($1.limit, $1.held) }
    }
}

extension HomeNotes {
    /// Of the notes left at home, those the site's own question asks about (`told`): drawn for the errand
    /// and given to no writer. Never one the person turned down: it plays no part in the task.
    public func asked(in told: [SiteChoices.Told]?) -> [Note] {
        let entries = Set((told ?? []).map(\.entry))
        return (plain + askFirst).filter { entries.contains($0.id) }
    }
}
