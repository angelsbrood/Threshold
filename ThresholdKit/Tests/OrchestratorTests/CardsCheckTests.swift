import CommitmentSamples
import Fields
import Foundation
import Link
@testable import Orchestrator
import Testing

/// Milestone 8, B3: the sitting's read of the phone's cards finds each run's card by its task's
/// id and checks it against what the run's site confirmed from its own records.
struct CardsCheckTests {
    static let id = UUID()
    static let tomorrow = Date(timeIntervalSinceReferenceDate: 819_000_000)
    static let booking = Commitment.booking("Gentle back massage", when: DateInterval(start: tomorrow, duration: 3_600), at: "Linden Clinic")

    /// A booking run's report, in the run's own words.
    static func report(card id: UUID? = id, commitment: Commitment = booking, reference: String = "LC-1042", host: String = "linden-clinic.threshold.test") -> String {
        ([id.map { "card: \($0.uuidString)" }].compactMap { $0 } + [
            "started by: the paired iPhone (typed)",
            "linden-clinic: 127.0.0.1:50122 as \(host)",
            "PASS end state: completed (\(reference))",
            "PASS one confirmation in the linden-clinic endpoint's record, \(reference), read from the record and not the page",
            "PASS the linden-clinic endpoint's confirmation is the commitment approved: \(commitment.description)",
        ]).joined(separator: "\n")
    }

    /// The booking's card, as the Mac sent it.
    static func card(id: UUID = id, commitment: Commitment = booking, result: String = "LC-1042", endpoint: String = "http://linden-clinic.threshold.test",
                     answer: Answer? = nil) -> LinkWire.Card {
        let agent = Footprint.Agent(provider: "Inkling-2-Mini-oQ4e-mtp", brief: nil, wroteBrief: false, sawNoValue: true, steps: 6, seconds: 40)
        let releases = answer == nil ? [Footprint.Release(endpoint: endpoint, profile: UUID(), fields: [.name, .email], fromDefault: [], commitment: commitment,
                                                          approvedAt: tomorrow, faceID: true)] : []
        return LinkWire.Card(id: id, revision: 4, state: .completed, result: answer == nil ? result : nil,
                             footprint: Footprint(agents: [agent], releases: releases, roomErased: true, checksPassed: true, answer: answer))
    }

    /// `cards.json` as the phone's app writes it: each card beside when it was seen.
    struct Kept: Encodable {
        var card: LinkWire.Card
        var seen: Date
    }

    static func store(_ cards: [LinkWire.Card]) throws -> [LinkWire.Card] {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try CardsCheck.cards(encoder.encode(cards.map { Kept(card: $0, seen: tomorrow) }))
    }

    @Test func aBookingsCardIsFoundByItsTasksIdAndMatchesTheSitesRecord() throws {
        let cards = try Self.store([Self.card(id: UUID()), Self.card(), Self.card(id: UUID(), result: "LC-9")])
        let verdict = CardsCheck.check(report: Self.report(), cards: cards)
        #expect(verdict.failures == 0, "\(verdict.lines)")
        #expect(verdict.lines.contains("PASS the phone keeps 1 card with the task's id (one expected)"))
        #expect(verdict.lines.contains { $0.hasPrefix("PASS the card's commitment is the one the site's records confirmed: Service: Gentle back massage, ") })
        #expect(verdict.lines.contains("PASS the card's release went to linden-clinic.threshold.test, the site the run opened (linden-clinic.threshold.test)"))
    }

    @Test func aCardThatDiffersFromTheSitesRecordFails() throws {
        let other = Commitment.booking("Deep tissue massage", when: DateInterval(start: Self.tomorrow, duration: 3_600))
        let wrong = CardsCheck.check(report: Self.report(), cards: try Self.store([Self.card(commitment: other)]))
        #expect(wrong.lines.contains { $0.hasPrefix("FAIL the card's commitment is the one the site's records confirmed") })
        let reference = CardsCheck.check(report: Self.report(), cards: try Self.store([Self.card(result: "LC-1043")]))
        #expect(reference.lines.contains { $0.hasPrefix("FAIL the card is completed, with the reference") })
        let elsewhere = CardsCheck.check(report: Self.report(), cards: try Self.store([Self.card(endpoint: "http://fernhollow-physio.threshold.test")]))
        #expect(elsewhere.failures == 1 && elsewhere.lines.contains { $0.hasPrefix("FAIL the card's release went to fernhollow-physio.threshold.test") })
    }

    /// A task that signs in releases twice (milestone 8, C7): the sign-in's and the commitment's,
    /// each with Face ID. The check reads the one the site's records confirmed, whatever the other
    /// is, and fails a card where a release lacks Face ID or where none or two hold the commitment.
    @Test func aCardThatReleasedMoreThanOnceIsReadByTheReleaseTheSiteConfirmed() throws {
        func release(_ commitment: Commitment?, faceID: Bool = true) -> Footprint.Release {
            Footprint.Release(endpoint: "http://linden-clinic.threshold.test", profile: UUID(), fields: [.email], fromDefault: [], commitment: commitment,
                              approvedAt: Self.tomorrow, faceID: faceID)
        }
        let signIn = Commitment.signIn(at: "Linden Clinic")
        func check(_ releases: [Footprint.Release]) throws -> CardsCheck.Verdict {
            var card = Self.card()
            card.footprint?.releases = releases
            return CardsCheck.check(report: Self.report(), cards: try Self.store([card]))
        }
        let both = try check([release(signIn), release(Self.booking)])
        #expect(both.failures == 0, "\(both.lines)")
        #expect(both.lines.contains("PASS the card holds 2 releases, 2 with Face ID"))
        #expect(both.lines.contains { $0.hasPrefix("PASS the card's commitment is the one the site's records confirmed: Service: Gentle back massage, ") })
        // The controls: the sign-in without Face ID; the commitment in no release, or in two.
        let noFaceID = try check([release(signIn, faceID: false), release(Self.booking)])
        #expect(noFaceID.failures == 1 && noFaceID.lines.contains("FAIL the card holds 2 releases, 1 with Face ID"))
        let none = try check([release(signIn), release(signIn)])
        #expect(none.lines.contains { $0.hasPrefix("FAIL the card's commitment is the one the site's records confirmed: ") })
        let twice = try check([release(Self.booking), release(Self.booking)])
        #expect(twice.failures == 1 && twice.lines.contains { $0.hasPrefix("FAIL the card's commitment is the one the site's records confirmed, in 2 releases: ") })
    }

    @Test func aTaskThatLeftNothingToDoIsDoneWithTheSitesWordsAndNoRelease() throws {
        let report = (Self.report().components(separatedBy: "\n").prefix(3)
            + ["     → the run stops here, before any ask: \(Judged(point: .modelEnded, verdict: .done, reason: .leftAlone)); the card says \"\(Judged.Reason.leftAlone.card)\""]).joined(separator: "\n")
        var card = Self.card(result: "x")
        (card.result, card.reason) = (nil, .leftAlone)
        card.footprint?.releases = []
        card.footprint?.shown = ["£52 a year"]
        let right = CardsCheck.check(report: report, cards: try Self.store([card]))
        #expect(right.failures == 0 && right.lines.contains("PASS the card holds 1 of the site's own lines that say so"), "\(right.lines)")
        var wordless = card, stopped = card, sent = card
        wordless.footprint?.shown = nil
        stopped.reason = .judged
        sent.footprint?.releases = Self.card().footprint?.releases ?? []
        for wrong in [wordless, stopped, sent] { #expect(CardsCheck.check(report: report, cards: try Self.store([wrong])).failures == 1) }
    }

    @Test func aMissingCardOrTwoWithOneIdFail() throws {
        #expect(CardsCheck.check(report: Self.report(), cards: try Self.store([Self.card(id: UUID())])).lines == ["FAIL the phone keeps 0 cards with the task's id (one expected)"])
        #expect(CardsCheck.check(report: Self.report(), cards: try Self.store([Self.card(), Self.card()])).failures == 1)
        #expect(CardsCheck.check(report: Self.report(card: nil), cards: try Self.store([Self.card()])).lines.first?.hasPrefix("FAIL the report names no card") == true)
    }

    @Test func aTaskThatFitsNoSiteEndsRefusedWithNothingSent() throws {
        let report = ["card: \(Self.id.uuidString)", "route: scripted, 0 requests through the local wire",
                      "PASS the local layer routed the ask before anything was sent: none of the site book's sites fits the ask"].joined(separator: "\n")
        let refused = LinkWire.Card(id: Self.id, revision: 2, state: .refused, reason: .noSite)
        let verdict = CardsCheck.check(report: report, cards: try Self.store([refused]))
        #expect(verdict.failures == 0 && verdict.lines.last == "PASS the card is refused, no-site, without a footprint, as the run routed to no site (its report has 0 FAIL)", "\(verdict.lines)")
        #expect(CardsCheck.check(report: report, cards: try Self.store([Self.card()])).failures == 1, "the control: a completed card fails")
    }

    @Test func aTaskThatDependsOnSomethingOpenEndsRefusedWithNothingSent() throws {
        let report = ["card: \(Self.id.uuidString)", "what to do depends on something open, by clef, p 0.93, in 0.8 s, 1 request through the local wire",
                      "PASS " + RunDepends.check + "neither it nor its notes settle that, so the run asks what's wanted"].joined(separator: "\n")
        let verdict = CardsCheck.check(report: report, cards: try Self.store([LinkWire.Card(id: Self.id, revision: 2, state: .refused, reason: .depends)]))
        #expect(verdict.failures == 0, "\(verdict.lines)")
        // The controls: a completed card, another reason, and a failed check in the report.
        #expect(CardsCheck.check(report: report, cards: try Self.store([Self.card()])).failures == 1)
        #expect(CardsCheck.check(report: report, cards: try Self.store([LinkWire.Card(id: Self.id, revision: 2, state: .refused, reason: .noSite)])).failures == 1)
        #expect(CardsCheck.check(report: report + "\nFAIL another check", cards: try Self.store([LinkWire.Card(id: Self.id, revision: 2, state: .refused, reason: .depends)])).failures == 1)
    }

    @Test func anAnswersCardHoldsTheRowsTheSitesRecordsHoldAndNoRelease() throws {
        let answer = Answer(host: "brook-help.threshold.test", subject: "Opening hours", words: [("Saturday", "9–13")])
        let report = [
            "card: \(Self.id.uuidString)",
            "brook-help: 127.0.0.1:50130 as brook-help.threshold.test",
            "the run found its answer: \(answer.description); nothing was asked of the phone, and nothing released",
        ].joined(separator: "\n")
        let verdict = CardsCheck.check(report: report, cards: try Self.store([Self.card(answer: answer)]))
        #expect(verdict.failures == 0, "\(verdict.lines)")
        #expect(verdict.lines.contains("PASS the card's answer is the one the site's records hold (Opening hours, 1 row from brook-help.threshold.test), with 0 releases"))
        let other = Answer(host: "brook-help.threshold.test", subject: "Opening hours", facts: [])
        #expect(CardsCheck.check(report: report, cards: try Self.store([Self.card(answer: other)])).failures == 1)
    }
}
