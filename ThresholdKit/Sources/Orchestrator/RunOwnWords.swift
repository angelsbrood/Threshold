import Facts
import Foundation
import Local
import Providers

/// The provider's first line in the person's own words, on a site that commits (milestone 9, the sieve). The brief as it
/// was stays whole for everything else that reads it: the needs, the rule, the judge at the signal and an outline's
/// word list. Only what the provider is told, and what the screens then look for, change.
extension RunBrief {
    /// Reads whether the ask itself can be the provider's first line and, with `cutting`, whether what's left of it can; then
    /// settles all the provider is told (`Told`). Only of a brief that was never given anything from home (`ofTheAsk`).
    mutating func readOwnWords(_ facts: FactsLayer, cutting: Bool) async throws {
        guard fromFacts, !asksNothing, let made else { return }
        let brief = self
        let own = try await OwnWords.read(task, site: siteLine, by: facts, cutting: cutting) { line in
            !brief.byTaskLine.contains { FactBrief.unsaid(brief.decided[$0], in: line) } && brief.leftOut(beside: brief.firstLine(line)) != nil
        }
        self.own = own
        let told = try await told(own, made, by: facts)
        ownDropped = told.first == .site ? self.brief.dropped : leftOut(beside: told.line) ?? self.brief.dropped
        self.told = told
    }

    /// The details today's brief left out that are still left out beside `line` as the provider's first, or nil when code
    /// holds the line back: it says what the brief may not.
    func leftOut(beside line: String) -> [String]? {
        // What the ask says of itself isn't left out once its own words go, unless it was kept back on purpose. Somebody's
        // name is, unless it's the site's.
        let kept = keptBack
        func ofItself(_ index: Int) -> Bool { decided[index].source == .ask && !kept.contains(index) }
        let said = Set(leftOut.filter(ofItself).flatMap { decided[$0].values }.compactMap { value -> String? in
            guard let words = value.words, let detail = Phrase.detail(words), Phrase.words(detail, in: line) else { return nil }
            if case .held(.party) = value, !(siteLine.map { Phrase.words(detail, in: $0) } ?? false) { return nil }
            return detail
        })
        let others = Set(leftOut.filter { !ofItself($0) }.flatMap { decided[$0].values }.compactMap(\.words).compactMap(Phrase.detail))
        let dropped = brief.dropped.filter { detail in Phrase.detail(detail).map { !said.contains($0) || others.contains($0) } ?? true }
        return check(Brief(text: line, kept: [], dropped: dropped)) == nil ? dropped : nil
    }

    /// The brief's text for an outline's word list, whose words are drawn in clear on a page about the person: what the provider is
    /// told, with today's task line for the person's own words, so none of those is drawn that wasn't before.
    func forTheOutline(_ said: String) -> String {
        if let outside { return outside.forTheOutline(said) }
        guard let told, told.first == .whole || told.first == .cut else { return said }
        let words = made?.question ?? made?.action, isTold = words.map { FactBrief.says(told.line, $0) } == true
        return said.replacingOccurrences(of: told.text(), with: told.text(first: isTold ? words.map(firstLine) : "", hangs: false))
    }

    /// The brief the judges on this Mac read: as it was written, or, where what to do hangs on something, the whole ask, that it hangs, and no
    /// line written from it, since that may be of a way the writer picked unseen. With no count, for the same reason.
    var judged: Brief {
        guard hangs else { return brief }
        let ask = firstLine(task.split(whereSeparator: \.isWhitespace).joined(separator: " "))
        var lines = brief.text.components(separatedBy: "\n")
        if lines.first?.hasPrefix("Task: ") == true { lines.removeFirst() }
        for index in needed.union(telling) where decided[index].source == .ask {
            let said = FactLines.line(FactBrief.named(decided[index], needs[index]))
            if let place = lines.firstIndex(of: said) { lines.remove(at: place) }
        }
        return Brief(text: ([ask, FactBrief.hangs.line] + lines).joined(separator: "\n"), kept: brief.kept, dropped: leftOut(beside: ask) ?? [], count: nil)
    }

    /// Of the decided facts, those the ask alone gave, where what to do hangs on something: as it stands at home, or as the ask alone says.
    var hanging: Set<Int> { hangs || told?.hangs == true ? Set(decided.indices.filter { [.ask, .act].contains(decided[$0].source) }) : [] }
}
