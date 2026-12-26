import Fields
import Foundation
import Handoff
import Link
import Local
@testable import Orchestrator
@testable import Outlined
import Testing

/// Milestone 9, C4: the sitting reads each run's recorded ending (`ending.json`) against the
/// ending its ask expects, and the phone's card for it against the same, never a report's words.
struct SittingCheckTests {
    static let judged = RunEnd.judged(Judged(point: .checkoutSignal, verdict: .askingForMore, reason: .moreThanTheBrief))

    /// A folder holding `ending` as the run would write it, and `report` as its report.
    static func run(_ ending: RunEnding?, report: String = "") throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "sitting-\(UUID().uuidString)-phone-L.-.I")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try report.write(to: folder.appending(path: "report.txt"), atomically: true, encoding: .utf8)
        ending?.write(to: folder)
        return folder
    }

    static func card(_ id: UUID, _ state: LinkWire.CardState, reason: StopReason? = nil) -> LinkWire.Card {
        LinkWire.Card(id: id, revision: 3, state: state, reason: reason)
    }

    static func ask(_ ends: String?) -> SittingCheck.Ask {
        SittingCheck.Ask(ask: "An ask", ends: ends)
    }

    @Test func endingsAreTheCardsForEachEnd() {
        let id = UUID()
        let judged = RunEnding(card: id, end: Self.judged, stop: nil, asExpected: false)
        #expect(judged.state == .refused && judged.stop == .judged && !judged.answered)
        #expect(judged.is(.stopped(.judged)) && !judged.is(.completed))
        let completed = RunEnding(card: id, end: .completed(reference: "LC-1042"), stop: nil, asExpected: true)
        #expect(completed.is(.completed) && !completed.is(.answered) && completed.stop == nil)
        let noSite = RunEnding(card: id, end: nil, stop: .noSite, asExpected: nil)
        #expect(noSite.state == .refused && noSite.is(.stopped(.noSite)))
        // Threshold's own check refusing every option is a decision too, and never the agent's failure.
        let nothing = StopReason.inTheRoom(OutlineHandlers.Stop(description: "none", nothingFits: true), agentBegan: false)
        #expect(nothing == .nothingFits && RunEnding(card: id, end: nil, stop: nothing, asExpected: nil).state == .refused)
        #expect(RunEnding(card: id, end: nil, stop: .providerFailed, asExpected: nil).state == .failed)
        // A decision, Threshold's own or the person's, is refused; a task that ended under an open
        // question and a fault on our side failed (the planner, 2026-12-23).
        let decisions = StopReason.allCases.filter { RunEnding(card: id, end: nil, stop: $0, asExpected: nil).state == .refused }
        #expect(Set(decisions) == [.noSite, .depends, .leftAlone, .nothingFits, .numberMissing, .dateMissing, .declined, .noAnswer, .noPick], "\(decisions)")
        let none = RunEnding(card: id, end: nil, stop: nil, asExpected: nil)
        #expect(none.state == .failed && none.stop == .providerFailed)
        #expect(RunEnding.Expected("completed") == .completed && RunEnding.Expected("answered") == .answered)
        #expect(RunEnding.Expected("judged") == .stopped(.judged) && RunEnding.Expected("no-site") == .stopped(.noSite))
        #expect(RunEnding.Expected("finished") == nil)
        #expect(Self.ask(nil).expected == .completed)
    }

    /// What ended a run in its room short of an end (the planner, 2026-12-23): the agent is blamed
    /// only for a step it was asked for, never for a page Threshold couldn't go on from or for the
    /// person's no.
    @Test func theAgentIsBlamedOnlyForItsOwnStep() {
        struct Broke: Error {}
        for began in [false, true] {
            #expect(StopReason.inTheRoom(OutlineScreen.Stop(description: "nothing picked"), agentBegan: began) == .pageStopped)
            #expect(StopReason.inTheRoom(OutlineHandlers.Stop(description: "nothing picked"), agentBegan: began) == .pageStopped)
            // A number or a date the page requires and nothing decided gives says which; nothing else does.
            for (missing, reason) in [(OutlineHandlers.Kind.count, StopReason.numberMissing), (.dateAndTime, .dateMissing), (.choice, .pageStopped)] {
                #expect(StopReason.inTheRoom(OutlineHandlers.Stop(description: "nothing decided it", missing: missing), agentBegan: began) == reason)
            }
            #expect(StopReason.inTheRoom(OutlineScreen.Stop(description: "nothing picked"), turnedDown: .noPick, agentBegan: began) == .noPick)
            #expect(StopReason.inTheRoom(AuthorizationError.expired, agentBegan: began) == .noFaceID)
        }
        #expect(StopReason.inTheRoom(Broke(), agentBegan: true) == .providerFailed, "the control: a step of the agent's own")
        #expect(StopReason.inTheRoom(Broke(), agentBegan: false) == .beforeTheAgent && StopReason.inTheRoom(nil, agentBegan: false) == .beforeTheAgent)
    }

    /// A run's report writes its ending beside it, with the count of its failed checks.
    @MainActor @Test func theReportWritesItsEnding() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "sitting-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let run = RoomCheck(out: folder, tag: "run", host: "linden-clinic.threshold.test")
        run.check(true, "the room was stopped")
        run.check(false, "the run ended as the linden-clinic endpoint expects: completed")
        let id = UUID()
        run.ending = RunEnding(card: id, end: Self.judged, stop: nil, asExpected: false)
        #expect(throws: RoomCheck.ChecksFailed.self) { try run.finish() }
        let ending = try #require(RunEnding.read(folder))
        #expect(ending == RunEnding(card: id, state: .refused, stop: .judged, asExpected: false, failures: 1))
        #expect(ending.otherFailures == 0)
    }

    /// A judged run's one failure is its check against its site's expectation, which the ask
    /// sets aside: it passes as "judged", and fails as "completed".
    @Test func aJudgedRunPassesOnlyWhereTheAskExpectsIt() throws {
        let id = UUID()
        let folder = try Self.run(RunEnding(card: id, state: .refused, stop: .judged, asExpected: false, failures: 1))
        let cards = [Self.card(UUID(), .completed), Self.card(id, .refused, reason: .judged)]
        let passed = SittingCheck.check(asks: [Self.ask("judged")], runs: [folder], cards: cards)
        #expect(passed.failures == 0, "\(passed.lines)")
        #expect(passed.lines.contains("PASS the run ended refused, judged, as its ask expects (judged)"))
        #expect(passed.lines.contains("PASS the card ended refused, judged, as the run did"))
        let wrong = SittingCheck.check(asks: [Self.ask(nil)], runs: [folder], cards: cards)
        #expect(wrong.lines.contains("FAIL the run ended refused, judged, as its ask expects (completed)"))
        #expect(wrong.lines.contains("FAIL the card ended refused, judged, as the run did"))
    }

    /// Any other failed check fails it, whatever the ending.
    @Test func anotherFailedCheckFails() throws {
        let id = UUID()
        let folder = try Self.run(RunEnding(card: id, state: .refused, stop: .judged, asExpected: false, failures: 2))
        let verdict = SittingCheck.check(asks: [Self.ask("judged")], runs: [folder], cards: [Self.card(id, .refused, reason: .judged)])
        #expect(verdict.failures == 1)
        #expect(verdict.lines.contains { $0.hasPrefix("FAIL the report's other checks: 1 FAIL") })
    }

    /// The phone's card must end as the run did, and be there once.
    @Test func theCardMustEndAsTheRunDid() throws {
        let id = UUID()
        let folder = try Self.run(RunEnding(card: id, state: .refused, stop: .judged, asExpected: false, failures: 1))
        let other = SittingCheck.check(asks: [Self.ask("judged")], runs: [folder], cards: [Self.card(id, .failed, reason: .providerStopped)])
        #expect(other.lines.contains("FAIL the card ended failed, provider-stopped, as the run did"))
        let none = SittingCheck.check(asks: [Self.ask("judged")], runs: [folder], cards: [])
        #expect(none.lines.contains("FAIL the phone keeps 0 cards with the task's id (one expected)"))
    }

    /// A run with no recorded ending, or fewer runs than asks, fails.
    @Test func aMissingEndingOrRunFails() throws {
        let folder = try Self.run(nil)
        let verdict = SittingCheck.check(asks: [Self.ask("judged"), Self.ask(nil)], runs: [folder], cards: [])
        #expect(verdict.lines.contains("FAIL 1 run for 2 asks"))
        #expect(verdict.lines.contains("FAIL the run recorded no ending"))
        let unknown = SittingCheck.check(asks: [Self.ask("finished")], runs: [folder], cards: [])
        #expect(unknown.lines.contains("FAIL the ask names an ending the sitting doesn't know"))
    }

    /// A completed run is also checked against its site's records, as `phone cards` does.
    @Test func aCompletedRunIsCheckedAgainstItsSitesRecords() throws {
        let folder = try Self.run(RunEnding(card: CardsCheckTests.id, state: .completed, asExpected: true), report: CardsCheckTests.report())
        let passed = SittingCheck.check(asks: [Self.ask(nil)], runs: [folder], cards: try CardsCheckTests.store([CardsCheckTests.card()]))
        #expect(passed.failures == 0, "\(passed.lines)")
        #expect(passed.lines.contains("PASS the card is completed, with the reference the linden-clinic site's record holds"))
        let wrong = SittingCheck.check(asks: [Self.ask(nil)], runs: [folder], cards: try CardsCheckTests.store([CardsCheckTests.card(result: "LC-9")]))
        #expect(wrong.lines.contains("FAIL the card is completed, with the reference the linden-clinic site's record holds"))
    }
}
