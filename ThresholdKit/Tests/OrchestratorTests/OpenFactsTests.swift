import Bench
import CleanRoom
import Fields
import Foundation
import Handoff
import Link
import Local
import Loop
@testable import MockKit
import Outline
import Outlined
import Providers
import Synchronization
import Testing
@testable import Orchestrator

/// Milestone 9 (the planner, 2026-12-24): where something the person decided is open, the site's record
/// holding nothing it could be about, or the brief having lost it, nothing marks one of the site's items
/// for them: not code by a limit alone, and not the local layer's pick. The person is asked, as where
/// nothing picks one; an item they named stays.
@Suite("Something decided the site's record doesn't hold (milestone 9)", .serialized)
@MainActor
struct OpenFactsTests {
    /// Three rooms, the third the one under the limit, each room's own price in the record.
    static func rooms(_ change: (inout KitSpec) -> Void = { _ in }) throws -> (site: KitSite, spec: KitSpec, folder: URL) {
        let (site, folder) = try LongListTests.rooms(3)
        var spec = site.spec
        spec.commitment.append(KitFactSpec("Price", from: "item.price", origin: .site))
        for (place, price) in [30_000, 30_000, 12_000].enumerated() { spec.items[place].priceMinor = price }
        change(&spec)
        return (site, spec, folder)
    }

    static func under(_ spec: KitSpec) -> DecidedFact { DecidedFact("Price", .atMost, [.money(Money(minorUnits: 20_000, currency: spec.currency))], source: .ask) }
    static let tap = DecidedFact("Problem", .equal, [.text("dripping tap")], source: .ask)
    static func named(_ room: Int) -> DecidedFact { DecidedFact("Where", .equal, [.party("Room \(room)")], source: .ask) }

    static func check(_ decided: [DecidedFact], _ spec: KitSpec, _ site: KitSite, lost: Bool = false) -> OfferedCheck {
        OfferedCheck(decided: decided, pairer: ScriptedPairer(), spec: spec, calendar: site.calendar, lost: lost)
    }

    @Test("The one item under a limit is proven when that's all that was decided, or the rest is asked for later; not with something the record doesn't hold, or a fact lost; one they named stays")
    func byALimit() async throws {
        let (site, spec, folder) = try Self.rooms()
        defer { try? FileManager.default.removeItem(at: folder) }
        let choice = ItemPicks.choice(spec), under = Self.under(spec)
        let after = DecidedFact("When", .atLeast, values: [.clock(try #require(ClockTime("10:00")))], source: .ask)
        for decided in [[under], [under, after], [Self.named(2), Self.tap]] {
            let check = Self.check(decided, spec, site)
            #expect(try await check.check(choice) == .one(2) && check.leftOpen == 0, "\(decided.map(\.label))")
        }
        let open = Self.check([under, Self.tap], spec, site)
        #expect(try await open.check(choice) == .narrowed([2], fits: [2]) && open.leftOpen == 1)
        #expect(open.note.hasSuffix("1 of the site's items left open: something decided its record doesn't hold"))
        #expect(try await Self.check([under], spec, site, lost: true).check(choice) == .narrowed([2], fits: [2]))
        // The same for a link by itself: the agent's, as where code proves nothing.
        var lone = choice
        (lone.options, lone.whens, lone.targets) = ([choice.options[2]], [nil], [choice.targets[2]])
        #expect(try await Self.check([under], spec, site).check(lone) == .one(0))
        #expect(try await Self.check([under, Self.tap], spec, site).check(lone) == .narrowed([0], fits: [0]))
    }

    @Test("Beside an item an outside agent's brief picked, the one the person named still stands and nothing else does; beside one picked by the run's own layer or the person, nothing does")
    func besideAPick() async throws {
        let (site, spec, folder) = try Self.rooms()
        defer { try? FileManager.default.removeItem(at: folder) }
        let choice = ItemPicks.choice(spec)
        for (decided, byABrief, stands) in [(Self.named(2), true, true), (Self.under(spec), true, false), (Self.named(2), false, false), (Self.under(spec), false, false)] {
            let check = Self.check([decided], spec, site)
            #expect(try await check.check(choice) == .one(2), "the control: by itself it's proven")
            #expect(try await check.remembering({ _ in .init(index: 1, by: .localLayer, source: .ask) }, byABrief: byABrief)(choice)?.index == 1)
            #expect((try await check.check(choice) == .one(2)) == stands, "\(decided.label) \(byABrief)")
        }
    }

    @Test("What the outside agent's own local layer picks, by its brief alone, the run's own check knows of: home proves no other item by a limit after it")
    func besideABriefsPick() async throws {
        let (site, spec, folder) = try Self.rooms()
        defer { try? FileManager.default.removeItem(at: folder) }
        let choice = ItemPicks.choice(spec), check = Self.check([Self.under(spec)], spec, site), brief = try await AskAloneTests.made([], alone: true, asks: []).brief(alone: true)
        let its = BriefOnly().deciders(before: OutlineHandlers.Deciders(pick: nil), brief: brief, check: check, boxes: nil, chooser: RunChooser((FinisherTests.Second(), nil)), picks: true, asksFree: false)
        #expect(try await check.check(choice) == .one(2), "the control: by itself it's proven")
        #expect(try await its.pick?(choice)?.index == 1)
        #expect(try await check.check(choice) != .one(2))
    }

    @Test("A box of words says nothing of what goes in it, to code or to the local layer's pick, and one of the form's choices does; nor does a line of the record with no letter and no number")
    func boxOfWords() async throws {
        for (style, choices, proven) in [(KitQuestion.Style.text, nil, false), (.choice, ["Blocked drain", "Dripping tap"], true)] as [(KitQuestion.Style, [String]?, Bool)] {
            let (site, spec, folder) = try Self.rooms { spec in
                spec.pages.append(.questions([KitQuestion(id: "problem", label: "Problem", style: style, choices: choices)]))
                spec.commitment.append(KitFactSpec("Problem", from: "answer:problem", origin: .chosen))
            }
            defer { try? FileManager.default.removeItem(at: folder) }
            let check = Self.check([Self.under(spec), Self.tap], spec, site), choice = ItemPicks.choice(spec)
            #expect(try await check.stands(.init(index: 2, by: .localLayer, source: .ask), of: choice) == proven, "\(style)")
            #expect(try await check.check(choice) == (proven ? .one(2) : .narrowed([2], fits: [2])), "\(style)")
        }
        // So does a line of the site's own with nothing in it to read: a dash is no answer, and words are one.
        for (value, stands) in [("—", false), (" \u{200B} ", false), ("Blocked drain", true)] {
            let (site, spec, folder) = try Self.rooms { spec in
                for place in spec.items.indices { spec.items[place].facts = (spec.items[place].facts ?? []) + [KitItemFact(key: "problem", label: "Problem", value: .held(.text(value)))] }
                spec.commitment.append(KitFactSpec("Problem", from: "item.fact:problem", origin: .site))
            }
            defer { try? FileManager.default.removeItem(at: folder) }
            #expect(try await Self.check([Self.under(spec), Self.tap], spec, site).stands(.init(index: 2, by: .localLayer, source: .ask), of: ItemPicks.choice(spec)) == stands, "\(value)")
        }
    }

    @Test("What a message is to say isn't open to the local layer's pick of who it's for, which read it with the ask; a limit alone still proves no one")
    func whatAMessageSays() async throws {
        let (site, spec, folder) = try Self.rooms { $0.commitment.append(KitFactSpec("Text", from: "text", origin: .chosen)) }
        defer { try? FileManager.default.removeItem(at: folder) }
        let choice = ItemPicks.choice(spec), text = DecidedFact("Text", .equal, [.text("Running late, sorry")], source: .ask), pick = OutlineHandlers.Pick(index: 2, by: .localLayer, source: .ask)
        #expect(try await Self.check([Self.under(spec), text], spec, site).stands(pick, of: choice))
        #expect(try await !Self.check([Self.under(spec), text, Self.tap], spec, site).stands(pick, of: choice))
        #expect(try await Self.check([Self.under(spec), text], spec, site).check(choice) == .narrowed([2], fits: [2]))
    }

    @Test("The local layer's pick of an item is none with something open, unless the person named it, however the page leads to the item; any other choice is its own to make")
    func layersPick() async throws {
        let (site, spec, folder) = try Self.rooms { spec in
            if let one = spec.items[0].services?.first {
                var other = one
                (other.id, other.name) = ("other", "Another service")
                spec.items[0].services = [one, other]
            }
        }
        defer { try? FileManager.default.removeItem(at: folder) }
        func stands(_ decided: [DecidedFact], at place: Int = 0, _ targets: [String?]) async throws -> Bool {
            let choice = OutlineHandlers.Choice(kind: .choice, options: targets.indices.map { "Option \($0)" }, whens: targets.map { _ in nil }, heading: "Which", targets: targets)
            return try await Self.check(decided, spec, site).stands(.init(index: place, by: .localLayer, source: .ask), of: choice)
        }
        let under = Self.under(spec), service = try #require(spec.items[0].services?.first?.id)
        let pages = spec.items.map { Optional(spec.path(.item, item: $0.id)) }
        for targets in [pages, spec.items.map { spec.path(.compose, item: $0.id) }, spec.items.map { spec.path(.slots, item: $0.id, service: service) }] as [[String?]] {
            #expect(try await stands([under], targets), "\(targets)")
            #expect(try await !stands([under, Self.tap], targets), "\(targets)")
            #expect(try await stands([Self.named(0), Self.tap], targets), "\(targets)")
            #expect(try await !stands([Self.named(0), Self.tap], at: 1, targets), "\(targets)")
        }
        #expect(try await stands([under, Self.tap], ["other", service].map { spec.path(.slots, item: spec.items[0].id, service: $0) }), "one item's services")
        #expect(try await stands([under, Self.tap], [nil, nil]), "a form's answers")
    }

    @Test("The item pass says where a run asks all the same: the local layer's pick held back with something open, and none held back without")
    func itemPass() async throws {
        let (site, spec, folder) = try Self.rooms { $0.items[0].name = "Willowbank" }
        defer { try? FileManager.default.removeItem(at: folder) }
        for (decided, held) in [([Self.tap], 0), ([], nil)] as [([DecidedFact], Int?)] {
            let read = try await ItemPicks.read(ask: "Book the Willowbank", decided: decided, spec: spec, calendar: site.calendar, pairer: ScriptedPairer(), chooser: ScriptedOptionChooser())
            #expect(read.heldBack == held && read.settled == (held == nil ? .sourced : .person) && read.item == (held == nil ? 0 : nil), "\(read)")
        }
    }

    /// The rooms in one list, as links to their pages.
    static func list(_ spec: KitSpec, _ items: [KitItem]? = nil) -> PageRead {
        PageRead(origin: "http://\(spec.host)", path: "/", elements: [PageElement(kind: .heading(level: 1), text: "Rooms")] + (items ?? spec.items).map {
            PageElement(kind: .link, text: $0.name, structure: PageStructure(group: 0, target: spec.path(.item, item: $0.id)))
        })
    }

    @Test("In one list, with something open, the person is asked where the local layer's pick was marked before")
    func inOneList() async throws {
        for (decided, asks) in [([Self.named(0), Self.named(1)], false), ([Self.tap], true)] {
            let (site, spec, folder) = try Self.rooms()
            defer { try? FileManager.default.removeItem(at: folder) }
            let phone = KeepsThePickTests.Picks([spec.items[1].id]), made = RunShowtimes(chooser: phone, site: site, task: ""), check = Self.check(decided, spec, site)
            let handlers = try KeepsThePickTests.handlers(made, keeps: false, offered: { try await check.check($0) }, pick: { choice in
                let pick = OutlineHandlers.Pick(index: 0, by: .localLayer, source: .ask)
                return try await check.stands(pick, of: choice) ? pick : nil
            })
            let page = Self.list(spec), marked = try await handlers.run(on: page, site: RunOfferedTests.StillSite(page)).elements.map(\.handled)
            #expect(marked == (asks ? [nil, .handledElsewhere, .chosenByYou, .handledElsewhere] : [nil, .chosenByThreshold, .handledElsewhere, .handledElsewhere]), "\(decided.map(\.label))")
            #expect(phone.asked.count == (asks ? 1 : 0) && check.leftOpen == (asks ? 1 : 0))
        }
    }
}

extension OpenFactsTests {
    @Test("Once an item is picked, code proves no other: one that holds all by itself on a later page isn't marked beside the person's, which stays proven; with nothing picked it's marked")
    func noOtherAfterAPick() async throws {
        for picks in [true, false] {
            let (site, spec, folder) = try Self.rooms { spec in for place in spec.items.indices { spec.items[place].priceMinor = 12_000 } }
            defer { try? FileManager.default.removeItem(at: folder) }
            let phone = KeepsThePickTests.Picks([spec.items[1].id]), made = RunShowtimes(chooser: phone, site: site, task: ""), check = Self.check([Self.under(spec)], spec, site)
            let handlers = try KeepsThePickTests.handlers(made, keeps: false, offered: { try await check.check($0) })
            if let pick = handlers.deciders.pick { handlers.deciders.pick = check.remembering(pick) }
            func marked(_ page: PageRead) async throws -> [PageElement.Handling?] {
                try await handlers.run(on: page, site: RunOfferedTests.StillSite(page)).elements.map(\.handled)
            }
            if picks { #expect(try await marked(Self.list(spec, Array(spec.items.prefix(2)))) == [nil, .handledElsewhere, .chosenByYou] && phone.asked.count == 1) }
            #expect(try await marked(KeepsThePickTests.listing(spec, path: "/more", [spec.items[2]])) == [nil, nil, picks ? nil : .chosenByThreshold])
            var theirs = ItemPicks.choice(spec)
            (theirs.options, theirs.whens, theirs.targets) = ([theirs.options[1]], [nil], [theirs.targets[1]])
            #expect(try await check.check(theirs) == .one(0))
        }
    }
}

/// The same in whole runs: `Orchestrator.run`'s scans plant their controls in Threshold's folder, so its
/// tests' names start with "orchestrator".
@Suite("Something decided the site's record doesn't hold, in a run (milestone 9)", .serialized)
@MainActor
struct OpenFactsRunTests {
    /// Opens the site's pages one after the other, and stops.
    final class OpensPages: StepProvider {
        let name = "scripted"
        let pages: [String]
        var rooms: FakeRooms?
        init(_ pages: [String]) { self.pages = pages }

        func step(_ request: StepRequest, log: RequestLog) async throws -> StepReply {
            _ = try log.record(provider: name, request: request, body: Data("{}".utf8))
            guard request.step <= pages.count else { return .endTurn("I've stopped here.") }
            let browser = try #require(rooms?.opened.first?.browser), page = try #require(URL(string: pages[request.step - 1]))
            try await browser.load(page, method: "GET", body: nil)
            return .toolCall(ToolCall(name: "wait", arguments: ["seconds": .double(0)]))
        }
    }

    /// A model's run of `ask` on `spec`, behind the outline, on `paths` in turn, with what was decided
    /// given; what the phone was asked, and the report.
    static func run(_ ask: String, _ spec: KitSpec, picks: String, on paths: [String], facts: [WrittenFact], family: GroundFamily, namesApart: Bool = false) async throws -> (asked: Int, report: [String]) {
        let out = FileManager.default.temporaryDirectory.appending(path: "threshold-open-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: out) }
        var options = Orchestrator.Options(task: ask, execution: .claude, out: out, room: RoomManager.Settings(golden: URL(filePath: "/nowhere"), rooms: URL(filePath: "/nowhere")))
        (options.ground, options.family) = (Ground.standard.adding(family), family.name)
        (options.local, options.outline, options.today, options.maxSteps) = (.scripted, OutlineOptions(list: .run), KeepsThePickTests.today, paths.count + 1)
        let phone = ScriptedPhoneChooser(pick: picks, now: Date()), agent = OpensPages(paths.map { "http://\(spec.host)\($0)" })
        (options.chooser, options.namesApart) = (phone, namesApart)
        options.executors = { _ in agent }
        options.rooms = { settings in
            let made = FakeRooms(settings: settings)
            agent.rooms = made
            return made
        }
        options.facts = .scripted(ScriptedDecidedWriter(fixtures: [ask: DecidedTask(action: "do it", facts: facts)]))
        let record = try await Orchestrator.run(options, authorizer: StubAuthorizer())
        return (phone.answers.count, record.report)
    }

    @Test("Orchestrator: the person is asked which contact when something decided is nowhere on the site, or was lost; with nothing open the local layer's pick is marked and nobody is asked")
    func orchestratorAsksWithSomethingOpen() async throws {
        let spec = try MessageBoxTests.messenger(), ask = "Message Rowan at the blue house that their parcel came today"
        let house = WrittenFact(label: "House", relation: .equal, type: .text, value: "blue house"), never = WrittenFact(label: "Delivery time", relation: .equal, type: .clock, value: "18:30")
        let family = try GroundFamily.kit(spec, expect: GroundKitTests.expect(spec, KitTarget(item: "rowan", text: MessageBoxTests.words)))
        for (facts, asks) in [([], 0), ([house], 1), ([never], 1)] as [([WrittenFact], Int)] {
            let ran = try await Self.run(ask, spec, picks: "rowan", on: ["/"], facts: facts, family: family)
            #expect(ran.asked == asks, "\(facts.map(\.label)): \(ran.report.joined(separator: "\n"))")
        }
    }

    /// The run opens the site's first page itself: all the rooms, in one list to pick from, or each a
    /// card, where all hold and code marks none.
    @Test("Orchestrator: the person picks a room from the list, and a later page shows another by itself that holds all that was decided: only theirs is marked; with nothing picked first, code marks it",
          arguments: [(KitListing.Style.rows, 1, ["by person"]), (.cards, 0, ["by code"])])
    func orchestratorMarksNoOtherAfterAPick(first: KitListing.Style, asks: Int, by: [String]) async throws {
        var file = try RunOfferedTests.clinic("merriwade-rooms")
        file.site.commitment.append(KitFactSpec("Price", from: "item.price", origin: .site))
        for place in file.site.items.indices { file.site.items[place].priceMinor = 12_000 + place * 100 }
        file.site.pages = file.site.pages.map { page in
            guard case .listing(var listing) = page else { return page }
            (listing.style, listing.search) = (first, true)
            return .listing(listing)
        }
        let spec = file.site, family = try GroundFamily.kit(spec, on: file.calendar), theirs = spec.items[1], other = spec.items[2]
        let search = spec.path(.search) + "?\(spec.formName(.query))=" + (try #require(other.name.addingPercentEncoding(withAllowedCharacters: .alphanumerics)))
        let limit = WrittenFact(label: "Price", relation: .atMost, type: .money, value: "200.00 USD")
        let ran = try await Self.run("Book somewhere for at most $200", spec, picks: theirs.id, on: [search], facts: [limit], family: family)
        let fired = ran.report.first { $0.contains("outline: the handlers fired") } ?? ""
        let sources = ["by person", "by code", "by localLayer"].flatMap { source in Array(repeating: source, count: fired.components(separatedBy: source).count - 1) }
        #expect(ran.asked == asks && sources == by, "\(fired)\n\(ran.report.joined(separator: "\n"))")
    }
}
