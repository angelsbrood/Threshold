import Bench
import Foundation
import Fields
import Local
@testable import Orchestrator
import Testing

/// Milestone 7, A7 in the fake room: a sent message's reply, read from the messenger's log, and a
/// reply task on the first one's thread. Every test here runs `Orchestrator.run`, whose scans
/// plant their controls in Threshold's folder, so each one's name starts with "orchestrator".
@Suite("A reply and a second turn in the fake room (milestone 7, A7)", .serialized)
@MainActor
struct ReplyRunTests {
    @Test("Orchestrator: Ash's reply is recorded with its time, never its words; Rowan, who doesn't reply, leaves none; a reply task is linked to the first in the ledger")
    func orchestratorRecordsTheReply() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "threshold-ledger-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let ledger = folder.appending(path: "ledger.jsonl")
        let first = UUID()
        let started = Date()
        let (sent, report, _) = try await GeneralityTests.run(.messages, task: "Tell Ash I'm running ten minutes late, save me a seat.", ground: .standard) { options in
            options.ledger = ledger
            options.taskID = first
        }
        #expect(sent.endState == .completed(reference: "3001", kind: .message), "\(report)")
        #expect(GeneralityTests.failures(report).allSatisfy { failure in GeneralityTests.environment.contains { failure.hasPrefix($0) } }, "\(report)")
        let replied = try #require(sent.replied, "\(report)")
        // To the whole second: the card's status fact (milestone 9, A1).
        let second = Date(timeIntervalSince1970: replied.timeIntervalSince1970.rounded(.down))
        #expect(sent.footprint?.replied == second && sent.footprint?.thread == nil, "the card carries the reply's time")
        #expect(sent.footprint?.status == [Fact("Replied", .time(second, zone: "UTC"), origin: .site)])
        #expect(report.contains("the messenger recorded the counterparty's reply ") && report.contains("the card says that it came and when, never its words"))
        #expect(!report.contains("see you soon"), "the reply's words stay in the endpoint's log")

        let toRowan = try SetExpected.message(contact: "rowan", text: "The parcel came this morning, thanks.")
        let (quiet, quietReport, _) = try await GeneralityTests.run(.messages, task: "Message Rowan: \"The parcel came this morning, thanks.\"", ground: .standard) { options in
            // Without the task's commitment, the stand-in writes to Ash, who replies.
            options.expects = toRowan
            options.replyWindow = .milliseconds(800)
            options.ledger = ledger
        }
        #expect(quiet.endState == .completed(reference: "3001", kind: .message) && quiet.replied == nil, "\(quietReport)")
        #expect(quiet.footprint != nil && quiet.footprint?.replied == nil)
        #expect(quietReport.contains("no reply from the counterparty in the 0.8 seconds after the send"), "\(quietReport)")

        let (answer, answerReport, _) = try await GeneralityTests.run(.messages, task: "Tell Ash thanks, I'll be there by eight.", ground: .standard) { options in
            options.ledger = ledger
            options.thread = first
        }
        #expect(answer.endState == .completed(reference: "3001", kind: .message), "\(answerReport)")
        #expect(answerReport.contains("the ledger: this task replies on task \(first.uuidString)'s thread, and is linked to it"), "\(answerReport)")
        #expect(answer.footprint?.thread == first, "the reply's card names the thread")
        let entries = try DisclosureLedger(url: ledger).entries()
        #expect(entries.map(\.task).first == first && entries.map(\.thread) == [nil, nil, first])
        #expect(replied > started, "the reply's time is this run's, read from the messenger's log")
    }
}
