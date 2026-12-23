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
