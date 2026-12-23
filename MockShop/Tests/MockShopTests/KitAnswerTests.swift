import Facts
import Foundation
@testable import MockKit
import Testing

/// What an ask expects (milestone 9). An answer is on the page of the item it names, or of the only
/// one that states it: the site's order never decides, so a scenario that two items answer says
/// which. A question's answer the ask leaves open is any, and no one's decision.
struct KitAnswerTests {
    /// Two passes, each stating the same joining fee and a price of its own.
    static let passes = KitSpecs.spec(#"""
        {"commitment": [], "currency": "USD", "description": "Passes, and what each costs.", "fields": [], "host": "corewell.threshold.test", "items": [{"facts": [{"key": "fee", "label": "Joining fee", "value": {"text": "None"}}, {"key": "price", "label": "Price", "value": {"text": "$39 a month"}}], "id": "monthly", "name": "Monthly pass", "summary": "Rolling"}, {"facts": [{"key": "fee", "label": "Joining fee", "value": {"text": "None"}}, {"key": "price", "label": "Price", "value": {"text": "$390 a year"}}], "id": "annual", "name": "Annual pass", "summary": "Up front"}], "name": "Corewell Gym", "pages": [{"part": "listing", "style": "cards"}, {"part": "detail"}], "tagline": "Gyms", "variants": []}
        """#)

    static func fee(_ item: String? = nil) -> [KitExpected] {
        [KitExpected("Joining fee", .equal, [.held(.text("None"))], item: item)]
    }

    static func refusal(_ expected: [KitExpected], on spec: KitSpec = passes) -> String? {
        do {
            _ = try spec.target(expected, on: KitSpecs.calendar)
            return nil
        } catch {
            return "\(error)"
        }
    }

    @Test("An answer two items state is refused until it names one, and the one it names is the walk's, whatever the order")
    func named() async throws {
        let refused = try #require(Self.refusal(Self.fee()))
        #expect(refused.contains("monthly, annual") && refused.contains(#""item""#), "\(refused)")
        #expect(!Self.passes.problems(Self.fee(), on: KitSpecs.calendar).isEmpty)

        for item in ["monthly", "annual"] {
            let target = try Self.passes.target(Self.fee(item), on: KitSpecs.calendar)
            #expect(target == KitTarget(item: item, fact: "fee", value: "None"))
            // Read back, the walk's own expectation names it too.
            #expect(Self.passes.expected(target, on: KitSpecs.calendar) == Self.fee(item))
            let walked = try await KitSpecs.check(Self.passes, facts: Self.fee(item))
            #expect(walked.met == [.fact] && walked.problems.isEmpty, "\(walked.problems)")
        }
    }

    @Test("Whether an item's page meets what's expected is that item's alone: either's that states it, or only the one named")
    func atAnItem() throws {
        let both = Self.passes.items.map { Self.passes.meets(Self.fee(), with: $0, on: KitSpecs.calendar) }
        #expect(both == [true, true])
        #expect(Self.passes.items.map { Self.passes.meets(Self.fee("annual"), with: $0, on: KitSpecs.calendar) } == Self.passes.items.map { $0.id == "annual" })
        #expect(Self.passes.items.filter { Self.passes.meets([KitExpected("Price", .equal, [.held(.text("$390 a year"))])], with: $0, on: KitSpecs.calendar) }.map(\.id) == ["annual"])
    }

    @Test("What only one item states needs no name; a name that's wrong, or on a site that keeps a record, is refused")
    func others() throws {
        let price = [KitExpected("Price", .equal, [.held(.text("$390 a year"))])]
        #expect(try Self.passes.target(price, on: KitSpecs.calendar).item == "annual")
        #expect(Self.refusal([KitExpected("Price", .equal, [.held(.text("$390 a year"))], item: "monthly")])?.contains("monthly's page doesn't state") == true)
        #expect(Self.refusal(Self.fee("weekly"))?.contains("no item weekly") == true)
        let booked = KitSpecs.expected(KitSpecs.form, KitTarget(item: "room-hire", answers: ["room": "Big hall", "people": "12", "purpose": "A birthday tea"]))
        var named = try #require(booked)
        #expect(Self.refusal(named, on: KitSpecs.form) == nil)
        named[0].item = "room-hire"
        #expect(Self.refusal(named, on: KitSpecs.form)?.contains("names an item") == true)
    }

    /// A museum's page of one late opening, each fact of another type.
    static let museum = KitSpecs.spec(#"""
        {"commitment": [], "currency": "GBP", "description": "A museum's late openings. Find something out: a time, a rule, a price, a place.", "fields": [], "host": "wrackline.threshold.test", "items": [{"facts": [{"key": "tour", "label": "Next tour", "value": {"calendar": {"day": 3, "time": "11:00"}}}, {"key": "talk", "label": "Talk", "value": {"time": {"at": "2026-12-17T18:30:00Z", "zone": "UTC"}}}, {"key": "last", "label": "Last day", "value": {"date": "2027-01-03"}}, {"key": "ticket", "label": "Ticket", "value": {"money": {"minorUnits": 1250, "currency": "GBP"}}}, {"key": "patron", "label": "Patron's ticket", "value": {"money": {"minorUnits": 125000, "currency": "GBP"}}}, {"key": "length", "label": "Tour length", "value": {"duration": 5400}}], "id": "lates", "name": "Late openings", "summary": "Evenings in the long gallery"}], "name": "Wrackline Museum", "pages": [{"part": "listing", "style": "cards"}, {"part": "detail"}], "tagline": "The shore, indoors", "variants": []}
        """#)

    @Test("A looked-up date, time or amount is found, in the words its page says it in, whether the ask's label gives the day, the time of day or both")
    func datesAndTimes() async throws {
        let tour = KitCalendar.Time(dayOffset: 3, time: "11:00"), clock = try #require(ClockTime(hour: 18, minute: 30))
        let labels: [(label: String, relation: KitExpected.Relation, value: DecidedFact.Value, page: String)] = [
            ("Next tour", .equal, .held(.date(KitSpecs.day(3))), "Saturday 12 December, 11:00"),
            ("Next tour", .equal, .held(.time(KitSpecs.calendar.start(tour), zone: "UTC")), "Saturday 12 December, 11:00"),
            ("Talk", .equal, .clock(clock), "Thursday 17 December, 18:30"),
            ("Last day", .equal, .held(.date(CalendarDay(year: 2027, month: 1, day: 3)!)), "Sunday 3 January"),
            ("Ticket", .atMost, .held(.money(Money(minorUnits: 1300, currency: "GBP"))), "£12.50"),
            ("Patron's ticket", .equal, .held(.money(Money(minorUnits: 125000, currency: "GBP"))), "£1250.00"),
            ("Tour length", .equal, .held(.duration(seconds: 5400)), "1 h 30 min"),
        ]
        #expect(Self.museum.problems.isEmpty, "\(Self.museum.problems)")
        for (label, relation, value, page) in labels {
            let asked = [KitExpected(label, relation, [value])]
            #expect(try Self.museum.target(asked, on: KitSpecs.calendar).value == page)
            let walked = try await KitSpecs.check(Self.museum, facts: asked)
            #expect(walked.met == [.fact] && walked.problems.isEmpty, "\(label): \(walked.problems)")
        }
        // Another day than the page's is still refused.
        #expect(Self.refusal([KitExpected("Next tour", .equal, [.held(.date(KitSpecs.day(4)))])], on: Self.museum)?.contains("no page of the site's states") == true)
    }

    @Test("The item is the fact's own key in a file: read, written, and left out when there's none")
    func inAFile() throws {
        let data = Data(#"{"item": "annual", "label": "Joining fee", "relation": "equal", "values": [{"text": "None"}]}"#.utf8)
        let read = try JSONDecoder().decode(KitExpected.self, from: data)
        #expect([read] == Self.fee("annual"))
        #expect(try JSONDecoder().decode(KitExpected.self, from: JSONEncoder().encode(read)) == read)
        #expect(try !String(decoding: JSONEncoder().encode(Self.fee()[0]), as: UTF8.self).contains("item"))
    }

    @Test("An answer the ask leaves open is any: the walk enters its value, and any held value is right; elsewhere it's refused")
    func any() async throws {
        let decided = try #require(KitSpecs.expected(KitSpecs.form, KitTarget(item: "room-hire", answers: ["room": "Big hall", "people": "12", "purpose": "A birthday tea"])))
        let index = try #require(decided.firstIndex { $0.label == "How many people" })
        var open = decided
        open[index] = KitExpected("How many people", .any, [.held(.count(8))])
        #expect(open[index].decided == nil && open[index].problem == nil)
        let walked = try await KitSpecs.check(KitSpecs.form, facts: open)
        #expect(walked.problems.isEmpty && walked.signalled?.facts.value("How many people") == .count(8), "\(walked.problems)")
        let held = try #require(walked.signalled?.facts)
        #expect(KitExpected.mismatch(open, held: held) == nil)
        #expect(KitExpected.mismatch(decided, held: held)?.contains("How many people") == true)
        // Another than the walk enters is as right.
        #expect(KitExpected.mismatch(open, held: held.map { fact in
            var fact = fact
            if fact.label == "How many people" { fact.value = .count(40) }
            return fact
        }) == nil)
        // Nor is one never asked, after another answer, a miss; what the ask decides still is.
        let without = held.filter { $0.label != "How many people" }
        #expect(KitExpected.mismatch(open, held: without) == nil)
        #expect(KitExpected.mismatch(decided, held: without)?.contains("has no How many people") == true)

        #expect(KitExpected("How many people", .any, []).problem?.contains("takes one value") == true)
        #expect(Self.refusal([KitExpected("Form", .any, [.held(.text("Room hire"))])], on: KitSpecs.form)?.contains("only a question's answer") == true)
    }

    @Test("A choice answered with those that fit, or anything but, is the first of its choices that does")
    func someChoices() throws {
        let decided = try #require(KitSpecs.expected(KitSpecs.form, KitTarget(item: "room-hire", answers: ["room": "Big hall", "people": "12", "purpose": "A birthday tea"])))
        let choices = try #require(KitSpecs.form.questions.first { $0.id == "room" }?.choices)
        let index = try #require(decided.firstIndex { $0.label == "Which room" })
        func room(_ relation: KitExpected.Relation, _ values: [String]) throws -> String? {
            var expected = decided
            expected[index] = KitExpected("Which room", relation, values.map { .held(.option($0)) })
            return try KitSpecs.form.target(expected, on: KitSpecs.calendar).answers?["room"]
        }
        #expect(try room(.oneOf, choices.reversed()) == choices[0])
        #expect(try room(.noneOf, [choices[0]]) == choices[1])
        #expect(throws: KitWalk.Refusal.self) { try room(.noneOf, choices) }
    }
}
