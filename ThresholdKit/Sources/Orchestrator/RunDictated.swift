import Facts
import Foundation
import Local
import Providers

/// The brief's lines the person dictated, on a site that commits (milestone 9, B2; the planner,
/// 2026-12-23): a message or a notice's own words, which may name someone the brief leaves out
/// everywhere else. Asked only of a line the check would refuse the brief over, one request each.
public struct DictatedLines: Sendable, Equatable {
    /// Which facts, by their place among those read.
    var facts: Set<Int> = []
    /// Set aside by the check and the screens, as the site book's lines are; the same words in any
    /// other line still refuse the brief.
    var lines: [BookLine] = []
    /// How sure the judge was, of each it read.
    var scores: [Double] = []

    /// How sure the judge has to be. At 0.5 it took 2 of 38 lines nobody dictated for dictated, the higher
    /// at 0.92; the line was set after those scores, so sets nobody had opened decide it (the planner, 2026-12-24).
    public static let line = 0.95

    /// Of `facts` with a line of their own by `needs`, the texts that hold one of `dropped` and stand word for
    /// word in the ask, or in the one of `notes` they come from, each read by the judge.
    static func read(_ facts: [DecidedFact], needs: [Need], dropped: [String], ask: String, notes: [UUID: String], site: String?, judge: any FactNeeds) async throws -> DictatedLines {
        var read = DictatedLines()
        let details = dropped.compactMap(Phrase.detail)
        for (index, (fact, need)) in zip(facts, needs).enumerated() where fact.relation == .equal && (need.answer == .line || need.answer == .tells) {
            let note: String?
            switch fact.source {
            case .ask: note = nil
            case .entry(let id): note = notes[id]
            default: continue
            }
            guard case .held(.text(let words))? = fact.values.first, fact.values.count == 1, let whole = Phrase.detail(words), Phrase.words(whole, in: fact.source == .ask ? ask : note ?? ""),
                  details.contains(where: { Phrase.forms($0, in: words) }) else { continue }
            let score = try await judge.dictated(FactLines.line(fact), ask: ask, note: note, site: site)
            read.scores.append(score)
            if score > line {
                read.facts.insert(index)
                read.lines.append(BookLine(label: "\(fact.label):", text: FactLines.said(fact)))
            }
        }
        return read
    }
}
