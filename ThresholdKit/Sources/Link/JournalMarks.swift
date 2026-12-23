import Fields
import Grants

extension ChoiceOption {
    /// What the judged check reads of a row (decision 10, "Might"): its name, and what the site's
    /// Format and Genre facts say. Nil without both. A named limit (milestone 9): the on-device
    /// judge's prompt is worded for a film showing and was measured on showings alone, so a row
    /// that says neither is never judged; its typed advisories are checked by code on any site.
    public var judgedFacts: ShowingFacts? {
        func words(_ label: String) -> String? { facts.first { $0.label == label }?.value.words }
        guard let format = words(Label.format), let genre = words(Label.genre) else { return nil }
        return ShowingFacts(title: name, format: format, genre: genre)
    }

    /// Whether the journal has anything to check in the row, whatever the site: a typed advisory,
    /// or a row the judge can read. The one rule the phone, its check and the stand-in all go by.
    public var journalReads: Bool { !advisories.isEmpty || judgedFacts != nil }
}

extension HealthBroker {
    /// The journal's marks on `choice`'s rows, whatever the site (milestone 8, C6; milestone 9):
    /// each row's typed advisories against the journal's triggers by code, and, for a row with
    /// none, the judged check where it can read one (`judgedFacts`). Each row stands alone, so a
    /// site with no advisories today loses no "Might" mark. One use of the standing grant for each
    /// row there's something to check in, logged by counts; a row with nothing to check reads
    /// nothing. The marks stay on the phone. `checked` is how many rows were.
    public func marks(for choice: LinkWire.ChoiceAsk) async -> (marks: [ChoiceOption.ID: [ShowingMark]], checked: Int) {
        var marks: [ChoiceOption.ID: [ShowingMark]] = [:]
        var checked = 0
        for option in choice.options where option.journalReads {
            checked += 1
            let found = await triggerCheck(option.advisories, showing: option.judgedFacts, task: choice.task).marks
            if !found.isEmpty { marks[option.id] = found }
        }
        return (marks, checked)
    }
}
