import Fields
import Foundation
import Grants
import Link
import Local
import MockKit
import Outline
import Outlined
import Testing
@testable import Orchestrator

/// A site that lists advisories is any site that says so (milestone 9): a concert hall known here
/// alone, its nights as cards with one very loud and one of flashing lights, and a cinema with none
/// tonight. Which night is the person's pick because the site's file says it lists them, never
/// because a row has one; nothing in the sources names either site or what it sells.
@MainActor
struct ListedAdvisoriesTests {
    static let today = RunShowtimesTests.today
    static let coast = TimeZone(identifier: "America/Los_Angeles")!

    static func night(_ id: String, _ name: String, _ time: String, _ advisories: [KitAdvisory]? = nil) -> KitItem {
        KitItem(id: id, name: name, summary: "An evening in the round.", priceMinor: 2400, option: KitOption(label: "Seat", values: ["Stalls", "Balcony"]),
                facts: [KitItemFact(key: "doors", label: "Doors", value: .calendar(day: 1, time: time)), KitItemFact(key: "room", label: "Room", value: .init(.text("Rotunda")))],
                advisories: advisories)
    }

    /// The hall, its nights' names words the agent's list holds, so only the site's own word keeps
    /// them from the agent.
    static func hall(lists: Bool = true, advised: Bool = true) -> KitSpec {
        KitSpec(host: "tarn-rotunda.threshold.test", name: "Tarn Rotunda", tagline: "Music under one dome",
                description: "Music under one dome. Buy tickets for a concert.", party: "Tarn Rotunda", currency: "USD",
                items: [night("first", "Search", "19:15"), night("brass", "Home", "20:30", advised ? [.veryLoud] : nil),
                        night("lamps", "Home search", "21:00", advised ? [.flashingLights] : nil)],
                pages: [.listing(KitListing(advisories: lists ? true : nil)), .detail(KitDetail()), .items, .review(KitReview(title: "Your seats", button: "Buy")), .confirmation(title: "Booked")],
                commitment: [KitFactSpec("Night", from: "line.name", origin: .chosen, group: .line), KitFactSpec("Doors", from: "item.fact:doors", origin: .chosen, group: .line),
                             KitFactSpec(nil, from: "line.option", origin: .chosen, group: .line), KitFactSpec("Seats", from: "line.count", origin: .chosen, group: .line),
                             KitFactSpec("Total", from: "lines.total", origin: .site)],
                fields: ["name", "email"])
    }

    static func served(_ spec: KitSpec) throws -> (site: KitSite, folder: URL) {
        let folder = FileManager.default.temporaryDirectory.appending(path: "ListedAdvisories-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return (try KitInProcess.start(spec: spec, log: folder.appending(path: "kit.jsonl"), options: KitSite.Options(today: today, timeZone: coast)).site, folder)
    }

    /// The handlers as a run sets them on the site: the items the person's where it lists
    /// advisories, everything else as in any run.
    static func handlers(_ made: RunShowtimes, offered: OutlineHandlers.Offered = .unchecked,
                         pick: (@MainActor (OutlineHandlers.Choice) async throws -> OutlineHandlers.Pick?)? = nil) throws -> OutlineHandlers {
        var deciders = OutlineHandlers.Deciders(pick: made.wrapping(pick))
        deciders.offered = { _ in offered }
        if made.site.spec.listsAdvisories {
            deciders.listing = { made.listing($0) }
            deciders.asksTheRest = false
        }
        return OutlineHandlers(list: try WordList(id: .probe, text: "home\nsearch\n"), signInOrigin: nil, deciders: deciders)
    }

    @Test("The hall's nights are the person's pick on the phone, each row its own facts and typed advisories; the menu stays the agent's, and a hall that doesn't say it lists them asks nobody")
    func theHallsNights() async throws {
        #expect(Self.hall().problems.isEmpty, "\(Self.hall().problems)")
        let (site, folder) = try Self.served(Self.hall())
        defer { try? FileManager.default.removeItem(at: folder) }
        let spec = site.spec, page = KeepsThePickTests.listing(spec)
        let phone = KeepsThePickTests.Picks(["brass"])
        let made = RunShowtimes(chooser: phone, site: site, task: "")
        #expect(!made.holdsPicks([]), "a commitment before anyone was asked holds nothing of theirs")
        // The local layer would pick, and code would settle on one: neither does here.
        let marked = try await Self.handlers(made) { _ in Issue.record("the local layer was asked"); return nil }
            .run(on: page, site: RunOfferedTests.StillSite(page))
        #expect(marked.elements.map(\.handled) == [nil, nil, .handledElsewhere, .chosenByYou, .handledElsewhere])
        let rows = try #require(phone.asked.first)
        #expect(rows.map(\.id) == ["first", "brass", "lamps"] && rows.map(\.advisories) == [[], [.veryLoud], [.flashingLights]])
        #expect(rows.allSatisfy { $0.facts.map(\.label) == ["Name", "Price", "Doors", "Room"] })
        #expect(made.pick == "brass" && made.pickedItems.map(\.id) == ["brass"] && made.others.isEmpty)
        // The rule is told whose pick it was, and the commitment must hold that night.
        #expect(RunRule.picks(from: made, site: spec, held: []) == [RuleCheck.Pick(item: "Home", source: .person)])
        #expect(made.holdsPicks(spec.offered(.item(spec.items[1]), calendar: site.calendar)) && !made.holdsPicks(spec.offered(.item(spec.items[2]), calendar: site.calendar)))

        // One night left by what was decided: still the person's, one row.
        let one = KeepsThePickTests.Picks(["lamps"])
        let left = RunShowtimes(chooser: one, site: site, task: "")
        #expect(try await Self.handlers(left, offered: .one(2)).run(on: page, site: RunOfferedTests.StillSite(page)).elements.last?.handled == .chosenByYou)
        #expect(one.asked.map { $0.map(\.id) } == [["lamps"]])

        // The control: the same hall without the site's word.
        let (plain, other) = try Self.served(Self.hall(lists: false, advised: false))
        defer { try? FileManager.default.removeItem(at: other) }
        let nobody = KeepsThePickTests.Picks(["brass"])
        let unasked = RunShowtimes(chooser: nobody, site: plain, task: "")
        let agents = try await Self.handlers(unasked).run(on: KeepsThePickTests.listing(plain.spec), site: RunOfferedTests.StillSite(page))
        #expect(agents.elements.allSatisfy { $0.handled == nil } && nobody.asked.isEmpty && unasked.holdsPicks([]))
    }

    @Test("Only the items are theirs: another group the agent can read stays the agent's, and one it can't is the local layer's, then the person's")
    func theRestAsInAnyRun() async throws {
        let (site, folder) = try Self.served(Self.hall())
        defer { try? FileManager.default.removeItem(at: folder) }
        func radios(_ words: [String], on path: String) -> PageRead {
            PageRead(origin: "http://\(site.spec.host)", path: path, elements: words.map {
                PageElement(kind: .option, text: $0, value: .selected(false), structure: PageStructure(control: "radio", required: true, group: 0, legend: "Seat"))
            })
        }
        let phone = KeepsThePickTests.Picks([])
        let readable = radios(["Home", "Search"], on: "/readable"), unread = radios(["Stalls", "Balcony"], on: "/unread")
        let handlers = try Self.handlers(RunShowtimes(chooser: phone, site: site, task: "")) { _ in OutlineHandlers.Pick(index: 1, by: .localLayer, source: .ask) }
        #expect(try await handlers.run(on: readable, site: RunOfferedTests.StillSite(readable)).elements.allSatisfy { $0.handled == nil } && handlers.menusLeft.isEmpty)
        #expect(try await handlers.run(on: unread, site: RunOfferedTests.StillSite(unread)).elements.map(\.handled) == [.handledElsewhere, .chosenByThreshold])
        #expect(phone.asked.isEmpty)
        // The control: an ask that keeps the pick asks about both.
        let asked = KeepsThePickTests.Picks(["brass"])
        let keeps = try KeepsThePickTests.handlers(RunShowtimes(chooser: asked, site: site, task: "", keepsThePick: true))
        _ = try await keeps.run(on: readable, site: RunOfferedTests.StillSite(readable))
        #expect(asked.asked.count == 1)
    }

    @Test("A night with no advisories changes nothing: the pick is still the person's, and a cinema's rows still say what Might reads")
    func aQuietNight() async throws {
        var quiet = try RunShowtimesTests.scenario().site
        for index in quiet.items.indices { quiet.items[index].advisories = nil }
        let family = try GroundFamily.kit(quiet), hall = try GroundFamily.kit(Self.hall(advised: false))
        #expect(family.listsAdvisories && hall.listsAdvisories)
        #expect(try !GroundFamily.kit(Self.hall(lists: false, advised: false)).listsAdvisories)
        let (site, folder) = try Self.served(quiet)
        defer { try? FileManager.default.removeItem(at: folder) }
        let phone = KeepsThePickTests.Picks([RunShowtimesTests.picked])
        let made = RunShowtimes(chooser: phone, site: site, task: "")
        #expect(try await made.wrapping(nil)(RunShowtimesTests.choice(quiet))?.by == .person)
        let rows = try #require(phone.asked.first)
        #expect(rows.allSatisfy { $0.advisories.isEmpty && $0.judgedFacts != nil })
        #expect(rows[3].judgedFacts == ShowingFacts(title: "Saltmarsh Summer", format: "2D", genre: "Drama"))
    }

    @Test("A start is sent in the site's own zone, so the phone says the site's time")
    func theSitesZone() async throws {
        let (site, folder) = try Self.served(Self.hall())
        defer { try? FileManager.default.removeItem(at: folder) }
        let row = SiteRows.row(site.spec.items[0], spec: site.spec, calendar: site.calendar)
        let doors = try #require(row.facts.first { $0.label == "Doors" }?.value)
        guard case .time(let at, let zone) = doors else { Issue.record("the doors' time"); return }
        #expect(zone == Self.coast.identifier && doors.shown.contains("19:15"), "\(doors.shown)")
        // The control: the same instant in UTC, as it was sent before, is another day's small hours.
        #expect(!Fact.Value.time(at, zone: "UTC").shown.contains("19:15"))
    }

    @Test("A stand-in's run is held to the walk's own facts on the day it runs: tomorrow's doors are that day's, not another's")
    func heldOnItsDay() throws {
        let family = try GroundFamily.kit(Self.hall()), day = KitCalendar(today: Self.today, timeZone: Self.coast)
        func doors(_ day: KitCalendar) -> KitExpected? { family.holds(day).first { $0.label == "Doors" } }
        #expect(doors(day) == KitExpected("Doors", .time(day.start(.init(dayOffset: 1, time: "19:15")), zone: Self.coast.identifier), group: 1))
        #expect(doors(day) != doors(KitCalendar(today: Self.today.addingTimeInterval(86_400), timeZone: Self.coast)))
    }

    @Test("The stand-in phone marks the hall's flashing lights by the demo journal, never the very loud night, whatever the site")
    func theStandInMarks() async throws {
        let (site, folder) = try Self.served(Self.hall())
        defer { try? FileManager.default.removeItem(at: folder) }
        let phone = ScriptedPhoneChooser(pick: nil, now: Self.today, labels: ["lamps"])
        let pick = try await phone.choose(SiteRows.rows(site.spec, calendar: site.calendar), task: "")
        #expect(phone.marked == ["lamps"] && phone.labelCheck?.passed == true && pick == "first" && phone.byFirst == 1)
        // The first row marked: the first unmarked one is picked.
        let reversed = ScriptedPhoneChooser(pick: nil, now: Self.today)
        #expect(try await reversed.choose(SiteRows.rows(site.spec, calendar: site.calendar).reversed(), task: "") == "brass")
    }

    @Test("A site that lists advisories holds no more items than one ask does, so none is left for anything but the person to pick")
    func moreThanAnAskHolds() {
        func hall(_ count: Int) -> KitSpec {
            var spec = Self.hall()
            spec.items = (0..<count).map { Self.night("night-\($0)", "Night \($0)", "19:15") }
            return spec
        }
        #expect(hall(LinkWire.ChoiceAsk.most).problems.isEmpty)
        #expect(hall(LinkWire.ChoiceAsk.most + 1).problems.contains { $0.contains("at most 12") })
        #expect(throws: (any Error).self) { try GroundFamily.kit(hall(LinkWire.ChoiceAsk.most + 1)) }
    }

    @Test("The kit's advisories are the Health grant's, name for name: none a site types is lost on the way to the phone")
    func oneList() {
        #expect(KitAdvisory.allCases.map(\.rawValue) == ShowingAdvisory.allCases.map(\.rawValue))
    }
}
