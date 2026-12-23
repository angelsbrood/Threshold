import Bench
import Facts
import Foundation
import Link
@testable import MockKit
import Outlined
import Testing
import Wording
@testable import Orchestrator

/// Milestone 9, C3 (the planner, 2026-12-22): which of the commitment's facts the person's own picks
/// on the phone put there, for the rule at the signal.
@MainActor
struct PickedFactsTests {
    typealias Kept = KeepsThePickTests

    static func site(_ spec: KitSpec) throws -> (site: KitSite, folder: URL) {
        let folder = FileManager.default.temporaryDirectory.appending(path: "PickedFacts-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return (try KitInProcess.start(spec: spec, log: folder.appending(path: "kit.jsonl"), options: KitSite.Options(today: Kept.today)).site, folder)
    }

    static func files() throws -> [ScenarioFile] {
        try ["scenarios", "originals", "outlined"].flatMap { try ScenarioFolder.load(Kept.evals.appending(path: $0)) }
    }

    /// The site's record of what's chosen, at its first time, each question answered with its first choice.
    static func held(_ site: KitSite, item: KitItem? = nil, service: KitService? = nil, lines: [(KitItem, String?, Int)] = []) -> [Fact] {
        var chosen = KitRecordFacts.Chosen()
        (chosen.item, chosen.service) = (item, service)
        chosen.lines = lines.map { (item: $0.0, option: $0.1, quantity: $0.2) }
        if let time = KitCalendar.Time(id: "d1-0930") { chosen.time = (site.calendar.start(time), site.calendar.start(time).addingTimeInterval(1800)) }
        chosen.answers = site.spec.questions.compactMap { question in question.choices?.first.map { (question, $0) } }
        return KitRecordFacts(spec: site.spec, calendar: site.calendar).facts(chosen)
    }

    /// The labels the template takes from a source that starts with one of `sources`: read from the
    /// site's data, apart from the code under test. Nil where it can't tell: words made of several
    /// sources, or a label given twice.
    static func labels(_ spec: KitSpec, _ sources: [String]) -> Set<String>? {
        let named = spec.commitment.compactMap(\.label)
        guard spec.commitment.allSatisfy({ $0.text == nil }), Set(named).count == named.count else { return nil }
        return Set(spec.commitment.filter { entry in sources.contains { entry.from?.hasPrefix($0) == true } }.compactMap(\.label))
    }

    static func picking(_ options: [KitOffered], at place: Int = 0, _ site: KitSite) async throws -> RunShowtimes {
        let made = RunShowtimes(chooser: Kept.Places([place]), site: site, task: "")
        #expect(try await made.wrapping(nil)(Kept.choice(options, spec: site.spec, site: site))?.by == .person)
        return made
    }

    @Test("Over the development sites: an item picked claims its own facts and its one service's, never one of several; with another item in the record it claims nothing")
    func items() async throws {
        var (alone, several) = (0, 0)
        for file in try Self.files() where file.site.items.count > 1 && !file.site.holdsLines && !file.site.commitment.isEmpty {
            let spec = file.site, items = Array(spec.items.prefix(12)), services = items[0].services ?? []
            guard Set(items.map(\.name)).count == items.count, let own = Self.labels(spec, ["item."]), let served = Self.labels(spec, ["service."]) else { continue }
            let (site, folder) = try Self.site(spec)
            defer { try? FileManager.default.removeItem(at: folder) }
            guard !spec.offered(.item(items[0]), calendar: site.calendar).isEmpty else { continue }
            let made = try await Self.picking(items.map { .item($0) }, site)
            let held = Self.held(site, item: items[0], service: services.first)
            let expected = services.count == 1 ? own.union(served) : own
            #expect(Set(made.pickedFacts(in: held).map { held[$0].label }) == expected.intersection(held.map(\.label)), "\(spec.host)")
            let another = Self.held(site, item: items[1], service: items[1].services?.first)
            #expect(made.pickedFacts(in: another).isEmpty, "\(spec.host): another item")
            #expect(made.pickedFacts(in: []).isEmpty)
            if services.count == 1 { alone += 1 } else if services.count > 1 { several += 1 }
        }
        #expect(alone >= 20 && several >= 3, "\(alone) with one service, \(several) with several")
    }

    /// What the phone writes for each of a row's facts, as its sheet joins them.
    static func written(_ row: ChoiceOption) -> [String] { Rendering().shown(row.facts).map(\.shown) }

    @Test("Over the development sites: an item's row says everything the commitment will hold of it and of its one service, in at most a frame; a pick claims exactly what its row says, so a fact the row leaves out isn't the person's")
    func rowsSayWhatIsPicked() async throws {
        var (sites, alone, facts) = (0, 0, 0)
        for file in try Self.files() where !file.site.commitment.isEmpty && !file.site.items.isEmpty {
            let spec = file.site, items = Array(spec.items.prefix(12))
            let (site, folder) = try Self.site(spec)
            defer { try? FileManager.default.removeItem(at: folder) }
            for item in items {
                let service = item.services?.count == 1 ? item.services?.first : nil
                let own = spec.offered(service.map { .service(item, $0) } ?? .item(item), calendar: site.calendar)
                let pick = PickedFacts.Pick(item: item, site: site), said = Self.written(pick.row)
                #expect(Rendering().shown(own).allSatisfy { said.contains($0.shown) }, "\(spec.host): \(item.id)")
                #expect(Set(said).count == said.count || service == nil, "\(spec.host): nothing of the service's twice")
                guard !spec.offered(.item(item), calendar: site.calendar).isEmpty else { continue }
                let all = PickedFacts.places([pick], in: own, site: site)
                #expect(all == Set(own.indices), "\(spec.host): \(item.id)")
                // Each fact the record holds, left off the row: no longer claimed, and the rest still
                // are; with nothing of the item itself said, nothing of its service is either.
                let its = Self.written(ChoiceOption(id: "", host: "", facts: spec.offered(.item(item), calendar: site.calendar)))
                for (fact, words) in zip(own, Self.written(ChoiceOption(id: "", host: "", facts: own))) {
                    var less = pick
                    less.row.facts = zip(pick.row.facts, said).filter { $0.1 != words }.map(\.0)
                    if said.first == words { less.row.facts.insert(Fact(ChoiceOption.Label.name, .text("Another"), origin: .site), at: 0) }
                    let left = Rendering().shown(own).enumerated().filter { $0.element.shown != words }.map(\.offset)
                    #expect(PickedFacts.places([less], in: own, site: site) == (its.allSatisfy { $0 == words } ? [] : Set(left)), "\(spec.host): \(fact.label)")
                    facts += 1
                }
                if service != nil { alone += 1 }
            }
            let ask = LinkWire.ChoiceAsk(task: UUID(), options: items.map { SiteRows.row($0, spec: spec, calendar: site.calendar) }, expires: Kept.today)
            #expect(try JSONEncoder().encode(ask).count < Int(LinkWire.maxFrameLength), "\(spec.host)")
            sites += 1
        }
        #expect(sites >= 100 && alone >= 60 && facts >= 500, "\(sites) sites, \(alone) items of one service, \(facts) facts")
    }

    @Test("A row says a fact as its name, as its price or under the fact's own label: an equal value under another label isn't it")
    func saidUnderItsLabel() async throws {
        let (site, folder) = try Kept.rooms()
        defer { try? FileManager.default.removeItem(at: folder) }
        func says(_ fact: Fact, _ row: Fact, at place: Int = 1) -> Bool {
            var facts = [Fact(ChoiceOption.Label.name, .text("A room"), origin: .site)]
            facts.insert(row, at: place)
            return PickedFacts.Pick(.item(site.spec.items[0]), row: ChoiceOption(id: "a", host: "h", facts: facts)).says(fact)
        }
        let guests = Fact("Guests", .count(2), origin: .chosen), total = Fact("Total", .money(Money(minorUnits: 900, currency: "USD")), origin: .site)
        #expect(says(guests, Fact("Guests", .count(2), origin: .site)) && !says(guests, Fact("Nights", .count(2), origin: .site)))
        #expect(!says(guests, Fact("Guests", .count(3), origin: .site)))
        #expect(says(total, Fact(ChoiceOption.Label.price, total.value, origin: .site)) && !says(total, Fact("Deposit", total.value, origin: .site)))
        #expect(says(Fact("Where", .party("A ROOM"), origin: .site), guests) && says(Fact("Where", .party("B"), origin: .site), Fact("Name", .text("b"), origin: .site), at: 0))
        #expect(!says(Fact("Where", .party("B"), origin: .site), Fact("By", .text("B"), origin: .site)))
    }

    @Test("Over the development sites: a row of one of an item's several services says all the commitment will hold of that service, nothing of the item, and an item's own row says none of them")
    func rowsOfServices() async throws {
        var checked = 0
        for file in try Self.files() where !file.site.commitment.isEmpty {
            let spec = file.site
            let (site, folder) = try Self.site(spec)
            defer { try? FileManager.default.removeItem(at: folder) }
            for item in spec.items where (2...12).contains(item.services?.count ?? 0) {
                let services = item.services ?? [], own = spec.offered(.item(item), calendar: site.calendar)
                let rows = try #require(RunShowtimes.recordRows(Kept.choice(services.map { .service(item, $0) }, spec: spec, site: site), site: site), "\(spec.host)")
                let of = Self.written(SiteRows.row(item, spec: spec, calendar: site.calendar))
                for (row, service) in zip(rows, services) {
                    let held = spec.offered(.service(item, service), calendar: site.calendar).filter { fact in !own.contains { $0.label == fact.label } }
                    let said = Self.written(row), words = Self.written(ChoiceOption(id: "", host: "", facts: held))
                    #expect(!held.isEmpty && Set(words).isSubset(of: said) && !said.contains(item.name), "\(spec.host): \(service.id)")
                    #expect(!of.contains(service.name), "\(spec.host): \(item.id)")
                    checked += 1
                }
            }
        }
        #expect(checked >= 40, "\(checked)")
    }

    @Test("A row's text past what a frame of many rows keeps isn't what the record holds, and isn't claimed")
    func cutRows() async throws {
        let (rooms, folder) = try Kept.rooms()
        defer { try? FileManager.default.removeItem(at: folder) }
        var spec = rooms.spec
        let long = String(repeating: "A long massage ", count: 8), item = spec.items[0], service = try #require(item.services?.first)
        spec.items[0].services?[0].name = long
        spec.items += [("fourth", "A fourth room")].map { id, name in
            var item = item
            (item.id, item.name) = (id, name)
            return item
        }
        let (site, other) = try Self.site(spec)
        defer { try? FileManager.default.removeItem(at: other) }
        for (count, claimed) in [(3, true), (4, false)] {
            let made = try await Self.picking(spec.items.prefix(count).map { .item($0) }, site)
            let held = Self.held(site, item: spec.items[0], service: spec.items[0].services?.first)
            let labels = Set(made.pickedFacts(in: held).map { held[$0].label })
            #expect(labels.contains("Service") == claimed && labels.isSuperset(of: ["Where", "Length", "Total"]), "\(count) rows")
        }
        #expect(long.utf8.count > LinkWire.ChoiceAsk.manyTextLimit && service.name != long)
    }

    @Test("Over the development sites: a number the person picked for a form's question is theirs, by the question's own label; another number on the page isn't, nor is the local layer's")
    func numbers() async throws {
        var read = 0
        for file in try Self.files() {
            let (site, folder) = try Self.site(file.site), spec = site.spec
            defer { try? FileManager.default.removeItem(at: folder) }
            for question in spec.questions where question.style == .count {
                let facts = ["2", "3"].map { spec.offered(.answer(question, $0), calendar: site.calendar) }
                guard facts.allSatisfy({ $0.count == 1 }) else { continue }
                read += 1
                let choice = OutlineHandlers.Choice(kind: .count, options: ["1", "2", "3"], whens: [nil, nil, nil], heading: question.label)
                let made = RunShowtimes(chooser: Kept.Places([1]), site: site, task: "", keepsThePick: true)
                #expect(try await made.wrapping { _ in nil }(choice)?.by == .person, "\(spec.host)")
                #expect(made.pickedFacts(in: facts[0]) == [0] && made.pickedFacts(in: facts[1]).isEmpty, "\(spec.host)")
                let layer = RunShowtimes(chooser: Kept.Places([1]), site: site, task: "", keepsThePick: true)
                #expect(try await layer.wrapping { _ in OutlineHandlers.Pick(index: 1, by: .localLayer) }(choice)?.by == .localLayer && layer.pickedFacts(in: facts[0]).isEmpty, "\(spec.host)")
            }
        }
        #expect(read > 0, "\(read)")
    }

    @Test("The item right and another service on the page: the service isn't the person's, whatever part of it differs")
    func anotherService() async throws {
        let (site, folder) = try Kept.rooms()
        defer { try? FileManager.default.removeItem(at: folder) }
        let item = site.spec.items[0], service = try #require(item.services?.first)
        let made = try await Self.picking(site.spec.items.map { .item($0) }, site)
        let own = Self.held(site, item: item, service: service), line = Set(own.indices.filter { own[$0].group != nil })
        #expect(!line.isEmpty && line.isSubset(of: made.pickedFacts(in: own)))
        for change: (inout KitService) -> Void in [{ $0.name += " Plus" }, { $0.minutes += 15 }, { $0.priceMinor = ($0.priceMinor ?? 0) + 100 }] {
            var other = service
            change(&other)
            let held = Self.held(site, item: item, service: other), places = made.pickedFacts(in: held)
            #expect(!places.isEmpty && places.isDisjoint(with: held.indices.filter { held[$0].group != nil }))
        }
        // One more thing on the service's line, which nobody picked.
        let place = try #require(line.first), group = own[place].group
        let added = own + [Fact("Extra", .text("Another thing"), origin: .chosen, group: group)]
        #expect(!made.pickedFacts(in: added).contains(added.count - 1))
    }

    @Test("In a basket a pick claims its own line alone: not another line's equal price, not an item there twice; an option on one line alone; how many and the total never")
    func baskets() async throws {
        var checked = 0
        for file in try Self.files() where file.site.holdsLines && file.site.items.count > 1 {
            var spec = file.site
            guard let price = spec.items[0].priceMinor, spec.items[0].name != spec.items[1].name, let option = spec.items[0].option, option.values.count > 1,
                  let own = Self.labels(spec, ["line.name", "line.price", "item."]) else { continue }
            spec.items[1].priceMinor = price
            let (site, folder) = try Self.site(spec)
            defer { try? FileManager.default.removeItem(at: folder) }
            let (first, second) = (spec.items[0], spec.items[1]), values = option.values
            let made = try await Self.picking([.item(first), .item(second)], site)
            let held = Self.held(site, lines: [(second, second.option?.values.first, 1), (first, values[0], 1)])
            let groups = held.compactMap(\.group), places = made.pickedFacts(in: held)
            #expect(Set(places.map { held[$0].label }) == own.intersection(held.filter { $0.group != nil }.map(\.label)), "\(spec.host)")
            #expect(!places.isEmpty && places.allSatisfy { held[$0].group == groups.max() }, "\(spec.host): its own line alone")
            #expect(made.pickedFacts(in: Self.held(site, lines: [(first, values[0], 1), (first, values[1], 1)])).isEmpty, "\(spec.host): twice")
            let others = Self.held(site, lines: [(second, second.option?.values.first, 1)])
            #expect(made.pickedFacts(in: others).isEmpty, "\(spec.host): the other's line")

            let sized = try await Self.picking(values.prefix(12).map { .option(first, $0) }, at: 1, site)
            #expect(sized.picked.count == 1)
            let one = Self.held(site, lines: [(first, values[1], 1)]), two = Self.held(site, lines: [(first, values[1], 1), (second, second.option?.values.first, 1)])
            #expect(sized.pickedFacts(in: one).count == 1 && sized.pickedFacts(in: two).isEmpty, "\(spec.host): the option")
            #expect(sized.pickedFacts(in: Self.held(site, lines: [(first, values[0], 1)])).isEmpty, "\(spec.host): another option")
            checked += 1
        }
        #expect(checked >= 15, "\(checked)")
    }

    @Test("A doctor picked by the link to their times claims the doctor, not the reason that link names; the reason too once the person picked it; a time claims its window alone, and the local layer's picks claim nothing")
    func linksToTheirTimes() async throws {
        let file = try #require(try ScenarioFolder.load(Kept.evals.appending(path: "outlined")).first { $0.site.host.hasPrefix("ferrowyn") })
        let (site, folder) = try Self.site(file.site)
        defer { try? FileManager.default.removeItem(at: folder) }
        let spec = site.spec, reasons = try #require(spec.reasons).reasons
        let reason = try #require(reasons.first { reason in spec.items.filter { $0.service(reason.id) != nil && ($0.services?.count ?? 0) > 1 }.count > 1 })
        let doctors = spec.items.filter { $0.service(reason.id) != nil && ($0.services?.count ?? 0) > 1 }
        let links = try doctors.map { KitOffered.service($0, try #require($0.service(reason.id))) }
        let held = Self.held(site, item: doctors[0], service: doctors[0].service(reason.id))
        let own = try #require(Self.labels(spec, ["item."])), served = try #require(Self.labels(spec, ["service."]))
        func labels(_ made: RunShowtimes) -> Set<String> { Set(made.pickedFacts(in: held).map { held[$0].label }) }

        let doctor = try await Self.picking(links, site)
        #expect(labels(doctor) == own.intersection(held.map(\.label)))
        let at = try #require(reasons.firstIndex { $0.id == reason.id })
        let both = RunShowtimes(chooser: Kept.Places([at, 0]), site: site, task: "")
        _ = try await both.wrapping(nil)(Kept.choice(reasons.map { .reason($0) }, spec: spec, site: site))
        _ = try await both.wrapping(nil)(Kept.choice(links, spec: spec, site: site))
        // The reason's row, in the page's own words, says its name and not how long it takes.
        let named = try #require(Self.labels(spec, ["service.name"]))
        #expect(labels(both) == own.union(named).intersection(held.map(\.label)) && named != served && !named.isEmpty)

        let times = try ["d1-0930", "d2-1500"].map { KitOffered.time(try #require(KitCalendar.Time(id: $0))) }
        let (time, later) = (try await Self.picking(times, site), try await Self.picking(times, at: 1, site))
        #expect(labels(time) == Set(spec.commitment.filter { $0.from == "time" }.compactMap(\.label)))
        #expect(later.pickedFacts(in: held).isEmpty)

        let layers = RunShowtimes(chooser: Kept.First(), site: site, task: "")
        #expect(try await layers.wrapping { _ in OutlineHandlers.Pick(index: 0, by: .localLayer) }(Kept.choice(links, spec: spec, site: site))?.by == .localLayer)
        #expect(layers.pickedFacts(in: held).isEmpty)
    }
}
