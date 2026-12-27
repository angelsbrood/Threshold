import Foundation
import Providers
@testable import Orchestrator
import Testing

/// Which words of the ask count as an aside (`RunBrief.asideWords`): those that neither a decided fact nor the brief says.
@Suite("The words of an aside")
@MainActor
struct AsideWordsTests {
    static func brief(_ ask: String) async throws -> RunBrief { try await AskAloneTests.made([], alone: true, ask: ask).brief(alone: true) }

    @Test("What the brief says is no aside, though no fact has it")
    func inTheBrief() async throws {
        let brief = try await Self.brief("Book me on the ridge walk. I can't do stairs since my operation.")
        #expect(Set(brief.asideWords).isSuperset(of: ["operation", "stairs"]), "the control: \(brief.asideWords)")
        var says = brief
        says.brief.text += "\nThere may be no stairs."
        #expect(says.decided == brief.decided && !says.asideWords.contains("stairs") && says.asideWords.contains("operation"), "\(says.asideWords)")
    }

    @Test("Nor is another form of a word that a fact or the brief has")
    func inAnotherForm() async throws {
        let ask = "I go walking a lot. Book me on the ridge walk. I can't do stairs since my operation.", brief = try await Self.brief(ask)
        let known = (brief.decided.map { "\($0)" } + [brief.providerText]).joined(separator: "\n")
        #expect(ToldText.telling(ask).contains("walking") && !known.contains("walking") && known.contains("walk"), "the control: \(ToldText.telling(ask))")
        #expect(!brief.asideWords.contains("walking") && brief.asideWords.contains("operation"), "\(brief.asideWords)")
    }
}
