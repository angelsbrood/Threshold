import Foundation
@testable import Local
import Testing

/// Milestone 8, C3: the local layer's pick on a page the agent can't read goes ahead only when
/// one option clearly fits; otherwise the person picks.
struct OptionChooserTests {
    @Test("A pick needs at least half and more than none; a tie, a weak best or a likelier none is no pick")
    func picked() {
        #expect(OptionChoice(options: [0.1, 0.7, 0.1], none: 0.1).picked == 1)
        #expect(OptionChoice(options: [0.3, 0.4, 0.1], none: 0.2).picked == nil)
        #expect(OptionChoice(options: [0.5, 0.0], none: 0.5).picked == nil)
        #expect(OptionChoice(options: [], none: 1).picked == nil)
    }

    @Test("The stand-in picks the option alone in sharing the most of the ask's words, plurals as one")
    func standIn() async throws {
        let chooser = ScriptedOptionChooser()
        let doctors = ["Dr Ferrow, family medicine", "Dr Quillon, headaches and migraine", "Dr Sabran, skin"]
        #expect(try await chooser.choose(ask: "Get me in with a headache specialist", question: "Choose a doctor", options: doctors).picked == 1)
        // Nothing shared, or a tie: no pick.
        #expect(try await chooser.choose(ask: "Book something", question: "", options: doctors).picked == nil)
        #expect(try await chooser.choose(ask: "a migraine or skin visit", question: "", options: doctors).picked == nil)
    }

    @Test("A sourced pick needs a named source likelier than nothing given, as well as the scores' pick")
    func sourced() {
        let scores = OptionChoice(options: [0.1, 0.8], none: 0.1)
        #expect(SourcedChoice(scores: scores, sources: [0.2, 0.7], unsourced: 0.1).source == 1)
        #expect(SourcedChoice(scores: scores, sources: [0.2, 0.7], unsourced: 0.1).picked == 1)
        #expect(SourcedChoice(scores: scores, sources: [0.3, 0.1], unsourced: 0.6).picked == nil, "no source named: none")
        #expect(SourcedChoice(scores: OptionChoice(options: [0.4, 0.4], none: 0.2), sources: [0.9], unsourced: 0.1).picked == nil, "no pick in the scores")
    }

    @Test("The stand-in's one call: the ask's words, then each note's; the first that picks is the source")
    func standInSourced() async throws {
        let chooser = ScriptedOptionChooser()
        let options = ["Step-free room", "Hearing loop"]
        let fromAsk = try await chooser.choose(OptionRequest(ask: "Book a room with a hearing loop", question: "Access needs", options: options, notes: ["Ada uses a wheelchair."]))
        #expect(fromAsk.picked == 1 && fromAsk.source == 0)
        let fromNote = try await chooser.choose(OptionRequest(ask: "Book the course", question: "Access needs", options: options,
                                                             notes: ["Ada is left-handed.", "Ada needs a step-free room."], facts: ["Course, Room: first floor"]))
        #expect(fromNote.picked == 0 && fromNote.source == 2 && fromNote.sources.count == 4)
        let none = try await chooser.choose(OptionRequest(ask: "Book the course", question: "Access needs", options: options))
        #expect(none.picked == nil && none.source == nil)
    }
}
