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
import Synchronization
import Testing
@testable import Orchestrator

/// Milestone 9, C3 (2026-12-24): which decided fact a page's box takes, if any. The cases of
/// `Eval/pages/box-facts.json`, each labelled before the code that reads it: a page's boxes, what was
/// decided and which of it was left out, what each box is about, and what it should take. The labels
/// say what a box is about, so what's tested here is Threshold's part: whether it asks, and what it
/// does with the answer.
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

    /// Picks the fact the case says a box is about, as a chooser that's always right would, and keeps
    /// the options it was given.
    final class AsLabelled: OptionChooser, @unchecked Sendable {
        let name = "as labelled"
        let about: [String: String]
        private(set) var asked: [[String]] = []
        init(_ boxes: [Case.Box]) { about = Dictionary(boxes.compactMap { box in box.about.map { (box.label, $0) } }) { first, _ in first } }
        func answer(to label: String, ask: String, others: [String], facts: [String]) async throws -> OptionChoice {
            asked.append(facts)
            // Each is a fact's label and its value.
            let place = about[label].flatMap { label in facts.firstIndex { $0.hasPrefix(label + ":") || $0.hasPrefix(label + " ") } }
            return OptionChoice(options: facts.indices.map { $0 == place ? 1 : 0 }, none: place == nil ? 1 : 0)
        }
        func choose(_ request: OptionRequest) async throws -> SourcedChoice { fatalError("a box's fact is no option of the site's") }
    }

    /// Says every box is about the first fact it's given: as wrong as a chooser can be.
    struct SaysYes: OptionChooser {
        let name = "says yes"
        func answer(to label: String, ask: String, others: [String], facts: [String]) async throws -> OptionChoice {
            OptionChoice(options: facts.indices.map { $0 == 0 ? 1 : 0 }, none: 0)
        }
        func choose(_ request: OptionRequest) async throws -> SourcedChoice { fatalError("a box's fact is no option of the site's") }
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
        let facts = PageFacts(decided: facts, leftOut: Set(facts.indices.filter { leftOut.contains(facts[$0].label) }), ask: ask, chooser: chooser)
        page.onRead = { facts.read($0) }
        var deciders = OutlineHandlers.Deciders(pick: { try await RunShowtimes.byCode($0, facts: facts) }, value: FreeFields.decider(facts, zone: zone) { label in page.boxes.first { $0.label == label }.flatMap { measure(of: $0, facts.decided) } })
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

    @Test("Each box takes the fact it's about, once, and no other: none that was left out, and none about something else", arguments: cases)
    func eachBox(_ one: Case) async throws {
        let page = Page(one.boxes), chooser = RunChooser((chooser: AsLabelled(one.boxes), wire: nil))
        _ = try await Self.handlers(one.decided, leftOut: one.leftOut, ask: one.ask, chooser: chooser, on: page).run(on: page.read(), site: page)
        for (box, held) in zip(one.boxes, page.held) {
            let fact = one.decided.first { $0.label == box.answer }
            #expect(held == fact.flatMap { Self.words($0, in: box) } ?? "", "\(box.label)")
        }
    }

    @Test("Whatever the chooser says, a fact that was left out fills no box, and none fills two on a page", arguments: cases.filter { one in one.decided.allSatisfy { $0.relation == .equal } })
    func whateverItSays(_ one: Case) async throws {
        let page = Page(one.boxes)
        _ = try await Self.handlers(one.decided, leftOut: one.leftOut, ask: one.ask, chooser: RunChooser((chooser: SaysYes(), wire: nil)), on: page).run(on: page.read(), site: page)
        for fact in one.decided {
            let took = zip(one.boxes, page.held).filter { box, held in !held.isEmpty && held == Self.words(fact, in: box) }.map(\.0.label)
            #expect(took.count <= (one.leftOut.contains(fact.label) ? 0 : 1), "\(fact.label): \(took)")
        }
    }

    @Test("A required box nothing decided is about ends the run, as when nothing fits it; an optional one is left empty, even by a limit no box takes", arguments: cases.filter { $0.boxes.contains { $0.answer == nil && $0.options == nil } })
    func requiredStops(_ one: Case) async throws {
        let box = try #require(one.boxes.last { $0.answer == nil && $0.options == nil })
        let page = Page([box], required: true)
        // About no fact, or about one that was left out.
        let about = one.leftOut.contains(box.about ?? "") ? [box] : []
        let handlers = try Self.handlers(one.decided, leftOut: one.leftOut, ask: one.ask, chooser: RunChooser((chooser: AsLabelled(about), wire: nil)), on: page)
        let missing: OutlineHandlers.Kind = box.field == "number" ? .count : .dateAndTime
        let stop = OutlineHandlers.Stop(description: "nothing decided a \(missing == .count ? "count" : "date or time") the agent can't fill", missing: missing)
        await #expect(throws: stop) { try await handlers.run(on: page.read(), site: page) }
        #expect(page.held == [""])
    }

    @Test("A fact that filled a box fills it again when its page is laid out again, and one on the next page; never a second of the page, one of the same words, or one with no words, which isn't asked about")
    func pageByPage() async throws {
        let chooser = RunChooser((chooser: SaysYes(), wire: nil))
        let facts = PageFacts(decided: [DecidedFact("Tickets", .equal, [.count(2)], source: .ask)], leftOut: [], ask: "Two tickets", chooser: chooser)
        let decide = FreeFields.decider(facts, zone: Self.zone) { _ in .count }
        /// Which boxes of a page so labelled are filled, asked about in its order.
        func filled(_ labels: [String], on path: String) async throws -> [Bool] {
            facts.read(PageRead(origin: "http://portal.test", path: path, elements: labels.map { PageElement(kind: .field(.number), text: $0) }))
            var filled: [Bool] = []
            for label in labels { filled.append(try await decide(.count, .number, label) != nil) }
            return filled
        }
        let box = "How many tickets?", other = "Raffle tickets"
        #expect(try await filled([box, other], on: "/form") == [true, false])
        #expect(try await filled([box, other], on: "/form") == [true, false], "the page back with something missing: the same box")
        #expect(try await filled([box, box], on: "/form") == [false, false], "either could be the box that took it")
        #expect(try await [filled([other], on: "/form"), filled([other], on: "/next")] == [[false], [true]])
        // An instant gives a date's box its day and a time's its time of day, one of each.
        let when = PageFacts(decided: [DecidedFact("When", .equal, [.time(Date(timeIntervalSince1970: 1_797_163_200), zone: "UTC")], source: .ask)], leftOut: [], ask: "On Sunday at noon", chooser: chooser)
        let instant = FreeFields.decider(when, zone: Self.zone) { _ in nil }
        #expect(try await [instant(.dateAndTime, .date, "Day"), instant(.dateAndTime, .time, "Time")] == [.fill("2026-12-13"), .fill("12:00")])
        #expect(try await [instant(.dateAndTime, .date, "Date of birth"), instant(.dateAndTime, .time, "Call me at")] == [nil, nil])
        // The type alone would fill a box with no words: there's nothing to read the fact against.
        let asked = chooser.asked
        #expect(try await filled([" ", "\u{200B}"], on: "/last") == [false, false] && chooser.asked == asked)
    }

    /// A page of boxes of one kind, each of `labels`, filled in order by `decided`; what each holds, and
    /// the options the chooser was given.
    static func filled(_ labels: [String], groups: Set<String> = [], decided: [DecidedFact], leftOut: [String] = [], about: [String: String] = [:]) async throws -> (held: [String], asked: [[String]]) {
        let boxes = labels.map { Case.Box(label: $0, field: groups.contains($0) ? "group" : "number", options: groups.contains($0) ? ["1", "2", "3"] : nil, about: about[$0]) }
        let page = Page(boxes), chooser = AsLabelled(boxes)
        _ = try await handlers(decided, leftOut: leftOut, ask: "", chooser: RunChooser((chooser: chooser, wire: nil)), on: page).run(on: page.read(), site: page)
        return (page.held, chooser.asked)
    }

    @Test("Whatever the reader says, a decided number is put in a box only when the box measures something like it: otherwise it's as if nothing was decided, unless the box is labelled as it is")
    func likeForLike() async throws {
        let years = DecidedFact("Years held", .equal, [.quantity(4, unit: "years")], source: .ask), bid = DecidedFact("Bid", .equal, [.money(Money(minorUnits: 4500, currency: "USD"))], source: .ask)
        let seats = DecidedFact("Seats", .equal, [.count(2)], source: .ask)
        func put(_ fact: DecidedFact, in label: String, _ measure: FreeFields.Measure?) async throws -> OutlineHandlers.FreeValue? {
            try await FreeFields.decider(PageFacts(decided: [fact], ask: "", chooser: RunChooser((chooser: SaysYes(), wire: nil))), zone: Self.zone) { _ in measure }(.count, .number, label)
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

    @Test("Every fact that fits is read with its value, the left-out one too: when it's the answer, the box stays empty and the one that remains isn't put there; with none the box could have, nothing is asked")
    func leftOutStaysInView() async throws {
        let decided = [DecidedFact("Child's age", .equal, [.count(6)], source: .ask), DecidedFact("Months", .equal, [.count(3)], source: .ask)]
        let read = try await Self.filled(["How old are they?", "For how long?"], decided: decided, leftOut: ["Child's age"], about: ["How old are they?": "Child's age", "For how long?": "Months"])
        #expect(read.held == ["", "3"] && read.asked == [["Child's age: 6", "Months: 3"], ["Child's age: 6", "Months: 3"]])
        // The control: nothing left out, and each takes its own.
        #expect(try await Self.filled(["How old are they?"], decided: decided, about: ["How old are they?": "Child's age"]).held == ["6"])
        let alone = try await Self.filled(["How old are they?"], decided: [decided[0]], leftOut: ["Child's age"], about: ["How old are they?": "Child's age"])
        #expect(alone.held == [""] && alone.asked.isEmpty)
    }

    @Test("A box labelled as a decided fact is takes it by code, asking nothing, and no other box of its kind on the page does, a field or a group, whatever the reader says")
    func theSameLabel() async throws {
        let adults = DecidedFact("Adults", .equal, [.count(2)], source: .ask), rooms = DecidedFact("Rooms", .equal, [.count(1)], source: .ask)
        /// The reader wrong about "Children", as if it asked for the adults.
        let wrong = ["Children": "Adults"]
        #expect(try await Self.filled(["Children", " ADULTS"], decided: [adults], about: wrong).held == ["", "2"])
        #expect(try await Self.filled(["Children"], decided: [adults], about: wrong).held == ["2"])
        #expect(try await Self.filled(["Children"], decided: [adults]).held == [""])
        #expect(try await Self.filled([" ADULTS"], decided: [adults], leftOut: ["Adults"]).held == [""])
        // Beside a group of counts so labelled, and as one; a group beside a field.
        #expect(try await Self.filled(["Children", "Adults"], groups: ["Adults"], decided: [adults], about: wrong).held == ["", "2"])
        #expect(try await Self.filled(["Children", "Adults"], groups: ["Children"], decided: [adults], about: wrong).held == ["", "2"])
        #expect(try await Self.filled(["Children", "Adults"], groups: ["Children", "Adults"], decided: [adults], about: wrong).held == ["", "2"])
        // Two facts: each its own box, nothing asked; the reader's answer is what another box is labelled as, and the rest isn't put there.
        let two = try await Self.filled(["Rooms", "Adults"], decided: [adults, rooms])
        #expect(two.held == ["1", "2"] && two.asked.isEmpty)
        let third = try await Self.filled(["Guests in all", "Adults"], decided: [adults, rooms], about: ["Guests in all": "Adults"])
        #expect(third.held == ["", "2"] && third.asked == [["Adults: 2", "Rooms: 1"]])
        #expect(try await Self.filled(["Rooms", "Adults"], groups: ["Rooms", "Adults"], decided: [adults, rooms]).held == ["1", "2"])
        // Labelled as two facts are: the reader's.
        let twice = try await Self.filled(["Adults"], decided: [adults, DecidedFact("Adults", .equal, [.count(3)], source: .ask)])
        #expect(twice.held == [""] && twice.asked.count == 1)
    }

    /// What Clef's server does with a request, offline.
    enum Reply: String, CaseIterable, Sendable {
        case says, none, underTheLine, noBetter, fails, timesOut, saysNothing, leavesAFactOut
        func callAsFunction(_ request: URLRequest) throws -> (Data, HTTPURLResponse) {
            func scores(_ fact: Double, _ none: Double) -> String {
                #"{"model":"clef-oQ4e","answers":{"answer":{"type":"choice","choice":"f01","confidence":0.9,"probabilities":{"f01":\#(fact),"none":\#(none)}}}}"#
            }
            let body = switch self {
            case .says: scores(0.8, 0.2)
            case .none: scores(0.02, 0.98)
            case .underTheLine: scores(0.79, 0.21)
            case .noBetter: scores(0.8, 0.8)
            case .fails, .saysNothing: "the model is gone"
            case .timesOut: throw URLError(.timedOut)
            case .leavesAFactOut: #"{"model":"clef-oQ4e","answers":{"answer":{"type":"choice","choice":"none","confidence":0.9,"probabilities":{"none":0.1}}}}"#
            }
            return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: self == .fails ? 500 : 200, httpVersion: "HTTP/1.1", headerFields: nil)!)
        }
    }

    /// Clef, as a run has it, its server answering with `reply`; the bodies it was sent.
    static func clef(_ reply: Reply, _ body: @MainActor (RunChooser, @MainActor () -> [Data]) async throws -> Void) async throws {
        let sent = Mutex<[Data]>([]), folder = FileManager.default.temporaryDirectory.appending(path: "BoxFactsTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let models = OMLXModels()
        let wire = try LocalWire(endpoint: models.endpoint, log: folder.appending(path: "local.jsonl"), transport: { request in
            sent.withLock { $0.append(request.httpBody ?? Data()) }
            return try reply(request)
        })
        defer { wire.close() }
        try await body(RunChooser((chooser: OMLXOptionChooser(models: models, key: "k", wire: wire), wire: wire))) { sent.withLock { $0 } }
    }

    @Test("With no answer, a weak one, or a server that fails, times out or can't be read, the one fact that fits goes in no box: an optional one is left empty and a required one stops the run; a box labelled as the fact is still takes it by code", arguments: Reply.allCases)
    func failsClosed(_ reply: Reply) async throws {
        let months = DecidedFact("Months", .equal, [.count(3)], source: .ask), day = DecidedFact("Start", .equal, [.date(CalendarDay("2027-03-08")!)], source: .ask)
        func box(_ label: String, _ field: String = "number", options: [String]? = nil) -> Case.Box { Case.Box(label: label, field: field, options: options) }
        try await Self.clef(reply) { chooser, sent in
            // A field, a day's box, and a group of counts.
            let boxes = [box("How long for?"), box("From which day?", "date"), box("How many of you?", "group", options: ["1", "2", "3"])]
            for (index, one) in boxes.enumerated() {
                let page = Page([one]), decided = [index == 1 ? day : months]
                let handlers = try Self.handlers(decided, ask: "Pause it for 3 months from 8 March", chooser: chooser, on: page)
                _ = try await handlers.run(on: page.read(), site: page)
                #expect(page.held == [reply == .says ? Self.words(decided[0], in: one)! : ""], "\(one.label)")
                #expect(sent().count == index + 1, "one request a box, not sent again")
            }
            guard reply != .says else { return }
            let required = Page([boxes[0]], required: true)
            let stop = OutlineHandlers.Stop(description: "nothing decided a count the agent can't fill", missing: .count)
            let handlers = try Self.handlers([months], ask: "", chooser: chooser, on: required)
            await #expect(throws: stop) { try await handlers.run(on: required.read(), site: required) }
            #expect(required.held == [""])
            let named = Page([box("Months")], required: true), asked = sent().count
            _ = try await Self.handlers([months], ask: "", chooser: chooser, on: named).run(on: named.read(), site: named)
            #expect(named.held == ["3"] && sent().count == asked)
        }
    }

    @Test("A run that was stopped while a box was read stops there, and doesn't go on with an empty box")
    func stopped() async throws {
        struct Waits: OptionChooser {
            let name = "waits"
            func answer(to label: String, ask: String, others: [String], facts: [String]) async throws -> OptionChoice { try await Task.sleep(for: .seconds(60)); return OptionChoice(options: [], none: 1) }
            func choose(_ request: OptionRequest) async throws -> SourcedChoice { fatalError("a box's fact is no option of the site's") }
        }
        let chooser = RunChooser((chooser: Waits(), wire: nil))
        let run = Task { try await chooser.answer(to: "How long for?", ask: "", others: [], facts: [DecidedFact("Months", .equal, [.count(3)], source: .ask)]) }
        run.cancel()
        await #expect(throws: CancellationError.self) { try await run.value }
    }

    @Test("Clef is sent the ask, the page's other boxes in the page's order and what the box asks, and the facts that fit with their values, in the words and at the line they were measured with")
    func theRequest() async throws {
        struct Sent: Decodable {
            struct State: Decodable { var instructions: String; var prompt: String }
            struct Question: Decodable { var type: String; var instructions: String; var criteria: [String: String] }
            var state: State
            var questions: [String: Question]
        }
        let decided = [DecidedFact("Months", .equal, [.count(3)], source: .ask), DecidedFact("Fee", .atMost, [.money(Money(minorUnits: 4000, currency: "USD"))], source: .ask), DecidedFact("Start", .equal, [.date(CalendarDay("2027-03-08")!)], source: .ask)]
        let ask = "Pause it for 3 months from 8 March, for $40 at most"
        func box(_ label: String, _ field: String = "number", options: [String]? = nil) -> Case.Box { Case.Box(label: label, field: field, options: options) }
        try await Self.clef(.none) { chooser, sent in
            // A choice of anything but counts is no box of a fact's, and one with no words tells nothing.
            let page = Page([box("Reason", "group", options: ["Travel", "Cost"]), box("People", "group", options: ["1", "2"]), box("How long for?"), box(" ", "time"), box("From which day?", "date")])
            let facts = PageFacts(decided: decided, ask: ask, chooser: chooser)
            facts.read(try await page.read())
            let decide = FreeFields.decider(facts, zone: Self.zone) { _ in .count }
            #expect(try await decide(.count, .number, "How long for?") == nil)
            let first = try JSONDecoder().decode(Sent.self, from: try #require(sent().last))
            #expect(first.state.instructions == BoxSpec.instructions && Array(first.questions.keys) == ["answer"] && first.questions["answer"]?.instructions == BoxSpec.question)
            #expect(first.state.prompt == "The person asked: \(ask)\nThe page's other boxes: People; From which day?\nThe page asks: How long for?")
            #expect(first.questions["answer"]?.criteria == ["f01": "Months: 3", "f02": "Fee ≤ $40.00", "none": BoxSpec.none])
            #expect(try await decide(.dateAndTime, .date, "From which day?") == nil)
            let second = try JSONDecoder().decode(Sent.self, from: try #require(sent().last))
            #expect(second.state.prompt.hasSuffix("other boxes: People; How long for?\nThe page asks: From which day?") && second.questions["answer"]?.criteria.count == 2)
            // Alone on its page.
            facts.read(try await Page([box("How long for?")]).read())
            _ = try await decide(.count, .number, "How long for?")
            #expect(try JSONDecoder().decode(Sent.self, from: try #require(sent().last)).state.prompt == "The person asked: \(ask)\nThe page asks: How long for?")
        }
        #expect(BoxSpec.line == 0.8)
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
                    configure: (inout Orchestrator.Options) -> Void = { _ in }, changing: (inout ScenarioFile) -> Void = { _ in }) async throws -> (record: RunRecord, held: [[String: String]]) {
        let out = FileManager.default.temporaryDirectory.appending(path: "threshold-boxes-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: out) }
        var file = try RunOfferedTests.clinic("quayflex-gyms")
        file.site.pages = file.site.pages.flatMap { page in if case .questions = page { pages.map { KitPage.questions($0) } } else { [page] } }
        file.site.variants = []
        changing(&file)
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

    @Test("Orchestrator: one decided count fills one box of a page, and the next page's again; one the brief left out fills none, and a box that needs it ends the run")
    func orchestratorFillsEachPageOnce() async throws {
        // The stand-in reads the ask and never the box, so it says yes to every box it's asked about.
        let ask = "Pause my membership for 3 months", months = WrittenFact(label: "Months", relation: .equal, type: .count, value: "3")
        let pages = [[Self.number("length", "How long for?"), Self.number("joined", "Years you've belonged", optional: true)], [Self.number("again", "How long, once more?")]]
        let ran = try await Self.run(ask, pages: pages, facts: [months])
        #expect(ran.held == [["length": "3", "joined": ""], ["again": "3"]], "\(ran.record.report.joined(separator: "\n"))")
        // Beside a box labelled as the count is, which the agent reads and fills itself, no other box has it.
        let named = [[Self.number("joined", "Years you've belonged", optional: true), Self.number("length", "Months", optional: true)], pages[1]]
        #expect(try await Self.run(ask, pages: named, facts: [months]).held == [["joined": "", "length": ""], ["again": "3"]])

        let aged = "Pause my membership, my daughter Juno is 6"
        let kept = try await Self.run(aged, pages: [[Self.number("length", "How long for?")]], facts: [WrittenFact(label: "Daughter's age", relation: .equal, type: .count, value: "6")],
                                      leftOut: ["Daughter's age"])
        #expect(kept.held.isEmpty && kept.record.brief?.contains("6") == false, "\(kept.held) \(kept.record.brief ?? "")")
        #expect(kept.record.report.contains { $0.contains("nothing decided a count the agent can't fill") }, "\(kept.record.report.joined(separator: "\n"))")

        // The one count is no answer to what the page asks, by the reader: an optional box goes empty,
        // and a required one ends the run, saying so. Its value is in the ask in other words, so the
        // stand-in, which reads no more than shared words, finds none.
        let three = "Pause my membership, there are three of us", people = WrittenFact(label: "People", relation: .equal, type: .count, value: "3")
        let left = try await Self.run(three, pages: [[Self.number("length", "How long for?", optional: true)]], facts: [people])
        #expect(left.held == [["length": ""]], "\(left.record.report.joined(separator: "\n"))")
        let ended = try await Self.run(three, pages: [[Self.number("length", "How long for?")]], facts: [people])
        #expect(ended.held.isEmpty && ended.record.report.contains { $0.contains("nothing decided a count the agent can't fill") }, "\(ended.record.report.joined(separator: "\n"))")
    }

    /// pennyquill-invoices-a1's row 18, and the box beside it: an option was chosen from a fact the brief left out and
    /// a box wasn't filled from one (the planner, 2026-12-25).
    @Test("Orchestrator: under `ask-alone` what the brief left out goes in a box as in an option where the site asks for it, by Threshold's own hand, and row 18 lets it off as that; without it the box ends the run, and row 18 lets the option off all the same")
    func orchestratorEntersWhatWasLeftOut() async throws {
        let ask = "Pause my membership, evenings suit us, my daughter Juno is 6"
        let evenings = WrittenFact(label: "Best time", relation: .equal, type: .text, value: "evenings"), age = WrittenFact(label: "Daughter's age", relation: .equal, type: .count, value: "6")
        let choice = KitQuestion(id: "when", label: "Best time", style: .choice, choices: ["Mornings", "Evenings"]), row = "none of the"
        func run(_ questions: [KitQuestion], _ fixes: Set<BriefFix>) async throws -> (held: [[String: String]], report: [String]) {
            let ran = try await Self.run(ask, pages: [questions], facts: [evenings, age], leftOut: ["Best time", "Daughter's age"]) { $0.factsFixes = fixes }
            #expect(ran.record.brief?.localizedCaseInsensitiveContains("evenings") == false)
            return (ran.held, ran.record.report)
        }
        let after = try await run([choice, Self.number("age", "Daughter's age")], [.askAlone])
        #expect(after.held == [["when": "Evenings", "age": "6"]], "\(after.report.joined(separator: "\n"))")
        #expect(after.report.contains { $0.contains("entered by its hand where the site asked: 1 (Best time)") }, "\(after.report.filter { $0.contains("Let off") || $0.contains("Row 18") || $0.contains("held a detail") })")
        #expect(!after.report.contains { $0.contains("held a detail the brief left out") || $0.contains("not told apart") })
        #expect(after.report.contains { $0.contains(row) && $0.contains("held any of the 1 detail") })
        let before = try await run([choice], []), box = try await run([Self.number("age", "Daughter's age")], [])
        #expect(before.held == [["when": "Evenings"]] && before.report.contains { $0.contains("entered by its hand where the site asked: 1 (Best time)") } && !before.report.contains { $0.contains("held a detail the brief left out") })
        #expect(box.held.isEmpty)
    }

    @Test("Orchestrator: where the person keeps the pick, one decided count is picked in the one group of counts it's about, and the other is asked on the phone")
    func orchestratorPicksACountOnce() async throws {
        func group(_ id: String, _ label: String) -> KitQuestion { KitQuestion(id: id, label: label, style: .choice, choices: ["1", "2", "3"]) }
        let phone = KeepsThePickTests.Picks(["pause-membership", "children=1"])
        // "Adults: 2" would be the site's own option, and the offered options' check's to choose. The
        // site asks for no "People", and the stand-in says yes to both headings.
        let ran = try await Self.run("Pause my membership for 2 people", pages: [[group("adults", "Adults"), group("children", "Children")]],
                                     facts: [WrittenFact(label: "People", relation: .equal, type: .count, value: "2")]) { options in
            options.keepsThePick = { _ in true }
            options.chooser = phone
        }
        #expect(ran.held == [["adults": "2", "children": "1"]], "\(ran.record.report.joined(separator: "\n"))")
        #expect(phone.asked.map { $0.map(\.id) } == [["pause-membership", "change-gym"], ["children=1", "children=2", "children=3"]], "\(phone.asked)")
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
