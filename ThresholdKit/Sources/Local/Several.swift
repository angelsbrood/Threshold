import Fields
import Foundation
import NaturalLanguage

/// An ask for several things holds only when they're all there (milestone 9, F11; the planner,
/// 2026-12-24). The rule pairs each decided fact with one held fact, and looks for lines nobody asked
/// for, never for missing ones: "the 1891, 1901 and 1911 pages", decided as one of three or as one text
/// that lists them, held on a page with the first alone.
///
/// So where the rule would hold, one thing more is asked, by code: does the page have everything asked
/// for, and no more? Where code can't tell, it doesn't hold, and the page may be right
/// (`isUnconfirmed`): the run stops, and says a detail couldn't be confirmed. It only ever takes a page from holding, or from
/// having a line nobody asked for, to that: what stopped for any other reason stops for it still.
///
/// Whether "one of" means any will do, or all, code can't tell from the facts: `either` says so, for
/// those somebody can vouch for (`Typed.either`), and any other is open. Words are compared with the
/// site's own answers alone, as an item's name is: no list, and no reading of the ask.
extension RuleCheck {
    /// This check, with the decided facts that may ask for more than the page has, or less (`several`).
    /// `offerings`, `items` and `offers` are `check`'s; `either`, the decided facts any one of whose
    /// values will do.
    func askingForAll(of decided: [DecidedFact], held: [Fact], offerings: Set<Int>, items: [String], offers: [[Fact.Value]], either: Set<Int>) -> RuleCheck {
        let things = Things(check: self, decided: decided, held: held, offerings: offerings, items: items, offers: offers, either: either)
        let open: Set<Int>
        switch failure {
        case nil: open = things.open
        case .dropped: open = holdsOnThePage ? things.open : []
        // The only place where a stop changes its reason. A page with a line nobody asked for stops as
        // wrong; where one fact names several things and every such line is another of them, the page may
        // be right, so whatever is one day done for a page code can't tell about is done for this one too.
        case .line: open = things.listing(unpairedLines, unpairedOfferings ?? [])
        case .decided, .offering, .nothingPaired: return self
        }
        var check = self
        guard let first = open.min() else { return check }
        check.several = open.sorted()
        if case .dropped = failure { return check }
        check.failure = .decided(index: first, label: decided[first].label, relation: decided[first].relation, paired: pairs.first { $0.decided == first }?.held != nil)
        return check
    }

    private struct Things {
        let check: RuleCheck
        let decided: [DecidedFact], held: [Fact]
        let offerings: Set<Int>
        let items: [String]
        let offers: [[Fact.Value]]
        let either: Set<Int>
        /// The words of everything on the page, as one or as many.
        let onPage: Set<String>
        /// The answers the site offers where the page holds one of them, each with that place.
        let offered: [(place: Int, words: Set<String>)]

        init(check: RuleCheck, decided: [DecidedFact], held: [Fact], offerings: Set<Int>, items: [String], offers: [[Fact.Value]], either: Set<Int>) {
            (self.check, self.decided, self.held, self.offerings, self.items, self.offers, self.either) = (check, decided, held, offerings, items, offers, either)
            onPage = Set(held.flatMap { RuleCheck.telling(FactLines.value($0.value)) }.flatMap(Grounding.oneOrMany))
            let names = Set(held.compactMap(\.value.words).map(Rule.folded))
            offered = held.indices.flatMap { place in
                ((offerings.contains(place) ? items : []) + (offers.indices.contains(place) ? offers[place].compactMap(\.words) : []))
                    .filter { !names.contains(Rule.folded($0)) }.map { (place: place, words: RuleCheck.telling($0)) }
            }
        }

        /// The facts that say what's wanted, in the person's words or a note's: not the act, an exclusion,
        /// a limit, the routed place, or the person's own answer to one of the site's questions.
        private func asks(_ index: Int) -> Bool {
            [.equal, .oneOf].contains(decided[index].relation) && ![.act, .routed, .person].contains(decided[index].source)
        }

        private func words(_ index: Int) -> Set<String> { Set(decided[index].values.flatMap { RuleCheck.words($0).map(RuleCheck.telling) ?? [] }.flatMap(Grounding.oneOrMany)) }

        /// On a page that would hold, the facts it may not meet whole.
        var open: Set<Int> {
            var open = Set(check.pairs.filter { pair in
                guard asks(pair.decided), !either.contains(pair.decided) else { return false }
                return isUnsettled(pair) || namesAnother(pair) || saysAnother(pair)
            }.map(\.decided))
            if open.isEmpty, lines.count > 1, !isWhole, let pair = check.pairs.first(where: { pair in
                asks(pair.decided) && pair.held.map { held[$0].group != nil } == true
            }) ?? check.pairs.first(where: { decided[$0.decided].source != .act && $0.held != nil }) { open = [pair.decided] }
            return open
        }

        /// One of several, met by one of them.
        private func isUnsettled(_ pair: Pair) -> Bool {
            decided[pair.decided].relation == .oneOf && Set(decided[pair.decided].values).count > 1 && !pair.meetsNothing
        }

        /// The choice among the site's items names one that isn't on the page beside the one that is. Not
        /// where the person picked that one themself, nor of who it's with, who isn't one of the things on
        /// offer: "my dentist" may be any of them, and the sheet marks it.
        private func namesAnother(_ pair: Pair) -> Bool {
            guard pair.outcome == .textDiffers, let choice = pair.choice, !words(pair.decided).isEmpty, pair.held.map({ check.picked?.contains($0) == true }) != true else { return false }
            let names = Set(offerings.filter(held.indices.contains).compactMap { held[$0].value.words }.map(Rule.folded))
            return choice.contains { items.indices.contains($0) && !names.contains(Rule.folded(items[$0])) }
        }

        /// It says something of an answer the site offers and the page lacks, in words nothing on the page
        /// has. Where it's met, that alone may be a word more than the page's: it's another thing only if
        /// it says something of the answer it meets that the other hasn't, or if another fact meets that too.
        private func saysAnother(_ pair: Pair) -> Bool {
            let said = words(pair.decided)
            return offered.contains { place, other in
                guard other.contains(where: { said.contains($0) && !onPage.contains($0) }) else { return false }
                guard !pair.meetsNothing, let own = pair.held else { return true }
                return own == place && (!RuleCheck.telling(FactLines.value(held[own].value)).subtracting(other).isDisjoint(with: said)
                    || check.pairs.contains { $0.held == own && $0.decided != pair.decided && asks($0.decided) && !$0.meetsNothing })
            }
        }

        /// The page's lines with anything in them but what the site set.
        private var lines: [[Int]] {
            Set(held.compactMap(\.group)).sorted().map { group in held.indices.filter { held[$0].group == group && (held[$0].origin != .site || offerings.contains($0)) } }.filter { !$0.isEmpty }
        }

        /// Whether code finds everything on several lines asked for, and everything asked for there: one
        /// label alone tells the lines apart, each line's met by a fact of its own that no other line
        /// meets, and whatever else was decided is so on every line that has it, or on the only one. With
        /// two that differ, which goes with which nobody has said: "a hoodie in large, and socks in
        /// small". What nobody decided goes on as it does on one line, but for more than one of a thing.
        private var isWhole: Bool {
            var telling = 0
            for label in Set(lines.joined().map { held[$0].label }) {
                let places = lines.map { line in line.filter { held[$0].label == label } }
                let facts = Set(check.pairs.filter { pair in !pair.excludes && decided[pair.decided].source != .act && pair.held.map { held[$0].group != nil && held[$0].label == label } == true }.map(\.decided))
                if facts.isEmpty {
                    guard places.joined().allSatisfy({ if case .count(let count) = held[$0].value { count == 1 || check.picked?.contains($0) == true } else { true } }) else { return false }
                    continue
                }
                if places.joined().count == 1 { continue }
                let values = places.joined().map { held[$0] }
                let met = facts.map { fact in values.indices.filter { Rule.check(decided[fact], against: values[$0]) == .holds } }
                if met.allSatisfy({ $0.count == values.count }) { continue }
                guard met.allSatisfy({ $0.count == 1 }), met.count == values.count, Set(met.joined()).count == values.count else { return false }
                telling += 1
            }
            return telling == 1
        }

        /// The facts that ask for every one of `lines`, and of the items chosen in `offerings`, among
        /// several things; none where one of them is asked for by nothing.
        func listing(_ lines: [Int], _ offerings: [Int]) -> Set<Int> {
            let listing = check.pairs.filter { asks($0.decided) && !either.contains($0.decided) && !$0.meetsNothing }
            var open: Set<Int> = []
            for line in lines {
                let telling = listing.filter { pair in held.indices.contains { held[$0].group == line && held[$0].label == held[pair.held!].label && asksFor($0, pair) } }
                guard !telling.isEmpty else { return [] }
                open.formUnion(telling.map(\.decided))
            }
            return offerings.allSatisfy { held[$0].group.map(lines.contains) == true } ? open : []
        }

        /// Whether `pair`'s fact asks for what's held at `place` too, as another thing than the one it meets:
        /// as one of its values, by the choice, or in a word of it that the answer it meets hasn't. The
        /// same thing over again is a line nobody asked for.
        private func asksFor(_ place: Int, _ pair: Pair) -> Bool {
            guard Rule.folded(FactLines.value(held[place].value)) != Rule.folded(FactLines.value(held[pair.held!].value)) else { return false }
            if Rule.check(decided[pair.decided], against: held[place]) == .holds { return true }
            guard let words = held[place].value.words else { return false }
            if let choice = pair.choice, choice.contains(where: { items.indices.contains($0) && Rule.folded(items[$0]) == Rule.folded(words) }) { return true }
            return !RuleCheck.telling(words).subtracting(RuleCheck.telling(FactLines.value(held[pair.held!].value))).isDisjoint(with: self.words(pair.decided))
        }
    }

    /// The words of a decided value that a site's answer might say too: a text's, an option's, a
    /// reference's, and a number as it's written. Nil for what code compares by its type, and for a
    /// party, who isn't one of the things a site offers.
    private static func words(_ value: DecidedFact.Value) -> String? {
        guard case .held(let held) = value else { return nil }
        return switch held {
        case .text(let words), .option(let words), .reference(let words): words
        case .number(let number): "\(number)"
        case .count(let count): "\(count)"
        case .quantity(let number, _): "\(number)"
        case .money, .time, .date, .window, .duration, .party, .yesNo: nil
        }
    }

    /// The words of a text that say something of a thing, folded: the system's own word classes leave
    /// out those that only join, point or stand for another.
    static func telling(_ text: String) -> Set<String> {
        let text = Grounding.possessive(text), tagger = NLTagger(tagSchemes: [.lexicalClass])
        tagger.string = text
        tagger.setLanguage(.english, range: text.startIndex..<text.endIndex)
        let tags = tagger.tags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .lexicalClass, options: [.omitWhitespace, .omitPunctuation])
        return Set(tags.filter { ![.determiner, .preposition, .conjunction, .pronoun, .particle].contains($0.0) }.flatMap { Grounding.words(String(text[$0.1])) })
    }
}
