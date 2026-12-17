import Fields
import Foundation
import Local
import MockKit
@testable import Orchestrator
import Testing

/// Milestone 8, B4 (the person's call "Label now"): an order line carries its option's label from
/// the site's own record to the phone, which shows "Ticket: Adult". Nothing the judge or the
/// writer reads changes: the judge's prompt, the commitment's words and the report's are byte for
/// byte the same with the label or without it. The handoff's rule does see it: a site that
/// relabels an option between the sheet and the release stops, in its own words.
struct OptionLabelTests {
    /// The kit cinema's tickets as its record holds them (`KitCinemaTests`): the ticket type under
    /// the label its page shows, or, unlabelled, as a line's detail.
    static func kit(label: String?, option: String = "Adult", unitMinor: Int = 1450) -> Commitment {
        let detail = label.map { Fact($0, .option(option), origin: .chosen, group: 1) } ?? Fact("Detail", .text(option), origin: .chosen, group: 1)
        return Commitment(kind: .order, facts: [
            Fact("Item", .text("Saltmarsh Summer, 7:15 PM at Ostlemere Millpond Lane"), origin: .chosen, group: 1), detail,
            Fact("Quantity", .count(2), origin: .chosen, group: 1), Fact("Price each", .money(Money(minorUnits: unitMinor, currency: "USD")), origin: .site, group: 1),
            Fact("Total", .money(Money(minorUnits: 2900, currency: "USD")), origin: .site),
        ])
    }

    static let labelled = kit(label: "Ticket")
    static let unlabelled = kit(label: nil)

    @Test func theKitsLabelReachesTheLine() {
        #expect(Self.labelled.lines.map(\.detailLabel) == ["Ticket"])
        #expect(Self.unlabelled.lines.map(\.detailLabel) == [nil])
        #expect(Self.labelled.lines.map(\.detail) == ["Adult"])
    }

    /// The judge's prompt with the site's record, the commitment's words in a report and in the
    /// page's time, and the signal's note are byte for byte the same; the control, another ticket
    /// type, changes each, so the comparison sees a change.
    @Test func whatTheJudgeAndTheReportReadIsByteForByteTheSame() throws {
        let zone = try #require(TimeZone(identifier: "Europe/London"))
        func read(_ commitment: Commitment) -> [Data] {
            [OMLXJudge.prompt(brief: "Get two tickets for a movie tonight.", holding: commitment, today: Date(timeIntervalSince1970: 1_797_400_000), timeZone: zone),
             commitment.description, commitment.described(in: zone)].map { Data($0.utf8) }
        }
        #expect(read(Self.labelled) == read(Self.unlabelled))
        let child = Self.kit(label: "Ticket", option: "Child")
        #expect(zip(read(child), read(Self.labelled)).allSatisfy { $0 != $1 }, "the control: another ticket type changes what's read")
    }

    /// The handoff's rule: the same line under no label or another label isn't the same line, and
    /// the report names the line and the label (the commitment's words would read the same); the
    /// same label is.
    @Test func aRelabelledLineStopsInItsOwnWords() {
        #expect(Self.labelled.mismatch(Self.labelled) == nil)
        #expect(Self.labelled.mismatch(Self.unlabelled) == "the shop's option for Saltmarsh Summer, 7:15 PM at Ostlemere Millpond Lane was none")
        #expect(Self.unlabelled.mismatch(Self.labelled) == "the shop's option for Saltmarsh Summer, 7:15 PM at Ostlemere Millpond Lane was Ticket")
        #expect(Self.labelled.mismatch(Self.kit(label: "Seat")) == "the shop's option for Saltmarsh Summer, 7:15 PM at Ostlemere Millpond Lane was Seat")
        // Another price under the same label still says the price.
        let dearer = Self.kit(label: "Ticket", unitMinor: 1600)
        #expect(Self.labelled.mismatch(dearer)?.contains("price for Saltmarsh Summer") == true)
    }

    /// The link's JSON: a line with no label has no key for it, so every ask without one is the
    /// same bytes and an older line decodes; a labelled line keeps it.
    @Test func theJSONNamesALabelOnlyWhenThereIsOne() throws {
        let plain = try JSONEncoder().encode(Commitment.Line(what: "Plain white t-shirt", detail: "M", quantity: 1, unitMinor: 1800))
        #expect(!String(decoding: plain, as: UTF8.self).contains("detailLabel"))
        #expect(try JSONDecoder().decode(Commitment.Line.self, from: plain).detailLabel == nil)
        let labelled = try JSONEncoder().encode(Self.labelled)
        #expect(try JSONDecoder().decode(Commitment.self, from: labelled) == Self.labelled)
    }
}
