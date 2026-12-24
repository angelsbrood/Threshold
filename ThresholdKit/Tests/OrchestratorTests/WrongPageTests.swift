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
