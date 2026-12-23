import Facts
import Foundation
@testable import Local
@testable import Orchestrator
import Testing

/// The writer's one more try at a question code didn't keep (milestone 9, B2).
@MainActor
struct QuestionAgainTests {
    /// Writes `first` with the facts, then `second` when asked again, and keeps what it was told.
    final class Writer: DecidedWriter, @unchecked Sendable {
        let first: String?, second: String?
        /// Whether it writes a question on a site that commits too, where none is asked for.
        var always = false
        private(set) var told: [Grounding.QuestionFault] = []
        var name: String { "stand-in" }

        init(_ first: String?, then second: String?) { (self.first, self.second) = (first, second) }

        func decide(ask: String, notes: [String], today: Date, site: String?, commits: Bool, calendar: Calendar) async throws -> DecidedTask {
            DecidedTask(action: commits ? "sail" : nil, question: commits && !always ? nil : first)
        }

        func question(ask: String, site: String?, refused: String, fault: Grounding.QuestionFault) async throws -> String? {
            told.append(fault)
            return second
        }
    }

    static let ask = "Has the jetty got a ramp? My sister uses a wheelchair"

    static func decided(_ writer: Writer, commits: Bool = false) async throws -> RunBrief.Decided {
        try await RunBrief.decide(FactsLayer(decided: writer, needs: ScriptedFactNeeds(), pairer: ScriptedPairer()), task: ask, notes: [], entries: [], site: "Boats: a museum",
                                  choices: [], commits: commits, today: Date(timeIntervalSince1970: 1_798_027_200), zone: .gmt)
    }

    @Test("A question in words the ask never says gets one more try, told which, and what comes back meets the same check")
    func again() async throws {
        let mended = Writer("does the jetty have a ramp", then: "has the jetty got a ramp?")
        let made = try await Self.decided(mended)
        #expect(made.question == "has the jetty got a ramp" && made.lostQuestion == nil && made.questionRequests == 1)
        #expect(mended.told == [Grounding.QuestionFault(foreign: ["does", "have"], words: 4)])

        let still = Writer("does the jetty have a ramp", then: "is there a ramp")
        let lost = try await Self.decided(still)
        #expect(lost.question == nil && lost.lostQuestion == "does the jetty have a ramp" && still.told.count == 1 && lost.questionRequests == 1, "one more try, never two")
    }

    @Test("A question code keeps, and a site that commits, get no second try; a writer that makes none costs no request")
    func once() async throws {
        let kept = Writer("has the jetty got a ramp", then: "never asked")
        let made = try await Self.decided(kept)
        #expect(made.question == "has the jetty got a ramp" && kept.told.isEmpty && made.questionRequests == 0)

        let committing = Writer("does the jetty have a ramp", then: "never asked")
        committing.always = true
        let booked = try await Self.decided(committing, commits: true)
        #expect(booked.question == nil && committing.told.isEmpty && booked.questionRequests == 0)

        let silent = Writer("does the jetty have a ramp", then: nil)
        let none = try await Self.decided(silent)
        #expect(none.question == nil && silent.told.count == 1 && none.questionRequests == 0)
    }

    @Test("Its request is counted among the brief's")
    func counted() async throws {
        func requests(_ writer: Writer) async throws -> Int {
            let layer = LocalLayer.scripted(judge: ScriptedJudge(commits: false), facts: .scripted())
            return try await RunBrief.fromFacts(layer, FactsLayer(decided: writer, needs: ScriptedFactNeeds(), pairer: ScriptedPairer()), task: Self.ask, notes: [], entries: [], names: [],
                                                register: .general(asked: [], commits: false), site: "Boats: a museum", today: Date(timeIntervalSince1970: 1_798_027_200), zone: .gmt).requests
        }
        let once = try await requests(Writer("has the jetty got a ramp", then: nil)), twice = try await requests(Writer("does the jetty have a ramp", then: "has the jetty got a ramp"))
        #expect(twice == once + 1)
        let layer = LocalLayer.scripted(judge: ScriptedJudge(commits: false), facts: .scripted())
        for (first, again) in [("has the jetty got a ramp", false), ("does the jetty have a ramp", true)] {
            let made = try await Orchestrator.questionBrief(layer, FactsLayer(decided: Writer(first, then: "has the jetty got a ramp"), needs: ScriptedFactNeeds(), pairer: ScriptedPairer()),
                                                            ask: Self.ask, site: "Boats: a museum", today: Date(timeIntervalSince1970: 1_798_027_200), zone: .gmt)
            #expect(made.askedAgain == again && made.question && made.refusal == nil)
        }
    }
}
