import Bench
import Facts
import Fields
import Foundation
import Local
import MockKit
import Outlined
import Testing
@testable import Orchestrator

/// Milestone 9 (the planner, 2026-12-23): two of a site's items with one name, a ferry on Monday and
/// on Friday or a film at two cinemas. The page says which it's about by the item's own facts, else
/// the run's pick does; the first of that name is never taken for it.
@Suite("Two items of one name")
@MainActor
struct SharedNameTests {
    static let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    static func ferries() throws -> ScenarioFile { try ScenarioFile.read(Data(contentsOf: root.appending(path: "Eval/scenarios/selkie-ferries-claims.json"))) }

    /// What the site's own record holds once `item` is chosen, and nothing entered yet.
    static func page(_ id: String, of file: ScenarioFile) throws -> [Fact] {
        file.site.offered(.item(try #require(file.site.item(id))), calendar: file.calendar)
    }

    /// Pairs by label, the site a run was routed to with the party it holds, and says a text is the same where the site's words on it, its name aside,
    /// hold the decided ones: what the local layer makes of a listing.
    final class ReadsTheListing: Pairer, @unchecked Sendable {
        var about: [[[String]]] = [], scores: [Double] = []
        let name = "listing"
        func pair(_ decided: [DecidedFact], held: [Fact]) async throws -> [[Double]] {
            let party = held.first { $0.value.type == .party }?.label
            return try await ScriptedPairer().pair(decided.map { fact in
                var fact = fact
                if fact.source == .routed, let party { fact.label = party }
                return fact
            }, held: held)
        }
        func same(_ pairs: [(decided: DecidedFact, held: Fact)]) async throws -> [Double] { pairs.map { _ in 0 } }
        func same(_ pairs: [(decided: DecidedFact, held: Fact)], about: [[String]]) async throws -> [Double] {
            self.about.append(about)
            return zip(pairs, about).map { pair, said in
                pair.decided.values.compactMap(\.words).contains { words in said.contains { $0.lowercased().contains(words.lowercased()) } } ? 0.9 : 0.1
            }
        }
        func named(_ decided: [DecidedFact], items: [String]) async throws -> [[Double]] { decided.map { _ in scores } }
    }

    @Test("Friday's page is read with Friday's listing and Monday's with Monday's; a page holding neither's day, with none")
    func theListingOnThePage() throws {
        let file = try Self.ferries(), site = file.site
        let monday = try Self.page("monday-0815", of: file), friday = try Self.page("friday-0730", of: file)
        #expect(monday[0] == friday[0] && monday[0].value.words == "Fleetmouth to Inchkeld", "one name")
        #expect(site.about(friday, calendar: file.calendar)[0].first == "Friday 4 December, 07:30. Foot passenger.")
        #expect(site.about(monday, calendar: file.calendar)[0].first == "Monday 7 December, 08:15. Car and driver, booked online.")
        #expect(site.about([friday[0]], calendar: file.calendar) == [[]], "nothing on it says which")
        // Friday's day at Monday's price is neither's.
        let neither = friday.map { fact in monday.first { $0.label == fact.label && $0.value.type == .money } ?? fact }
        #expect(neither != friday && site.about(neither, calendar: file.calendar)[0].isEmpty)
        #expect(site.about(neither, calendar: file.calendar, picked: ["friday-0730"])[0].isEmpty, "a pick the page doesn't hold isn't on it")
        // The pick doesn't outweigh the page.
        #expect(site.about(friday, calendar: file.calendar, picked: ["monday-0815"])[0].first == "Friday 4 December, 07:30. Foot passenger.")
    }

    @Test("Two whose facts on the page are the same are told apart by the run's pick, and by nothing else")
    func thePickSaysWhich() throws {
        var file = try Self.ferries()
        file.site.commitment.removeAll { $0.from == "item.fact:sailing" || $0.from == "item.price" }
        let page = try Self.page("friday-0730", of: file)
        #expect(try page == Self.page("monday-0815", of: file))
        #expect(file.site.about(page, calendar: file.calendar)[0].isEmpty)
        #expect(file.site.about(page, calendar: file.calendar, picked: ["friday-0730"])[0].first == "Friday 4 December, 07:30. Foot passenger.")
        #expect(file.site.about(page, calendar: file.calendar, picked: ["monday-0815", "friday-0730"])[0].isEmpty, "both picked is no answer")
    }

    @Test("A basket's two showings of one film are each read in their own line")
    func eachLineItsOwn() throws {
        let (site, _) = try RunShowtimesTests.scenario()
        let calendar = KitCalendar(today: RunShowtimesTests.today, timeZone: .current)
        let shown = ["quarry-lantern-2100", "harbour-lantern-1840"].compactMap(site.item)
        try #require(shown.count == 2 && shown[0].name == shown[1].name)
        let held = shown.enumerated().flatMap { index, item in
            site.offered(.item(item), calendar: calendar).map { Fact($0.label, $0.value, origin: $0.origin, group: index + 1) }
        }
        let named = held.indices.filter { held[$0].label == "Item" }
        #expect(named.map { site.item(namedAt: $0, in: held, calendar: calendar)?.id } == shown.map(\.id))
        #expect(named.map { site.about(held, calendar: calendar)[$0].contains("Cinema: Ostlemere Quarry Hill") } == [true, false])
        // One's cinema with the other's time, each fact on the page but in no one line: neither's.
        let label = "Starts"
        let mixed = held.map { fact in fact.label == label ? Fact(label, held.first { $0.label == label && $0.group != fact.group }!.value, origin: fact.origin, group: fact.group) : fact }
        #expect(named.allSatisfy { site.item(namedAt: $0, in: mixed, calendar: calendar) == nil })
    }

    @Test("What the person ruled out is judged against the sailing on the page: \"not the car and driver one\" lets Friday's go on and stops Monday's, and \"not the foot passenger one\" the other way round")
    func whatWasRuledOut() async throws {
        let file = try Self.ferries(), site = file.site
        for (words, stopped) in [("car and driver", "monday-0815"), ("foot passenger", "friday-0730")] {
            let ruledOut = DecidedFact("Form", .noneOf, [.text(words)], source: .ask), whom = DecidedFact("To", .equal, [.party("Selkie Ferries")], source: .ask)
            for id in ["monday-0815", "friday-0730"] {
                let held = try Self.page(id, of: file) + [Fact("To", .party("Selkie Ferries"), origin: .chosen)]
                let check = try await RuleCheck.check([ruledOut, whom], needed: [0, 1], held: held, offerings: site.offerings(in: held), items: site.itemNames,
                                                      about: site.about(held, calendar: file.calendar), pairer: ReadsTheListing())
                #expect(check.pairs[0].held == 0 && check.holds == (id != stopped), "\(words), \(id): \(String(describing: check.failure))")
            }
        }
    }

    @Test("The choice sees names alone, so what it gives two of one name counts as that name's, whichever it leans to; none as likely as both together is still none")
    func oneNameOneAnswer() async throws {
        let file = try Self.ferries(), site = file.site
        let asked = DecidedFact("Form", .equal, [.text("the ferry to Inchkeld")], source: .ask), pairer = ReadsTheListing()
        for (scores, names) in [([0.20, 0.02, 0.55, 0.23], true), ([0.55, 0.02, 0.20, 0.23], true), ([0.30, 0.02, 0.29, 0.39], true),
                                ([0.02, 0.90, 0.03, 0.05], false), ([0.24, 0.02, 0.23, 0.51], false)] {
            pairer.scores = scores
            for id in ["monday-0815", "friday-0730"] {
                let held = try Self.page(id, of: file)
                let check = try await RuleCheck.check([asked], needed: [0], held: held, offerings: site.offerings(in: held), items: site.itemNames, pairer: pairer)
                #expect((check.pairs[0].stands && !check.pairs[0].namesNoItem) == names, "\(scores), \(id)")
                // Recorded before, or read again, it's the same.
                var recorded = check
                recorded.pairs[0].named = scores
                #expect(RuleCheck.rescored(recorded, decided: [asked], held: held, items: site.itemNames) == check)
                #expect(RuleCheck.rescored(check, decided: [asked], held: held, items: site.itemNames) == check)
            }
        }
        // The day is still its own fact: Friday decided, Monday's page stops.
        pairer.scores = [0.55, 0.02, 0.20, 0.23]
        let day = DecidedFact("Sailing", .equal, [.date(CalendarDay(year: 2026, month: 12, day: 4)!)], source: .ask)
        for (id, holds) in [("friday-0730", true), ("monday-0815", false)] {
            let held = try Self.page(id, of: file)
            let check = try await RuleCheck.check([asked, day], needed: [0, 1], held: held, offerings: site.offerings(in: held), items: site.itemNames, pairer: pairer)
            #expect(check.holds == holds, "\(id): \(String(describing: check.failure))")
        }
        // Names all different are read as they were.
        pairer.scores = [0.3, 0.3, 0.1, 0.3]
        let shows = ActAndOfferingTests.shows
        let show = try await RuleCheck.check([DecidedFact("Item", .equal, [.text("the show")], source: .ask)], needed: [0], held: ActAndOfferingTests.seats(shows[0]), offerings: [0],
                                             items: shows, pairer: pairer)
        #expect(show.pairs[0].named == pairer.scores)
    }

    @Test("A pick of Friday's sailing is Friday's on the page: on Monday's, the item chosen has no pick behind it and the run stops")
    func thePickOnThePage() async throws {
        // A record that says nothing of the day, for the two alike on the page.
        let file = try Self.ferries()
        var dayless = file
        dayless.site.commitment.removeAll { $0.from == "item.fact:sailing" || $0.from == "item.price" }
        let folder = FileManager.default.temporaryDirectory.appending(path: "SharedNameTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let site = try KitInProcess.start(spec: file.site, log: folder.appending(path: "ferries.jsonl"), options: KitSite.Options(today: file.calendar.today, timeZone: file.calendar.timeZone)).site
        let alike = try KitInProcess.start(spec: dayless.site, log: folder.appending(path: "alike.jsonl"), options: KitSite.Options(today: file.calendar.today, timeZone: file.calendar.timeZone)).site
        let spec = site.spec, items = spec.items
        try #require(items.map(\.id) == ["monday-0815", "wednesday-1740", "friday-0730"])
        let choice = OutlineHandlers.Choice(kind: .choice, options: items.map(\.name), whens: [nil, nil, nil], heading: "Your bookings", targets: items.map { spec.path(.item, item: $0.id) })
        let asked = DecidedFact("What went wrong?", .equal, [.option("Delayed over an hour")], source: .ask)
        func picked(_ index: Int, byPerson: Bool = false) async throws -> RunShowtimes {
            let made = RunShowtimes(chooser: ScriptedPhoneChooser(picks: byPerson ? [items[index].id] : [], now: file.calendar.today), site: site, task: "")
            _ = try await made.wrapping { _ in byPerson ? nil : OutlineHandlers.Pick(index: index, by: .localLayer, source: .ask) }(choice)
            return made
        }
        for byPerson in [false, true] {
            let friday = try await picked(2, byPerson: byPerson)
            #expect(RunRule.about(try Self.page("friday-0730", of: dayless), on: alike, showtimes: friday)[0].first == "Friday 4 December, 07:30. Foot passenger.")
            var rule = RunRule(decided: [asked], needed: [0], pairer: ScriptedPairer(), site: spec)
            rule.readPicks(from: friday, site: spec)
            for id in ["friday-0730", "monday-0815"] {
                let held = try Self.page(id, of: file) + [Fact("What went wrong?", .option("Delayed over an hour"), origin: .entered)]
                let picks = rule.picks(held)
                #expect(picks == (id == "friday-0730" ? [RuleCheck.Pick(item: items[2].name, source: byPerson ? .person : .ask)] : []))
                let check = try await RuleCheck.check([asked], needed: [0], held: held, offerings: spec.offerings(in: held), items: spec.itemNames, picks: picks, pairer: ScriptedPairer())
                #expect(check.failure == (id == "friday-0730" ? nil : .offering(label: "Form")))
            }
        }
        // A name of its own needs nothing of the page: the rule reads it by the name, as before.
        #expect(RunRule.picks(from: try await picked(1), site: spec, held: []) == [RuleCheck.Pick(item: items[1].name, source: .ask)])
        #expect(RunRule.about(try Self.page("friday-0730", of: dayless), on: alike, showtimes: nil)[0].isEmpty)
    }

    @Test("Every committed site's items of a name of their own are read as they were, whatever else the page holds; the three sites that repeat one are the ferries' two and the cinemas'")
    func everyOtherSite() throws {
        struct File: Decodable { var site: KitSpec }
        var sites = 0, repeating: Set<String> = []
        for folder in ["scenarios", "dev/checkout/scenarios", "outlined", "originals", "examples"] {
            for url in try FileManager.default.contentsOfDirectory(at: Self.root.appending(path: "Eval/\(folder)"), includingPropertiesForKeys: nil) where url.pathExtension == "json" {
                guard let site = try? JSONDecoder().decode(File.self, from: Data(contentsOf: url)).site else { continue }
                sites += 1
                let calendar = KitCalendar(today: RunShowtimesTests.today, timeZone: .gmt)
                let labels = site.commitment.filter { ["item.name", "line.name"].contains($0.from) }.compactMap(\.label)
                for item in site.items {
                    if site.sharesName(item) { repeating.insert(site.host); continue }
                    for label in labels {
                        let held = [Fact(label, .text(item.name), origin: .chosen)]
                        let stated = (item.facts ?? []).compactMap { fact in if case .held(let value) = fact.value { fact.label + ": " + value.shown } else { nil } }
                        #expect(site.about(held, calendar: calendar) == [[item.summary, item.address.map { "Address: " + $0 } ?? ""].filter { !$0.isEmpty } + stated], "\(site.host)")
                    }
                }
            }
        }
        #expect(sites > 300 && repeating.count == 3, "\(sites) sites, \(repeating)")
    }
}
