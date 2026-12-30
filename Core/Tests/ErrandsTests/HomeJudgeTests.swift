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
        await #expect(throws: (any Error).self) { try await HomeJudge(Mute(), careful: nil).final(page.lines.filter { $0.kind == .button }, on: page) }
    }
    /// The bars it has alone are those a kept question is asked by afterwards, and there are some for all that the careful one is asked.
    @Test func aloneItHasABarForEachQuestion() async throws {
        let box = Page(title: "", lines: [Line(.text, "Colour", place: 0), Line(.text, "Slate", place: 1)]), send = Line(.button, "Send", place: 0)
        func alone(_ least: Double) -> HomeJudge { HomeJudge(Bar(least: least), careful: nil) }
        #expect(try await alone(0.14).final([send], on: page) == [0])
        #expect(try await alone(0.35).missed(["Wool"], asked: "", pressing: send, on: page) == [0])
        #expect(try await !alone(0.65).places(for: "Moss", on: box).isEmpty)
        #expect(try await alone(0.4).answer("1984", called: "[birthday]", to: "Year", among: ["1984"], today: "") == 0)
        let asked = HomeJudge.settles("Where to?", among: ["Home"], by: ["Home, please."], for: "", at: "", today: "")
        #expect([asked.answer, asked.says(nil), asked.says("Home")].map { HomeJudge.alone("fits", context: "", each: $0.each)?.least } == [0.7, 0.6, 0.6] && HomeJudge.alone("fits", context: "", each: HomeJudge.isCertain.each)?.least == 0.8)
        #expect(HomeJudge.alone("isName", context: "", each: "") == nil)
    }
    /// Says yes only where the bar is this one.
    private struct Bar: Picking { let least: Double; func picks(_ question: Question, from things: [String]) async throws -> Set<Int> { question.least == least ? Set(things.indices) : [] } }
    private struct Mute: Picking { func picks(_ question: Question, from things: [String]) async throws -> Set<Int> { throw CocoaError(.featureUnsupported) } }

    /// "Anything else?" isn't answered from their notes, and nobody is even asked which of them would do. It's the person's to say.
    @Test(arguments: [true, false]) func aWideQuestionIsThePersons(isCertain: Bool) async throws {
        let says = "The bell is broken.", careful = Says(isCertain ? [says, "Anything else?"] : [says]), judge = HomeJudge(Mute(), careful: careful)
        #expect(try await judge.settled("Anything else?", among: [], by: ["Hello.", says], for: "", at: "", today: "") == (isCertain ? Settled(by: [1]) : nil) && careful.asked.contains(says) == isCertain)
        // With answers to choose from it says itself what it's after.
        #expect(try await judge.settled("Anything else?", among: ["Yes", "No"], by: [says], for: "", at: "", today: "") == nil && careful.asked.contains("They answer: Yes"))
    }
    private final class Says: Picking, @unchecked Sendable {
        let those: Set<String>
        var asked: [String] = []
        init(_ those: Set<String>) { self.those = those }
        func picks(_ question: Question, from things: [String]) async throws -> Set<Int> { asked += things; return Set(things.indices.filter { those.contains(things[$0]) }) }
    }

    /// It says so, and then whatever sends something is asked about.
    @Test func whereTheCarefulOneCantSayItIsntAsIfItHadSaidNo() async throws { await #expect(throws: (any Error).self) { try await finals([:], Careful(nil)) } }
}
