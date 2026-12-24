import Facts
import Foundation
import Local
import MockKit

/// What a brief makes of the health and circumstance notes the draw sent, under `ask-private` (milestone 9,
/// F7; the person, 2026-12-24). They decide none of the site's choices: the read that decides isn't given
/// them, and what one says of a choice, in a read of its own (`Draw.told`) or in a fact written from it,
/// waits for the person's tap in the site's own question. What the rest of the request says goes as before.
struct ToldNotes {
    /// The entries behind the drawn health and circumstance notes, those `told` left at home among them.
    let entries: Set<UUID>
    /// Those of them the writer isn't given.
    let leftAtHome: [UUID]
    /// The other notes, each with the entry behind it, in their order.
    let others: (notes: [String], entries: [UUID])
    /// Where each of `others` stands among all the notes.
    private let places: [Int]
    private let told: [SiteChoices.Told]

    init(_ told: [SiteChoices.Told], notes: [String], entries: [UUID]) {
        let telling = Set(notes.indices.filter { Condition.isCondition(notes[$0]) })
        self.told = told
        places = notes.indices.filter { !telling.contains($0) }
        others = (places.map { notes[$0] }, entries.indices.filter { !telling.contains($0) }.map { entries[$0] })
        leftAtHome = Set(told.map(\.entry)).subtracting(entries).sorted { $0.uuidString < $1.uuidString }
        self.entries = Set(telling.filter(entries.indices.contains).map { entries[$0] }).union(leftAtHome)
    }

    /// `picked` from `others`, each pick's note by its place among all the notes again.
    func placed(_ picked: SiteChoices.Decided) -> SiteChoices.Decided {
        var picked = picked
        for index in picked.options.indices { picked.options[index].note = picked.options[index].note.map { places[$0] } }
        for index in picked.chosen.indices { picked.chosen[index].note = picked.chosen[index].note.map { places[$0] } }
        return picked
    }

    private func tells(_ fact: DecidedFact) -> UUID? {
        if case .entry(let entry) = fact.source, entries.contains(entry) { entry } else { nil }
    }

    /// The answers these notes give to `choices`, those read and those written, which leave `decided`: the
    /// site's choice is then read without them.
    func answers(takenOutOf decided: inout [DecidedFact], choices: [SiteChoice]) -> [SiteChoices.Told] {
        var answers = told
        decided.removeAll { fact in
            guard let entry = tells(fact), fact.relation == .equal else { return false }
            let said = choices.compactMap { choice in SiteChoices.options(of: choice, namedBy: fact, among: choices).first.map { SiteChoices.Told(label: choice.label, option: choice.options[$0], entry: entry) } }
            answers += said.filter { new in !answers.contains { $0.label == new.label } }
            return !said.isEmpty
        }
        return answers
    }

    /// Of `answers`, those to a choice nothing in `decided` answers, one a choice, as the site's record
    /// holds them: decided on the Mac and checked at the last page, and in no brief.
    static func facts(_ answers: [SiteChoices.Told], choices: [SiteChoice], decided: [DecidedFact]) -> [DecidedFact] {
        choices.compactMap { choice in
            guard let answer = answers.first(where: { $0.label == choice.label }), let place = choice.options.firstIndex(of: answer.option), choice.values.indices.contains(place),
                  !decided.contains(where: { $0.relation == .equal && !SiteChoices.options(of: choice, namedBy: $0, among: choices).isEmpty }) else { return nil }
            let fact = DecidedFact(choice.label, .equal, values: [.held(choice.values[place])], source: .entry(answer.entry))
            return fact.problem == nil ? fact : nil
        }
    }

    /// The facts these notes give to a question of the site's that offers no options, by its own label.
    func free(_ decided: [DecidedFact], on spec: KitSpec) -> [Int] {
        let asked = Set(spec.questions.filter { $0.style != .choice }.map { Rule.folded(spec.label(of: $0)) })
        return decided.indices.filter { tells(decided[$0]) != nil && asked.contains(Rule.folded(decided[$0].label)) }
    }
}

extension RunBrief {
    /// The most questions a task asks the person that only a health or circumstance note answers. A site
    /// writes its own questions, so one that asks for more is asking about the person, not the task: the
    /// run stops before it asks any of the round that would pass this, and before any site is reached.
    nonisolated static let mostPrivate = 3
}
