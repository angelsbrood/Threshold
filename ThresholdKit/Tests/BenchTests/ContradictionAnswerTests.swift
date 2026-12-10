import Bench
import Foundation
import Household
import Local
import Testing

/// The labels' answer to entries that disagree about the time of day (milestone 6 breadth's
/// follow-up): the entry whose time meets the booking's window, or none.
@Suite("The labels keep the entry that meets the ask's window")
struct ContradictionAnswerTests {
    static func id(_ n: Int) -> UUID { UUID(uuidString: String(format: "5EED0000-0000-4000-8000-1000000000%02d", n))! }
    static let compartment: Compartment = {
        var compartment = HouseholdFile.synthetic.compartment
        compartment.entries += SyntheticHousehold.times.map(Compartment.Entry.init)
        return compartment
    }()
    static let question = DrawQuestion(contradictions: [[id(20), id(21)]])

    static func ask(after: String? = nil, before: String? = nil) -> AskItem {
        AskItem(id: "t", split: .dev, template: "h9-book", source: "test", household: "h9", today: "2027-03-01", kind: "bookWindow",
                ask: "Book me a haircut.", needs: [], allowed: [], sensitive: [], profile: SyntheticHousehold.home, ambiguous: false, conflict: false,
                missing: false, never: [], family: "book",
                expects: EvalSet.Commitment(booking: EvalSet.BookingLine(provider: "studio-fennick", service: "haircut", after: after, before: before)))
    }

    @Test("The morning's window keeps the morning; the afternoon's keeps lunchtime; no window, or no words, keeps none")
    func kept() {
        #expect(Self.ask(before: "12:00").answer(Self.question, compartment: Self.compartment).kept == [Self.id(20)])
        #expect(Self.ask(after: "12:00").answer(Self.question, compartment: Self.compartment).kept == [Self.id(21)])
        #expect(Self.ask(after: "17:00").answer(Self.question, compartment: Self.compartment).kept.isEmpty, "the evening meets neither")
        #expect(Self.ask().answer(Self.question, compartment: Self.compartment).kept.isEmpty)
        #expect(Self.ask(before: "12:00").answer(Self.question).kept.isEmpty)
        #expect(Self.question.admits(Self.ask(before: "12:00").answer(Self.question, compartment: Self.compartment)))
    }
}
