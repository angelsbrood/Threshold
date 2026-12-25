import Facts
import Foundation
import MockEndpoint
import Testing
@testable import MockKit

/// Questions answered with a date (milestone 9): a day chosen in a date box, one that comes after
/// another, and the span the record holds of the two.
@Suite("Questions answered with a date")
struct KitDatesTests {
    static let stay = #"""
        {"part": "entry", "of": "questions", "questions": [
            {"id": "arrive", "label": "Arrive", "style": "date", "days": {"first": 1, "last": 60}},
            {"id": "leave", "label": "Leave", "style": "date", "days": {"first": 2, "last": 74}, "after": "arrive"},
            {"id": "guests", "label": "Guests", "style": "count"}]}
        """#
    static let span = #"{"label": "Stay", "from": "answer:arrive", "to": "answer:leave", "times": ["15:00", "10:00"], "origin": "entered"}, {"label": "Guests", "from": "answer:guests", "origin": "entered"}"#

    /// A guest house, today Wednesday 9 December 2026.
    static func house(_ asks: String = stay, holds: String = span) throws -> KitSpec {
        try JSONDecoder().decode(KitSpec.self, from: Data(#"""
            {"host": "tarn-house.threshold.test", "name": "Tarn House", "tagline": "Rooms by the water", "description": "A guest house.", "currency": "GBP", "fields": [],
             "items": [{"id": "loft", "name": "Loft room", "summary": "Sleeps two"}, {"id": "garden", "name": "Garden room", "summary": "Sleeps four"}],
             "pages": [{"part": "listing", "style": "cards"}, {"part": "detail"}, \#(asks),
                       {"part": "review", "title": "Check your stay", "button": "Book"}, {"part": "confirmation", "title": "Booked"}],
             "commitment": [{"label": "Room", "from": "item.name", "origin": "chosen"}, \#(holds)],
             "variants": []}
            """#.utf8))
    }

    static func day(_ text: String) -> CalendarDay { CalendarDay(text)! }

    /// From three on one day to ten on another, as the site's record holds a stay.
    static func window(_ from: String, _ to: String) -> Fact.Value {
        .window(from: KitSpecs.calendar.at("15:00", on: day(from)), to: KitSpecs.calendar.at("10:00", on: day(to)), zone: "GMT")
    }

    static func staying(_ from: String = "2026-12-18", _ to: String = "2026-12-21") -> [KitExpected] {
        [KitExpected("Room", .text("Loft room")), KitExpected("Stay", window(from, to)), KitExpected("Guests", .count(2))]
    }

    static func refusal(_ expected: [KitExpected], on spec: KitSpec) -> String? {
        do { _ = try spec.target(expected, on: KitSpecs.calendar) } catch { return "\(error)" }
        return nil
    }

    @Test("A stay is two days chosen in two boxes, stated by both on the site's pages and held as one window")
    func aStay() async throws {
        let house = try Self.house()
        #expect(try house.target(Self.staying(), on: KitSpecs.calendar).answers == ["arrive": "2026-12-18", "leave": "2026-12-21", "guests": "2"])
        let result = try await KitQuestionPagesTests.walked(house, Self.staying())
        #expect(result.confirmed?.facts.value("Stay") == Self.window("2026-12-18", "2026-12-21"))
        let form = try #require(result.exchanges.firstIndex { $0.method == "GET" && $0.path == "/form/loft" }), review = try #require(result.exchanges.firstIndex { $0.path == "/review" })
        #expect(result.bodies[form].contains(#"type="date" min="2026-12-10" max="2027-02-07" required>"#))
        #expect(result.bodies[form].contains(#"type="date" min="2026-12-11" max="2027-02-21" required>"#))
        #expect(result.bodies[review].contains("Friday 18 December, 15:00 to Monday 21 December, 10:00"))
        #expect(try JSONDecoder().decode(KitSpec.self, from: JSONEncoder().encode(house)) == house)
    }

    @Test("A stay is the one expected by both its days, not by the first alone")
    func bothDays() throws {
        let stay = KitExpected("Stay", Self.window("2026-12-18", "2026-12-21"))
        func held(_ from: String, _ to: String) -> Fact { Fact("Stay", Self.window(from, to), origin: .entered) }
        #expect(KitExpected.mismatch([stay], held: [held("2026-12-18", "2026-12-21")]) == nil)
        for (from, to) in [("2026-12-18", "2026-12-22"), ("2026-12-17", "2026-12-21"), ("2026-12-18", "2026-12-20")] {
            #expect(KitExpected.mismatch([stay], held: [held(from, to)]) != nil, "\(from) to \(to)")
        }
        // A run holds the two days the person gave, each against its own end of the record's window.
        func stands(_ from: String, _ to: String) -> [Bool] { stay.ruled.map { Rule.check($0, against: held(from, to)) == .holds } }
        #expect(stay.ruled.map(\.isEnd) == [false, true] && stands("2026-12-18", "2026-12-21") == [true, true])
        #expect(stands("2026-12-18", "2026-12-22") == [true, false] && stands("2026-12-17", "2026-12-21") == [false, true])
        let hour = KitExpected("Slot", .window(from: KitSpecs.calendar.at("10:00", on: Self.day("2026-12-18")), to: KitSpecs.calendar.at("11:00", on: Self.day("2026-12-18")), zone: "GMT"))
        #expect(hour.ruled == [try #require(hour.decided)] && KitExpected("Stay", .any, [.held(.count(1))]).ruled.isEmpty)
    }

    @Test("Dates are held apart where the record holds the answers, and an ask that leaves a day open gets the first it allows")
    func apart() async throws {
        let house = try Self.house(holds: #"{"from": "answers", "origin": "entered"}"#)
        func expected(_ arrive: KitExpected) -> [KitExpected] {
            [Self.staying()[0], arrive, KitExpected("Leave", .date(Self.day("2027-01-04"))), KitExpected("Guests", .count(2))]
        }
        let named = try await KitQuestionPagesTests.walked(house, expected(KitExpected("Arrive", .date(Self.day("2027-01-01")))))
        #expect(named.confirmed?.facts.value("Arrive") == .date(Self.day("2027-01-01")) && named.confirmed?.facts.value("Leave") == .date(Self.day("2027-01-04")))
        let days: [DecidedFact.Value] = [.held(.date(Self.day("2026-12-28"))), .held(.date(Self.day("2027-01-02")))]
        for (arrive, first) in [(KitExpected("Arrive", .within, days), "2026-12-28"), (KitExpected("Arrive", .atLeast, [days[1]]), "2027-01-02"),
                                (KitExpected("Arrive", .oneOf, [days[1], days[0]]), "2026-12-28")] {
            let open = try await KitQuestionPagesTests.walked(house, expected(arrive))
            #expect(open.confirmed?.facts.value("Arrive") == .date(Self.day(first)), "\(arrive)")
        }
        // A stay is expected at the times the site gives it, at each end by itself: its days alone don't say when it begins or ends.
        let calendar = KitSpecs.calendar, first = Self.day("2026-12-18"), last = Self.day("2026-12-21")
        let bare = (from: calendar.start(of: first), to: calendar.start(of: last)), timed = (from: calendar.at("15:00", on: first), to: calendar.at("10:00", on: last))
        for (from, to) in [(bare.from, bare.to), (bare.from, timed.to), (timed.from, bare.to)] {
            let stay = KitExpected("Stay", .window(from: from, to: to, zone: "GMT"))
            #expect(Self.refusal([Self.staying()[0], stay, KitExpected("Guests", .count(2))], on: try Self.house())?.contains("from 15:00 on its first day to 10:00 on its last") == true, "\(from) to \(to)")
        }
        #expect(Self.refusal(expected(KitExpected("Arrive", .date(Self.day("2027-06-01")))), on: house)?.contains("takes no day") == true)
    }

    @Test("A day the site doesn't take brings the page back with why, and nothing of it is kept")
    func notTaken() async throws {
        let house = try Self.house(Self.stay.replacingOccurrences(of: #""last": 60}"#, with: #""last": 60, "weekdays": [2, 3, 4, 5, 6]}"#))
        let (site, browser, folder) = try KitLinksTests.served(house)
        defer { try? FileManager.default.removeItem(at: folder) }
        func send(_ arrive: String, _ leave: String) async throws -> KitBrowser.Page {
            try await browser.open("/form/loft")
            for (id, text) in [("q-arrive", arrive), ("q-leave", leave), ("q-guests", "2")] { try browser.type(text, into: id) }
            return try await browser.click(house.continueID(0))
        }
        let cases = [
            ("2026-12-18", "2026-12-18", "q-leave-refused", "Leave must be later than Arrive."),
            ("2026-12-18", "2026-12-14", "q-leave-refused", "Leave must be later than Arrive."),
            ("2026-12-19", "2026-12-21", "q-arrive-refused", "Arrive can't be Saturday 19 December."),
            ("2026-12-09", "2026-12-21", "q-arrive-refused", "Arrive can't be Wednesday 9 December."),
            ("2027-02-05", "2027-02-26", "q-leave-refused", "Leave can't be Friday 26 February."),
        ]
        for (arrive, leave, id, words) in cases {
            let page = try await send(arrive, leave)
            #expect(page.status == 200 && page.text(id) == words && page.element("q-arrive") != nil, "\(arrive) to \(leave): \(page.text(id) ?? "no line")")
            #expect(page.elements(prefix: "q-").count { $0.attributes["id"]?.hasSuffix("-refused") == true } == 1)
            let review = try await browser.open("/review")
            #expect(site.firstSignal == nil && !review.html.contains("Loft room"), "\(arrive) to \(leave) was kept")
        }
        // The page sent back holds what was sent, so only the day the site didn't take is typed again.
        _ = try await send("2026-12-18", "2026-12-18")
        try browser.type("2026-12-21", into: "q-leave")
        #expect(try await browser.click(house.continueID(0)).path == "/review")
        #expect(site.loggedSignals.last?.facts.value("Stay") == Self.window("2026-12-18", "2026-12-21") && site.loggedSignals.last?.facts.value("Guests") == .count(2))
        // What isn't a day at all, no date box sends.
        for wrong in ["18/12/2026", "2026-02-30", "soon"] { #expect(try await send(wrong, "2026-12-21").status == 400, "\(wrong)") }
        #expect(try await send("2026-12-18", "2026-12-21").path == "/review")
        #expect(site.requests.count { $0.method == "POST" && $0.status == 200 } == cases.count + 1)
        #expect(Self.refusal([Self.staying()[0], KitExpected("Stay", Self.window("2026-12-19", "2026-12-21")), KitExpected("Guests", .count(2))], on: house) == nil)
        #expect(house.problems([Self.staying()[0], KitExpected("Stay", Self.window("2026-12-19", "2026-12-21")), KitExpected("Guests", .count(2))], on: KitSpecs.calendar)
                    == ["the site won't take it: Arrive can't be Saturday 19 December."])
    }

    @Test("On pages of their own, a changed first day asks again for a second that no longer follows it")
    func changed() async throws {
        let pages = #"""
            {"part": "entry", "of": "questions", "questions": [{"id": "arrive", "label": "Arrive", "style": "date"}]},
            {"part": "entry", "of": "questions", "questions": [{"id": "leave", "label": "Leave", "style": "date", "after": "arrive"}, {"id": "guests", "label": "Guests", "style": "count"}]}
            """#
        let house = try Self.house(pages)
        _ = try await KitQuestionPagesTests.walked(house, Self.staying())
        let (_, browser, folder) = try KitLinksTests.served(house)
        defer { try? FileManager.default.removeItem(at: folder) }
        func arrive(_ day: String) async throws -> KitBrowser.Page {
            try await browser.open("/form/loft")
            try browser.type(day, into: "q-arrive")
            return try await browser.click(house.continueID(0))
        }
        #expect(try await arrive("2026-12-18").path == "/step/2")
        try browser.type("2026-12-21", into: "q-leave")
        try browser.type("2", into: "q-guests")
        #expect(try await browser.click(house.continueID(1)).path == "/review")
        // Still before it: the rest stands. After it: the second is asked again.
        #expect(try await arrive("2026-12-19").path == "/review")
        #expect(try await arrive("2026-12-23").path == "/step/2")
    }

    @Test("A walk with no expectation chooses the first days the site takes")
    func intended() async throws {
        let house = try Self.house(Self.stay.replacingOccurrences(of: #""last": 60}"#, with: #""last": 60, "weekdays": [1, 7]}"#))
        #expect(KitWalk.intended(house, on: KitSpecs.calendar)?.answers == ["arrive": "2026-12-12", "leave": "2026-12-13", "guests": "1"])
        let result = try await KitSpecs.check(house, expect: nil)
        #expect(result.problems.isEmpty && result.confirmed != nil, "\(result.problems)")
    }

    @Test("Dates the kit can't ask or hold are refused by name")
    func refused() throws {
        #expect(try Self.house().problems.isEmpty)
        let wrong = [
            (Self.stay.replacingOccurrences(of: #""after": "arrive""#, with: #""after": "guests""#), Self.span, "comes after guests"),
            (Self.stay.replacingOccurrences(of: #""after": "arrive""#, with: #""after": "leave""#), Self.span, "comes after leave"),
            (Self.stay.replacingOccurrences(of: #""first": 1, "last": 60"#, with: #""first": 9, "last": 2"#), Self.span, "arrive's days"),
            (Self.stay.replacingOccurrences(of: #""first": 1, "last": 60"#, with: #""weekdays": [0]"#), Self.span, "arrive's days"),
            (Self.stay.replacingOccurrences(of: #""style": "count""#, with: #""style": "count", "days": {"first": 1}"#), Self.span, "guests has days"),
            (Self.stay, Self.span.replacingOccurrences(of: #""to": "answer:leave""#, with: #""to": "answer:guests""#), "Stay runs from"),
            (Self.stay, Self.span.replacingOccurrences(of: #""times": ["15:00", "10:00"], "#, with: ""), "Stay needs its two times"),
            (Self.stay, Self.span.replacingOccurrences(of: #""10:00""#, with: #""00:00""#), "Stay needs its two times"),
            (Self.stay, Self.span.replacingOccurrences(of: #", "10:00""#, with: ""), "Stay needs its two times"),
            (Self.stay, Self.span.replacingOccurrences(of: #""to": "answer:leave", "#, with: ""), "times are a span's"),
            (Self.stay, Self.span.replacingOccurrences(of: #""from": "answer:arrive", "to": "answer:leave""#, with: #""from": "answer:leave", "to": "answer:arrive""#), "Stay runs from"),
        ]
        for (asks, holds, says) in wrong {
            let problems = try Self.house(asks, holds: holds).problems
            #expect(problems.contains { $0.contains(says) }, "\(says): \(problems)")
        }
        #expect(throws: DecodingError.self) { try Self.house(Self.stay.replacingOccurrences(of: #""first": 1,"#, with: #""from": 1,"#)) }
        // An ask for a stay needs both its days.
        let house = try Self.house()
        #expect(Self.refusal([Self.staying()[0], KitExpected("Stay", .date(Self.day("2026-12-18"))), KitExpected("Guests", .count(2))], on: house)?.contains("one window") == true)
    }
}
