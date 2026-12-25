import Fields
import Foundation
@testable import Local
import Testing

/// Milestone 9, B2: each decided fact in a line of its own, by code.
@Suite("Decided facts, as the brief says them")
struct FactLinesTests {
    static let zone = "Europe/London"

    static func at(_ text: String) -> Date {
        let format = ISO8601DateFormatter()
        format.timeZone = TimeZone(identifier: zone)
        format.formatOptions = [.withFullDate, .withTime, .withColonSeparatorInTime, .withDashSeparatorInDate]
        return format.date(from: text)!
    }

    static func line(_ label: String, _ relation: DecidedFact.Relation, _ values: [Fact.Value]) -> String {
        FactLines.line(DecidedFact(label, relation, values, source: .ask))
    }

    @Test("Each relation and type in fixed words: limits, a day, a time on its day, a window, one of, a duration")
    func lines() {
        let day = CalendarDay(year: 2026, month: 12, day: 17)!, next = CalendarDay(year: 2026, month: 12, day: 20)!
        #expect(Self.line("Maximum bid", .atMost, [.money(Money(minorUnits: 6000, currency: "USD"))]) == "Maximum bid: at most $60.00")
        #expect(Self.line("Seats", .equal, [.count(2)]) == "Seats: 2")
        #expect(Self.line("Day", .equal, [.date(day)]) == "Day: Thursday 17 December")
        #expect(Self.line("Day", .within, [.date(day), .date(next)]) == "Day: between Thursday 17 December and Sunday 20 December")
        #expect(Self.line("Time", .atMost, [.time(Self.at("2026-12-17T09:00:00"), zone: Self.zone)]) == "Time: no later than 09:00 on Thursday 17 December")
        #expect(Self.line("Start", .atLeast, [.time(Self.at("2026-12-17T16:00:00"), zone: Self.zone)]) == "Start: no earlier than 16:00 on Thursday 17 December")
        // A day or a time of day as a limit is said as one too; an amount, a count or a length isn't.
        #expect(Self.line("Back", .atMost, [.date(day)]) == "Back: no later than Thursday 17 December")
        #expect(FactLines.said(DecidedFact("Start", .atLeast, values: [.clock(ClockTime("16:00")!)], source: .ask)) == "no earlier than 16:00")
        #expect(Self.line("Seats", .atMost, [.count(2)]) == "Seats: at most 2")
        #expect(Self.line("Length", .atLeast, [.duration(seconds: 3600)]) == "Length: at least 1 hour")
        #expect(Self.line("Time", .within, [.window(from: Self.at("2026-12-17T09:00:00"), to: Self.at("2026-12-17T11:30:00"), zone: Self.zone)])
                == "Time: between 09:00 and 11:30 on Thursday 17 December")
        #expect(Self.line("Stay", .within, [.window(from: Self.at("2026-12-17T15:00:00"), to: Self.at("2026-12-18T11:00:00"), zone: Self.zone)])
                == "Stay: between 15:00 on Thursday 17 December and 11:00 on Friday 18 December")
        #expect(Self.line("Size", .oneOf, [.option("S"), .option("M"), .option("L")]) == "Size: S, M or L")
        #expect(Self.line("Colour", .noneOf, [.option("yellow")]) == "Colour: not yellow", "what the person rules out (milestone 9)")
        #expect(Self.line("Colour", .noneOf, [.option("yellow"), .option("red")]) == "Colour: not yellow or red")
        #expect(Self.line("Length", .equal, [.duration(seconds: 5400)]) == "Length: 90 minutes")
        #expect(Self.line("Length", .equal, [.duration(seconds: 7200)]) == "Length: 2 hours")
        #expect(Self.line("  Gift   wrap ", .equal, [.yesNo(true)]) == "Gift wrap: yes")
        #expect(Self.line("Weight", .atLeast, [.quantity(2, unit: "kg")]) == "Weight: at least 2 kg")
    }
}

/// Milestone 9, B2: the brief from the action, the site and the needed facts, by code; what's
/// left out arms the screen and is never named.
@Suite("The brief, built from what may cross")
struct FactBriefTests {
    static let facts = [DecidedFact("Lot", .equal, [.text("walnut writing desk")], source: .ask),
                        DecidedFact("Maximum bid", .atMost, [.money(Money(minorUnits: 6000, currency: "USD"))], source: .ask),
                        DecidedFact("For", .equal, [.party("Halvard")], source: .ask),
                        DecidedFact("Occasion", .equal, [.text("our anniversary")], source: .entry(UUID())),
                        DecidedFact("Lots", .equal, [.count(1)], source: .ask)]

    @Test("Needed facts go, each in its line, after the action and the site; the rest arm the screen by their words")
    func brief() {
        let brief = FactBrief.brief(action: "bid", site: "Gavel & Grain: furniture auctions", facts: Self.facts, needs: [0.9, 0.8, 0.2, 0.5, 0.7])
        #expect(brief.text == "Task: bid.\nThe site: Gavel & Grain: furniture auctions\nLot: walnut writing desk\nMaximum bid: at most $60.00\nLots: 1")
        #expect(brief.kept == ["Lot", "Maximum bid", "Lots"])
        #expect(brief.dropped == ["Halvard", "our anniversary"], "a need at the line stays")
        #expect(brief.count == 1)
        // By construction, no left-out detail is in the brief.
        #expect(brief.dropped.allSatisfy { !brief.text.localizedCaseInsensitiveContains($0) })
        // The control: everything needed, nothing left out; nothing needed, only the task and the site.
        #expect(FactBrief.brief(action: nil, site: nil, facts: Self.facts, needs: Self.facts.map { _ in 1 }).dropped.isEmpty)
        #expect(FactBrief.brief(action: "bid", site: nil, facts: Self.facts, needs: Self.facts.map { _ in 0 }).text == "Task: bid.")
        #expect(FactBrief.brief(action: "bid", site: nil, facts: Self.facts, needs: Self.facts.map { _ in 0 }, ending: " Go on to the review page.").text
                == "Task: bid.\nGo on to the review page.", "the ending last, fixed words")
    }

    @Test("The needs judge's prompt: the site, the brief's task line, what its record holds and what its form asks for, by label and type, then the facts by id as the brief says them; never the ask")
    func prompt() async throws {
        let site = NeedsSite(line: "Gavel & Grain: furniture auctions", task: FactBrief.taskLine("bid on the desk"),
                             record: ["Lot (text)", "Maximum bid (money)"], form: ["name", "email"])
        let prompt = Spec.factNeedsPrompt(Array(Self.facts.prefix(2)), ids: ["f01", "f02"], site: site)
        #expect(prompt == "The site: Gavel & Grain: furniture auctions\nThe task line: Task: bid on the desk.\nIts record holds of an order: Lot (text); Maximum bid (money).\n"
                + "Its form asks the person for: name; email.\nFacts:\nf01 Lot: walnut writing desk\nf02 Maximum bid: at most $60.00")
        #expect(Spec.factNeedsPrompt(Array(Self.facts.prefix(1)), ids: ["f01"], site: NeedsSite()) == "Facts:\nf01 Lot: walnut writing desk", "nothing known, the facts alone")
        #expect(try await ScriptedFactNeeds().needs(Self.facts, site: NeedsSite()) == [1, 1, 1, 1, 1])
    }
}

extension FactBriefTests {
    @Test("A time of day with no day is said as a clock time")
    func times() {
        let start = DecidedFact("Start time", .atLeast, values: [.clock(ClockTime(hour: 16, minute: 0)!)], source: .ask)
        let span = DecidedFact("Time", .within, values: [.clock(ClockTime(hour: 9, minute: 0)!), .clock(ClockTime(hour: 11, minute: 30)!)], source: .ask)
        let brief = FactBrief.brief(action: "book a haircut", site: nil, facts: [start, span], needs: [1, 1])
        #expect(brief.text == "Task: book a haircut.\nStart time: no earlier than 16:00\nTime: between 09:00 and 11:30")
        #expect(brief.dropped.isEmpty && FactBrief.brief(action: nil, site: nil, facts: [start, span], needs: [0, 0]).dropped.isEmpty, "a time of day says no words for the screen")
    }
}
