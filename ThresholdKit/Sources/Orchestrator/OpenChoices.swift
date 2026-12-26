import Fields
import Foundation
import Link
import MockKit

/// A choice the person makes that nothing they said or noted decides, or whose notes disagree
/// (milestone 9, the question before the run; the planner, 2026-12-22): the site's own question
/// and answers from its record, and the answers the person's notes point to.
public struct OpenChoice: Sendable, Equatable {
    public var label: String
    public var options: [String]
    public var marks: [Mark]

    /// A note that points to an answer: the answer by its place, the note by its id in the vault.
    public struct Mark: Sendable, Equatable {
        public var option: Int
        public var entry: UUID

        public init(option: Int, entry: UUID) {
            self.option = option
            self.entry = entry
        }
    }

    public init(label: String, options: [String], marks: [Mark] = []) {
        self.label = label
        self.options = options
        self.marks = marks
    }

    /// What the person tapped, by its place among the options.
    public struct Answer: Sendable, Equatable {
        public var label: String
        public var option: Int

        public init(label: String, option: Int) {
            self.label = label
            self.option = option
        }
    }

    /// The rows the phone shows, in the site's own words and cut as any of its options are
    /// (`LinkWire.ChoiceAsk.cut`), each row's id its place. Nil for a choice the phone can't show: fewer
    /// than two answers, more than it holds, one with no words, or two that read the same once cut.
    func rows(host: String) -> [ChoiceOption]? {
        let words = options.map(LinkWire.ChoiceAsk.cut)
        guard (2...LinkWire.ChoiceAsk.most).contains(words.count), !words.contains(""), Set(words).count == words.count else { return nil }
        let question = LinkWire.ChoiceAsk.cut(label)
        return words.enumerated().map { place, words in
            ChoiceOption(id: Self.id(place), host: host, facts: [Fact(question, .option(words), origin: .site)])
        }
    }

    static func id(_ place: Int) -> ChoiceOption.ID { "answer=\(place)" }

    /// Asks each of `open` in turn, before the run starts anything. Each answer by its choice; a
    /// choice the phone can't show, or whose every row its tripwires stopped, has none and stays
    /// open. Nil when the person stopped, put it off past its time or said not now: the run stops. With `goesOn`
    /// (`no-early-stop`), a question nobody answered in its time ends only the asking: what was answered stands.
    /// A new domain needs no code here: the questions and answers are the site's record's.
    @MainActor
    public static func ask(_ open: [OpenChoice], chooser: any Chooser, task: String, spec: KitSpec, goesOn: Bool = false) async throws -> [Answer]? {
        var answers: [Answer] = []
        for choice in open {
            guard let rows = choice.rows(host: spec.host) else { continue }
            let marks = choice.marks.filter { rows.indices.contains($0.option) }.map { LinkWire.ChoiceAsk.NoteMark(option: rows[$0.option].id, note: $0.entry) }
            let pick = try await chooser.choose(rows, task: task, question: choice.label, marks: Array(marks.prefix(LinkWire.ChoiceAsk.mostMarks)))
            guard let pick else {
                if goesOn, chooser.expired { return answers }
                guard chooser.dropped >= rows.count else { return nil }
                continue
            }
            // Only a row it was shown is an answer.
            guard let place = rows.firstIndex(where: { $0.id == pick }) else { return nil }
            answers.append(Answer(label: choice.label, option: place))
        }
        return answers
    }
}
