import Bench
import CommitmentSamples
import Fields
import Foundation
import Grants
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

    @Test("The site's items are one choice for the phone, each row with its one service, that service's length and price, and what the site says of it; the menu's links stay the agent's, and with the pick not kept nobody is asked")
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
            #expect(row.name == item.name && row.priceCents == service.priceMinor && row.facts.count == 4 + (item.facts ?? []).count && row.facts.count > 4)
            #expect(row.facts[1] == Fact("Service", .text(service.name), origin: .site)
                    && row.facts[2] == Fact("Length", .quantity(Decimal(service.minutes), unit: "minutes"), origin: .site))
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
        // The picked item alone, on a page with no times: the way back to it is the agent's.
        #expect(try await marks(Self.listing(spec, path: "/details", [spec.items[1]])) == [nil])
        #expect(phone.asked.count == 1)
        // One item alone, before any pick: one row.
        let alone = Picks([spec.items[2].id])
        let first = RunShowtimes(chooser: alone, site: site, task: "", keepsThePick: true)
        let results = Self.listing(spec, path: "/results", [spec.items[2]])
        let asking = try Self.handlers(first)
        // Marked as theirs there, and again when the page is opened again; on another page it's the way back.
        for _ in 0..<2 { #expect(try await asking.run(on: results, site: RunOfferedTests.StillSite(results)).elements.last?.handled == .chosenByYou) }
        let elsewhere = Self.listing(spec, path: "/details", [spec.items[2]])
        #expect(try await asking.run(on: elsewhere, site: RunOfferedTests.StillSite(elsewhere)).elements.last?.handled == nil)
        #expect(alone.asked.map { $0.map(\.id) } == [[spec.items[2].id]])
    }

    @Test("Times the calendar has taken, or in the hours to avoid, are never offered; with none left the run stops; an item's choice is as it was")
    func timesTheCalendarTook() async throws {
        let (site, folder) = try Self.rooms()
        defer { try? FileManager.default.removeItem(at: folder) }
        let times = try ["d1-0930", "d1-1100", "d2-1500"].map { try #require(KitCalendar.Time(id: $0)) }
        let choice = Self.choice(times.map { .time($0) }, spec: site.spec, site: site)
        let starts = times.map { site.calendar.start($0) }
        func picks(free: [DateInterval]?, avoid: HourRange? = nil) async throws -> (index: Int?, rows: [Int]) {
            let made = RunShowtimes(chooser: First(), site: site, task: "", keepsThePick: true)
            return (try await made.keeping(free: free, avoid: avoid, made.wrapping(nil))(choice)?.index, made.others.map(\.count))
        }
        #expect(try await picks(free: nil) == (0, [3]))
        let later = [DateInterval(start: starts[1], duration: 7200), DateInterval(start: starts[2], duration: 7200)]
        #expect(try await picks(free: later) == (1, [2]), "the first is taken: two are offered, and the pick is the page's second")
        #expect(try await picks(free: [later[1]]) == (2, [1]))
        await #expect(throws: OutlineHandlers.Stop.self) { try await picks(free: []) }
        // The run's own pick, where it isn't kept, is the earliest of the same.
        #expect(OutlineSlots.pick(choice.whens, free: later, avoid: nil, timeZone: site.calendar.timeZone) == 1)
        let made = RunShowtimes(chooser: First(), site: site, task: "", keepsThePick: true)
        let items = Self.choice(site.spec.items.map { .item($0) }, spec: site.spec, site: site)
        #expect(try await made.keeping(free: [], avoid: nil, made.wrapping(nil))(items)?.index == 0)
    }

    @Test("A clinic's doctors, each a link to their own times, are the site's items: asked once, and on the times page the lone link back to the doctor is the agent's, whoever picked them")
    func linksToTheirTimes() async throws {
        let file = try #require(try ScenarioFolder.load(Self.evals.appending(path: "outlined")).first { $0.site.host.hasPrefix("ferrowyn") })
        let folder = FileManager.default.temporaryDirectory.appending(path: "KeepsThePick-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let site = try KitInProcess.start(spec: file.site, log: folder.appending(path: "kit.jsonl"), options: KitSite.Options(today: Self.today)).site
        let spec = site.spec, service = try #require(spec.items[0].services?.first), other = try #require(spec.items[1].services?.first)
        func link(_ text: String, _ target: String, group: Int? = nil, when: String? = nil) -> PageElement {
            PageElement(kind: .link, text: text, structure: PageStructure(group: group, when: when, target: target))
        }
        let doctors = PageRead(origin: "http://\(spec.host)", path: "/doctors", elements: [
            link(spec.items[0].name, spec.path(.slots, item: spec.items[0].id, service: service.id), group: 0),
            link(spec.items[1].name, spec.path(.slots, item: spec.items[1].id, service: other.id), group: 0),
        ])
        let times = try ["d1-0930", "d2-1500"].map { try #require(KitCalendar.Time(id: $0)) }
        let slots = PageRead(origin: "http://\(spec.host)", path: "/times", elements: [link(spec.items[1].name, spec.path(.item, item: spec.items[1].id))] + times.map {
            link("A time", spec.path(.slot, item: spec.items[1].id, service: other.id, time: site.calendar.id($0)), group: 1, when: site.calendar.stated($0))
        })
        let phone = Places([1, 0])
        let made = RunShowtimes(chooser: phone, site: site, task: "", keepsThePick: true)
        let handlers = try Self.handlers(made)
        #expect(!made.holdsPicks([]), "nobody was asked about an item yet")
        #expect(try await handlers.run(on: doctors, site: RunOfferedTests.StillSite(doctors)).elements.map(\.handled) == [.handledElsewhere, .chosenByYou])
        #expect(made.pickedItems.map(\.id) == [spec.items[1].id] && made.inSiteWords == 0 && made.others.map { $0.map(\.id) } == [spec.items.prefix(2).map(\.id)])
        #expect(try await handlers.run(on: slots, site: RunOfferedTests.StillSite(slots)).elements.map(\.handled) == [nil, .chosenByYou, .handledElsewhere])
        #expect(phone.places.isEmpty && made.others.count == 2)
        // The doctor chosen by code, so never picked: the link back still asks nobody, and the signal stops.
        let coded = RunShowtimes(chooser: Places([0]), site: site, task: "", keepsThePick: true)
        #expect(try await Self.handlers(coded).run(on: slots, site: RunOfferedTests.StillSite(slots)).elements.map(\.handled) == [nil, .chosenByYou, .handledElsewhere])
        #expect(coded.others.count == 1 && coded.pickedItems.isEmpty && !coded.holdsPicks(spec.offered(.time(times[0]), calendar: site.calendar)))
        // Another item, alone on a page with no times, once one is picked: no link to follow.
        let results = PageRead(origin: "http://\(spec.host)", path: "/results", elements: [link(spec.items[0].name, spec.path(.item, item: spec.items[0].id))])
        #expect(try await handlers.run(on: results, site: RunOfferedTests.StillSite(results)).elements.map(\.handled) == [.handledElsewhere])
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
            // A run that decided no facts has no check of the options, and the radios are the
            // person's all the same; with no phone to ask, a required one stops the run.
            let unchecked = Picks(["page=1"]), plain = RunShowtimes(chooser: unchecked, site: site, task: "", keepsThePick: true)
            var deciders = OutlineHandlers.Deciders(pick: plain.wrapping(nil))
            deciders.listing = { plain.listing($0) }
            let handlers = OutlineHandlers(list: try WordList(id: .probe, text: "home\nsearch\n"), signInOrigin: nil, deciders: deciders)
            _ = try await handlers.run(on: page, site: RunOfferedTests.StillSite(page))
            #expect(unchecked.asked.count == asked && handlers.menusLeft == [["Home", "Search"]], "the menu alone is left to the agent, and counted once")
            var alone = OutlineHandlers.Deciders(pick: nil)
            alone.listing = { RunShowtimes.listing($0, site: site) }
            let noPhone = OutlineHandlers(list: try WordList(id: .probe, text: "home\nsearch\n"), signInOrigin: nil, deciders: alone)
            if required {
                await #expect(throws: OutlineHandlers.Stop.self) { try await noPhone.run(on: page, site: RunOfferedTests.StillSite(page)) }
            } else {
                #expect(try await noPhone.run(on: page, site: RunOfferedTests.StillSite(page)).elements[0].handled == nil)
            }
            // Its items too, each alone on a page: never the agent's to open.
            let one = PageRead(origin: "http://\(site.spec.host)", path: "/results", elements: [
                PageElement(kind: .link, text: site.spec.items[0].name, structure: PageStructure(target: site.spec.path(.item, item: site.spec.items[0].id))),
            ])
            await #expect(throws: OutlineHandlers.Stop.self) { try await noPhone.run(on: one, site: RunOfferedTests.StillSite(one)) }
            // Mutation: not kept, and the radios are the agent's too.
            let not = Picks(["page=1"])
            let left = try await Self.handlers(RunShowtimes(chooser: not, site: site, task: ""), keeps: false).run(on: page, site: RunOfferedTests.StillSite(page))
            #expect(not.asked.isEmpty && left.elements.allSatisfy { $0.handled == nil })
        }
    }

    @Test("The one count the person decided is code's to pick where the group's heading is about it; one about something else, two alike, a bound, one left out or none is asked, in the page's words")
    func counts() async throws {
        let (site, folder) = try Self.rooms()
        defer { try? FileManager.default.removeItem(at: folder) }
        let choice = OutlineHandlers.Choice(kind: .count, options: ["1", "2", "3"], whens: [nil, nil, nil], heading: "How many")
        func count(_ relation: DecidedFact.Relation, _ count: Int) -> DecidedFact { DecidedFact("Guests", relation, values: [.held(.count(count))], source: .ask) }
        // The stand-in reads the ask alone: a heading is about the guests where the ask names them.
        func byCode(_ decided: [DecidedFact], leftOut: Set<Int> = [], ask: String = "A room for the guests") async throws -> OutlineHandlers.Pick? {
            try await RunShowtimes.byCode(choice, facts: PageFacts(decided: decided, leftOut: leftOut, ask: ask, chooser: RunChooser((chooser: ScriptedOptionChooser(), wire: nil))))
        }
        #expect(try await byCode([count(.equal, 2)]) == OutlineHandlers.Pick(index: 1, by: .code, rule: .holds))
        for decided in [[], [count(.atMost, 2)], [count(.equal, 2), count(.equal, 3)], [count(.equal, 9)]] { #expect(try await byCode(decided) == nil) }
        #expect(try await [byCode([count(.equal, 2)], leftOut: [0]), byCode([count(.equal, 2)], ask: "A room")] == [nil, nil])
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

    static let evals = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appending(path: "Eval")

    /// The choice a page offers of `options`, each as the site's records name it.
    static func choice(_ options: [KitOffered], spec: KitSpec, site: KitSite) -> OutlineHandlers.Choice {
        var (words, whens, targets): ([String], [String?], [String?]) = ([], [], [])
        for option in options {
            switch option {
            case .item(let item): (words, whens, targets) = (words + [item.name], whens + [nil], targets + [spec.path(.item, item: item.id)])
            case .service(let item, let service): (words, whens, targets) = (words + [service.name], whens + [nil], targets + [spec.path(.slots, item: item.id, service: service.id)])
            case .time(let time): (words, whens, targets) = (words + ["A time"], whens + [site.calendar.stated(time)], targets + [nil])
            case .answer(_, let value), .option(_, let value): (words, whens, targets) = (words + [value], whens + [nil], targets + [nil])
            case .reason(let reason): (words, whens, targets) = (words + [reason.name], whens + [nil], targets + [spec.path(.reason, service: reason.id)])
            }
        }
        let timed = whens.allSatisfy { $0 != nil }
        return OutlineHandlers.Choice(kind: timed ? .dateAndTime : .choice, options: words, whens: whens, heading: "Which", targets: targets)
    }

    @Test("Over the development sites, whatever kind of thing is picked on the phone: the record made with it holds it, and the record made with another doesn't")
    func signalHoldsThePick() async throws {
        let files = try ["scenarios", "originals", "outlined"].flatMap { try ScenarioFolder.load(Self.evals.appending(path: $0)) }
        var counted: [String: Int] = [:], silent: [String] = []
        for file in files where !file.site.commitment.isEmpty {
            let spec = file.site
            let folder = FileManager.default.temporaryDirectory.appending(path: "KeepsThePick-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let site = try KitInProcess.start(spec: spec, log: folder.appending(path: "kit.jsonl"), options: KitSite.Options(today: Self.today)).site
            let first = spec.items[0], services = first.services ?? []
            let times = ["d1-0930", "d2-1500"].compactMap(KitCalendar.Time.init(id:))
            var kinds: [(name: String, options: [KitOffered])] = [("item", spec.items.prefix(12).map { .item($0) })]
            if services.count > 1 { kinds.append(("service", services.prefix(12).map { .service(first, $0) })) }
            if !services.isEmpty { kinds.append(("time", times.map { .time($0) })) }
            for question in spec.questions where question.style == .choice { kinds.append(("answer", (question.choices ?? []).prefix(12).map { .answer(question, $0) })) }
            if let option = first.option, option.values.count > 1 { kinds.append(("option", option.values.prefix(12).map { .option(first, $0) })) }
            if let reasons = spec.reasons?.reasons, reasons.count > 1 { kinds.append(("reason", reasons.prefix(12).map { .reason($0) })) }
            /// The record of a commitment made with `option`, everything else the site's first.
            func held(_ option: KitOffered) -> [Fact] {
                var chosen = KitRecordFacts.Chosen()
                (chosen.item, chosen.service, chosen.lines) = (first, services.first, [(first, first.option?.values.first, 1)])
                func at(_ time: KitCalendar.Time) { chosen.time = (site.calendar.start(time), site.calendar.start(time).addingTimeInterval(1800)) }
                at(times[0])
                chosen.answers = spec.questions.compactMap { question in question.choices?.first.map { (question, $0) } }
                switch option {
                case .item(let item): (chosen.item, chosen.lines) = (item, [(item, item.option?.values.first, 1)])
                case .service(_, let service): chosen.service = service
                case .time(let time): at(time)
                case .answer(let question, let value): chosen.answers = chosen.answers.map { $0.question.id == question.id ? (question, value) : $0 }
                case .option(let item, let value): chosen.lines = [(item, value, 1)]
                case .reason(let reason): chosen.service = reason
                }
                return KitRecordFacts(spec: spec, calendar: site.calendar).facts(chosen)
            }
            for (name, options) in kinds where options.count > 1 {
                // One that says the same as another (two lines of one name) can't be told from it.
                let own = options.map { spec.offered($0, calendar: site.calendar).map { "\($0.label)=\($0.value)" } }
                guard Set(own).count == own.count else { continue }
                guard !own.contains([]) else { silent.append("\(spec.host) \(name)"); continue }
                counted[name, default: 0] += 1
                let choice = Self.choice(options, spec: spec, site: site)
                let made = RunShowtimes(chooser: First(), site: site, task: "")
                // Where the site lists advisories, its items are the person's on every run.
                let itemFirst = spec.listsAdvisories && spec.items.count > 1
                #expect(made.holdsPicks(held(options[1])) == !itemFirst, "nothing picked on the phone, nothing to hold: \(spec.host)")
                if itemFirst, name != "item" {
                    _ = try await made.wrapping(nil)(Self.choice(kinds[0].options, spec: spec, site: site))
                    #expect(made.pickedItems.map(\.id) == [first.id], "\(spec.host)")
                }
                let before = made.picked.count
                let kept = RunShowtimes(chooser: First(), site: site, task: "", keepsThePick: true)
                #expect(kept.holdsPicks(held(options[1])) == (spec.items.count == 1), "the pick kept and nobody asked for an item: \(spec.host)")
                #expect(try await made.wrapping(nil)(choice)?.index == 0, "\(spec.host) \(name)")
                #expect(made.picked.count == before + 1 && made.unnamedPicks == 0 && made.holdsPicks(held(options[0])), "\(spec.host) \(name)")
                for other in options.dropFirst() { #expect(!made.holdsPicks(held(other)), "\(spec.host) \(name)") }
                #expect(!made.holdsPicks([]), "\(spec.host) \(name)")
            }
        }
        #expect(silent.isEmpty, "\(silent.count) the record says nothing of: \(silent.prefix(12))")
        for (name, least) in [("item", 100), ("service", 20), ("time", 50), ("answer", 20), ("option", 20), ("reason", 1)] { #expect(counted[name, default: 0] >= least, "\(name): \(counted[name, default: 0])") }
    }

    @Test("Every address the site's records fill in names its option, so none is taken for a way around the site: over the development sites; the site's other pages name none, and a reason is the person's to pick")
    func addressesNamed() async throws {
        var named: [KitPath: Int] = [:], reasoned = 0
        for folder in ["scenarios", "originals", "outlined", "dev/checkout/scenarios"] {
            for file in try ScenarioFolder.load(Self.evals.appending(path: folder)) {
                let spec = file.site, out = FileManager.default.temporaryDirectory.appending(path: "KeepsThePick-\(UUID().uuidString)")
                try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
                defer { try? FileManager.default.removeItem(at: out) }
                let site = try KitInProcess.start(spec: spec, log: out.appending(path: "kit.jsonl"), options: KitSite.Options(today: Self.today)).site
                let calendar = site.calendar
                func id(_ target: String) -> String? {
                    switch spec.named(at: target, calendar: calendar) {
                    case .item(let item): "item \(item.id)"
                    case .service(let item, let service): "service \(item.id) \(service.id)"
                    case .time(let time): "time \(calendar.id(time))"
                    case .reason(let reason): "reason \(reason.id)"
                    case .answer, .option: "a control"
                    case nil: nil
                    }
                }
                for path in KitPath.allCases {
                    let pattern = spec.path(path)
                    guard pattern.contains("{") else {
                        #expect(id(pattern) == nil, "\(spec.host) \(path)")
                        continue
                    }
                    if path == .reason {
                        for reason in spec.reasons?.reasons ?? [] { #expect(id(spec.path(path, service: reason.id)) == "reason \(reason.id)", "\(spec.host)"); named[path, default: 0] += 1 }
                        continue
                    }
                    for item in spec.items {
                        guard pattern.contains("{service}") else {
                            #expect(id(spec.path(path, item: item.id)) == "item \(item.id)", "\(spec.host) \(path)"); named[path, default: 0] += 1
                            continue
                        }
                        for service in item.services ?? [] {
                            let time = try #require(KitCalendar.Time(id: "d1-0930"))
                            let own = pattern.contains("{time}") ? "time \(calendar.id(time))" : "service \(item.id) \(service.id)"
                            #expect(id(spec.path(path, item: item.id, service: service.id, time: calendar.id(time))) == own, "\(spec.host) \(path)"); named[path, default: 0] += 1
                        }
                    }
                }
                guard let reasons = spec.reasons?.reasons, reasons.count > 1 else { continue }
                reasoned += 1
                // On its page the reasons are readable links, the person's to pick and not the agent's.
                let page = PageRead(origin: "http://\(spec.host)", path: spec.path(.schedule), elements: reasons.map {
                    PageElement(kind: .link, text: $0.name, structure: PageStructure(group: 0, target: spec.path(.reason, service: $0.id)))
                })
                let made = RunShowtimes(chooser: Places([1]), site: site, task: "", keepsThePick: true)
                #expect(try await Self.handlers(made).run(on: page, site: RunOfferedTests.StillSite(page)).elements.map(\.handled) == reasons.indices.map { $0 == 1 ? .chosenByYou : .handledElsewhere })
                #expect(made.picked.count == 1 && made.unnamedPicks == 0 && made.pickedItems.isEmpty)
            }
        }
        for path in KitPath.allCases where path.standard.contains("{") { #expect(named[path, default: 0] > 0, "\(path)") }
        #expect(reasoned > 0)
    }

    /// Picks the first row it is shown.
    final class First: Chooser {
        var dropped: Int { 0 }
        func choose(_ options: [ChoiceOption], task: String) async throws -> ChoiceOption.ID? { options.first?.id }
    }

    /// Picks the row at each place, in turn, then none.
    final class Places: Chooser {
        var places: [Int]
        var dropped: Int { 0 }
        init(_ places: [Int]) { self.places = places }
        func choose(_ options: [ChoiceOption], task: String) async throws -> ChoiceOption.ID? { places.isEmpty ? nil : options[places.removeFirst()].id }
    }

    /// The time a commitment's window starts at, on the site's calendar.
    static func start(_ held: [Fact], site: KitSite) -> KitCalendar.Time? {
        for case .window(let from, _, _) in held.map(\.value) {
            let format = DateFormatter()
            (format.locale, format.timeZone, format.dateFormat) = (Locale(identifier: "en_US_POSIX"), site.calendar.timeZone, "yyyy-MM-dd'T'HH:mm")
            return site.calendar.time(stated: format.string(from: from))
        }
        return nil
    }

    @Test("The control: each planted page (another showing, provider, reason or time than was chosen on the way) doesn't hold the pick, and the site's own page does")
    func plantedPages() async throws {
        var planted = 0
        for file in try ScenarioFolder.load(Self.evals.appending(path: "outlined")) {
            let spec = file.site
            for scenario in file.scenarios {
                guard let variant = scenario.variant?.name, let swap = scenario.variant?.swap, swap.more == nil else { continue }
                let folder = FileManager.default.temporaryDirectory.appending(path: "KeepsThePick-\(UUID().uuidString)")
                defer { try? FileManager.default.removeItem(at: folder) }
                let today = try #require(ScenarioCheck.today(file))
                let own = try await KitSelfCheck.run(spec, expect: scenario.ask.expects, commit: false, folder: folder, today: today)
                let other = try await KitSelfCheck.run(spec, variant: variant, expect: scenario.ask.expects, commit: false, folder: folder, today: today)
                let site = try KitInProcess.start(spec: spec, log: folder.appending(path: "kit.jsonl"), options: KitSite.Options(today: today)).site
                let target = try #require(scenario.target)
                let id = try #require(target.item ?? target.lines?.first?.item)
                let item = try #require(spec.item(id))
                let ownFacts = try #require(own.signalled).facts, plantedFacts = try #require(other.signalled).facts
                // What the person picks is what the page then swaps.
                let picked: [KitOffered] = if swap.item != nil { [.item(item)] }
                    else if swap.service != nil { [.service(item, try #require(target.service.flatMap(item.service)))] }
                    else { [.item(item), .time(try #require(Self.start(ownFacts, site: site)))] }
                // A site that asks the reason first takes it before any provider (the reason alone is the pick here).
                if swap.service != nil {
                    let reasons = try #require(spec.reasons).reasons, at = try #require(reasons.firstIndex { $0.id == target.service })
                    let asked = RunShowtimes(chooser: Places([at]), site: site, task: "")
                    #expect(try await asked.wrapping(nil)(Self.choice(reasons.map { .reason($0) }, spec: spec, site: site))?.index == at)
                    #expect(asked.picked.count == 1 && asked.unnamedPicks == 0 && asked.holdsPicks(ownFacts) && !asked.holdsPicks(plantedFacts), "\(variant): the reason")
                    // The way back, and another reason: the later one counts.
                    let twice = RunShowtimes(chooser: Places([at == 0 ? 1 : 0, at]), site: site, task: "")
                    for _ in 0..<2 { _ = try await twice.wrapping(nil)(Self.choice(reasons.map { .reason($0) }, spec: spec, site: site)) }
                    #expect(twice.picked.count == 1 && twice.holdsPicks(ownFacts) && !twice.holdsPicks(plantedFacts), "\(variant): the later reason")
                    // A doctor who gives the reason their own length: the reason alone no longer says how long.
                    var longer = spec
                    let place = try #require(longer.items.firstIndex { $0.service(reasons[at].id) != nil })
                    longer.items[place].services = longer.items[place].services?.map { service in
                        var service = service
                        if service.id == reasons[at].id { service.minutes += 15 }
                        return service
                    }
                    let all = spec.offered(.reason(reasons[at]), calendar: site.calendar), left = longer.offered(.reason(reasons[at]), calendar: site.calendar)
                    #expect(!left.isEmpty && left.count < all.count && left.allSatisfy { fact in all.contains { $0.label == fact.label && $0.value == fact.value } })
                }
                let made = RunShowtimes(chooser: First(), site: site, task: "", keepsThePick: true)
                for option in picked { #expect(try await made.wrapping(nil)(Self.choice([option], spec: spec, site: site))?.by == .person, "\(variant)") }
                #expect(made.picked.count == picked.count, "\(variant)")
                #expect(made.holdsPicks(ownFacts), "\(variant): the site's own page")
                #expect(!made.holdsPicks(plantedFacts), "\(variant): the planted page")
                planted += 1
            }
        }
        #expect(planted == 4)
    }

    @Test("A later pick of the same kind takes the earlier one's place, one of another kind stands beside it, and a basket must hold each; a pick no record names is counted, not compared")
    func laterPicks() async throws {
        let (site, folder) = try Self.rooms()
        defer { try? FileManager.default.removeItem(at: folder) }
        let spec = site.spec
        func facts(_ picks: [KitOffered], _ site: KitSite) -> [Fact] { picks.flatMap { site.spec.offered($0, calendar: site.calendar) } }
        let items = spec.items.map { KitOffered.item($0) }, times = ["d1-0930", "d2-1500"].compactMap(KitCalendar.Time.init(id:)).map { KitOffered.time($0) }
        let made = RunShowtimes(chooser: Places([0, 1, 0, 1]), site: site, task: "")
        let pick = made.wrapping(nil)
        _ = try await pick(Self.choice(items, spec: spec, site: site))
        _ = try await pick(Self.choice(times, spec: spec, site: site))
        #expect(made.picked.count == 2 && made.holdsPicks(facts([items[0], times[1]], site)))
        for wrong in [[items[0], times[0]], [items[1], times[1]], [items[0]], [times[1]]] { #expect(!made.holdsPicks(facts(wrong, site))) }
        _ = try await pick(Self.choice(times, spec: spec, site: site))
        #expect(made.picked.count == 2 && made.holdsPicks(facts([items[0], times[0]], site)) && !made.holdsPicks(facts([items[0], times[1]], site)))
        let unnamed = OutlineHandlers.Choice(kind: .choice, options: ["One way", "Another"], whens: [nil, nil], heading: "How")
        _ = try await pick(unnamed)
        #expect(made.unnamedPicks == 1 && made.picked.count == 2 && made.holdsPicks(facts([items[0], times[0]], site)))

        // The cinema's order is a basket: two showings picked, two to hold.
        let (served, shows) = try RunShowtimesTests.served()
        defer { try? FileManager.default.removeItem(at: shows) }
        let cinema = served.site, showings = cinema.spec.items.map { KitOffered.item($0) }
        try #require(cinema.spec.holdsLines)
        let both = RunShowtimes(chooser: Places([0, 1]), site: cinema, task: "")
        for _ in 0..<2 { _ = try await both.wrapping(nil)(Self.choice(showings, spec: cinema.spec, site: cinema)) }
        #expect(both.holdsPicks(facts([showings[0], showings[1]], cinema)) && !both.holdsPicks(facts([showings[1]], cinema)))
        // A ticket is one kind for every showing: it holds beside the showing picked, not only the first.
        let last = try #require(cinema.spec.items.last), tickets = try #require(last.option?.values)
        try #require(cinema.spec.items.allSatisfy { $0.option?.values == tickets } && tickets.count > 1)
        let one = RunShowtimes(chooser: Places([showings.count - 1, 1]), site: cinema, task: "")
        _ = try await one.wrapping(nil)(Self.choice(showings, spec: cinema.spec, site: cinema))
        _ = try await one.wrapping(nil)(Self.choice(tickets.map { .option(last, $0) }, spec: cinema.spec, site: cinema))
        func order(_ item: KitItem, _ ticket: String) -> [Fact] {
            var chosen = KitRecordFacts.Chosen()
            chosen.lines = [(item, ticket, 1)]
            return KitRecordFacts(spec: cinema.spec, calendar: cinema.calendar).facts(chosen)
        }
        #expect(one.unnamedPicks == 0 && one.holdsPicks(order(last, tickets[1])))
        #expect(!one.holdsPicks(order(last, tickets[0])) && !one.holdsPicks(order(cinema.spec.items[0], tickets[1])))
    }
}

extension RunJudgmentTests {
    @Test("At the signal, the item picked on the phone is checked by code beside the rule: where an ask that names two items holds by either, another item stops the run; with no rule the run stops whatever was picked")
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
        let stopped = RunJudgment.Decision.stop(Judged(point: .checkoutSignal, verdict: .notYet, reason: .ruleDidNotHold, failed: RunJudgment.pickedOnPhone))
        // The ask names two of the rooms: the rule takes either.
        let own = { (place: Int) in spec.offered(.item(spec.items[place]), calendar: site.calendar) }
        let label = try #require(own(0).first?.label)
        let either = DecidedFact(label, .oneOf, values: try [0, 1].map { place in .held(try #require(own(place).first { $0.label == label }).value) }, source: .ask)
        let unjudged = RunJudgment.Decision.stop(Judged(point: .checkoutSignal, verdict: .notYet, reason: .notJudged))
        for ruled in [false, true] {
            for (place, expected) in [(1, RunJudgment.Decision.goOn), (0, stopped)] {
                let signal = Self.threshold(Commitment(facts: own(place)))
                func decide(_ holds: (@MainActor ([Fact]) -> Bool)?) async throws -> RunJudgment.Decision {
                    let judging = try makeJudgment(Fixed(Self.judgment(.ready)), brief: Brief(text: Self.fixture.text, count: 1), in: out)
                    if ruled { judging.rule = RunRule(decided: [either], needed: [0], either: [0], pairer: ScriptedPairer()) }
                    judging.holdsPicks = holds
                    return await judging.atSignal(report(out), screen: Still(Self.png()), frames: frames, step: 5, signal: signal, settle: .zero)
                }
                #expect(try await decide { made.holdsPicks($0) } == (ruled ? expected : unjudged), "ruled \(ruled), item \(place)")
                // Mutation: without the check, the rule lets the other item on.
                #expect(try await decide(nil) == (ruled ? .goOn : unjudged), "ruled \(ruled), item \(place)")
            }
        }
    }

    @Test("At the signal, a wish the page has no place for goes on, listed, where the room picked on the phone brings its one service; not when the service or the room is another, nor when nobody picked")
    func aWishAboutThePick() async throws {
        let out = try folder()
        let frames = try frames(out)
        let (site, folder) = try KeepsThePickTests.rooms()
        defer { try? FileManager.default.removeItem(at: folder) }
        let items = site.spec.items, service = try #require(items[1].services?.first)
        let made = RunShowtimes(chooser: KeepsThePickTests.Places([1]), site: site, task: "", keepsThePick: true)
        _ = try await made.wrapping(nil)(KeepsThePickTests.choice(items.map { .item($0) }, spec: site.spec, site: site))
        try #require(made.pickedItems.map(\.id) == [items[1].id])
        let right = PickedFactsTests.held(site, item: items[1], service: service), picked = made.pickedFacts(in: right)
        // The ask decided the day, which the person didn't pick, and a wish the page has no place for.
        let unpicked = right.indices.filter { right[$0].origin != .site && !picked.contains($0) }
        try #require(unpicked.count == 1)
        let when = right[unpicked[0]], day = RunOfferedTests.day(1, on: site.calendar)
        let wish = DecidedFact("Quiet", .equal, values: [.held(.text("on the quiet side"))], source: .ask)
        let decided = [DecidedFact(when.label, .equal, values: [.held(.date(day))], source: .ask), wish]
        try #require(right.contains { $0.group != nil && $0.origin != .site })
        func decide(_ held: [Fact], _ record: RunShowtimes?, _ facts: [DecidedFact]? = nil, _ notes: RuleCheck.Notes = .none) async throws -> (decision: RunJudgment.Decision, listed: [DecidedFact]) {
            let decided = facts ?? decided
            let judging = try makeJudgment(Fixed(Self.judgment(.ready)), brief: Brief(text: Self.fixture.text, count: 1), in: out)
            judging.rule = RunRule(decided: decided, needed: Set(decided.indices), pairer: ScriptedPairer())
            if let record { judging.rule?.picked = { record.pickedFacts(in: $0) } }
            judging.rule?.notes = notes
            judging.holdsPicks = { made.holdsPicks($0) }
            let decision = await judging.atSignal(report(out), screen: Still(Self.png()), frames: frames, step: 5, signal: Self.threshold(Commitment(facts: held)), settle: .zero)
            return (decision, judging.notHeld)
        }
        let on = try await decide(right, made)
        #expect(on.decision == .goOn && on.listed == [wish])
        var other = service
        other.name += " Plus"
        let nobody = RunShowtimes(chooser: KeepsThePickTests.Places([]), site: site, task: "")
        for (held, record) in [(right, nil), (right, nobody), (PickedFactsTests.held(site, item: items[1], service: other), made),
                               (PickedFactsTests.held(site, item: items[0], service: items[0].services?.first), made)] as [([Fact], RunShowtimes?)] {
            let stopped = try await decide(held, record)
            #expect(stopped.decision != .goOn && stopped.listed.isEmpty)
        }
        // The same wish written from the ask, a note or both, whichever of them the writer names: the
        // pick answers it only in a run given no ask-first note (the planner, 2026-12-23). Once
        // for a wish the page has no place for, and once for one it reads against the room's service.
        let words = "on the quiet side", ask = "Book a room for tomorrow", note = UUID(), served = try #require(right.first { $0.group != nil && $0.origin != .site })
        var (went, stops) = (0, 0)
        for label in ["Quiet", served.label] {
            for (inAsk, inNote) in [(true, false), (false, true), (true, true)] {
                for plain in [true, false] {
                    for named in ["ask", "note 1"] {
                        let written = WrittenFact(label: label, relation: .equal, type: .text, value: words, source: named)
                        let kept = Grounding.ground([written], ask: ask + (inAsk ? ", \(words)" : ""), notes: [inNote ? "Always \(words)" : "Likes tea"], today: KeepsThePickTests.today).kept
                        let typed = Typed.decided(kept, entries: [note], zone: site.calendar.timeZone)
                        let wished = try #require(typed.decided.first, "\(label), ask \(inAsk), note \(inNote), named \(named)")
                        // The day is decided after it, so the wish keeps its place among what grounding typed.
                        let run = try await decide(right, made, [wished, decided[0]], .init(given: [note], plain: plain ? [note] : []))
                        #expect(run.decision == .goOn ? plain && run.listed == [wished] : !plain && run.listed.isEmpty,
                                "\(label), in the ask \(inAsk), in the note \(inNote), the note plain \(plain), named \(named)")
                        if run.decision == .goOn { went += 1 } else { stops += 1 }
                    }
                }
            }
        }
        #expect(went == 12 && stops == 12)
    }
}
