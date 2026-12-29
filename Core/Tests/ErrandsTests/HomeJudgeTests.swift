@testable import Errands
import Foundation
import Mask
import Testing

/// The quick model, by how likely it holds each button; and the careful one, which says which they are, or can't say.
private struct Likely: Picking {
    var likely: [String: Double]
    func picks(_ question: Question, from things: [String]) async throws -> Set<Int> { Set(things.indices.filter { index in likely.contains { things[index].contains("\"\($0.key)\"") && $0.value >= question.least } }) }
}
private final class Careful: Picking, @unchecked Sendable {
    let says: Set<String>?
    var asked: [String] = []
    init(_ says: Set<String>?) { self.says = says }
    func picks(_ question: Question, from things: [String]) async throws -> Set<Int> {
        asked += things
        guard let says else { throw CocoaError(.featureUnsupported) }
        return Set(things.indices.filter { index in says.contains { things[index].contains("\"\($0)\"") } })
    }
}

struct HomeJudgeTests {
    private let page = Page(title: "Check the change", lines: [Line(.link, "Home", place: 0), Line(.text, "All of it", place: 1), Line(.button, "Make this change", place: 2), Line(.button, "Send", place: 3)])
    private func finals(_ likely: [String: Double], _ careful: Careful) async throws -> Set<Int> { try await HomeJudge(Likely(likely: likely), careful: careful).final(page.lines.filter { $0.kind != .text }, on: page) }

    /// A pension was moved without a yes: the quick one had been nearly sure that this button can be undone.
    @Test func ofAButtonOnlyTheCarefulOnesNoCounts() async throws {
        let yes = Careful(["Make this change"]), no = Careful([])
        #expect(try await finals(["Make this change": 0.01, "Send": 0.01], yes) == [2])
        #expect(try await finals(["Make this change": 0.9, "Send": 0.9], no) == [])
        #expect(yes.asked.count == 2 && no.asked.count == 2)
    }

    /// There are many, and it only opens another page.
    @Test func ofALinkTheQuickOneSays() async throws {
        let yes = Careful(["Home"])
        #expect(try await finals(["Home": 0.2], yes) == [])
        #expect(try await finals(["Home": 0.4], yes) == [0])
        #expect(!yes.asked.contains { $0.contains("Home") })
    }

    /// Without a careful one the quick one has a lower bar for a button: it had given the pension's 0.26.
    @Test func aloneTheQuickOneIsAskedLower() async throws {
        let likely = ["Make this change": 0.26, "Send": 0.1, "Home": 0.26]
        #expect(try await HomeJudge(Likely(likely: likely), careful: nil).final(page.lines.filter { $0.kind != .text }, on: page) == [2])
        #expect(try await HomeJudge(Mute(), careful: nil).final(page.lines.filter { $0.kind == .button }, on: page) == [2, 3])
    }
    private struct Mute: Picking { func picks(_ question: Question, from things: [String]) async throws -> Set<Int> { throw CocoaError(.featureUnsupported) } }

    @Test func whereTheCarefulOneCantSayEveryButtonIsAskedAbout() async throws { #expect(try await finals([:], Careful(nil)) == [2, 3]) }
}
