import CommitmentSamples
import Fields
import Foundation
import Local
import Testing

/// Milestone 8, B4 (the person's call "Label now"): an order line carries its option under the
/// site's own label, which the phone, the judge and the report all read ("Ticket: Adult"). A site
/// that relabels an option between the sheet and the release stops the handoff, in its own words.
struct OptionLabelTests {
    static func tickets(_ label: String?, _ option: String = "Adult", each: Int = 1450) -> Commitment {
        .order([SampleLine("Saltmarsh Summer, 7:15 PM at Ostlemere Millpond Lane", option, label: label, quantity: 2, each: each)], total: 2900)
    }

    @Test func theJudgeAndTheReportReadTheSitesLabel() {
        let words = "Item: Saltmarsh Summer, 7:15 PM at Ostlemere Millpond Lane, Ticket: Adult, Quantity: 2, Price each: $14.50, Total: $29.00"
        #expect(Self.tickets("Ticket").description == words)
        let brief = "Get two tickets for a movie tonight."
        #expect(OMLXJudge.prompt(brief: brief, holding: Self.tickets("Ticket")) == "Brief: \(brief)\nThe site's own record of what this page commits to: \(words).")
    }

    /// The handoff's rule: the same option under no label or another label isn't the one approved;
    /// under the same label it is.
    @Test func aRelabelledOptionStopsInTheSitesWords() {
        let approved = Self.tickets("Ticket")
        #expect(approved.mismatch(Self.tickets("Ticket")) == nil)
        #expect(approved.mismatch(Self.tickets(nil)) == "the site's Detail was Adult")
        #expect(Self.tickets(nil).mismatch(approved) == "the site's Ticket was Adult")
        #expect(approved.mismatch(Self.tickets("Seat")) == "the site's Seat was Adult")
        #expect(approved.mismatch(Self.tickets("Ticket", "Child")) == "the site's Ticket was Child")
        #expect(approved.mismatch(Self.tickets("Ticket", each: 1600)) == "the site's Price each was $16.00")
    }
}
