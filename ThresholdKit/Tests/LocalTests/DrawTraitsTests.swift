import Foundation
import Household
@testable import Local
import Testing

/// The draw's traits a plain rule could route the brief's effort on (milestone 7, A8): the
/// notes the writer gets, the people they belong to, the scores and the question's parts.
@Suite("The draw's traits")
struct DrawTraitsTests {
    static func id(_ n: Int) -> UUID { UUID(uuidString: String(format: "7EA70000-0000-4000-8000-0000000000%02d", n))! }
    static let first = id(90), second = id(91)
    static let written = Date(timeIntervalSince1970: 1_796_000_000)
    static let compartment = Compartment(entries: [
        .init(id: id(1), text: "wears M", kind: .size, sensitive: false, written: written, profile: first),
        .init(id: id(2), text: "likes green", kind: .preference, sensitive: false, written: written, profile: second),
        .init(id: id(3), text: "prefers recycled packaging", kind: .note, sensitive: false, written: written, profile: nil),
        .init(id: id(4), text: "avoids wool", kind: .avoid, sensitive: false, written: written, profile: first),
    ], profiles: [.init(id: first, label: "One", fields: []), .init(id: second, label: "Two", fields: [])], defaultProfile: first)

    static func scores(brief: [Int], profiles: [UUID: Double], conflict: Double = 0, missing: Double = 0, ask: Double = 0) -> DrawScores {
        DrawScores(entries: Dictionary(uniqueKeysWithValues: (1...4).map { n in
            (id(n), [Destination.brief: brief.contains(n) ? 0.8 : 0.1, .stays: brief.contains(n) ? 0.1 : 0.8, .lastMile: 0.1])
        }), profiles: profiles, ask: ask, conflict: conflict, missing: missing)
    }

    @Test("The notes are what the writer gets; the people are the ask's: the person and the names it gives")
    func notesAndPeople() {
        let scores = Self.scores(brief: [1, 2, 3], profiles: [Self.first: 0.9, Self.second: 0.1], conflict: 0.3, missing: 0.05, ask: 0.1)
        let draw = DrawRules.decide(scores, compartment: Self.compartment, today: Self.written, commits: true)
        let traits = DrawTraits(kind: "order", task: "Get matching jumpers for me and Wren.", scores: scores, decided: draw, answered: draw, compartment: Self.compartment)
        #expect(traits == DrawTraits(kind: "order", notes: 3, people: 2, conflict: 0.3, missing: 0.05, ask: 0.1, parts: []))
        #expect(traits.twoPeople)
        #expect(traits.line == "order, 3 notes, 2 people, conflict 0.30, missing 0.05, ask 0.10, nothing asked")

        let one = Self.scores(brief: [1, 3, 4], profiles: [Self.first: 0.9, Self.second: 0.1])
        let oneDraw = DrawRules.decide(one, compartment: Self.compartment, today: Self.written, commits: true)
        let oneTraits = DrawTraits(kind: "booking", task: "Get me a white tee in size M.", scores: one, decided: oneDraw, answered: oneDraw, compartment: Self.compartment)
        #expect(oneTraits.notes == 3 && oneTraits.people == 1 && !oneTraits.twoPeople && oneTraits.kind == "booking")
    }

    @Test("What's asked is as the rules decided it, before the answer, whose details among it; the notes are the answered draw's")
    func parts() {
        let scores = Self.scores(brief: [3], profiles: [Self.first: 0.5, Self.second: 0.5], missing: 0.9)
        let draw = DrawRules.decide(scores, compartment: Self.compartment, today: Self.written, commits: true)
        #expect(draw.profile == nil && draw.question.missing)
        let answered = draw.applying(DrawAnswer())
        let traits = DrawTraits(kind: "message", task: "Send a thank-you note on Friday.", scores: scores, decided: draw, answered: answered, compartment: Self.compartment)
        #expect(traits.parts == ["profile", "missing"] && traits.notes == 1 && traits.people == 0)
        #expect(traits.line.hasSuffix(", 1 note, 0 people, conflict 0.00, missing 0.90, ask 0.00, asked profile+missing"))
        var sure = draw
        sure.profile = Self.first
        sure.question = DrawQuestion(sensitive: [Self.id(4)], contradictions: [[Self.id(1), Self.id(4)]])
        #expect(DrawTraits.parts(sure) == ["ask-first", "contradiction"])
    }

    @Test("People: two names are two, the person and a name are two, a size, a weekday or a possessive's own name adds none")
    func people() {
        #expect(DrawTraits.people(in: "Buy hats for Gran and for Tobin.") == 2)
        #expect(DrawTraits.people(in: "Tell Ash I’m running ten minutes late, save me a seat.") == 2)
        #expect(DrawTraits.people(in: "Get me a white long-sleeve tee in XL by Monday.") == 1)
        #expect(DrawTraits.people(in: "Buy a plain white t-shirt in size M.") == 0)
        #expect(DrawTraits.people(in: "Order a scarf for Nana, and Nana's gloves too.") == 1)
        #expect(DrawTraits.people(in: "Get gloves for Mira Lane, and a hat for Mira.") == 1, "a name inside a longer one is the same")
    }
}
