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

    /// A pension was moved without a yes: the quick one gave that press 0.26.
    @Test func whereTheQuickOneIsntSureTheCarefulOneSays() async throws {
        let yes = Careful(["Make this change"]), no = Careful([])
        #expect(try await finals(["Make this change": 0.26, "Send": 0.05, "Home": 0.06], yes) == [2])
        #expect(try await finals(["Make this change": 0.26, "Send": 0.05, "Home": 0.06], no) == [])
        // A link opens another page, and isn't looked at twice.
        #expect(try await finals(["Home": 0.2], yes) == [])
        #expect(yes.asked.count == 1 && no.asked.count == 1)
    }

    /// It's not asked about one that's sure, and can't take it back.
    @Test func whatTheQuickOneIsSureOfStands() async throws {
        let no = Careful([])
        #expect(try await finals(["Make this change": 0.2, "Send": 0.9], no) == [3])
        #expect(no.asked.count == 1 && no.asked[0].contains("Make this change"))
    }

    @Test func whereNeitherCanSayThePersonIsAsked() async throws { #expect(try await finals(["Make this change": 0.12], Careful(nil)) == [2]) }
}
