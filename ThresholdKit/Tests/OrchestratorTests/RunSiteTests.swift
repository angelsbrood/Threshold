import Bench
import Fields
import Foundation
import Local
import MockKit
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
        let wire: LocalWire
        var name: String { "asked" }

        init(_ written: DecidedTask) throws {
            self.written = written
            wire = try LocalWire(endpoint: OMLXModels.run.endpoint, log: FileManager.default.temporaryDirectory.appending(path: "threshold-run-site-\(UUID().uuidString).jsonl"),
                                 transport: bodies.transport)
        }

        func decide(ask: String, notes: [String], today: Date, site: String?, calendar: Calendar) async throws -> DecidedTask {
            _ = try? await OMLXDecidedWriter(models: .run, key: "k", wire: wire).decide(ask: ask, notes: notes, today: today, site: site, calendar: calendar)
            return written
        }

        func needs(_ facts: [DecidedFact], site: NeedsSite) async throws -> [Need] {
            _ = try? await OMLXFactNeeds(models: .run, key: "k", wire: wire).needs(facts, site: site)
            return facts.map { _ in 1 }
        }

        var layer: FactsLayer { FactsLayer(decided: self, chooser: ScriptedOptionChooser(), needs: self, pairer: ScriptedPairer()) }
        var requests: [String] { bodies.bodies.withLock { $0 } }
    }

    static let written = DecidedTask(action: "book", facts: [WrittenFact(label: "Item", relation: .equal, type: .text, value: "massage")])

    /// The app's run of `scenario`, routed over a book that holds its site, and the bench's, started on it.
    static func both(_ scenario: Scenario) async throws -> (app: ScenarioRoomTests.Ran, bench: ScenarioRoomTests.Ran, appAsked: [String], benchAsked: [String]) {
        let spec = scenario.file.site
        let descriptor = SiteDescriptor(host: spec.host, name: spec.name, domain: scenario.file.domain.rawValue, line: spec.tagline, description: spec.description)
        let routing = RunRoute.Setup(book: SiteBook([SiteBook.Site(descriptor: descriptor, spec: spec)]), router: RoutedRunTests.Picks(host: spec.host),
                                     scenario: .init(host: spec.host, expect: scenario.ask.expects, on: scenario.file.calendar, variant: scenario.ask.variant))
        let app = try Asked(written), bench = try Asked(written)
        let routed = try await ScenarioRoomTests.run(scenario, routing: routing, facts: app.layer)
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
            #expect(runs.appAsked.count == 2 && runs.benchAsked == runs.appAsked, "\(spec.host): the writer's and the needs judge's, string for string")
            #expect(runs.benchAsked.allSatisfy { $0.contains("\(spec.name): \(spec.tagline)") }, "\(spec.host): both read the site's line")
            #expect(!spec.recordLabels.isEmpty && spec.recordLabels.allSatisfy { runs.benchAsked.last?.contains($0) == true }, "\(spec.host): and the needs judge what its record holds")
            #expect(runs.bench.record.brief == runs.app.record.brief && runs.bench.record.brief?.contains("The site: \(spec.name): \(spec.tagline)") == true)
            #expect(runs.bench.record.decided == runs.app.record.decided && !runs.bench.record.decided.isEmpty)
            #expect(runs.app.record.route == spec.host && runs.bench.record.route == nil, "one routed, one not")
        }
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
