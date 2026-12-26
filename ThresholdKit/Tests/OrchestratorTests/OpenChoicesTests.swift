import Fields
import Foundation
import Link
import MockKit
import Testing
@testable import Orchestrator

/// Asking what's still open before a run starts (milestone 9): the site's words, the notes' marks
/// by id alone, and what stops the run or leaves a choice open.
@MainActor
@Suite("What's still open is asked before the run")
struct OpenChoicesTests {
    /// Answers in order; nil is Not Now, as is a question past the last. Keeps what it was shown.
    final class Person: Chooser {
        var picks: [Int?], dropped = 0
        private(set) var shown: [(question: String, options: [ChoiceOption], marks: [LinkWire.ChoiceAsk.NoteMark])] = []
        init(_ picks: [Int?]) { self.picks = picks }
        func choose(_ options: [ChoiceOption], task: String) async throws -> ChoiceOption.ID? { nil }
        func choose(_ options: [ChoiceOption], task: String, question: String, marks: [LinkWire.ChoiceAsk.NoteMark]) async throws -> ChoiceOption.ID? {
            shown.append((question, options, marks))
            return (picks.isEmpty ? nil : picks.removeFirst()).map { options.indices.contains($0) ? options[$0].id : "another" }
        }
    }

    static let spec = ScenarioRoomTests.files[0].site
    static let size = OpenChoice(label: "Size", options: ["Small", "Medium", "Large"])
    static let access = OpenChoice(label: "Access needs", options: ["Step-free access", "Large print", "None"])

    @Test("Each open choice is asked in turn, in the site's words, and its answer comes back by place")
    func inTurn() async throws {
        let person = Person([2, 0])
        let answers = try await OpenChoice.ask([Self.size, Self.access], chooser: person, task: "A task", spec: Self.spec)
        #expect(answers == [OpenChoice.Answer(label: "Size", option: 2), OpenChoice.Answer(label: "Access needs", option: 0)])
        #expect(person.shown.map(\.question) == ["Size", "Access needs"])
        #expect(person.shown[0].options.map { $0.facts } == Self.size.options.map { [Fact("Size", .option($0), origin: .site)] })
        #expect(person.shown.allSatisfy { $0.options.allSatisfy { $0.host == Self.spec.host } && $0.marks.isEmpty })
    }

    @Test("A note's mark goes by ids alone, on the answer it points to; one for no answer goes nowhere")
    func marks() async throws {
        let plain = UUID(), first = UUID()
        var choice = Self.access
        choice.marks = [OpenChoice.Mark(option: 0, entry: plain), OpenChoice.Mark(option: 7, entry: UUID()), OpenChoice.Mark(option: 2, entry: first)]
        let person = Person([1])
        #expect(try await OpenChoice.ask([choice], chooser: person, task: "A task", spec: Self.spec) == [OpenChoice.Answer(label: "Access needs", option: 1)],
                "a mark picks nothing: the tap does")
        let shown = try #require(person.shown.first)
        #expect(shown.marks == [LinkWire.ChoiceAsk.NoteMark(option: shown.options[0].id, note: plain), LinkWire.ChoiceAsk.NoteMark(option: shown.options[2].id, note: first)])
    }

    @Test("Not now stops the run and asks nothing more; so does an answer it didn't show")
    func stops() async throws {
        for pick in [nil, 9] as [Int?] {
            let person = Person([pick, 0])
            #expect(try await OpenChoice.ask([Self.size, Self.access], chooser: person, task: "A task", spec: Self.spec) == nil)
            #expect(person.shown.count == 1)
        }
    }

    @Test("A choice the phone can't show stays open, and the rest are asked")
    func staysOpen() async throws {
        let long = String(repeating: "long words ", count: 9)
        let unshowable = [OpenChoice(label: "One", options: ["Only"]), OpenChoice(label: "Many", options: (0...LinkWire.ChoiceAsk.most).map { "Answer \($0)" }),
                          OpenChoice(label: "Blank", options: ["Small", " "]), OpenChoice(label: "Unseen", options: ["Small", "\u{200B}"]), OpenChoice(label: "Twice", options: ["Small", "Sma\u{2060}ll"]), OpenChoice(label: "Alike", options: [long + "one", long + "two"])]
        let person = Person([1])
        #expect(try await OpenChoice.ask(unshowable + [Self.size], chooser: person, task: "A task", spec: Self.spec) == [OpenChoice.Answer(label: "Size", option: 1)])
        #expect(person.shown.map(\.question) == ["Size"])
        // Every row stopped by a tripwire: nobody was asked, so it stays open too.
        let stopped = Person([nil])
        stopped.dropped = Self.size.options.count
        #expect(try await OpenChoice.ask([Self.size], chooser: stopped, task: "A task", spec: Self.spec) == [])
        #expect(try await OpenChoice.ask([], chooser: Person([]), task: "A task", spec: Self.spec) == [])
    }
}
