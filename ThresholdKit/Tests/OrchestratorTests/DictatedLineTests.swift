import Facts
import Foundation
@testable import Local
@testable import Orchestrator
import Testing

/// A left-out detail inside words the person dictated (milestone 9, B2).
@MainActor
struct DictatedLineTests {
    final class Judge: FactNeeds, @unchecked Sendable {
        let name = "stand-in", dictates: Double
        private(set) var read: [String] = [], notes: [String?] = []
        init(_ dictates: Double) { self.dictates = dictates }
        func needs(_ facts: [DecidedFact], site: NeedsSite) async throws -> [Need] { facts.map { $0.label == "Recipient" ? 0 : 1 } }
        func tells(_ facts: [DecidedFact], site: NeedsSite) async throws -> [Double] { facts.map { _ in 0 } }
        func reads(_ facts: [DecidedFact], left: [String], site: NeedsSite) async throws -> BriefRead { BriefRead(task: site.task.map { _ in 1 }, lines: facts.map { _ in LineRead() }) }
        func goesOut(_ question: String, beside: [String], ask: String, site: String?) async throws -> Double { 1 }
        func dictated(_ line: String, ask: String, note: String?, site: String?) async throws -> Double {
            #expect(ask.contains("Juno") && site == "Notices: a paper")
            read.append(line)
            notes.append(note)
            return dictates
        }
    }

    static func made(_ judge: Judge, ask: String = "Print \"Well done Juno on the jetty\" for Juno", message: String = "Well done Juno on the jetty", more: [WrittenFact] = [], note: String? = nil, commits: Bool = true) async throws -> RunBrief {
        let facts = [WrittenFact(label: "Message", relation: .equal, type: .text, value: message, source: note == nil ? "ask" : "note 1"), WrittenFact(label: "Recipient", relation: .equal, type: .party, value: "Juno")] + more
        let writer = ScriptedDecidedWriter(fixtures: [ask: DecidedTask(action: commits ? "print" : nil, question: commits ? nil : "for", facts: facts)])
        let layer = LocalLayer.scripted(judge: ScriptedJudge(commits: commits), facts: .scripted())
        return try await RunBrief.fromFacts(layer, FactsLayer(decided: writer, needs: judge, pairer: ScriptedPairer()), task: ask, notes: note.map { [$0] } ?? [], entries: note == nil ? [] : [UUID()], names: [],
                                            register: .general(asked: [], commits: commits), site: "Notices: a paper", today: Date(timeIntervalSince1970: 1_798_027_200), zone: .gmt)
    }

    @Test("A left-out name inside a text the person dictated doesn't refuse the brief; the judge reads that line alone, once, and its request is counted")
    func dictated() async throws {
        let judge = Judge(0.96), made = try await Self.made(judge)
        #expect(made.brief.text.contains("Message: Well done Juno on the jetty") && made.brief.dropped == ["Juno"] && made.refusal == nil && made.leftOutHeld.isEmpty)
        #expect(judge.read == ["Message: Well done Juno on the jetty"])
        let held = Judge(DictatedLines.line), refused = try await Self.made(held)
        #expect(refused.refusal == .holdsLeftOut(1) && refused.leftOutHeld == ["Recipient (party), in Message's line"], "a tie refuses, as before")
        #expect(refused.requests + 1 == made.requests && refused.dictated.scores == [0.95] && refused.dictated.lines.isEmpty)
        #expect(refused.dictatedSaid != nil && refused.refusedNotes.contains { $0 == refused.dictatedSaid }, "a refused run's record says it")
        for brief in [made, refused] { #expect(brief.dictatedSaid?.contains("Juno") == false && brief.dictatedSaid?.contains("jetty") == false, "never a word of it") }
        // What leaves the Mac holds the line, so the screens set that name aside as the check does.
        #expect(RunScreen(brief: made, startURL: nil).leftOut.isEmpty && RunScreen(brief: refused, startURL: nil).leftOut == ["Juno"])
    }

    @Test("Words from a note of the person's are read beside that note")
    func fromANote() async throws {
        let judge = Judge(0.96), note = "Last year's notice: Always with us, Juno and the crew"
        let made = try await Self.made(judge, ask: "Print last year's words for Juno again", message: "Always with us, Juno and the crew", note: note)
        #expect(judge.read == ["Message: Always with us, Juno and the crew"] && judge.notes == [note] && made.refusal == nil && made.dictated.lines.count == 1)
    }

    @Test("The same name in any other line still refuses the brief")
    func elsewhere() async throws {
        let judge = Judge(0.96)
        let made = try await Self.made(judge, ask: "Print \"Well done Juno\" on the Juno mug", message: "Well done Juno", more: [WrittenFact(label: "Item", relation: .oneOf, type: .text, value: "Juno mug | mug")])
        #expect(judge.read == ["Message: Well done Juno"] && made.dictated.lines.count == 1 && made.refusal == .holdsLeftOut(1))
        // Nor is what the person rules out a text of theirs, though its words are the ask's.
        let ruled = Judge(0.96)
        let without = try await Self.made(ruled, ask: "Print \"Well done Juno\", not on the Juno mug", message: "Well done Juno", more: [WrittenFact(label: "Item", relation: .noneOf, type: .text, value: "Juno mug")])
        #expect(ruled.read == ["Message: Well done Juno"] && without.refusal == .holdsLeftOut(1))
    }

    @Test("A line without a left-out detail, one that isn't the ask's words as they stand, and a site that commits to nothing ask the judge nothing")
    func unasked() async throws {
        let clean = Judge(0.96)
        #expect(try await Self.made(clean, message: "Well done").requests + 1 == Self.made(Judge(0.96)).requests && clean.read.isEmpty)
        let turned = Judge(0.96), loose = try await Self.made(turned, message: "Juno on the jetty Well done")
        #expect(turned.read.isEmpty && (loose.refusal == .holdsLeftOut(1) || !loose.droppedFacts.isEmpty))
        let answer = Judge(0.96)
        _ = try await Self.made(answer, commits: false)
        #expect(answer.read.isEmpty)
    }
}
