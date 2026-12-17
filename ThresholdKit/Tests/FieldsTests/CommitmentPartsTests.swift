import Fields
import Foundation
import Testing

/// A kind path's parts kept as facts and read back (milestone 9, A1, transitional until A5): for
/// each kind, the parts of every role its descriptor has read back as they were set, and the
/// facts they're kept as carry the labels, types, groups and origins the converter gives.
struct CommitmentPartsTests {
    typealias Part = Commitment.Part
    typealias Role = Commitment.Role
    static let when = DateInterval(start: Date(timeIntervalSince1970: 1_797_613_200), duration: 1800)
    static let total = Commitment.Total(minorUnits: 4000, currency: "USD")
    static func line(_ line: Commitment.Line) -> Part { Part(Role.line, .line(line)) }

    static let samples: [(Commitment.Kind, [Part])] = [
        (.order, [line(.init(what: "Tee", detail: "M", quantity: 2, unitMinor: 1800, detailLabel: "Size")),
                  line(.init(what: "Tote", detail: "Blue", quantity: 1, unitMinor: 400)), Part(Role.total, .money(total))]),
        (.order, [line(.init(what: "Tee", quantity: 1, unitMinor: 1800))]),
        (.order, [line(.init(what: "Ticket", detail: "Detail", quantity: 1, detailLabel: "Detail"))]),
        (.booking, [line(.init(what: "Haircut", detail: "30 minutes")), Part(Role.when, .time(when)), Part(Role.at, .party("Studio Fennick")),
                    Part(Role.total, .money(total))]),
        (.message, [Part(Role.to, .party("Ash")), Part(Role.text, .text("Running late"))]),
        (.form, [Part(Role.subject, .text("Ask for a payment break")), Part(Role.to, .party("Aqua Water")),
                 Part(Role.answer, .text("Two months"), label: "How long"), Part(Role.answer, .text("Reduced hours"), label: "Form"),
                 Part(Role.total, .money(total))]),
        (.change, [Part(Role.subject, .text("Seat")), Part(Role.reference, .reference("CR-4417")), Part(Role.action, .text("Move it")),
                   Part(Role.when, .time(when)), Part(Role.total, .money(total))]),
        (.signIn, [Part(Role.at, .party("Ferrowyn Clinic")), Part(Role.subject, .text("A visit with Dr Quillfeather"))]),
        (.visit, [line(.init(what: "A new concern")), Part(Role.subject, .text("Dr Quillfeather")), Part(Role.focus, .text("Headaches")),
                  Part(Role.when, .time(when)), Part(Role.at, .party("Ferrowyn Clinic"))]),
        // A form about a moment, under the record's own label (milestone 9: a claim's sailing).
        (.form, [Part(Role.subject, .text("Fleetmouth to Inchkeld")), Part(Role.when, .time(DateInterval(start: when.start, duration: 0)), label: "Sailing"),
                 Part(Role.to, .party("Selkie Ferries"))]),
        // A change of a booking held for a time, under the record's own label (milestone 9).
        (.change, [Part(Role.subject, .text("Train to Fennwick")), Part(Role.held, .time(DateInterval(start: when.start, duration: 0)), label: "Booked for"),
                   Part(Role.reference, .reference("FR-4821")), Part(Role.action, .text("Move it")), Part(Role.when, .time(when))]),
    ]

    @Test("Each kind's parts, of every role its descriptor has, read back as they were set; a line's unlabelled detail, its option's label (even \"Detail\") and a unit price with no total too")
    func eachKindReadsBack() {
        for (kind, parts) in Self.samples {
            let commitment = Commitment(kind: kind, parts: parts)
            #expect(commitment.parts == parts, "\(kind)")
            #expect(commitment.isShowable, "\(kind)")
            #expect(commitment.facts.allSatisfy { $0.problem == nil }, "\(kind)")
        }
        // Every kind this build ships with slots is sampled, with every role its descriptor has.
        let sampled = Dictionary(Self.samples.map { ($0.0, Set($0.1.map(\.role))) }) { $0.union($1) }
        for descriptor in CommitmentKinds.builtIn + CommitmentKinds.access + CommitmentKinds.outlined where descriptor.commits {
            #expect(sampled[descriptor.kind] == Set(descriptor.slots.map(\.role)), "\(descriptor.kind)")
        }
    }

    @Test("An order kept as facts: each line a group with its name, detail, quantity and price each; the total the site's")
    func anOrdersFacts() {
        let order = Commitment(kind: .order, parts: Self.samples[0].1)
        let shown = order.facts.map { "\($0.group.map { "\($0) " } ?? "")\($0.label) \($0.value.type.key) \($0.origin.rawValue): \($0.value.shown)" }
        #expect(shown == [
            "1 Item text chosen: Tee", "1 Size option chosen: M", "1 Quantity count chosen: 2", "1 Price each money site: $18.00",
            "2 Item text chosen: Tote", "2 Detail text chosen: Blue", "2 Quantity count chosen: 1", "2 Price each money site: $4.00",
            "Total money site: $40.00",
        ])
        let noTotal = Commitment(kind: .order, parts: Self.samples[1].1)
        #expect(noTotal.facts.last == Fact("Price each", .number(1800), origin: .site, group: 1))
    }

    @Test("Other parts kept as facts: under the sheet's label or the slot's noun, a time as a window in UTC, the person's words entered")
    func otherPartsFacts() {
        let booking = Commitment(kind: .booking, parts: Self.samples[3].1)
        #expect(booking.facts.map(\.label) == ["Service", "Detail", "When", "Where", "Total"])
        #expect(booking.facts[2].value == .window(from: Self.when.start, to: Self.when.end, zone: "UTC"))
        let message = Commitment(kind: .message, parts: Self.samples[4].1)
        #expect(message.facts == [Fact("To", .party("Ash"), origin: .chosen), Fact("Text", .text("Running late"), origin: .entered)])
        #expect(!message.facts[1].isQuotable)
        let form = Commitment(kind: .form, parts: Self.samples[5].1)
        #expect(form.facts.map(\.label) == ["Form", "To", "How long", "Form", "Total"])
        #expect(form.facts.map(\.origin) == [.site, .chosen, .entered, .entered, .site])
    }

    /// Milestone 9, after B's P4: a form's answers to a choice and a count are held as an option
    /// and a count; as parts they're still answers under their questions, shown, and described
    /// by their length, never their value.
    @Test("A form's answers held as an option and a count are answers under their questions, and described by length")
    func typedAnswers() {
        let form = Commitment(kind: .form, facts: [Fact("Form", .text("Room hire"), origin: .site), Fact("To", .party("Hall Desk"), origin: .chosen),
                                                   Fact("Which room", .option("Big hall"), origin: .entered), Fact("How many people", .count(12), origin: .entered)])
        #expect(form.parts.suffix(2) == [Part(Role.answer, .text("Big hall"), label: "Which room"), Part(Role.answer, .text("12"), label: "How many people")])
        #expect(form.isShowable)
        #expect(!form.description.contains("Big hall") && !form.description.contains("12"), "\(form.description)")
        #expect(form.facts.suffix(2).map(\.value) == [.option("Big hall"), .count(12)], "the facts keep their types")
        // Setting its parts as they are, or another part anew, keeps the answers' types.
        var again = form
        again.parts = form.parts
        #expect(again.facts == form.facts)
        again.parts = form.parts.map { $0.value == .party("Hall Desk") ? Part($0.role, .party("Front Desk"), label: $0.label) : $0 }
        #expect(again.facts.map(\.value) == [.text("Room hire"), .party("Front Desk"), .option("Big hall"), .count(12)])
        // Its control: the answer set anew is the part's words.
        var answered = form
        answered.parts = form.parts.dropLast() + [Part(Role.answer, .text("14"), label: "How many people")]
        #expect(answered.facts.last?.value == .text("14"))
    }

    /// A delivery's day, held as a date (after B's P4), is its line's detail as words, and an edit
    /// of another part keeps it a date.
    @Test("A line's held date is its detail, and stays a date when another part is set")
    func heldDate() {
        let order = Commitment(kind: .order, facts: [Fact("Item", .text("Brownie box"), origin: .chosen, group: 1),
                                                     Fact("Arrives", .date(CalendarDay(year: 2026, month: 12, day: 12)!), origin: .chosen, group: 1),
                                                     Fact("Quantity", .count(1), origin: .chosen, group: 1),
                                                     Fact("Total", .money(Money(minorUnits: 1800, currency: "GBP")), origin: .site)])
        #expect(order.lines.first?.detail == "2026-12-12" && order.lines.first?.detailLabel == "Arrives")
        var again = order
        again.parts = order.parts
        #expect(again.facts == order.facts)
        again.total = Commitment.Total(minorUnits: 2000, currency: "GBP")
        #expect(again.facts.prefix(3) == order.facts.prefix(3) && again.facts.last?.value == .money(Money(minorUnits: 2000, currency: "GBP")))
    }

    @Test("A commitment the kind doesn't admit still isn't admitted once kept as facts: a part in no slot, or a label on an unlabelled slot")
    func unadmittedStaysUnadmitted() {
        let stray = Commitment(kind: .message, parts: [Part(Role.to, .party("Ash")), Part(Role.text, .text("Hi")), Part("bogus", .text("x"))])
        #expect(!stray.isShowable && stray.parts.last?.role == "bogus")
        let labelled = Commitment(kind: .message, parts: [Part(Role.to, .party("Ash"), label: "Recipient"), Part(Role.text, .text("Hi"))])
        #expect(!labelled.isShowable)
        // A labelled slot's part with no label keeps none.
        let unasked = Commitment(kind: .form, parts: [Part(Role.subject, .text("Join")), Part(Role.answer, .text("Yes"))])
        #expect(!unasked.isShowable && unasked.parts.last?.label == nil)
        // Its control: the same message, unlabelled, is admitted.
        #expect(Commitment(kind: .message, parts: [Part(Role.to, .party("Ash")), Part(Role.text, .text("Hi"))]).isShowable)
    }
}
