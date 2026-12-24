import Bench
import CleanRoom
import Fields
import Foundation
import Handoff
import Local
import Loop
import MockKit
import Outline
import Outlined
import Providers
import Testing
@testable import Orchestrator

/// Milestone 9, C3 (2026-12-24): which decided fact a page's box takes, if any. The cases of
/// `Eval/pages/box-facts.json`, each labelled before the code that reads it: a page's boxes, what was
/// decided and which of it was left out, what each box is about, and what it should take. What's tested
/// here is what code settles, by the box's label and by what was left out; the rest is as it was, and
/// `byTypeAlone` and `unread` name what a reading of the label has still to put right.
@Suite("Which decided fact a box takes")
@MainActor
struct BoxFactsTests {
    struct Case: Decodable, Sendable, CustomTestStringConvertible {
        struct Box: Decodable, Sendable {
            var label: String
            /// "number", "date" or "time", or "group" for a group of counts, its `options` whole numbers.
            var field: String
            var options: [String]?
            /// The label of the decided fact it's about; nil for none.
            var about: String?
            /// The label of the fact it should take; nil for none.
            var answer: String?
        }
        var id: String
        var kind: String
        var ask: String
        var decided: [DecidedFact]
        /// The labels of the decided facts the brief left out.
        var leftOut: [String]
        var boxes: [Box]
        var testDescription: String { id }
    }

    nonisolated static let cases: [Case] = {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try! JSONDecoder().decode([Case].self, from: Data(contentsOf: root.appending(path: "Eval/pages/box-facts.json")))
    }()

    nonisolated static let zone = TimeZone(identifier: "UTC")!

    /// The boxes the one fact of their type still fills, though they're about something else: nothing
    /// reads their labels against it.
    nonisolated static let byTypeAlone: Set<String> = [
        "lantern-walk/1", "bags-typed-twice/1",
        "taps/0", "coat-return/0", "evening-film/0", "chairs-floor/0", "locker-group/0"]
    /// The run such a fact ends, a limit no number box takes, by the fact as the stop names it.
    nonisolated static let stopped = ["room-with-beds": "Beds ≥"]
    /// The cases whose one decided number measures something else than the box counts: years, an amount.
    nonisolated static let elsewise: Set<String> = ["library-card", "kettle-limit"]
    /// The runs one day ends where two of a page's boxes would take it: nothing says which is its own.
    nonisolated static let twoBoxes: Set<String> = ["check-up-day", "walking-tour-day", "post-held", "one-label-twice"]
    /// The groups left to the person with two counts decided, though one is what they're about.
    nonisolated static let unread: Set<String> = ["rooms-and-guests-group/0", "rooms-and-guests-group/1"]

    /// Picks the fact the case says a box is about, as a chooser that's always right would, and keeps
    /// the options it was given.
    final class AsLabelled: OptionChooser, @unchecked Sendable {
        let name = "as labelled"
        let about: [String: String]
        private(set) var asked: [[String]] = []
        init(_ boxes: [Case.Box]) { about = Dictionary(boxes.compactMap { box in box.about.map { (box.label, $0) } }) { first, _ in first } }
        func choose(ask: String, question: String, options: [String]) async throws -> OptionChoice {
            asked.append(options)
            let place = about[question].flatMap(options.firstIndex(of:))
            return OptionChoice(options: options.indices.map { $0 == place ? 1 : 0 }, none: place == nil ? 1 : 0)
        }
        func choose(_ request: OptionRequest) async throws -> SourcedChoice { fatalError("a box's fact is the plain choice") }
    }

    /// Says every box is about the first fact it's given: as wrong as a chooser can be.
    struct SaysYes: OptionChooser {
        let name = "says yes"
        func choose(ask: String, question: String, options: [String]) async throws -> OptionChoice {
            OptionChoice(options: options.indices.map { $0 == 0 ? 1 : 0 }, none: 0)
        }
        func choose(_ request: OptionRequest) async throws -> SourcedChoice { fatalError("a box's fact is the plain choice") }
    }

    /// One page of boxes and groups, all of one form, keeping what's put in each.
    final class Page: OutlineSite {
        let boxes: [Case.Box]
        let required: Bool
        /// Told each read, as a run's page tells it.
        var onRead: ((PageRead) -> Void)?
        private(set) var held: [String]
        private var places: [(box: Int, option: String?)] = []
        private var focused: Int?

        init(_ boxes: [Case.Box], required: Bool = false) {
            self.boxes = boxes
            self.required = required
            held = boxes.map { _ in "" }
        }

        func read() async throws -> PageRead {
            places = []
            var elements: [PageElement] = []
            for (index, box) in boxes.enumerated() {
                if let options = box.options {
                    for option in options {
                        places.append((index, option))
                        elements.append(PageElement(kind: .option, text: option, value: .selected(held[index] == option),
                                                    structure: PageStructure(control: "radio", required: required, form: 0, group: index, legend: box.label)))
                    }
                } else {
                    let kind: OutlineFieldKind = ["date": .date, "time": .time][box.field] ?? .number
                    places.append((index, nil))
                    elements.append(PageElement(kind: .field(kind), text: box.label, value: .text(held[index]), structure: PageStructure(control: box.field, required: required, form: 0)))
                }
            }
            let read = PageRead(origin: "http://portal.test", path: "/form", elements: elements)
            onRead?(read)
            return read
        }
        func click(_ element: Int) async throws { held[places[element].box] = places[element].option ?? "" }
        func focus(_ element: Int) async throws { focused = places[element].box }
        func insert(_ text: String) async throws { if let focused { held[focused] = text } }
        func set(_ value: String, in element: Int) async throws -> Bool {
            held[places[element].box] = value
            return true
        }
        func press(_ key: OutlineKey) async throws {}
        func settle() async throws -> Bool { false }
    }

    /// The handlers of a run that decided `facts`, on `page`, its groups the person's to pick.
    static func handlers(_ facts: [DecidedFact], leftOut: [String] = [], ask: String, chooser: RunChooser, on page: Page) throws -> OutlineHandlers {
        let facts = PageFacts(decided: facts, leftOut: Set(facts.indices.filter { leftOut.contains(facts[$0].label) }))
        page.onRead = { facts.read($0) }
        var deciders = OutlineHandlers.Deciders(pick: { RunShowtimes.byCode($0, facts: facts) }, value: FreeFields.decider(facts, ask: ask, chooser: chooser, zone: zone) { label in page.boxes.first { $0.label == label }.flatMap { measure(of: $0, facts.decided) } })
        deciders.listing = { _ in nil }
        return OutlineHandlers(list: try WordList(id: .probe, text: "continue\n"), signInOrigin: nil, deciders: deciders)
    }

    /// A box holds what the fact it's about is measured in, and a count when it's about none.
    static func measure(of box: Case.Box, _ decided: [DecidedFact]) -> FreeFields.Measure {
        switch decided.first(where: { $0.label == box.about })?.values.first {
        case .held(.quantity(_, let unit)): .quantity(unit: unit)
        case .held(.money(let money)): .money(currency: money.currency)
        default: .count
        }
    }

    /// What `fact` puts in a box, as the page takes it.
    static func words(_ fact: DecidedFact, in box: Case.Box) -> String? {
        FreeFields.filled(fact.values[0], field: ["date": .date, "time": .time][box.field] ?? .number, zone: zone, measure: box.about == fact.label ? measure(of: box, [fact]) : .count)
    }

    @Test("The planted cases: at least six of each kind, each answer a fact that fits and wasn't left out, and none given to two boxes")
    func planted() {
        let kinds = Dictionary(grouping: Self.cases, by: \.kind).mapValues(\.count)
        #expect(kinds.count == 4 && kinds.values.allSatisfy { $0 >= 6 } && Self.cases.count >= 24, "\(kinds)")
        #expect(Set(Self.cases.map(\.id)).count == Self.cases.count)
        for one in Self.cases {
            let labels = one.decided.map(\.label), answers = one.boxes.compactMap(\.answer)
            #expect(Set(labels).count == labels.count && Set(answers).count == answers.count, "\(one.id)")
            #expect(one.boxes.compactMap(\.about).allSatisfy(labels.contains) && answers.allSatisfy { labels.contains($0) && !one.leftOut.contains($0) }, "\(one.id)")
            #expect(one.boxes.allSatisfy { $0.answer == nil || $0.answer == $0.about }, "\(one.id)")
        }
    }

    @Test("Each box takes the fact it's about and nothing that was left out; but the ones named above, by type as they were", arguments: cases)
    func eachBox(_ one: Case) async throws {
        let page = Page(one.boxes), chooser = RunChooser((chooser: AsLabelled(one.boxes), wire: nil))
        let handlers = try Self.handlers(one.decided, leftOut: one.leftOut, ask: one.ask, chooser: chooser, on: page)
        if let limit = Self.stopped[one.id] {
            await #expect(throws: OutlineHandlers.Stop(description: "the decided \(limit) isn't a value Threshold fills in the number field")) { try await handlers.run(on: page.read(), site: page) }
            return
        }
        if Self.twoBoxes.contains(one.id) {
            await #expect(throws: OutlineHandlers.Stop(description: "one date or time was decided, and two boxes ask for one", missing: .dateAndTime)) { try await handlers.run(on: page.read(), site: page) }
            #expect(page.held.filter { !$0.isEmpty }.count == 1, "\(page.held)")
            return
        }
        _ = try await handlers.run(on: page.read(), site: page)
        for (place, (box, held)) in zip(one.boxes, page.held).enumerated() {
            let name = "\(one.id)/\(place)"
            let fact = Self.byTypeAlone.contains(name) ? one.decided.first : Self.unread.contains(name) ? nil : one.decided.first { $0.label == box.answer }
            #expect(held == fact.flatMap { Self.words($0, in: box) } ?? "", "\(name), \(box.label)")
        }
    }

    @Test("Whatever the chooser says, a fact that was left out fills no box, and one a box of the page is labelled as fills no box labelled otherwise", arguments: cases.filter { one in one.decided.allSatisfy { $0.relation == .equal } })
    func whateverItSays(_ one: Case) async throws {
        let page = Page(one.boxes)
        let handlers = try Self.handlers(one.decided, leftOut: one.leftOut, ask: one.ask, chooser: RunChooser((chooser: SaysYes(), wire: nil)), on: page)
        do {
            _ = try await handlers.run(on: page.read(), site: page)
        } catch let stop as OutlineHandlers.Stop where Self.twoBoxes.contains(one.id) {
            #expect(stop.missing == .dateAndTime)
        }
        for fact in one.decided {
            let took = zip(one.boxes, page.held).filter { box, held in !held.isEmpty && held == Self.words(fact, in: box) }.map(\.0.label)
            if one.leftOut.contains(fact.label) { #expect(took.isEmpty, "\(fact.label): \(took)") }
            if one.boxes.contains(where: { $0.label == fact.label }) { #expect(took.allSatisfy { $0 == fact.label }, "\(fact.label): \(took)") }
        }
    }

    @Test("A required box that only a left-out fact could fill, or one that measures something else, ends the run, as when nothing fits it",
          arguments: cases.filter { one in one.decided.allSatisfy { one.leftOut.contains($0.label) } && one.boxes[0].options == nil || elsewise.contains(one.id) })
    func requiredStops(_ one: Case) async throws {
        let box = one.boxes[0], page = Page([box], required: true)
        let handlers = try Self.handlers(one.decided, leftOut: one.leftOut, ask: one.ask, chooser: RunChooser((chooser: AsLabelled([box]), wire: nil)), on: page)
        let missing: OutlineHandlers.Kind = box.field == "number" ? .count : .dateAndTime
        let stop = OutlineHandlers.Stop(description: "nothing decided a \(missing == .count ? "count" : "date or time") the agent can't fill", missing: missing)
        await #expect(throws: stop) { try await handlers.run(on: page.read(), site: page) }
        #expect(page.held == [""])
    }

    /// A page of boxes of one kind, each of `labels`, filled in order by `decided`; what each holds, and
    /// the options the chooser was given.
    static func filled(_ labels: [String], groups: Set<String> = [], decided: [DecidedFact], leftOut: [String] = [], about: [String: String] = [:]) async throws -> (held: [String], asked: [[String]]) {
        let boxes = labels.map { Case.Box(label: $0, field: groups.contains($0) ? "group" : "number", options: groups.contains($0) ? ["1", "2", "3"] : nil, about: about[$0]) }
        let page = Page(boxes), chooser = AsLabelled(boxes)
        _ = try await handlers(decided, leftOut: leftOut, ask: "", chooser: RunChooser((chooser: chooser, wire: nil)), on: page).run(on: page.read(), site: page)
        return (page.held, chooser.asked)
    }

    @Test("The one decided number is put in a box only when the box may be asking for one like it: otherwise it's as if nothing was decided, unless the box is labelled as it is")
    func likeForLike() async throws {
        let years = DecidedFact("Years held", .equal, [.quantity(4, unit: "years")], source: .ask), bid = DecidedFact("Bid", .equal, [.money(Money(minorUnits: 4500, currency: "USD"))], source: .ask)
        let seats = DecidedFact("Seats", .equal, [.count(2)], source: .ask)
        func put(_ fact: DecidedFact, in label: String, _ measure: FreeFields.Measure?) async throws -> OutlineHandlers.FreeValue? {
            try await FreeFields.decider(PageFacts(decided: [fact]), ask: "", chooser: RunChooser((chooser: SaysYes(), wire: nil)), zone: Self.zone) { _ in measure }(.count, .number, label)
        }
        let months = FreeFields.Measure.quantity(unit: "months"), dollars = FreeFields.Measure.money(currency: "USD")
        let cases: [(DecidedFact, String, FreeFields.Measure?, String?)] = [
            (years, "How many cards?", .count, nil), (years, "How many cards?", nil, nil), (years, "Amount", dollars, nil), (years, "For how many months?", months, "48"),
            (bid, "Points to use", .count, nil), (bid, "Points to use", nil, nil), (bid, "For how many months?", months, nil), (bid, "Amount", dollars, "45.00"),
            (seats, "Amount", dollars, nil), (seats, "How many?", .count, "2"), (seats, "How many?", nil, "2")]
        for (fact, label, measure, words) in cases {
            let given = try await put(fact, in: label, measure)
            #expect(given == words.map { .fill($0) }, "\(fact.label) in \(label)")
        }
        // Labelled as the fact is, the box is about it, and what it can't hold ends the run.
        await #expect(throws: OutlineHandlers.Stop(description: "the decided Years held = isn't a value Threshold fills in the number field")) { _ = try await put(years, in: "Years held", .count) }
    }

    @Test("Where several facts fit, the chooser reads the left-out one too: picked, the box stays empty and the one that remains isn't put there")
    func leftOutStaysInView() async throws {
        let decided = [DecidedFact("Child's age", .equal, [.count(6)], source: .ask), DecidedFact("Months", .equal, [.count(3)], source: .ask)]
        let read = try await Self.filled(["How old are they?", "For how long?"], decided: decided, leftOut: ["Child's age"], about: ["How old are they?": "Child's age", "For how long?": "Months"])
        #expect(read.held == ["", "3"] && read.asked == [["Child's age", "Months"], ["Child's age", "Months"]])
        // The control: nothing left out, and each takes its own.
        #expect(try await Self.filled(["How old are they?"], decided: decided, about: ["How old are they?": "Child's age"]).held == ["6"])
    }

    @Test("A box labelled as a decided fact is takes it by code, asking nothing, and no other box of its kind on the page does, a field or a group; with no box so labelled, the one fact of the type goes in as before")
    func theSameLabel() async throws {
        let adults = DecidedFact("Adults", .equal, [.count(2)], source: .ask), rooms = DecidedFact("Rooms", .equal, [.count(1)], source: .ask)
        #expect(try await Self.filled(["Children", " ADULTS"], decided: [adults]).held == ["", "2"])
        #expect(try await Self.filled(["Children"], decided: [adults]).held == ["2"])
        #expect(try await Self.filled(["Children"], decided: [adults], leftOut: ["Adults"]).held == [""])
        // Beside a group of counts so labelled, and as one; a group beside a field.
        #expect(try await Self.filled(["Children", "Adults"], groups: ["Adults"], decided: [adults]).held == ["", "2"])
        #expect(try await Self.filled(["Children", "Adults"], groups: ["Children"], decided: [adults]).held == ["", "2"])
        #expect(try await Self.filled(["Children", "Adults"], groups: ["Children", "Adults"], decided: [adults]).held == ["", "2"])
        // Two facts: each its own box, nothing asked; the chooser picks what another box is labelled as, and the rest isn't put there.
        let two = try await Self.filled(["Rooms", "Adults"], decided: [adults, rooms])
        #expect(two.held == ["1", "2"] && two.asked.isEmpty)
        let third = try await Self.filled(["Guests in all", "Adults"], decided: [adults, rooms], about: ["Guests in all": "Adults"])
        #expect(third.held == ["", "2"] && third.asked == [["Adults", "Rooms"]])
        #expect(try await Self.filled(["Rooms", "Adults"], groups: ["Rooms", "Adults"], decided: [adults, rooms]).held == ["1", "2"])
        // Labelled as two facts are: the chooser's, as before.
        let twice = try await Self.filled(["Adults"], decided: [adults, DecidedFact("Adults", .equal, [.count(3)], source: .ask)])
        #expect(twice.held == [""] && twice.asked.count == 1)
    }
}

/// The same in a whole run on an outlined site in the fake room: what the run tells the code that
/// fills its boxes. `Orchestrator.run`'s scans plant their controls in Threshold's folder, so its
/// tests' names start with "orchestrator".
@Suite("Which decided fact a box takes, in a run", .serialized)
@MainActor
struct BoxFactsRunTests {
    /// Opens an item's form and sends each page of it as Threshold filled it, keeping what every
    /// box held: the agent's part, done in the browser itself.
    final class SendsEachPage: StepProvider {
        let name = "scripted"
        let form: String
        var rooms: FakeRooms?
        private(set) var held: [[String: String]] = []
        init(form: String) { self.form = form }

        func step(_ request: StepRequest, log: RequestLog) async throws -> StepReply {
            _ = try log.record(provider: name, request: request, body: Data("{}".utf8))
            let browser = try #require(rooms?.opened.first?.browser)
            if request.step == 1 {
                try await browser.load(URL(string: form)!, method: "GET", body: nil)
            } else {
                let inputs = browser.document.descendants.filter { $0.name == "input" && ($0.attributes["type"] == "number" || $0.checked) }
                guard let first = inputs.first, let sent = browser.form(of: first) else { return .endTurn("I've stopped here.") }
                held.append(Dictionary(inputs.map { ($0.attributes["name"] ?? "", $0.value ?? $0.attributes["value"] ?? "") }) { first, _ in first })
                try await browser.submit(sent, by: browser.defaultButton(sent))
            }
            return .toolCall(ToolCall(name: "wait", arguments: ["seconds": .double(0)]))
        }
    }

    /// A model's run of `ask` on a gym's form asking `pages`, what was decided and which of it was
    /// left out given; what each page of the form held when it was sent.
    static func run(_ ask: String, pages: [[KitQuestion]], facts: [WrittenFact], leftOut: Set<String> = [],
                    configure: (inout Orchestrator.Options) -> Void = { _ in }) async throws -> (record: RunRecord, held: [[String: String]]) {
        let out = FileManager.default.temporaryDirectory.appending(path: "threshold-boxes-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: out) }
        var file = try RunOfferedTests.clinic("quayflex-gyms")
        file.site.pages = file.site.pages.flatMap { page in if case .questions = page { pages.map { KitPage.questions($0) } } else { [page] } }
        file.site.variants = []
        let family = try GroundFamily.kit(file.site, on: file.calendar)
        var options = Orchestrator.Options(task: ask, execution: .claude, out: out, room: RoomManager.Settings(golden: URL(filePath: "/nowhere"), rooms: URL(filePath: "/nowhere")))
        options.ground = Ground.standard.adding(family)
        options.family = family.name
        options.local = .scripted
        options.outline = OutlineOptions(list: .run)
        options.today = KeepsThePickTests.today
        options.maxSteps = 4
        let agent = SendsEachPage(form: "http://\(file.site.host)" + file.site.path(.form, item: file.site.items[0].id))
        options.executors = { _ in agent }
        options.rooms = { settings in
            let made = FakeRooms(settings: settings)
            agent.rooms = made
            return made
        }
        options.facts = FactsLayer(decided: ScriptedDecidedWriter(fixtures: [ask: DecidedTask(action: "pause", facts: facts)]), chooser: ScriptedOptionChooser(),
                                   needs: RunBriefTests.NeedsByLabel(unneeded: leftOut), pairer: ScriptedPairer())
        configure(&options)
        let record = try await Orchestrator.run(options, authorizer: StubAuthorizer())
        return (record, agent.held)
    }

    static func number(_ id: String, _ label: String, optional: Bool = false) -> KitQuestion {
        KitQuestion(id: id, label: label, style: .count, optional: optional ? true : nil)
    }

    @Test("Orchestrator: a decided count fills no box of a page with one labelled as it is, and fills the next page's; one the brief left out fills none, and a box that needs it ends the run")
    func orchestratorReadsTheLabels() async throws {
        let ask = "Pause my membership for 3 months", months = WrittenFact(label: "Months", relation: .equal, type: .count, value: "3")
        // The brief says "Months", so the agent reads that box and fills it itself; this one leaves it.
        let pages = [[Self.number("joined", "Years you've belonged", optional: true), Self.number("length", "Months", optional: true)], [Self.number("again", "How long, once more?")]]
        let ran = try await Self.run(ask, pages: pages, facts: [months])
        #expect(ran.held == [["joined": "", "length": ""], ["again": "3"]], "\(ran.record.report.joined(separator: "\n"))")

        let aged = "Pause my membership, my daughter Juno is 6"
        let kept = try await Self.run(aged, pages: [[Self.number("length", "How long for?")]], facts: [WrittenFact(label: "Daughter's age", relation: .equal, type: .count, value: "6")],
                                      leftOut: ["Daughter's age"])
        #expect(kept.held.isEmpty && kept.record.brief?.contains("6") == false, "\(kept.held) \(kept.record.brief ?? "")")
        #expect(kept.record.report.contains { $0.contains("nothing decided a count the agent can't fill") }, "\(kept.record.report.joined(separator: "\n"))")
    }

    @Test("Orchestrator: a length goes in a box as the site's record measures it: six weeks is 42 days, and never 6 in a box for months, where the run ends saying which detail")
    func orchestratorFillsByTheMeasure() async throws {
        let ask = "Pause my membership for six weeks", length = WrittenFact(label: "Weeks", relation: .equal, type: .quantity, value: "6 weeks")
        func pages(_ unit: String) -> [[KitQuestion]] { [[KitQuestion(id: "length", label: "How long for?", style: .quantity, unit: unit)]] }
        for (unit, held) in [("weeks", "6"), ("days", "42")] {
            let ran = try await Self.run(ask, pages: pages(unit), facts: [length])
            #expect(ran.held == [["length": held]], "\(unit): \(ran.record.report.joined(separator: "\n"))")
        }
        let months = try await Self.run(ask, pages: pages("months"), facts: [length])
        #expect(months.held.isEmpty, "\(months.held)")
        #expect(months.record.report.contains { $0.contains("the decided Weeks = isn't a value Threshold fills in the number field") }, "\(months.record.report.joined(separator: "\n"))")
    }

    @Test("A box's measure is the site's own record's: a count, a quantity's unit, the site's currency; none for a label it hasn't, or has twice")
    func measure() throws {
        var spec = try RunOfferedTests.clinic("quayflex-gyms").site
        func asking(_ questions: [KitQuestion]) -> KitSpec {
            spec.pages = spec.pages.flatMap { page in if case .questions = page { [KitPage.questions(questions)] } else { [page] } }
            return spec
        }
        let own = asking([Self.number("floors", "Floors"), KitQuestion(id: "length", label: "How long for?", style: .quantity, unit: "months"), KitQuestion(id: "pledge", label: "Your pledge", style: .money),
                          Self.number("a", "Guests"), KitQuestion(id: "b", label: "guests", style: .quantity, unit: "nights"), KitQuestion(id: "why", label: "Why", style: .text), KitQuestion(id: "from", label: "From", style: .date)])
        #expect(FreeFields.measure("FLOORS", spec: own) == .count && FreeFields.measure("How long  for?", spec: own) == .quantity(unit: "months"))
        #expect(FreeFields.measure("Your pledge", spec: own) == .money(currency: own.currency))
        #expect(FreeFields.measure("Guests", spec: own) == nil && FreeFields.measure("Why", spec: own) == nil && FreeFields.measure("From", spec: own) == nil && FreeFields.measure("Rooms", spec: own) == nil)
    }

    @Test("Orchestrator: where the person keeps the pick, one decided count is picked by code, and one the brief left out isn't: they're asked on the phone")
    func orchestratorAsksWhatWasLeftOut() async throws {
        func group(_ id: String, _ label: String) -> KitQuestion { KitQuestion(id: id, label: label, style: .choice, choices: ["1", "2", "3"]) }
        // "Adults: 2" would be the site's own option, and the offered options' check's to choose: the
        // site asks for no "People".
        func run(leftOut: Set<String>, _ picks: [String]) async throws -> (held: [[String: String]], asked: [[String]]) {
            let phone = KeepsThePickTests.Picks(picks)
            let ran = try await Self.run("Pause my membership for 2 people", pages: [[group("adults", "Adults")]],
                                         facts: [WrittenFact(label: "People", relation: .equal, type: .count, value: "2")], leftOut: leftOut) { options in
                options.keepsThePick = { _ in true }
                options.chooser = phone
            }
            return (ran.held, phone.asked.map { $0.map(\.id) })
        }
        let items = ["pause-membership", "change-gym"]
        let told = try await run(leftOut: [], ["pause-membership"])
        #expect(told.held == [["adults": "2"]] && told.asked == [items], "\(told)")
        let kept = try await run(leftOut: ["People"], ["pause-membership", "adults=3"])
        #expect(kept.held == [["adults": "3"]] && kept.asked == [items, ["adults=1", "adults=2", "adults=3"]], "\(kept)")
    }
}
