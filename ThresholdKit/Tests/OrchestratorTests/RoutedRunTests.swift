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
    static let book = try! SiteBook.load([ScenarioRoomTests.eval.appending(path: "scenarios"), ScenarioRoomTests.eval.appending(path: "originals")]).complete()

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

    @Test("A file the book can't take is refused by its name, with why, and the rest loads: another split's (so the book holds no sealed site), one that doesn't decode, a host twice, a folder that isn't there (milestone 9, A3)")
    func aFileItCantTakeIsRefusedByName() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "threshold-book-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let original = try JSONSerialization.jsonObject(with: Data(contentsOf: ScenarioRoomTests.eval.appending(path: "scenarios/linden-clinic.json"))) as! [String: Any]
        func write(_ name: String, _ change: (inout [String: Any]) -> Void) throws {
            var file = original
            change(&file)
            try JSONSerialization.data(withJSONObject: file).write(to: folder.appending(path: name))
        }
        try write("a-linden-clinic.json") { _ in }
        try write("b-sealed.json") { $0["split"] = "sealed" }
        try write("c-no-name.json") { file in
            var site = file["site"] as! [String: Any]
            site["host"] = "c.threshold.test"
            site.removeValue(forKey: "name")
            file["site"] = site
        }
        try write("d-twice.json") { _ in }
        let book = SiteBook.load([folder, folder.appending(path: "not-there")])
        #expect(book.descriptors.map(\.host) == ["linden-clinic.threshold.test"])
        #expect(book.refused.map(\.name) == ["b-sealed.json", "c-no-name.json", "d-twice.json", "not-there"])
        #expect(book.refused.map(\.why) == ["it isn't in the dev split: the book holds none of the sealed sites", "site.name is missing",
                                           "linden-clinic.threshold.test is in the book already", "the folder can't be read"])
        #expect(book.report == "the site book holds 1 sites; refused 4: " + book.refused.map(\.description).joined(separator: "; "))
        #expect(throws: Refusal.self) { try book.complete() }
    }

    @Test("A site added by path joins the book with no rebuild, and a routed run reaches it (milestone 9, A3)")
    func aSiteAddedByPath() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "threshold-added-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var file = try JSONSerialization.jsonObject(with: Data(contentsOf: ScenarioRoomTests.eval.appending(path: "scenarios/linden-clinic.json"))) as! [String: Any]
        var site = file["site"] as! [String: Any]
        site["host"] = "brackenfold-clinic.threshold.test"
        site["name"] = "Brackenfold Clinic"
        file["site"] = site
        try JSONSerialization.data(withJSONObject: file).write(to: folder.appending(path: "brackenfold-clinic.json"))
        let book = SiteBook.development(ScenarioRoomTests.eval, adding: [folder])
        #expect(book.refused.isEmpty && book.descriptors.count == Self.book.descriptors.count + 3, "the outlined folder's 2, and the one added: \(book.report)")
        #expect(book.descriptor(host: "brackenfold-clinic.threshold.test")?.name == "Brackenfold Clinic")
        let family = try book.family("brackenfold-clinic.threshold.test")
        #expect(family.fromKit && family.host == "brackenfold-clinic.threshold.test")
    }

    /// Milestone 9, A3: a site of a domain no code knows, the probe's auction, joins the book from
    /// its folder, the router reads its own description, and its family builds from its file alone.
    @Test("An auction added by path routes with no rebuild, listed by its own description, and its family builds from data")
    func anAuctionAddedByPathRoutes() async throws {
        let book = SiteBook.development(ScenarioRoomTests.eval, adding: [ScenarioRoomTests.eval.appending(path: "examples")])
        #expect(book.refused.isEmpty, "\(book.report)")
        let host = "quillmoor.threshold.test"
        let site = try #require(book.descriptor(host: host))
        #expect(site.domain == "auctions" && site.listed == "\(site.name), \(host): \(site.description)")
        let route = try await ScriptedSiteRouter().route(ask: "Can you bid up to $60 on the walnut writing desk at Quillmoor Auctions?", book: book.descriptors)
        #expect(route.host == host)
        let family = try book.family(host)
        #expect(family.fromKit && family.host == host)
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
