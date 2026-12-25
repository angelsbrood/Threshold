import Bench
import Fields
import Foundation
import Local
import MockKit
import Outline
@testable import Orchestrator
import Testing

/// Milestone 9, B2 (the planner, 2026-12-23): what the facts layer reads of a run's site is the
/// same whether routing chose the site, as the app's runs do, or the run was started on it, as
/// the bench's whole runs are.
@Suite("A run's site, for the facts layer")
@MainActor
struct RunSiteTests {
    /// A facts layer that sends each request the real writer and the real needs judge would, to a
    /// transport that keeps it and answers nothing, then goes on with a fixed answer.
    struct Asked: DecidedWriter, FactNeeds {
        let bodies = DrawSiteTests.Bodies()
        let written: DecidedTask
        let answers: RunBriefTests.NeedsByLabel
        let wire: LocalWire
        var name: String { "asked" }

        init(_ written: DecidedTask, answers: RunBriefTests.NeedsByLabel = .init(unneeded: [])) throws {
            self.written = written
            self.answers = answers
            wire = try LocalWire(endpoint: OMLXModels.run.endpoint, log: FileManager.default.temporaryDirectory.appending(path: "threshold-run-site-\(UUID().uuidString).jsonl"),
                                 transport: bodies.transport)
        }

        func decide(ask: String, notes: [String], today: Date, site: String?, commits: Bool, calendar: Calendar) async throws -> DecidedTask {
            _ = try? await OMLXDecidedWriter(models: .run, key: "k", wire: wire).decide(ask: ask, notes: notes, today: today, site: site, commits: commits, calendar: calendar)
            return written
        }

        func tells(_ facts: [DecidedFact], site: NeedsSite) async throws -> [Double] { facts.map { _ in 0 } }
        func needs(_ facts: [DecidedFact], site: NeedsSite) async throws -> [Need] {
            _ = try? await OMLXFactNeeds(models: .run, key: "k", wire: wire).needs(facts, site: site)
            return try await answers.needs(facts, site: site)
        }

        func reads(_ facts: [DecidedFact], left: [String], site: NeedsSite) async throws -> BriefRead {
            _ = try? await OMLXFactNeeds(models: .run, key: "k", wire: wire).reads(facts, left: left, site: site)
            return BriefRead(task: site.task.map { _ in 1 }, lines: facts.map { _ in LineRead() })
        }

        func goesOut(_ question: String, beside: [String], ask: String, site: String?) async throws -> Double {
            _ = try? await OMLXFactNeeds(models: .run, key: "k", wire: wire).goesOut(question, beside: beside, ask: ask, site: site)
            return try await answers.goesOut(question, beside: beside, ask: ask, site: site)
        }

        var layer: FactsLayer { FactsLayer(decided: self, chooser: ScriptedOptionChooser(), needs: self, pairer: ScriptedPairer()) }
        var requests: [String] { bodies.bodies.withLock { $0 } }
    }

    static let written = DecidedTask(action: "book", facts: [WrittenFact(label: "Item", relation: .equal, type: .text, value: "massage")])

    /// The app's run of `scenario`: routed over a book that holds its site.
    static func app(_ scenario: Scenario, _ facts: Asked) async throws -> ScenarioRoomTests.Ran {
        let spec = scenario.file.site
        let descriptor = SiteDescriptor(host: spec.host, name: spec.name, domain: scenario.file.domain.rawValue, line: spec.tagline, description: spec.description)
        let routing = RunRoute.Setup(book: SiteBook([SiteBook.Site(descriptor: descriptor, spec: spec)]), router: RoutedRunTests.Picks(host: spec.host),
                                     scenario: .init(host: spec.host, expect: scenario.ask.expects, on: scenario.file.calendar, variant: scenario.ask.variant))
        return try await ScenarioRoomTests.run(scenario, routing: routing, facts: facts.layer)
    }

    /// The app's run, and the bench's, started on the site.
    static func both(_ scenario: Scenario, written: DecidedTask = written, answers: RunBriefTests.NeedsByLabel = .init(unneeded: [])) async throws -> (app: ScenarioRoomTests.Ran, bench: ScenarioRoomTests.Ran, appAsked: [String], benchAsked: [String]) {
        let app = try Asked(written, answers: answers), bench = try Asked(written, answers: answers)
        let routed = try await Self.app(scenario, app)
        let started = try await ScenarioRoomTests.run(scenario, facts: bench.layer)
        return (routed, started, app.requests, bench.requests)
    }

    @Test("For one ask, the app's routed run and the bench's whole run send the writer and the needs judge the same requests, and write the same brief: on a development site, and on one no folder lists")
    func theSameRequests() async throws {
        let known = ScenarioRoomTests.scenario("linden-clinic-a1")
        var file = known.file
        file.site.host = "brackenfold-clinic.threshold.test"
        file.site.name = "Brackenfold Clinic"
        file.site.tagline = "Massage by the weir"
        #expect(RoutedRunTests.book.descriptor(host: file.site.host) == nil, "a site a session wrote later")
        for scenario in [known, Scenario(file: file, ask: known.ask)] {
            let spec = scenario.file.site, runs = try await Self.both(scenario)
            #expect(runs.appAsked.count == 3 && runs.benchAsked == runs.appAsked, "\(spec.host): the writer's, the needs judge's and the reading of the lines, string for string")
            #expect(runs.benchAsked.allSatisfy { $0.contains("\(spec.name): \(spec.tagline)") }, "\(spec.host): all read the site's line")
            #expect(!spec.recordLabels.isEmpty && spec.recordLabels.allSatisfy { runs.benchAsked.last?.contains($0) == true }, "\(spec.host): and the needs judge what its record holds")
            #expect(runs.bench.record.brief == runs.app.record.brief && runs.bench.record.brief?.contains("The site: \(spec.name): \(spec.tagline)") == true)
            #expect(runs.bench.record.decided == runs.app.record.decided && !runs.bench.record.decided.isEmpty)
            #expect(runs.app.record.route == spec.host && runs.bench.record.route == nil, "one routed, one not")
        }
    }

    @Test("An ask that names its site, the needs judge giving that no line, runs to its end, routed or started there: the site's own line isn't a left-out detail (an auction ask's run had stopped before its room)")
    func theSitesNameLeftOut() async throws {
        let known = ScenarioRoomTests.scenario("linden-clinic-a1"), name = known.file.site.name
        var ask = known.ask
        ask.ask += " It's at \(name)."
        let scenario = Scenario(file: known.file, ask: ask)
        let naming = DecidedTask(action: Self.written.action, facts: Self.written.facts + [WrittenFact(label: "Site", relation: .equal, type: .party, value: name)])
        let runs = try await Self.both(scenario, written: naming, answers: .init(unneeded: ["Site"]))
        for ran in [runs.app, runs.bench] {
            #expect(ran.record.stop == nil && ran.record.brief?.contains(name) == true && !ran.report.contains("the run stopped before any room started"), "\(ran.report)")
            #expect(ran.report.contains("1 of the details the brief left out is in the site book's own lines") && !ran.report.contains("the screen stopped"), "\(ran.report)")
            #expect(ran.report.contains("1 of the details the brief left out is in Threshold's own words in the requests (the site book's lines,"), "\(ran.report)")
            // Row 1 says it was set aside, and no row that nothing was left out.
            #expect(ran.report.contains("of the 1 detail the brief left out, 1 was set aside") && ran.report.contains("1 detail left out set aside, in Threshold's own words or the site's catalog, of 1 in all"), "\(ran.report)")
            #expect(!ran.report.contains("the brief left nothing out"), "\(ran.report)")
            #expect(ran.record.decided.contains { $0.hasPrefix("Site · party") } && ran.record.carried.isEmpty, "\(ran.record.decided)")
        }
    }

    @Test("The 12 recorded asks whose left-out detail is in their site's line go on through a whole run as the app makes it, the routed place's line in the brief with it: no check and no screen stops one")
    func theTwelveThroughARun() async throws {
        var places = 0
        for ask in try SiteLineTests.twelve() {
            let answers = RunBriefTests.NeedsByLabel(unneeded: ask.labels("left"), byTaskLine: ask.labels("task line"))
            let ran = try await Self.app(ScenarioRoomTests.scenario(ask.id), try Asked(ask.written, answers: answers))
            #expect(ran.record.brief != nil && !ran.report.contains("the run stopped before any room started") && !ran.report.contains("the screen stopped"), "\(ask.id): \(ran.report)")
            #expect(ran.report.contains("in the site book's own lines"), "\(ask.id)")
            if ran.record.brief?.contains("\nPlace: ") == true { places += 1 }
        }
        print("the routed place's line is in \(places) of the 12")
        #expect(places > 0, "some have the routed place's line")
    }

    /// `linden-clinic-a1` asked with a reason the needs judge leaves out, on a site whose tagline and
    /// summary say the same word.
    static func reason() throws -> Scenario {
        let known = ScenarioRoomTests.scenario("linden-clinic-a1")
        var file = known.file, ask = known.ask
        file.site.tagline = "Massage for arthritis"
        file.site.items[file.site.items.startIndex].summary = "Arthritis care and massage."
        ask.ask += " It's for my arthritis."
        return Scenario(file: file, ask: ask)
    }
    static let withReason = DecidedTask(action: written.action, facts: written.facts + [WrittenFact(label: "Reason", relation: .equal, type: .text, value: "arthritis")])

    /// The words each picture the run's agent was sent shows, read as a person would.
    static func pictures(_ scenario: Scenario, answers: RunBriefTests.NeedsByLabel) async throws -> (ran: ScenarioRoomTests.Ran, read: [String]) {
        let out = FileManager.default.temporaryDirectory.appending(path: "threshold-outlined-\(UUID().uuidString)")
        var frames: [Data] = []
        let ran = try await ScenarioRoomTests.run(scenario, out: out, facts: try Asked(withReason, answers: answers).layer, outline: OutlineOptions(list: .run)) { _ in
            let files = (FileManager.default.enumerator(at: out, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []).filter { $0.pathExtension == "png" }
            frames = files.compactMap { try? Data(contentsOf: $0) }
        }
        var read: [String] = []
        for frame in frames { read.append(try await recognizeText(frame).joined(separator: " ").lowercased()) }
        return (ran, read)
    }

    @Test("On an outlined site whose own words hold a left-out reason, no picture the agent is sent shows it, and the report counts it; given a line of its own, the pictures do show it, so the reading can fail")
    func hiddenInEveryPicture() async throws {
        let scenario = try Self.reason()
        let hidden = try await Self.pictures(scenario, answers: .init(unneeded: ["Reason"]))
        #expect(hidden.ran.record.stop == nil && hidden.read.count > 3, "\(hidden.ran.report)")
        #expect(hidden.read.allSatisfy { !$0.contains("arthritis") } && hidden.read.contains { $0.contains("massage") }, "\(hidden.read)")
        #expect(hidden.ran.report.contains("outline: 1 word only the site book's lines bring to the brief, in what it left out, is off the list"), "\(hidden.ran.report)")
        let shown = try await Self.pictures(scenario, answers: .init(unneeded: []))
        #expect(shown.read.contains { $0.contains("arthritis") } && !shown.ran.report.contains("off the list"), "\(shown.read)")
    }

    @Test("The draw still knows no site on a run given no book: only form-asks reads one there")
    func theDrawIsAsItWas() throws {
        let nowhere = URL(filePath: "/nowhere"), scenario = ScenarioRoomTests.scenario("linden-clinic-a1")
        var options = Orchestrator.Options(task: scenario.ask.ask, provider: .scripted, out: nowhere, room: .init(golden: nowhere, rooms: nowhere))
        let family = try GroundFamily.kit(scenario.file.site)
        options.ground = Ground.standard.adding(family)
        options.family = family.name
        #expect(family.site == scenario.file.site && Orchestrator.drawSite(options, host: family.host) == nil)
        #expect(GroundFamily.shop.site == nil)
    }
}
