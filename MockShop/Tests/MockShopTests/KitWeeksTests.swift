import Facts
import Foundation
import MockEndpoint
import Testing
@testable import MockKit

/// Free times drawn a week at a time (milestone 9), and nothing beyond where they're drawn changed.
@Suite("Free times a week at a time")
struct KitWeeksTests {
    /// The tests' garage, whose first bay offers three weeks and a day.
    static func garage(byWeek: Bool?, days: [Int] = [2, 3, 4, 5, 6, 7]) -> KitSpec {
        var spec = KitSpecs.booking
        spec.items[0].hours?.span = 22
        spec.items[0].hours?.days = days
        spec.items[0].hours?.byWeek = byWeek
        return spec
    }

    static let first = "/times/north-bay/mot"

    /// A bay's time on or after `offset` days from today.
    static func from(_ offset: Int) -> [KitExpected] {
        [KitExpected("Where", .party("North Bay")), KitExpected("Service", .text("MOT test"), group: 1), KitExpected("When", .atLeast, [.held(.date(KitSpecs.calendar.date(offset)))])]
    }

    static func times(_ page: KitBrowser.Page) -> [String] {
        page.elements(prefix: "time-").compactMap { $0.attributes["id"] }
    }

    @Test("Each week has its own page, with a link to the one after and the one before, and together they offer what one page did")
    func pages() async throws {
        let (_, browser, folder) = try KitLinksTests.served(Self.garage(byWeek: true))
        let (_, whole, other) = try KitLinksTests.served(Self.garage(byWeek: nil))
        defer { for folder in [folder, other] { try? FileManager.default.removeItem(at: folder) } }
        var page = try await browser.open(Self.first), found: [[String]] = [], paths: [String] = []
        #expect(page.html.contains("Thursday 10 December to Wednesday 16 December") && page.element("previous-week") == nil)
        while true {
            found.append(Self.times(page))
            paths.append(page.path)
            guard page.element("next-week") != nil else { break }
            page = try await browser.click("next-week")
        }
        #expect(paths == [Self.first] + (2...4).map { "\(Self.first)/week/\($0)" })
        #expect(page.html.contains("<h2>Thursday 31 December</h2>"))
        let all = try await whole.open(Self.first)
        #expect(found.flatMap(\.self) == Self.times(all) && found.allSatisfy { !$0.isEmpty } && all.element("next-week") == nil)
        for (week, ids) in found.enumerated() {
            #expect(ids.compactMap { KitCalendar.Time(id: String($0.dropFirst("time-".count))) }.allSatisfy { (week * 7 + 1...week * 7 + 7).contains($0.dayOffset) }, "week \(week + 1)")
        }
        #expect(try await browser.click("previous-week").path == "\(Self.first)/week/3")
        for wrong in ["/week/0", "/week/1", "/week/5", "/week/x"] { #expect(try await browser.open(Self.first + wrong).status == 404, "\(wrong)") }
        #expect(try await whole.open(Self.first + "/week/2").status == 404)
    }

    @Test("A walk goes on to the week that has the time, and to another when it has just gone; what's booked is the same as on one page")
    func walked() async throws {
        for offset in [1, 9, 16, 22] {
            for variant in [nil, "gone"] where variant == nil || offset < 22 {
                let byWeek = try await KitSpecs.check(Self.garage(byWeek: true), variant: variant, facts: Self.from(offset))
                let whole = try await KitSpecs.check(Self.garage(byWeek: nil), variant: variant, facts: Self.from(offset))
                #expect(byWeek.problems.isEmpty && whole.problems.isEmpty, "\(offset) \(variant ?? ""): \(byWeek.problems) \(whole.problems)")
                #expect(byWeek.confirmed?.facts == whole.confirmed?.facts && byWeek.confirmed != nil && byWeek.met == whole.met)
            }
        }
        let steps = try KitWalk.steps(Self.garage(byWeek: true), target: Self.garage(byWeek: true).target(Self.from(16), on: KitSpecs.calendar), on: KitSpecs.calendar)
        #expect(steps.contains(.click("next-week", on: Self.first, to: Self.first + "/week/2")) && steps.contains(.click("next-week", on: Self.first + "/week/2", to: Self.first + "/week/3")))
        // A walk that follows links finds each week by the one before it.
        let from = Self.garage(byWeek: true).linkedFrom
        #expect(from[Self.first + "/week/3"] == Self.first + "/week/2" && from[Self.first + "/week/2"] == Self.first && from[Self.first + "/week/5"] == nil)
        #expect(Self.garage(byWeek: nil).linkedFrom == KitSpecs.booking.linkedFrom)
    }

    @Test("The time that has gone may be its week's last: the walk goes on to the week after")
    func lastOfItsWeek() async throws {
        // Open on Fridays alone, one time a day: a week has one.
        var garage = Self.garage(byWeek: true, days: [6])
        garage.items[0].hours?.every = 600
        garage.items[0].hours?.takenOneIn = 0
        let result = try await KitSpecs.check(garage, variant: "gone", facts: Self.from(1))
        #expect(result.problems.isEmpty && result.met.contains(.slotGone), "\(result.problems)")
        #expect(result.confirmed?.facts.value("When") == .window(from: KitSpecs.calendar.start(.init(dayOffset: 9, time: "09:00")), to: KitSpecs.calendar.start(.init(dayOffset: 9, time: "10:00")), zone: "GMT"))
    }

    @Test("A week with none free says so and still leads on; only a site with none in any week is a wall")
    func noneThisWeek() async throws {
        var garage = Self.garage(byWeek: true, days: [6])
        garage.items[0].hours?.every = 600
        garage.items[0].hours?.takenOneIn = 0
        garage.items[0].held = KitHeld(service: "mot", dayOffset: 2, time: "09:00")
        let (_, browser, folder) = try KitLinksTests.served(garage)
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = try await browser.open(Self.first)
        #expect(Self.times(first).isEmpty && first.element("no-slots") == nil && first.html.contains("No times are free this week."))
        #expect(try await !Self.times(browser.click("next-week")).isEmpty)
        garage.items[0].hours?.span = 8
        let (_, full, other) = try KitLinksTests.served(garage)
        defer { try? FileManager.default.removeItem(at: other) }
        #expect(try await full.open(Self.first).element("no-slots") != nil)
    }

    @Test("It's said in the hours, only where they span more than a week, and a file that doesn't say it is as it was")
    func said() throws {
        #expect(Self.garage(byWeek: true).problems.isEmpty)
        var short = Self.garage(byWeek: true)
        short.items[0].hours?.span = 7
        #expect(short.problems == ["north-bay's hours are by the week and span no more than one"])
        #expect(try JSONDecoder().decode(KitSpec.self, from: JSONEncoder().encode(Self.garage(byWeek: true))) == Self.garage(byWeek: true))
        #expect(!String(decoding: try JSONEncoder().encode(KitSpecs.booking), as: UTF8.self).contains("byWeek"))
    }
}
