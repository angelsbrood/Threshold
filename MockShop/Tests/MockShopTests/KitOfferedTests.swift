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

    @Test("A time's address says which service it's for, so how long it takes: each item's own, in the site's own spelling; any other address says nothing")
    func whoseTime() throws {
        let spec = KitSpecs.booking, id = Self.calendar.id(KitCalendar.Time(dayOffset: 2, time: "09:30"))
        for item in spec.items {
            for service in item.services ?? [] {
                let address = spec.path(.slot, item: item.id, service: service.id, time: id)
                #expect(spec.service(ofTime: address, calendar: Self.calendar) == service, "\(address)")
                #expect(spec.service(ofTime: address + "x", calendar: Self.calendar) == nil)
                #expect(spec.service(ofTime: spec.path(.slots, item: item.id, service: service.id), calendar: Self.calendar) == nil)
                #expect(spec.service(ofTime: spec.path(.slot, item: item.id, service: service.id, time: "soon"), calendar: Self.calendar) == nil)
            }
        }
        #expect(spec.service(ofTime: "/", calendar: Self.calendar) == nil)
    }

    @Test("An item a basket holds as a line gives its line's name and price, never how many or what they come to")
    func basket() throws {
        let spec = KitSpecs.order
        let sources = spec.commitment.compactMap(\.from)
        #expect(sources.contains("line.count") && sources.contains("lines.total"))
        let name = try #require(spec.commitment.first { $0.from == "line.name" }?.label)
        let price = spec.commitment.first { $0.from == "line.price" }?.label
        for item in spec.items {
            let facts = spec.offered(.item(item), calendar: Self.calendar)
            #expect(facts.first?.label == name && facts.first?.value.words == item.name)
            #expect(facts.dropFirst().allSatisfy { $0.label == price })
        }
    }

    @Test("A time's own page restates the time machine-readably, as the slots page links it: the same datetime; another time's page states its own")
    func restatedTime() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "KitOfferedTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let site = try await KitSite.start(spec: KitSpecs.booking, log: folder.appending(path: "kit.jsonl"), options: KitSite.Options(today: KitSpecs.today, timeZone: KitSpecs.utc))
        func get(_ path: String) async throws -> String {
            var request = URLRequest(url: URL(string: "http://127.0.0.1:\(site.port)\(path)")!)
            request.setValue("close", forHTTPHeaderField: "Connection")
            return String(decoding: try await URLSession(configuration: .ephemeral).data(for: request).0, as: UTF8.self)
        }
        let slots = try await get(site.path(.slots, item: "north-bay", service: "mot"))
        let links = slots.matches(of: /<a class="time" id="[^"]+" href="([^"]+)"><time datetime="([^"]+)">/).map { (href: String($0.1), datetime: String($0.2)) }
        try #require(links.count >= 2)
        let first = try await get(links[0].href), second = try await get(links[1].href)
        await site.stop()
        #expect(first.contains("<dd id=\"slot-when\"><time datetime=\"\(links[0].datetime)\">"))
        // Mutation: the next time's page states its own time, not the first's.
        #expect(second.contains("<dd id=\"slot-when\"><time datetime=\"\(links[1].datetime)\">") && !second.contains("datetime=\"\(links[0].datetime)\""))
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
