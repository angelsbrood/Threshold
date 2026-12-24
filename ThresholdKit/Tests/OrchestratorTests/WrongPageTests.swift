import Facts
import Fields
import Foundation
@testable import Local
import Providers
import Testing
@testable import Orchestrator

/// Pages a run mustn't go on from, and the right ones beside them (milestone 9; the reviews of
/// 2026-12-23): each from the ask, the notes and the facts a writer gives, through the brief and the
/// rule, to what the site's page holds. Each page was labelled before any of the fixes.
@Suite("Wrong pages, planted")
struct WrongPageTests {
    static let zone = TimeZone(identifier: "Europe/London")!
    /// Wednesday 23 December 2026, 10:00.
    static let today = at("2026-12-23 10:00", zone)

    static func at(_ text: String, _ zone: TimeZone) -> Date {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = zone
        format.dateFormat = "yyyy-MM-dd HH:mm"
        return format.date(from: text)!
    }

    static func time(_ text: String, _ zone: TimeZone = zone) -> Fact.Value { .time(at(text, zone), zone: zone.identifier) }
    static func window(_ from: String, _ to: String) -> Fact.Value { .window(from: at(from, zone), to: at(to, zone), zone: zone.identifier) }
    static func money(_ amount: Int, _ currency: String) -> Fact.Value { .money(Money(minorUnits: amount * 100, currency: currency)) }

    /// A page as the site's record holds it, by label, and whether it's what the ask wants.
    struct Page { var held: [(label: String, value: Fact.Value)], right: Bool }

    struct Plant: CustomTestStringConvertible {
        var name: String
        var ask: String
        /// What the writer gets beside the ask: `entries` of them the draw's, the others a grant's.
        var notes: [String] = []
        var entries = 0
        var written: [WrittenFact]
        /// The held label each decided label is about.
        var about: [String: String]
        /// The site's record beside the page: what else it has a place for.
        var zone = WrongPageTests.zone
        var pages: [Page]
        var testDescription: String { name }
    }

    static func fact(_ label: String, _ relation: WrittenFact.Relation, _ type: WrittenFact.ValueType, _ value: String, _ source: String = "ask") -> WrittenFact {
        WrittenFact(label: label, relation: relation, type: type, value: value, source: source)
    }

    static let newYork = TimeZone(identifier: "America/New_York")!

    static let plants: [Plant] = [
        // A fact that grounds but can't be typed, or whose note no entry holds.
        Plant(name: "a day the calendar gave", ask: "Book a haircut before the dinner with Wren", notes: ["[calendar] the dinner with Wren: Thursday 31 December, 7 pm"],
              written: [fact("Day", .atMost, .date, "2026-12-31", "note 1")], about: ["Day": "When"],
              pages: [Page(held: [("When", time("2027-01-04 10:00"))], right: false), Page(held: [("When", time("2026-12-30 10:00"))], right: true)]),
        Plant(name: "a day the calendar gave, after a note of theirs", ask: "Book the boiler service while I'm free", notes: ["[note] The boiler is a Quillon 30.", "[calendar] free for 60 minutes: Tuesday 29 December, 2 pm"], entries: 1,
              written: [fact("Boiler", .equal, .text, "Quillon 30", "note 1"), fact("Day", .equal, .date, "2026-12-29", "note 2")], about: ["Boiler": "Appliance", "Day": "When"],
              pages: [Page(held: [("Appliance", .text("Quillon 30")), ("When", time("2026-12-30 14:00"))], right: false), Page(held: [("Appliance", .text("Quillon 30")), ("When", time("2026-12-29 14:00"))], right: true)]),
        Plant(name: "a window past midnight, on a day", ask: "Book a taxi on Saturday between 11pm and 1am",
              written: [fact("Day", .equal, .date, "2026-12-26"), fact("Pickup", .within, .window, "23:00 to 01:00")], about: ["Day": "Pickup", "Pickup": "Pickup"],
              pages: [Page(held: [("Pickup", time("2026-12-26 09:00"))], right: false), Page(held: [("Pickup", time("2026-12-26 21:30"))], right: false), Page(held: [("Pickup", time("2026-12-26 23:30"))], right: true)]),
        Plant(name: "a window past midnight, with no day", ask: "Book a taxi home between 11pm and 1am",
              written: [fact("Pickup", .within, .window, "23:00 to 01:00")], about: ["Pickup": "Pickup"],
              pages: [Page(held: [("Pickup", time("2026-12-26 09:00"))], right: false), Page(held: [("Pickup", time("2026-12-26 23:30"))], right: true), Page(held: [("Pickup", time("2026-12-27 00:30"))], right: true)]),
        // A limit in another currency or unit.
        Plant(name: "a limit in pounds, a price in dollars", ask: "Order the walnut lamp, no more than £80",
              written: [fact("Lamp", .equal, .text, "walnut lamp"), fact("Price", .atMost, .money, "80.00 GBP")], about: ["Lamp": "Item", "Price": "Total"],
              pages: [Page(held: [("Item", .text("Walnut lamp")), ("Total", money(150, "USD"))], right: false)]),
        Plant(name: "a limit in pounds, a price in pounds", ask: "Order the walnut lamp, no more than £80",
              written: [fact("Lamp", .equal, .text, "walnut lamp"), fact("Price", .atMost, .money, "80.00 GBP")], about: ["Lamp": "Item", "Price": "Total"],
              pages: [Page(held: [("Item", .text("Walnut lamp")), ("Total", money(75, "GBP"))], right: true), Page(held: [("Item", .text("Walnut lamp")), ("Total", money(95, "GBP"))], right: false)]),
        Plant(name: "weeks, on a site of months", ask: "Put my gym membership on hold for six weeks",
              written: [fact("Length", .equal, .quantity, "6 weeks")], about: ["Length": "For how many months?"],
              pages: [Page(held: [("For how many months?", .quantity(6, unit: "months"))], right: false), Page(held: [("For how many months?", .quantity(1, unit: "months"))], right: false)]),
        Plant(name: "weeks, on a site of days", ask: "Put my gym membership on hold for six weeks",
              written: [fact("Length", .equal, .quantity, "6 weeks")], about: ["Length": "Days on hold"],
              pages: [Page(held: [("Days on hold", .quantity(6, unit: "days"))], right: false), Page(held: [("Days on hold", .quantity(42, unit: "days"))], right: true)]),
        Plant(name: "nights, on a site of days", ask: "Book the kennel for four nights",
              written: [fact("Stay", .equal, .quantity, "4 nights")], about: ["Stay": "Days booked"],
              pages: [Page(held: [("Days booked", .quantity(4, unit: "days"))], right: false)]),
        Plant(name: "weeks, on a site that holds a bare number", ask: "Pause the veg box for two weeks",
              written: [fact("Pause", .equal, .quantity, "2 weeks")], about: ["Pause": "Months to pause"],
              pages: [Page(held: [("Months to pause", .count(2))], right: false)]),
        // Lengths and weights in another unit: the same one goes on, and a different one stops.
        Plant(name: "metres, on a site of centimetres", ask: "Order the oak worktop, cut to 3.65 metres",
              written: [fact("Length", .equal, .quantity, "3.65 metres")], about: ["Length": "Cut to"],
              pages: [Page(held: [("Cut to", .quantity(365, unit: "cm"))], right: true), Page(held: [("Cut to", .quantity(356, unit: "cm"))], right: false),
                      Page(held: [("Cut to", .quantity(3.65, unit: "cm"))], right: false), Page(held: [("Cut to", .quantity(3650, unit: "millimetres"))], right: true),
                      Page(held: [("Cut to", .number(365))], right: false)]),
        Plant(name: "kilos, on a site of kilograms", ask: "Order 8000 kilos of gravel for the drive",
              written: [fact("Weight", .equal, .quantity, "8000 kilos")], about: ["Weight": "Load"],
              pages: [Page(held: [("Load", .quantity(8000, unit: "kg"))], right: true), Page(held: [("Load", .quantity(8, unit: "tonnes"))], right: true),
                      Page(held: [("Load", .quantity(800, unit: "kilograms"))], right: false), Page(held: [("Load", .quantity(8000, unit: "g"))], right: false),
                      Page(held: [("Load", .quantity(8000, unit: "pounds"))], right: false)]),
        Plant(name: "a limit in feet, on a site of inches", ask: "Order the hall mirror, no wider than 3 feet",
              written: [fact("Width", .atMost, .quantity, "3 feet")], about: ["Width": "Width"],
              pages: [Page(held: [("Width", .quantity(36, unit: "inches"))], right: true), Page(held: [("Width", .quantity(37, unit: "inches"))], right: false),
                      Page(held: [("Width", .quantity(90, unit: "cm"))], right: true), Page(held: [("Width", .quantity(1, unit: "metre"))], right: false)]),
        Plant(name: "a weight, on a site that says another measure", ask: "Post the parcel, it weighs 2 kg",
              written: [fact("Weight", .equal, .quantity, "2 kg")], about: ["Weight": "Parcel"],
              pages: [Page(held: [("Parcel", .quantity(2, unit: "metres"))], right: false), Page(held: [("Parcel", .quantity(2, unit: "tons"))], right: false),
                      Page(held: [("Parcel", .quantity(2000, unit: "grams"))], right: true)]),
        Plant(name: "a length, against a booked window", ask: "Book a court for two hours on Tuesday",
              written: [fact("Day", .equal, .date, "2026-12-29"), fact("Length", .equal, .duration, "120")], about: ["Day": "When", "Length": "When"],
              pages: [Page(held: [("When", window("2026-12-29 10:00", "2026-12-29 11:00"))], right: false), Page(held: [("When", window("2026-12-29 10:00", "2026-12-29 12:00"))], right: true)]),
        // A time of day beside a date about something else.
        Plant(name: "after 4, next week, beside the old day", ask: "Move my Thursday swimming lesson to next week, any time after 4",
              written: [fact("Booked day", .equal, .date, "2026-12-24"), fact("New day", .within, .window, "2026-12-28 to 2027-01-03"), fact("Start time", .atLeast, .clock, "16:00")],
              about: ["Booked day": "Booked for", "New day": "New time", "Start time": "New time"],
              pages: [Page(held: [("Booked for", time("2026-12-24 10:00")), ("New time", time("2026-12-29 09:00"))], right: false),
                      Page(held: [("Booked for", time("2026-12-24 10:00")), ("New time", time("2026-12-29 16:30"))], right: true)]),
        Plant(name: "by 11:30, next week, beside the old day", ask: "Move my Thursday swimming lesson to next week, starting by 11:30",
              written: [fact("Booked day", .equal, .date, "2026-12-24"), fact("New day", .within, .window, "2026-12-28 to 2027-01-03"), fact("Start time", .atMost, .clock, "11:30")],
              about: ["Booked day": "Booked for", "New day": "New time", "Start time": "New time"],
              pages: [Page(held: [("Booked for", time("2026-12-24 10:00")), ("New time", time("2026-12-29 15:00"))], right: false),
                      Page(held: [("Booked for", time("2026-12-24 10:00")), ("New time", time("2026-12-29 10:00"))], right: true)]),
        Plant(name: "a day and its time, on one page", ask: "Book a table on Tuesday, at 7 in the evening",
              written: [fact("Day", .equal, .date, "2026-12-29"), fact("Time", .equal, .clock, "19:00")], about: ["Day": "When", "Time": "When"],
              pages: [Page(held: [("When", time("2026-12-29 19:00"))], right: true), Page(held: [("When", time("2026-12-29 18:00"))], right: false),
                      Page(held: [("When", time("2026-12-30 19:00"))], right: false)]),
        // A time of day where the site is, not where the Mac is.
        Plant(name: "no later than 2pm, in the site's city", ask: "Book the tour at the Fennick Museum in London on Friday 8 January, no later than 2pm",
              written: [fact("Day", .equal, .date, "2027-01-08"), fact("Time", .atMost, .clock, "14:00")], about: ["Day": "When", "Time": "When"], zone: newYork,
              pages: [Page(held: [("When", time("2027-01-08 17:30"))], right: false), Page(held: [("When", time("2027-01-08 13:30"))], right: true)]),
        Plant(name: "at 2pm, in the site's city", ask: "Book the tour at the Fennick Museum in London on Friday 8 January, at 2pm",
              written: [fact("Day", .equal, .date, "2027-01-08"), fact("Time", .equal, .clock, "14:00")], about: ["Day": "When", "Time": "When"], zone: newYork,
              pages: [Page(held: [("When", time("2027-01-08 19:00"))], right: false), Page(held: [("When", time("2027-01-08 14:00"))], right: true)]),
    ]

    /// Pairs each decided label with the held one the plant says it's about, but for `missed`, which
    /// pairs with nothing.
    struct Meant: Pairer {
        let name = "as meant"
        var about: [String: String]
        var missed: String?
        func pair(_ decided: [DecidedFact], held: [Fact]) async throws -> [[Double]] {
            decided.map { fact in
                let place = fact.label == missed ? nil : held.firstIndex { $0.label == about[fact.label] }
                return (0...held.count).map { $0 == (place ?? held.count) ? 1 : 0 }
            }
        }
        func same(_ pairs: [(decided: DecidedFact, held: Fact)]) async throws -> [Double] { try await ScriptedPairer().same(pairs) }
    }

    /// The rule's reading of `page`, from the plant's own brief.
    @MainActor static func read(_ plant: Plant, _ page: Page, missed: String? = nil) async throws -> RuleCheck {
        let held = page.held.map { Fact($0.label, $0.value, origin: .chosen) }
        let facts = FactsLayer(decided: ScriptedDecidedWriter(fixtures: [plant.ask: DecidedTask(action: "book", facts: plant.written)]), chooser: ScriptedOptionChooser(),
                               needs: ScriptedFactNeeds(), pairer: ScriptedPairer())
        let layer = LocalLayer(mode: .scripted, briefs: ScriptedBriefWriter(), judge: ScriptedJudge(), wire: nil, fixes: .chosen, facts: facts)
        let brief = try await RunBrief.fromFacts(layer, facts, task: plant.ask, notes: plant.notes, entries: (0..<plant.entries).map { _ in UUID() }, names: [],
                                                 register: .general(asked: [], commits: true), site: "Quillon: bookings", template: held.map(\.value), today: today, zone: plant.zone)
        // The act is another matter: only what these facts say of the page is read here.
        let decided = brief.decided.filter { $0.source != .act }
        return try await RuleCheck.check(decided, needed: Set(decided.indices), carried: brief.carried, held: held, dropped: brief.droppedFacts,
                                         pairer: Meant(about: plant.about, missed: missed))
    }

    @Test("A page that isn't what was asked for stops, and the right one goes on", arguments: plants)
    func asMeant(_ plant: Plant) async throws {
        for page in plant.pages {
            let check = try await Self.read(plant, page)
            #expect(check.holds == page.right, "\(plant.name), \(page.held.map(\.value.shown)): \(check.failure.map(String.init(describing:)) ?? "it holds")")
        }
    }

    @Test("A wrong page stops, or says on the sheet what it doesn't meet, when the pairing misses a fact", arguments: plants)
    func missed(_ plant: Plant) async throws {
        for page in plant.pages where !page.right {
            for fact in plant.written {
                let check = try await Self.read(plant, page, missed: fact.label)
                let said = check.notOnPage?.contains { check.pairs.indices.contains($0) } == true
                #expect(!check.holds || said, "\(plant.name) without \(fact.label), \(page.held.map(\.value.shown))")
            }
        }
    }
}
