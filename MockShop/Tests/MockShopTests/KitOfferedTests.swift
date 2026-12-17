import Facts
import Foundation
import Testing
@testable import MockKit

/// Milestone 9, C3: what one offered option alone would put in the commitment's record, by the
/// site's template, for Threshold's check of offered options against what the person decided.
struct KitOfferedTests {
    static let calendar = KitCalendar(today: KitSpecs.today, timeZone: KitSpecs.utc)

    @Test("An item, a service and a time each give the record's facts that come from them alone, typed as the record types them; facts every option shares are left out")
    func booking() throws {
        let spec = KitSpecs.booking
        let item = try #require(spec.items.first)
        let service = try #require(item.services?.first)
        let byItem = spec.offered(.item(item), calendar: Self.calendar)
        #expect(byItem.map(\.label) == ["Where"])
        #expect(byItem.first?.value == .party(item.name))
        let byService = spec.offered(.service(item, service), calendar: Self.calendar)
        #expect(byService.contains { $0.label == "Service" && $0.value == .text(service.name) })
        #expect(byService.contains { $0.label == "Where" })
        let time = KitCalendar.Time(dayOffset: 1, time: "17:00")
        let start = Self.calendar.start(time)
        let byTime = spec.offered(.time(time), calendar: Self.calendar)
        #expect(byTime.map(\.label) == ["When"])
        #expect(byTime.first?.value == .window(from: start, to: start, zone: Self.calendar.timeZone.identifier))
    }

    @Test("A form question's answer gives its answer's fact; the site's own party, which every option shares, is left out")
    func form() throws {
        let spec = KitSpecs.form
        let question = try #require(spec.questions.first { $0.style == .choice })
        let choice = try #require(question.choices?.first)
        let byAnswer = spec.offered(.answer(question, choice), calendar: Self.calendar)
        #expect(!byAnswer.isEmpty)
        #expect(!byAnswer.contains { $0.label == "To" })
        // Mutation: an item of the form's gives its name, never the shared party.
        let item = try #require(spec.items.first)
        #expect(spec.offered(.item(item), calendar: Self.calendar).map(\.label) == ["Form"])
    }
}
