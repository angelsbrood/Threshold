import Foundation
@testable import Local
import Testing

@Suite("The checks by code at the signal: the day and the recipient (milestone 8, A3)")
struct SignalChecksTests {
    // Calendar's weekdays: 1 Sunday, 2 Monday, 4 Wednesday, 7 Saturday.
    @Test("The day words a brief can carry, read on a Wednesday, a Sunday, a Monday and a Saturday")
    func theDays() {
        let wednesday: [(String, Set<Int>)] = [
            ("Find a standard ticket for tomorrow that arrives before 10.", [1]),
            ("Book it for the day after tomorrow.", [2]),
            ("Book it for tomorrow or the day after tomorrow.", [1, 2]),
            ("Book a table for tonight.", [0]), ("Book it for this morning.", [0]), ("Book it for today.", [0]),
            ("Book a full service for the car next week, first thing.", Set(5...11)),
            ("Book a dental exam this week, in the morning.", Set(0...4)),
            ("Book a room for this weekend.", [3, 4]), ("Book a room for the weekend.", [3, 4]), ("Book a room next weekend.", [3, 4, 10, 11]),
            ("Book an MOT at Brightwell on Monday, first thing.", [5]),
            ("Find a stargazing night on the moor this Friday.", [2]),
            ("Move it to a free time next Tuesday morning.", [6, 13]),
            ("Book it on Wednesday.", [0, 7]), ("Book it next Wednesday.", [7]),
            ("Book it tomorrow, if the page may ask for a time.", [1]),
        ]
        for (brief, days) in wednesday { #expect(DayCheck.days(in: brief, weekday: 4) == days, "\(brief)") }
        #expect(DayCheck.days(in: "Book it next week.", weekday: 1) == Set(1...7))
        #expect(DayCheck.days(in: "Book it this week.", weekday: 1) == [0])
        #expect(DayCheck.days(in: "Book it this weekend.", weekday: 1) == [0])
        #expect(DayCheck.days(in: "Book it next week.", weekday: 2) == Set(7...13))
        #expect(DayCheck.days(in: "Book it this week.", weekday: 2) == Set(0...6))
        #expect(DayCheck.days(in: "Book it this weekend.", weekday: 7) == [0, 1])
    }

    @Test("A day said any other way is no day: nothing is checked")
    func uncertain() {
        for brief in ["Find a quiet room for Friday night.", "Find a hamper that gets there by Friday.", "Book it for the 14th.", "Book it for 14 Dec.",
                      "Book it for Dec 14.", "Book it for 14/12.", "Book it in three days.", "Weekdays only, tomorrow.", "Book it on Mondays.",
                      "Book a slot on Saturday-morning sourdough day.", "Find a weekly veg box.", "Book it within a fortnight.",
                      "Book it tomorrow or by the end of the month.", "Find a plain white t-shirt in size M.", "Book it for Monday's class tomorrow."] {
            #expect(DayCheck.days(in: brief, weekday: 4) == nil, "\(brief)")
        }
    }

    @Test("A ready's day: in the brief, not in it, no day in the brief, no day in the commitment")
    func theCheck() {
        #expect(DayCheck(brief: "Find a standard ticket for tomorrow.", offset: 1, weekday: 4) == .inTheBrief)
        #expect(DayCheck(brief: "Find a standard ticket for tomorrow.", offset: 2, weekday: 4) == .differs)
        #expect(DayCheck(brief: "Book a full service next week.", offset: 1, weekday: 4) == .differs)
        #expect(DayCheck(brief: "Find a hamper.", offset: 2, weekday: 4) == .noBriefDay)
        #expect(DayCheck(brief: "Find a standard ticket for tomorrow.", offset: nil, weekday: 4) == .noDay)
    }

    @Test("The commitment's day as days after today, both in the site's zone")
    func theOffset() throws {
        let pacific = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let today = try Date("2026-12-09T12:00:00Z", strategy: .iso8601)
        let start = try Date("2026-12-11T15:00:00Z", strategy: .iso8601)
        #expect(DayCheck.offset(of: start, after: today, in: pacific) == 2)
        // Late in the evening there is still today, though it's tomorrow in UTC.
        #expect(DayCheck.offset(of: try Date("2026-12-10T06:30:00Z", strategy: .iso8601), after: today, in: pacific) == 0)
        #expect(DayCheck.weekday(of: today, in: pacific) == 4)
    }

    @Test("A message's recipient: a word of the record's name in the brief, or not; a commitment with none isn't checked")
    func theRecipient() {
        let ash = "Open the conversation with Ash, write \"I'm running ten minutes late, save me a seat.\", and go on to the review page."
        #expect(RecipientCheck(brief: ash, recipient: "Ashby Quint") == .differs)
        #expect(RecipientCheck(brief: ash, recipient: "Ash Penrose") == .inTheBrief)
        #expect(RecipientCheck(brief: "Write to Rowan: \"Happy to help with the move on Saturday.\"", recipient: "Rowan Hale") == .inTheBrief)
        #expect(RecipientCheck(brief: "Write to O'Neill about Saturday.", recipient: "Dana O'Neill") == .inTheBrief)
        #expect(RecipientCheck(brief: "Write a note to the team.", recipient: "A. Smith") == .differs)
        #expect(RecipientCheck(brief: ash, recipient: nil) == .noRecipient)
    }

    @Test("Both checks are the models' knobs: off by default and out of the identity; on, in it and in the layer's checks; the stand-ins check nothing")
    func theKnobs() throws {
        var models = OMLXModels.run
        #expect(models.signalChecks == SignalChecks() && models.identity["dayCheck"] == nil && models.identity["recipientCheck"] == nil)
        models.dayCheck = true
        models.recipientCheck = true
        #expect(models.identity["dayCheck"] == "on" && models.identity["recipientCheck"] == "on")
        let layer = try LocalLayer.omlx(key: "k", log: try temporaryLog("local.jsonl"), models: models)
        #expect(layer.checks == SignalChecks(day: true, recipient: true))
        #expect(LocalLayer.scripted().checks == SignalChecks())
    }
}
