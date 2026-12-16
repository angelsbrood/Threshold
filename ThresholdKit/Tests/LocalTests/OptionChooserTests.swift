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
}
