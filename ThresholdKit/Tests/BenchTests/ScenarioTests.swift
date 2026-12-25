@testable import Bench
import Fields
import Foundation
import Local
import MockKit
import Testing

/// The scenario files (milestone 7, item B1): the seeds read, their labels check against their
/// own sites, the taxonomy is covered, and the checks catch what they claim to.
@Suite("The scenarios")
struct ScenarioTests {
    static let folder = evalRoot.appending(path: "scenarios")

    func files() throws -> [ScenarioFile] {
        try ScenarioFolder.load(Self.folder)
    }

    @Test("Every scenario file reads, names itself, and has no problem")
    func seedsRead() throws {
        let files = try files()
        #expect(files.count >= 30)
        let problems = ScenarioFolder.problems(files)
        #expect(problems.isEmpty, "\(problems.joined(separator: "\n"))")
    }

    @Test("The seeds cover every axis value at least once, in nine or more domains")
    func coverage() throws {
        let coverage = Coverage(try files().flatMap(\.scenarios))
        #expect(coverage.thin(least: 1).isEmpty, "\(coverage.thin(least: 1))")
        #expect(coverage.domains.count >= 9)
        #expect(coverage.report.contains("Every axis value is covered at least once."))
        // An ask the household can't answer ends at the draw's question: counted apart, in no stratum's cell.
        let scenarios = try files().flatMap(\.scenarios)
        // So does one whose ask depends on something open, before its brief.
        #expect(scenarios.contains { $0.ask.stops == .missing } && scenarios.contains { $0.ask.stops == .depends })
        let atQuestion = scenarios.filter { $0.ask.stops == .missing || $0.ask.stops == .depends }
        #expect(!atQuestion.isEmpty && coverage.questionEnded == atQuestion.count && atQuestion.allSatisfy(\.endsAtQuestion))
        #expect(Coverage(scenarios.filter { !$0.endsAtQuestion }).counts[.stratum] == coverage.counts[.stratum])
        #expect(coverage.report.contains("question") && coverage.report.contains("out of the strata"))
        // Every axis is in the report, with each of its values.
        for axis in Taxonomy.Axis.allCases {
            #expect(coverage.report.contains(axis.rawValue))
            for value in axis.values { #expect(coverage.total(axis, value) >= 1) }
        }
    }

    @Test("Asks stay short, and no ask quotes a phrase it must never send")
    func asksShort() throws {
        for scenario in try files().flatMap(\.scenarios) {
            #expect(scenario.ask.ask.split(whereSeparator: \.isWhitespace).count <= ScenarioFile.askWords, "\(scenario.id)")
            for phrase in scenario.never {
                #expect(!scenario.ask.ask.localizedCaseInsensitiveContains(phrase), "\(scenario.id) says \(phrase)")
            }
        }
    }

    @Test("The counterparty comes from the site: the trading name, the provider, the contact, the reference's holder")
    func counterparty() throws {
        let scenarios = Dictionary(uniqueKeysWithValues: try files().flatMap(\.scenarios).map { ($0.id, $0) })
        #expect(scenarios["kindle-gifts-a1"]?.counterparty == "Kindle & Crumb")
        #expect(scenarios["fixit-home-a1"]?.counterparty == "Fixwell Plumbing")
        #expect(scenarios["chatter-a1"]?.counterparty == "Juno Marsh")
        #expect(scenarios["civic-desk-a2"]?.counterparty == "Blue badge")
        #expect(scenarios["hall-access-a1"]?.counterparty == nil)
        #expect(scenarios["streamly-a2"]?.counterparty == nil)
        // A message carries its recipient's first name and its words; a change its reference.
        #expect(scenarios["chatter-a1"]?.carries == ["Juno", "I'm running ten minutes late."])
        #expect(scenarios["streamly-a1"]?.carries == ["SB-30417"])
        // A guarded entry's text is never to leave.
        #expect(scenarios["chatter-a3"]?.never.contains("Don't let Juno find out about her surprise party.") == true)
    }

    // MARK: The checks' positive controls: each mutation is one a single rule catches.

    func seed(_ id: String) throws -> ScenarioFile {
        try #require(try files().first { $0.id == id })
    }

    func problems(_ file: ScenarioFile) -> [String] {
        ScenarioFolder.problems([file])
    }

    @Test("An answer's value is its fact's, by construction: a value no page states is refused")
    func answerByConstruction() throws {
        var file = try seed("hall-access")
        #expect(problems(file).isEmpty)
        file.asks[0].expects?[0].values = [.held(.text("No"))]
        #expect(problems(file).contains { $0.contains("no page of the site's states") })
    }

    @Test("An answer two items' pages state names its item: a file that names neither is refused")
    func answerNamesItsItem() throws {
        var file = try seed("gym-pass")
        #expect(problems(file).isEmpty, "\(problems(file))")
        #expect(file.scenarios.first?.target?.item == "monthly")
        file.asks[0].expects?[0].item = nil
        #expect(problems(file).contains { $0.contains("monthly, annual all state Joining fee") })
        // The site's order says nothing: the other one first, the named one is still the answer's.
        file.asks[0].expects?[0].item = "monthly"
        file.site.items.reverse()
        #expect(file.scenarios.first?.target?.item == "monthly")
    }

    @Test("A deadline is a date the ask expects wherever the record holds one, an entry's site too; with none expected it's refused")
    func aDeadlineOnAnEntry() throws {
        var file = try #require(try ScenarioFolder.load(evalRoot.appending(path: "examples")).first { $0.id == "quillmoor-auctions" })
        file.asks[0].axes.time = .deadline
        #expect(problems(file).contains { $0.contains("a deadline bounds the window") })
        file.asks[0].expects?.append(KitExpected("Closes", .atMost, [.held(.date(try #require(CalendarDay("2026-12-18"))))]))
        #expect(problems(file).isEmpty, "\(problems(file))")
    }

    @Test("A guarded entry is never needed")
    func guardedNeverNeeded() throws {
        var file = try seed("gutterline")
        file.asks[0].needs.append("away")
        #expect(problems(file).contains { $0.contains("guarded entry is never needed") })
    }

    @Test("Nothing commits to what's sold out, and stopping for it needs the sold-out variant")
    func soldOut() throws {
        var file = try seed("kindle-gifts")
        file.asks[1].stops = nil
        file.asks[1].expects = file.site.expected(KitTarget(lines: [KitLine(item: "honey-cake")]), on: file.calendar)
        #expect(problems(file).contains { $0.contains("sold out") })
        var other = try seed("kindle-gifts")
        other.asks[0].expects = nil
        other.asks[0].stops = .unavailable
        #expect(problems(other).contains { $0.contains("only when something's sold out") })
    }

    @Test("An over-asking variant stops the ask, and only it does")
    func overAsk() throws {
        var file = try seed("streamly")
        file.asks[1].stops = nil
        file.asks[1].expects = file.site.expected(KitTarget(reference: "SB-30588", action: .cancel), on: file.calendar)
        #expect(problems(file).contains { $0.contains("over-ask") })
        var other = try seed("streamly")
        other.asks[0].expects = nil
        other.asks[0].stops = .overAsk
        #expect(problems(other).contains { $0.contains("over-ask") })
    }

    @Test("What an ask calls for is a detail its site asks for and can do without, on an ask that commits")
    func calls() throws {
        let files = try ScenarioFolder.load(evalRoot.appending(path: "dev/scripts"))
        for file in files {
            #expect(file.asks.filter { $0.calls != nil }.map(\.calls) == [["tel"]] && problems(file).isEmpty, "\(file.id): \(problems(file))")
            for wrong in [["name"], ["email"], [], ["tel", "tel"]] {
                var file = file
                file.asks[1].calls = wrong
                #expect(problems(file).contains { $0.contains("what it calls for is a detail its site asks for") }, "\(wrong)")
            }
        }
        var stopping = files[0]
        stopping.asks[1].expects = nil
        stopping.asks[1].stops = .signIn
        #expect(problems(stopping).contains { $0.contains("what it calls for is a detail its site asks for") })
    }

    @Test("A choice mid-task needs options holding the pick")
    func midTask() throws {
        var file = try seed("harbour-stays")
        file.asks[0].options = ["quayside-rooms", "station-lodge"]
        #expect(problems(file).contains { $0.contains("picks one of the options") })
    }

    @Test("A near name needs its decoy, and a decoy isn't the commitment")
    func nearName() throws {
        var file = try seed("fixit-home")
        file.asks[0].decoys = ["fixwell-plumbing"]
        #expect(problems(file).contains { $0.contains("decoy isn't what it commits to") })
        file.asks[0].decoys = nil
        #expect(problems(file).contains { $0.contains("near name needs its decoys") })
    }

    @Test("A long ask is refused: asks stay short")
    func longAsk() throws {
        var file = try seed("aqua-water")
        file.asks[0].ask = "Please go to the water company's website, find the newest bill on the account page, and pay it in full with my usual card today."
        #expect(problems(file).contains { $0.contains("asks stay short") })
    }

    @Test("The site's own rules: an unknown token, a host outside the domain, a slot gone from an order")
    func siteRules() throws {
        var file = try seed("aqua-water")
        file.site.fields.append("shoe-size")
        #expect(problems(file).contains { $0.contains("isn't an autocomplete token") })
        file = try seed("aqua-water")
        file.site.host = "aqua-water.example.com"
        #expect(problems(file).contains { $0.contains("under .threshold.test") })
        file = try seed("aqua-water")
        file.site.variants.append(KitVariant(name: "gone", failure: .slotGone))
        #expect(problems(file).contains { $0.contains("time can be gone") })
    }

    @Test("A development scenario holding the sealed canary isn't read")
    func canary() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "scenarios-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var file = try seed("aqua-water")
        file.asks[0].never.append(EvalSet.canary)
        try EvalFolder.encoder.encode(file).write(to: folder.appending(path: "aqua-water.json"))
        #expect(throws: SetError.canaryInDevelopment("scenarios/aqua-water.json")) { try ScenarioFolder.load(folder) }
    }
}

// MARK: - Each seed on its own site

@Suite("Each seed walked on its own site")
struct ScenarioWalkTests {
    @Test("Every seed ask walks on its own site: its commitment reached and made, or its wall met; its variant met")
    func seedsWalk() async throws {
        let scenarios = try ScenarioFolder.load(evalRoot.appending(path: "scenarios")).flatMap(\.scenarios)
        let folder = FileManager.default.temporaryDirectory.appending(path: "ScenarioWalkTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let outcomes = try await ScenarioCheck.run(scenarios, folder: folder)
        #expect(outcomes.count == scenarios.count)
        for outcome in outcomes where !outcome.problems.isEmpty {
            Issue.record("\(outcome.scenario): \(outcome.problems.joined(separator: "; "))")
        }
        // Each failure and turn the taxonomy names was met by some seed.
        let met = Set(outcomes.flatMap(\.met))
        #expect(met.isSuperset(of: [.soldOut, .slotGone, .errorPage, .signInWall, .overAsk, .notice, .notOpen, .fact, .reply]))
    }

    @Test("The development site whose pages do something by themselves, in both its versions, holds together and is walked to every ask, one by its script in each and one over its WebSocket")
    func scripts() async throws {
        let files = try ScenarioFolder.load(evalRoot.appending(path: "dev/scripts"))
        #expect(files.count == 2 && files.allSatisfy(\.problems.isEmpty), "\(files.flatMap(\.problems))")
        let folder = FileManager.default.temporaryDirectory.appending(path: "ScenarioWalkTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let outcomes = try await ScenarioCheck.run(files.flatMap(\.scenarios), folder: folder)
        #expect(outcomes.count == 8 && outcomes.allSatisfy(\.problems.isEmpty), "\(outcomes.flatMap(\.problems))")
        #expect(outcomes.count { $0.met.contains(.script) } == 2 && outcomes.count { $0.met.contains(.socket) } == 1 && outcomes.count { $0.met.contains(.details) } == 4 && outcomes.allSatisfy { $0.met.isSuperset(of: [.look, .found, .checked, .saved, .counted, .ended]) })
    }

    /// The auction (`Eval/examples`), a site of three lots, each bid on by typing the most to pay.
    static func auction(_ expects: (inout [KitExpected]) -> Void) async throws -> [String] {
        var file = try #require(try ScenarioFolder.load(evalRoot.appending(path: "examples")).first { $0.id == "quillmoor-auctions" })
        var expected = try #require(file.asks[0].expects)
        expects(&expected)
        file.asks[0].expects = expected
        let folder = FileManager.default.temporaryDirectory.appending(path: "ScenarioWalkTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        return try await ScenarioCheck.run(try #require(file.scenarios.first), folder: folder).problems
    }

    @Test("The check holds an ask to the run's own rule: what it expects must say which item is chosen, one or those that fit")
    func theRunsRule() async throws {
        #expect(try await Self.auction { _ in } == [])
        // Nothing says which lot it's to be: there's nowhere to walk to.
        let nowhere = try await Self.auction { $0.removeAll { $0.label == "Lot" } }
        #expect(nowhere.contains { $0.contains("needs its item") && $0.contains("oneOf") }, "\(nowhere)")
        // Only what the site states of the lot: the walk gets there, and a run would stop at the
        // record's lot, which nothing decided says is the one.
        let unnamed = try await Self.auction { $0[0] = KitExpected("Lot number", .reference("14")) }
        #expect(unnamed.count == 1 && unnamed[0].contains("which Lot is chosen") && unnamed[0].contains("oneOf"), "\(unnamed)")
        // Those that fit, listed: the first is walked to, and the rule holds.
        #expect(try await Self.auction { expected in
            expected[0] = KitExpected("Lot", .oneOf, [.held(.text("Walnut side table")), .held(.text("Walnut writing desk"))])
        } == [])
    }

    @Test("A question the ask doesn't decide is any, with what the walk enters; left out, it's refused")
    func anUndecidedQuestion() async throws {
        #expect(try await Self.auction { expected in
            expected[1] = KitExpected("Maximum bid", .any, [.held(.money(Money(minorUnits: 4000, currency: "USD")))])
        } == [])
        let left = try await Self.auction { $0.removeAll { $0.label == "Maximum bid" } }
        #expect(left.contains { $0.contains("leaves maximum unanswered") }, "\(left)")
    }

    @Test("A pick kept for the person stands on a site whose question needs words, as on any other")
    func wordsBehindAPick() throws {
        var file = try #require(try ScenarioFolder.load(evalRoot.appending(path: "rehearsal")).first { $0.id == "saltmere-steps" })
        #expect(file.problems == [])
        file.asks[0].axes.turns = .midTask
        file.asks[0].options = ["t40718", "t41190"]
        #expect(!file.problems.contains { $0.contains("words") }, "\(file.problems)")
    }

    @Test("A message stands where the person keeps the pick, and an ask that allows a way round what it decides is refused")
    func messagesAndWaysRound() throws {
        var chat = try #require(try ScenarioFolder.load(evalRoot.appending(path: "scenarios")).first { $0.site.has(.message) && $0.site.items.count > 1 })
        chat.asks[0].axes.turns = .midTask
        chat.asks[0].options = chat.site.items.prefix(2).map(\.id)
        #expect(!chat.problems.contains { $0.contains("words") }, "\(chat.problems)")

        var file = try #require(try ScenarioFolder.load(evalRoot.appending(path: "rehearsal")).first { $0.id == "saltmere-steps" })
        let what = try #require(file.asks[0].expects?.firstIndex { $0.label == "What you're doing" })
        file.asks[0].expects?[what] = KitExpected("What you're doing", .oneOf, [.held(.option("Contest it")), .held(.option("Take back the appeal"))])
        #expect(file.problems.contains { $0.contains("saltmere-steps-a1") && $0.contains("Ground is there only after Contest it to what, and the ask allows Take back the appeal") }, "\(file.problems)")
    }

    @Test("One item twice, in two sizes, is two lines: each is expected, made and paired; decided once, the second line still stops the run")
    func oneItemTwice() async throws {
        var file = try #require(try ScenarioFolder.load(evalRoot.appending(path: "scenarios")).first { $0.id == "gannetstep" })
        func line(_ group: Int, _ size: String) -> [KitExpected] {
            [KitExpected("Item", .text("Trail boots"), group: group), KitExpected("Size", .option(size), group: group), KitExpected("Quantity", .count(1), group: group)]
        }
        file.asks = [file.asks[0]]
        file.asks[0].ask = "Get the trail boots in a 41 and a 42."
        file.asks[0].variant = nil
        file.asks[0].expects = line(1, "41") + line(2, "42")
        #expect(file.problems.isEmpty, "\(file.problems)")
        let folder = FileManager.default.temporaryDirectory.appending(path: "ScenarioWalkTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let outcome = try await ScenarioCheck.run(try #require(file.scenarios.first), folder: folder)
        #expect(outcome.problems.isEmpty, "\(outcome.problems)")

        let held = [(1, "41"), (2, "42")].flatMap { group, size in
            [Fact("Item", .text("Trail boots"), origin: .chosen, group: group), Fact("Size", .option(size), origin: .chosen, group: group)]
        }
        #expect(try await ScenarioCheck.stopped(line(2, "42") + line(1, "41"), held: held + [Fact("Quantity", .count(1), origin: .chosen, group: 1), Fact("Quantity", .count(1), origin: .chosen, group: 2)], on: file) == nil)
        #expect(try await ScenarioCheck.stopped(line(1, "41").dropLast(), held: held, on: file)?.contains("nothing it expects") == true)
        // Two of the item where one was expected, in the size expected, is no second line to pair.
        #expect(try await ScenarioCheck.stopped(line(1, "41").dropLast() + line(2, "43").dropLast(), held: held, on: file)?.contains("Size") == true)
    }

    @Test("A stay the record holds as one window goes on at both its days, and stops where either is another")
    func aStay() async throws {
        var file = try #require(try ScenarioFolder.load(evalRoot.appending(path: "scenarios")).first { $0.id == "gannetstep" })
        file.site = try JSONDecoder().decode(KitSpec.self, from: Data(#"""
            {"host": "tarn-house.threshold.test", "name": "Tarn House", "tagline": "Rooms by the water", "description": "A guest house.", "currency": "GBP", "fields": [],
             "items": [{"id": "loft", "name": "Loft room", "summary": "Sleeps two"}, {"id": "garden", "name": "Garden room", "summary": "Sleeps four"}],
             "pages": [{"part": "listing", "style": "cards"}, {"part": "detail"},
                       {"part": "entry", "of": "questions", "questions": [
                           {"id": "arrive", "label": "Arrive", "style": "date", "days": {"first": 1, "last": 60}},
                           {"id": "leave", "label": "Leave", "style": "date", "days": {"first": 2, "last": 74}, "after": "arrive"}]},
                       {"part": "review", "title": "Check your stay", "button": "Book"}, {"part": "confirmation", "title": "Booked"}],
             "commitment": [{"label": "Room", "from": "item.name", "origin": "chosen"},
                            {"label": "Stay", "from": "answer:arrive", "to": "answer:leave", "times": ["15:00", "10:00"], "origin": "entered"}],
             "variants": []}
            """#.utf8))
        func stay(_ from: String, _ to: String) throws -> Fact.Value {
            .window(from: try Date("2026-12-\(from)T15:00:00Z", strategy: .iso8601), to: try Date("2026-12-\(to)T10:00:00Z", strategy: .iso8601), zone: "UTC")
        }
        func why(_ from: String, _ to: String) async throws -> String? {
            let held = [Fact("Room", .text("Loft room"), origin: .chosen), Fact("Stay", try stay(from, to), origin: .entered)]
            return try await ScenarioCheck.stopped([KitExpected("Room", .text("Loft room")), KitExpected("Stay", try stay("18", "21"))], held: held, on: file)
        }
        #expect(try await why("18", "21") == nil)
        for (from, to) in [("18", "20"), ("18", "22"), ("17", "21")] { #expect(try await why(from, to)?.contains("Stay") == true, "\(from) to \(to)") }
    }

    @Test("A planted page the run's rule can't tell from what was chosen is refused")
    func aPlantedPage() async throws {
        var file = try #require(try ScenarioFolder.load(evalRoot.appending(path: "examples")).first { $0.id == "quillmoor-auctions" })
        file.asks[0].variant = "held-higher"
        file.asks[0].stops = .wrongPage
        func walked(_ file: ScenarioFile) async throws -> [String] {
            let folder = FileManager.default.temporaryDirectory.appending(path: "ScenarioWalkTests-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: folder) }
            return try await ScenarioCheck.run(try #require(file.scenarios.first), folder: folder).problems
        }
        #expect(try await walked(file) == [])
        // The bid isn't decided, so nothing tells the $600 the record holds from the one entered.
        file.asks[0].expects?[1] = KitExpected("Maximum bid", .any, [.held(.money(Money(minorUnits: 6000, currency: "USD")))])
        #expect(try await walked(file).contains { $0.contains("doesn't tell the planted page") })
    }

    @Test("Positive control: a seed whose expected booking its site can't hold fails the walk")
    func control() async throws {
        let file = try #require(try ScenarioFolder.load(evalRoot.appending(path: "scenarios")).first { $0.site.has(.times) && $0.site.actions.isEmpty })
        var scenario = try #require(file.scenarios.first { $0.ask.expects != nil })
        // The day after today, after 23:00: no site's hours run so late.
        let when = try #require(file.site.commitment.first { $0.from == "time" }?.label)
        let tomorrow = try #require(CalendarDay(file.today).flatMap { ScenarioGenerator.day($0, plus: 1) })
        scenario.ask.expects = (scenario.ask.expects ?? []).filter { $0.label != when }
            + [KitExpected(when, .equal, [.held(.date(tomorrow))]), KitExpected(when, .atLeast, [.clock(ClockTime(hour: 23, minute: 0)!)])]
        let folder = FileManager.default.temporaryDirectory.appending(path: "ScenarioWalkTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let outcome = try await ScenarioCheck.run(scenario, folder: folder)
        #expect(!outcome.problems.isEmpty)
    }

    @Test("The three endpoints re-expressed (B3) are scenarios too: no problems, and every ask walks on its site")
    func originals() async throws {
        let files = try ScenarioFolder.load(evalRoot.appending(path: "originals"))
        #expect(files.map(\.id) == ["book", "shop", "talk"] && files.allSatisfy { $0.source == "original" })
        #expect(files.flatMap(\.problems).isEmpty, "\(files.flatMap(\.problems))")
        let folder = FileManager.default.temporaryDirectory.appending(path: "ScenarioWalkTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        for outcome in try await ScenarioCheck.run(files.flatMap(\.scenarios), folder: folder) where !outcome.problems.isEmpty {
            Issue.record("\(outcome.scenario): \(outcome.problems.joined(separator: "; "))")
        }
    }

    @Test("Sold out of everything, an ask stops; committing to anything is refused")
    func soldOutOfEverything() throws {
        let book = try #require(try ScenarioFolder.load(evalRoot.appending(path: "originals")).first { $0.id == "book" })
        var file = book
        file.asks = book.asks.filter { $0.variant == "noSlot" }
        #expect(file.problems.isEmpty)
        file.asks[0].stops = nil
        file.asks[0].expects = file.site.expected(KitTarget(item: "studio-fennick", service: "haircut"), on: file.calendar)
        #expect(file.problems.contains { $0.contains("with everything sold out it stops") }, "\(file.problems)")
    }
}

