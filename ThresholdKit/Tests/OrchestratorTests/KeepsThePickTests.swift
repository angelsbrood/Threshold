import Bench
import CommitmentSamples
import Fields
import Foundation
import Link
import Local
@testable import MockKit
import Outline
import Outlined
import Testing
@testable import Orchestrator

/// Milestone 9, C3 (the planner, 2026-12-22): an ask that keeps the pick for the person. The site's
/// items go to the phone however the page lays them out, code still rules options out, the local
/// layer picks nothing, the first answer holds for the run, and the commitment must hold the item
/// picked. A development site of three rooms, each a card with a link of its own, is the page.
@MainActor
struct KeepsThePickTests {
    static let today = RunShowtimesTests.today

    static func rooms() throws -> (site: KitSite, folder: URL) {
        let file = try RunOfferedTests.clinic("merriwade-rooms")
        let folder = FileManager.default.temporaryDirectory.appending(path: "KeepsThePick-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return (try KitInProcess.start(spec: file.site, log: folder.appending(path: "kit.jsonl"), options: KitSite.Options(today: today)).site, folder)
    }

    /// The site's home page: its menu, then each item as a card's link, in no list.
    static func listing(_ spec: KitSpec, path: String = "/", _ items: [KitItem]? = nil) -> PageRead {
        let links = [("Home", "/"), ("Search", "/search")] + (items ?? spec.items).map { ($0.name, spec.path(.item, item: $0.id)) }
        return PageRead(origin: "http://\(spec.host)", path: path, elements: links.map {
            PageElement(kind: .link, text: $0.0, structure: PageStructure(target: $0.1))
        })
    }

    final class Picks: Chooser {
        var picks: [ChoiceOption.ID]
        var asked: [[ChoiceOption]] = []
        var dropped: Int { 0 }
        init(_ picks: [ChoiceOption.ID]) { self.picks = picks }
        func choose(_ options: [ChoiceOption], task: String) async throws -> ChoiceOption.ID? {
            asked.append(options)
            return picks.isEmpty ? nil : picks.removeFirst()
        }
    }

    static func handlers(_ made: RunShowtimes, keeps: Bool = true, offered: (@MainActor (OutlineHandlers.Choice) async throws -> OutlineHandlers.Offered)? = nil,
                         pick: (@MainActor (OutlineHandlers.Choice) async throws -> OutlineHandlers.Pick?)? = nil) throws -> OutlineHandlers {
        var deciders = OutlineHandlers.Deciders(pick: made.wrapping(pick))
        deciders.offered = offered ?? { _ in .unchecked }
        if keeps { deciders.listing = { made.listing($0) } }
        return OutlineHandlers(list: try WordList(id: .probe, text: "home\nsearch\n"), signInOrigin: nil, deciders: deciders)
    }

    @Test("The site's items are one choice for the phone, each row with its price and what the site says of it; the menu's links stay the agent's, and with the pick not kept nobody is asked")
    func listingGoesToThePhone() async throws {
        let (site, folder) = try Self.rooms()
        defer { try? FileManager.default.removeItem(at: folder) }
        let spec = site.spec, page = Self.listing(spec)
        try #require(spec.items.count == 3)
        let phone = Picks([spec.items[1].id])
        let made = RunShowtimes(chooser: phone, site: site, task: "", keepsThePick: true)
        let marked = try await Self.handlers(made).run(on: page, site: RunOfferedTests.StillSite(page))
        #expect(marked.elements.map(\.handled) == [nil, nil, .handledElsewhere, .chosenByYou, .handledElsewhere])
        #expect(phone.asked.map { $0.map(\.id) } == [spec.items.map(\.id)] && made.pickedItems.map(\.id) == [spec.items[1].id])
        for (row, item) in zip(try #require(phone.asked.first), spec.items) {
            let service = try #require(item.services?.first)
            #expect(row.name == item.name && row.priceCents == service.priceMinor && row.facts.count == 2 + (item.facts ?? []).count && row.facts.count > 2)
        }
        // Mutation: the ask doesn't keep the pick, and the page is left as it was.
        let other = Picks([spec.items[1].id])
        let not = RunShowtimes(chooser: other, site: site, task: "")
        let left = try await Self.handlers(not, keeps: false).run(on: page, site: RunOfferedTests.StillSite(page))
        #expect(left.elements.allSatisfy { $0.handled == nil } && other.asked.isEmpty)
    }

    @Test("Code still rules items out: those left are asked about, one alone too, and with none left the run stops")
    func codeRulesOut() async throws {
        let (site, folder) = try Self.rooms()
        defer { try? FileManager.default.removeItem(at: folder) }
        let spec = site.spec, page = Self.listing(spec)
        for (verdict, rows) in [(OutlineHandlers.Offered.several([0, 2]), [0, 2]), (.narrowed([1, 2]), [1, 2]), (.one(2), [2])] {
            let phone = Picks([spec.items[2].id])
            let made = RunShowtimes(chooser: phone, site: site, task: "", keepsThePick: true)
            let marked = try await Self.handlers(made, offered: { _ in verdict }).run(on: page, site: RunOfferedTests.StillSite(page))
            #expect(phone.asked.map { $0.map(\.id) } == [rows.map { spec.items[$0].id }], "\(verdict)")
            #expect(marked.elements.map(\.handled) == [nil, nil, .handledElsewhere, .handledElsewhere, .chosenByYou], "\(verdict)")
        }
        let phone = Picks([spec.items[2].id])
        let made = RunShowtimes(chooser: phone, site: site, task: "", keepsThePick: true)
        await #expect(throws: OutlineHandlers.Stop.self) {
            try await Self.handlers(made, offered: { _ in .none("Price ≤") }).run(on: page, site: RunOfferedTests.StillSite(page))
        }
        #expect(phone.asked.isEmpty)
        // The person turns the choice down: nothing is picked in their place.
        let declined = RunShowtimes(chooser: Picks([]), site: site, task: "", keepsThePick: true)
        await #expect(throws: OutlineHandlers.Stop.self) { try await Self.handlers(declined).run(on: page, site: RunOfferedTests.StillSite(page)) }
        #expect(declined.pickedItems.isEmpty)
    }

    @Test("The first answer holds: a second listing marks the same item and asks nobody, and one without it marks none; a page's one item is asked about before a pick, and the way back to it isn't")
    func askedOnce() async throws {
        let (site, folder) = try Self.rooms()
        defer { try? FileManager.default.removeItem(at: folder) }
        let spec = site.spec
        let phone = Picks([spec.items[1].id, spec.items[0].id])
        let made = RunShowtimes(chooser: phone, site: site, task: "", keepsThePick: true)
        let handlers = try Self.handlers(made)
        func marks(_ page: PageRead) async throws -> [PageElement.Handling?] {
            Array(try await handlers.run(on: page, site: RunOfferedTests.StillSite(page)).elements.map(\.handled).dropFirst(2))
        }
        #expect(try await marks(Self.listing(spec)) == [.handledElsewhere, .chosenByYou, .handledElsewhere])
        #expect(try await marks(Self.listing(spec, path: "/search", spec.items.reversed().dropLast())) == [.handledElsewhere, .chosenByYou])
        #expect(try await marks(Self.listing(spec, path: "/more", [spec.items[0], spec.items[2]])) == [.handledElsewhere, .handledElsewhere])
        #expect(try await marks(Self.listing(spec, path: "/results", [spec.items[2]])) == [.handledElsewhere])
        // On the picked item's own page, then its times: the link back is the agent's.
        let own = spec.path(.item, item: spec.items[1].id)
        _ = try await marks(Self.listing(spec, path: own, []))
        #expect(try await marks(Self.listing(spec, path: "/times", [spec.items[1]])) == [nil])
        #expect(phone.asked.count == 1)
        // One item alone, before any pick: one row.
        let alone = Picks([spec.items[2].id])
        let first = RunShowtimes(chooser: alone, site: site, task: "", keepsThePick: true)
        let results = Self.listing(spec, path: "/results", [spec.items[2]])
        #expect(try await Self.handlers(first).run(on: results, site: RunOfferedTests.StillSite(results)).elements.last?.handled == .chosenByYou)
        #expect(alone.asked.map { $0.map(\.id) } == [[spec.items[2].id]])
    }

    @Test("Where the pick is kept a group the agent can read is the person's: a control's options, never a menu's links; an optional control nothing decided keeps the site's setting")
    func readableGroups() async throws {
        let (site, folder) = try Self.rooms()
        defer { try? FileManager.default.removeItem(at: folder) }
        let menu = ["Home", "Search"].map { PageElement(kind: .link, text: $0, structure: PageStructure(group: 0, target: "/\($0)")) }
        func radios(required: Bool) -> [PageElement] {
            ["Home", "Search"].map { PageElement(kind: .option, text: $0, value: .selected(false), structure: PageStructure(control: "radio", required: required, group: 1, legend: "Which?")) }
        }
        for (required, asked) in [(true, 1), (false, 0)] {
            let page = PageRead(origin: "http://\(site.spec.host)", path: "/form", elements: menu + radios(required: required))
            let phone = Picks(["page=1"])
            let made = RunShowtimes(chooser: phone, site: site, task: "", keepsThePick: true)
            let marked = try await Self.handlers(made).run(on: page, site: RunOfferedTests.StillSite(page))
            #expect(phone.asked.count == asked && marked.elements[0].handled == nil && marked.elements[1].handled == nil)
            // Mutation: not kept, and the radios are the agent's too.
            let not = Picks(["page=1"])
            let left = try await Self.handlers(RunShowtimes(chooser: not, site: site, task: ""), keeps: false).run(on: page, site: RunOfferedTests.StillSite(page))
            #expect(not.asked.isEmpty && left.elements.allSatisfy { $0.handled == nil })
        }
    }

    @Test("The one count the person decided is code's to pick; two, a bound, or none is asked, in the page's words")
    func counts() async throws {
        let (site, folder) = try Self.rooms()
        defer { try? FileManager.default.removeItem(at: folder) }
        let choice = OutlineHandlers.Choice(kind: .count, options: ["1", "2", "3"], whens: [nil, nil, nil], heading: "How many")
        func count(_ relation: DecidedFact.Relation, _ count: Int) -> DecidedFact { DecidedFact("Guests", relation, values: [.held(.count(count))], source: .ask) }
        #expect(RunShowtimes.byCode(choice, decided: [count(.equal, 2)]) == OutlineHandlers.Pick(index: 1, by: .code, rule: .holds))
        for decided in [[], [count(.atMost, 2)], [count(.equal, 2), count(.equal, 3)], [count(.equal, 9)]] { #expect(RunShowtimes.byCode(choice, decided: decided) == nil) }
        let phone = Picks(["page=2"])
        let made = RunShowtimes(chooser: phone, site: site, task: "", keepsThePick: true)
        #expect(try await made.wrapping(nil)(choice) == OutlineHandlers.Pick(index: 2, by: .person) && phone.asked.first?.count == 3)
        // Mutation: the pick not kept, a count is never the phone's.
        #expect(try await RunShowtimes(chooser: Picks(["page=2"]), site: site, task: "").wrapping(nil)(choice) == nil)
    }

    @Test("A cinema where the pick is kept asks about the showing, then the ticket: every answer that crossed the frame is the run's own record of a pick, not the last alone")
    func everyAnswerCrossed() async throws {
        let (served, folder) = try RunShowtimesTests.served()
        defer { try? FileManager.default.removeItem(at: folder) }
        let phone = ScriptedPhoneChooser(pick: RunShowtimesTests.picked, now: Self.today)
        let made = RunShowtimes(chooser: phone, site: served.site, task: "", keepsThePick: true)
        #expect(!made.crossed(phone.answers), "nothing asked, nothing crossed")
        let pick = made.wrapping(nil)
        let shown = try await pick(RunShowtimesTests.choice(served.site.spec))
        #expect(shown?.by == .person && made.crossed(phone.answers))
        let ticket = OutlineHandlers.Choice(kind: .choice, options: ["One kind", "Another"], whens: [nil, nil], heading: "Ticket")
        #expect(try await pick(ticket) == OutlineHandlers.Pick(index: 0, by: .person))
        #expect(phone.answers.count == 2 && made.crossed(phone.answers))
        #expect(phone.sent?.pick != made.pick, "the last answer is the ticket's: comparing it alone with the showing would fail")
        // Mutations: an answer missing, one too many, one that isn't the pick recorded, or out of order.
        let other = LinkWire.ChoiceAnswer(request: UUID(), pick: "another")
        for answers in [[phone.answers[0]], phone.answers + [other], [phone.answers[0], other], phone.answers.reversed()] { #expect(!made.crossed(answers)) }
    }

    @Test("At the signal the commitment must hold the item picked: over the development sites, the picked item's own record holds it and no other item's does")
    func signalHoldsThePick() async throws {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appending(path: "Eval")
        let files = try ["scenarios", "originals", "outlined"].flatMap { try ScenarioFolder.load(root.appending(path: $0)) }
        var sites = 0, silent: [String] = []
        for file in files where file.site.items.count > 1 && !file.site.commitment.isEmpty {
            let spec = file.site
            let folder = FileManager.default.temporaryDirectory.appending(path: "KeepsThePick-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let site = try KitInProcess.start(spec: spec, log: folder.appending(path: "kit.jsonl"), options: KitSite.Options(today: Self.today)).site
            func held(_ item: KitItem) -> [Fact] {
                var chosen = KitRecordFacts.Chosen()
                (chosen.item, chosen.lines, chosen.service) = (item, [(item, item.option?.values.first, 1)], item.services?.first)
                return KitRecordFacts(spec: spec, calendar: site.calendar).facts(chosen)
            }
            guard !spec.offered(.item(spec.items[0]), calendar: site.calendar).isEmpty else { silent.append(spec.host); continue }
            sites += 1
            let made = RunShowtimes(chooser: Picks([spec.items[0].id]), site: site, task: "", keepsThePick: true)
            #expect(made.holdsPicks(held(spec.items[1])), "nothing picked on the phone, nothing to hold: \(spec.host)")
            let targets = spec.items.map { spec.path(.item, item: $0.id) }
            guard targets.count <= LinkWire.ChoiceAsk.most else { continue }
            _ = try await made.wrapping(nil)(OutlineHandlers.Choice(kind: .choice, options: spec.items.map(\.name), whens: spec.items.map { _ in nil }, heading: "", targets: targets))
            #expect(made.holdsPicks(held(spec.items[0])), "\(spec.host)")
            for other in spec.items.dropFirst() where other.name != spec.items[0].name { #expect(!made.holdsPicks(held(other)), "\(spec.host): \(other.id)") }
            #expect(!made.holdsPicks([]))
        }
        #expect(sites > 100, "\(sites) sites; \(silent.count) whose record takes nothing from an item: \(silent.prefix(8))")
        #expect(silent.isEmpty, "\(silent.count): \(silent.prefix(12))")
    }
}

extension RunJudgmentTests {
    @Test("At the signal, the item picked on the phone is checked by code whatever judged the page: with no rule, or with one an ask that names two items satisfies by either, another item stops the run")
    func theItemPickedAtTheSignal() async throws {
        let out = try folder()
        let frames = try frames(out)
        let (site, folder) = try KeepsThePickTests.rooms()
        defer { try? FileManager.default.removeItem(at: folder) }
        let spec = site.spec
        let made = RunShowtimes(chooser: KeepsThePickTests.Picks([spec.items[1].id]), site: site, task: "", keepsThePick: true)
        _ = try await made.wrapping(nil)(OutlineHandlers.Choice(kind: .choice, options: spec.items.map(\.name), whens: spec.items.map { _ in nil }, heading: "",
                                                                targets: spec.items.map { spec.path(.item, item: $0.id) }))
        try #require(made.pickedItems.map(\.id) == [spec.items[1].id])
        let stopped = RunJudgment.Decision.stop(Judged(point: .checkoutSignal, verdict: .notYet, reason: .ruleDidNotHold, failed: RunJudgment.pickedItem))
        // The ask names two of the rooms: the rule takes either.
        let own = { (place: Int) in spec.offered(.item(spec.items[place]), calendar: site.calendar) }
        let label = try #require(own(0).first?.label)
        // With no rule the count is checked too, so the page is a booking of one.
        let booked = Commitment.booking("A room", when: DateInterval(start: KeepsThePickTests.today, duration: 3600))
        let either = DecidedFact(label, .oneOf, values: try [0, 1].map { place in .held(try #require(own(place).first { $0.label == label }).value) }, source: .ask)
        for ruled in [false, true] {
            for (place, expected) in [(1, RunJudgment.Decision.goOn), (0, stopped)] {
                let signal = Self.threshold(ruled ? Commitment(facts: own(place)) : Commitment(facts: booked.facts + own(place)))
                func decide(_ holds: (@MainActor ([Fact]) -> Bool)?) async throws -> RunJudgment.Decision {
                    let judging = try makeJudgment(Fixed(Self.judgment(.ready)), brief: Brief(text: Self.fixture.text, count: 1), in: out)
                    if ruled { judging.rule = RunRule(decided: [either], needed: [0], pairer: ScriptedPairer()) }
                    judging.holdsPicks = holds
                    return await judging.atSignal(report(out), screen: Still(Self.png()), frames: frames, step: 5, signal: signal, settle: .zero)
                }
                #expect(try await decide { made.holdsPicks($0) } == expected, "ruled \(ruled), item \(place)")
                // Mutation: without the check, the other item goes on.
                #expect(try await decide(nil) == .goOn, "ruled \(ruled), item \(place)")
            }
        }
    }
}
