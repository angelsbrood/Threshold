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
        let atQuestion = scenarios.filter { $0.ask.stops == .missing }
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

