import Foundation
import Household

// Milestone 9, F7 (the person, 2026-12-24: "Ask me every time"): an answer to a site that only a health or
// circumstance note gives is theirs to give. Such a note never decides one of the site's choices: the Mac
// reads what it points to, as it reads the notes left at home, and marks that in the site's own question
// on the phone. What the ask says without the note goes unasked. It holds whatever words the site asks in,
// since no word is matched. A note the person has to be asked about first is asked about once, there.

extension HomeNotes.Note {
    /// Whether it's a health or circumstance note, by its kind alone.
    public var tells: Bool { Condition.isCondition(words) }
}

extension SiteChoices {
    /// The answer a drawn health or circumstance note gives to a choice of the site's: the option by its
    /// words, since the item it's of isn't settled yet, and the note's entry.
    public struct Told: Sendable, Equatable {
        public var label: String
        public var option: String
        public var entry: UUID

        public init(label: String, option: String, entry: UUID) {
            self.label = label
            self.option = option
            self.entry = entry
        }
    }

    /// What `notes` answer among `choices`, one read of each choice for the plain ones and one for the
    /// ask-first ones. It decides nothing.
    public static func told(_ choices: [SiteChoice], ask: String, notes: HomeNotes, chooser: any OptionChooser) async throws -> [Told] {
        var told: [Told] = []
        for choice in choices where choice.options.count > 1 {
            for group in [notes.plain, notes.askFirst] where !group.isEmpty {
                guard let pick = try await read(choice, ask: ask, notes: group, chooser: chooser) else { continue }
                let found = Told(label: choice.label, option: choice.options[pick.option], entry: group[pick.note].id)
                if !told.contains(where: { $0.label == found.label && $0.option == found.option }) { told.append(found) }
            }
        }
        return told
    }
}

extension Draw {
    /// The health and circumstance notes drawn for the brief, the ask-first ones apart.
    func telling(_ compartment: Compartment) -> HomeNotes {
        func notes(_ sensitive: Bool) -> [HomeNotes.Note] {
            compartment.entries.filter { $0.sensitive == sensitive && destination($0.id) == .brief && Condition.kinds.contains($0.kind) }.map { HomeNotes.Note(id: $0.id, words: DrawRules.note($0)) }
        }
        return HomeNotes(plain: notes(false), askFirst: notes(true))
    }

    /// What the drawn health and circumstance notes answer among the site's `choices`, and the draw with
    /// each ask-first one of those left at home: the site's own question asks about it, so nothing here
    /// does, and no writer is given it.
    public func told(among choices: [SiteChoice], ask: String, compartment: Compartment, chooser: any OptionChooser) async throws -> (draw: Draw, told: [SiteChoices.Told]) {
        let told = try await SiteChoices.told(choices, ask: ask, notes: telling(compartment), chooser: chooser), asked = Set(told.map(\.entry)).intersection(question.sensitive)
        var draw = self
        for id in asked { draw.destinations[id] = .stays }
        draw.question.sensitive.removeAll(where: asked.contains)
        draw.question.contradictions = question.contradictions.map { $0.filter { !asked.contains($0) } }.filter { $0.count > 1 }
        return (draw, told)
    }
}
