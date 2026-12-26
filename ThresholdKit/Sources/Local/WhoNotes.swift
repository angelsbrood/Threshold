import Household

// Milestone 9, B2 (the planner, 2026-12-23): an ask that says who it's with only by what they are to
// the person ("my dentist"), on a site that lists several. A note may say which of them it is.

extension Draw {
    /// The notes read to mark one of the site's names on the phone, on this Mac: every one a choice
    /// may be read against, sent or not, and those about people, which no brief ever carries. This
    /// read only marks a row the person may tap, so no note's words go anywhere. Never a note the
    /// person turned down in this task.
    public func naming(_ compartment: Compartment) -> [HomeNotes.Note] {
        let asked = Set(question.sensitive + question.contradictions.flatMap { $0 }).subtracting(atHome)
        return compartment.entries.filter { entry in
            (DrawRules.readsAtHome(entry.kind) || entry.kind == .person) && (destination(entry.id) == .brief || !asked.contains(entry.id))
        }.map { HomeNotes.Note(id: $0.id, words: DrawRules.note($0)) }
    }
}

extension SiteChoices {
    /// The name one of `notes` points to: one read, which counts only when it names a note as its
    /// source. It decides nothing.
    public static func mark(_ choice: SiteChoice, ask: String, notes: [HomeNotes.Note], chooser: any OptionChooser) async throws -> Marked? {
        guard !notes.isEmpty, let pick = try await read(choice, ask: ask, notes: notes, chooser: chooser) else { return nil }
        return Marked(label: choice.label, option: pick.option, entry: notes[pick.note].id)
    }
}
