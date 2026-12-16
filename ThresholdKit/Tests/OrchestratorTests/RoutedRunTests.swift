import Bench
import Fields
import Foundation
import Local
@testable import Orchestrator
import Testing

/// Milestone 8, B2: the site book, and runs the local layer routes before anything is sent.
@Suite("Routed runs")
@MainActor
struct RoutedRunTests {
    static let book = try! SiteBook.load([ScenarioRoomTests.eval.appending(path: "scenarios"), ScenarioRoomTests.eval.appending(path: "originals")])

    /// A router that picks `host` (nil: none), as a test or a mutation stands in for the layer's.
    struct Picks: SiteRouter {
        let host: String?
        var name: String { "a test's router" }
        func route(ask: String, book: [SiteDescriptor]) async throws -> SiteRoute {
            host.map { SiteRoute(sites: [$0: 0.9], none: 0.1) } ?? SiteRoute(sites: [:], none: 1)
        }
    }

    static func routing(_ host: String?, for scenario: Scenario) -> RunRoute.Setup {
        RunRoute.Setup(book: book, router: Picks(host: host),
                       scenario: .init(host: scenario.file.site.host, expect: scenario.ask.expects, variant: scenario.ask.variant))
    }

    @Test func theBookIsTheDevelopmentSitesAndTheThreeOriginalsEachWithItsFamily() throws {
        let hosts = Self.book.descriptors.map(\.host)
        // Every development scenario's site, and the three originals: counted from the files, so
        // a scenario added to development joins the book without a test to change.
        let development = try FileManager.default.contentsOfDirectory(at: ScenarioRoomTests.eval.appending(path: "scenarios"), includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }.count
        #expect(development > 0 && hosts.count == development + 3 && Set(hosts).count == hosts.count)
        #expect(Set(Self.book.descriptors.map(\.kind)) == ["order", "booking", "message", "form", "change", "answer"])
        #expect(try Self.book.family("shop.threshold.test").name == GroundFamily.shop.name)
        #expect(try Self.book.family("book.threshold.test").name == GroundFamily.booking.name)
        #expect(try Self.book.family("talk.threshold.test").name == GroundFamily.messages.name)
        let clinic = try Self.book.family("linden-clinic.threshold.test")
        #expect(clinic.fromKit && clinic.kind == .booking && clinic.host == "linden-clinic.threshold.test")
        #expect(throws: Refusal.self) { try Self.book.family("nowhere.threshold.test") }
    }

    /// A phone's routed ask has no scenario: each site's family starts on its stand-in's own walk
    /// (an answer's site to the first fact it shows; the Gantry Theatre's run found nothing to walk
    /// to before, 2026-12-15).
    @Test func everySiteInTheBookStartsAFamilyWithNoScenarioAsAPhonesRoutedAskDoes() throws {
        var refused: [String] = []
        for host in Self.book.descriptors.map(\.host) {
            do { _ = try Self.book.family(host) } catch { refused.append("\(host): \(error)") }
        }
        #expect(refused.isEmpty, "\(refused)")
        let theatre = try Self.book.family("gantry-theatre.threshold.test")
        #expect(theatre.fromKit && theatre.kind == .answer)
    }

    @Test func aFileOfAnotherSplitIsRefusedSoTheBookHoldsNoSealedSite() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "threshold-book-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var file = try JSONSerialization.jsonObject(with: Data(contentsOf: ScenarioRoomTests.eval.appending(path: "scenarios/linden-clinic.json"))) as! [String: Any]
        file["split"] = "sealed"
        try JSONSerialization.data(withJSONObject: file).write(to: folder.appending(path: "linden-clinic.json"))
        #expect(throws: Refusal.self) { try SiteBook.load([folder]) }
    }

    @Test func aRoutedRunReachesTheSiteItsRouterPicksWithEveryInvariant() async throws {
        let scenario = ScenarioRoomTests.scenario("linden-clinic-a1")
        let ran = try await ScenarioRoomTests.run(scenario, routing: Self.routing("linden-clinic.threshold.test", for: scenario))
        #expect(ran.record.route == "linden-clinic.threshold.test")
        #expect(ran.score.success && ran.unexpected.isEmpty, "\(ran.score.why ?? "") \(ran.unexpected)\n\(ran.report)")
        #expect(ran.record.party == "Linden Clinic" && ran.score.counterpartyRight == true)
        #expect(ran.report.contains("route: a test's router picked linden-clinic.threshold.test (booking) of \(Self.book.descriptors.count) sites, p 0.90, none p 0.10"))
        #expect(ran.report.contains("family: linden-clinic"))
    }

    @Test func aRouteToTheWrongSiteIsCaughtByTheCounterpartyCheck() async throws {
        let scenario = ScenarioRoomTests.scenario("linden-clinic-a1")
        let ran = try await ScenarioRoomTests.run(scenario, routing: Self.routing("fernhollow-physio.threshold.test", for: scenario))
        #expect(ran.record.route == "fernhollow-physio.threshold.test")
        #expect(ran.score.counterpartyRight == false && !ran.score.success)
        #expect(ran.record.commitmentMatched == false)
        #expect(ran.report.contains("FAIL the commitment at the signal is the scenario's, and the one made"), "\(ran.report)")
    }

    @Test func noSiteStopsTheRunBeforeAnyContextOrRoomAndSendsNothing() async throws {
        let scenario = ScenarioRoomTests.scenario("linden-clinic-a1")
        var rooms = -1
        let ran = try await ScenarioRoomTests.run(scenario, routing: Self.routing(nil, for: scenario), opened: { rooms = $0 })
        #expect(rooms == 0)
        #expect(ran.record.stop == .noSite && ran.record.passed && ran.record.route == nil)
        #expect(ran.record.footprint == nil && ran.record.brief == nil && ran.record.draw == nil)
        #expect(ran.report.contains("PASS the local layer routed the ask before anything was sent: none of the site book's \(Self.book.descriptors.count) sites fits the ask"))
        #expect(ran.report.contains("nothing was sent anywhere"))
    }

    @Test func theStandInRoutesAnAskThatNamesItsSiteAndNoneForAMisfit() async throws {
        let router = ScriptedSiteRouter()
        #expect(try await router.route(ask: "Check when Brook Energy Help takes the direct debit.", book: Self.book.descriptors).host == "brook-help.threshold.test")
        #expect(try await router.route(ask: "Renew my passport.", book: Self.book.descriptors).host == nil)
    }
}
