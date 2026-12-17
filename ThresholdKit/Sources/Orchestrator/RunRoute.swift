import Fields
import Foundation
import Local
import MockKit

/// The run's route (milestone 8, B2): before anything else of the run's, the local layer routes
/// the ask to one site of the book, or to none. The site becomes the run's family, so its host is
/// the room's only site, and its kind sets the local layer's register. On none the run stops
/// there: no context is read, no room starts, and nothing is sent anywhere. The route reads the
/// ask alone, since the draw it might also read is made in the register the route decides.
public struct RunRoute: Sendable {
    /// What a routed run is given.
    public struct Setup: Sendable {
        public var book: SiteBook
        /// Clef's shape, for a layer on oMLX (P1 measures both).
        public var shape: OMLXSiteRouter.Shape
        /// A router in the layer's place: a test's, or a mutation's. Nil: the layer's own.
        public var router: (any SiteRouter)?
        /// An eval's scenario: when the route picks its site, the family walks to its expectation
        /// in its variant, as the scenario's unrouted run does. Nil for a phone's task.
        public var scenario: Scenario?

        public struct Scenario: Sendable {
            public var host: String
            public var expect: [KitExpected]?
            public var variant: String?

            public init(host: String, expect: [KitExpected]?, variant: String?) {
                self.host = host
                self.expect = expect
                self.variant = variant
            }
        }

        public init(book: SiteBook, shape: OMLXSiteRouter.Shape = .flat, router: (any SiteRouter)? = nil, scenario: Scenario? = nil) {
            self.book = book
            self.shape = shape
            self.router = router
            self.scenario = scenario
        }
    }

    /// The route picked none: the run stops here and sends nothing.
    public struct NoSite: Error, CustomStringConvertible {
        public var sites: Int
        /// The book's line (milestone 9, A3): its count, and each file it refused by name.
        public var book: String = ""
        public var description: String { "none of the site book's \(sites) sites fits the ask, so Threshold can't do it yet" }
    }

    /// The site's family.
    public let family: GroundFamily
    public let route: SiteRoute
    public let router: String
    public let sites: Int
    /// The book's line (milestone 9, A3): its count, and each file it refused by name.
    public let book: String
    /// Its requests through the layer's wire: row 13 counts them with the draw's and the brief's.
    public let requests: Int
    public let took: Duration

    /// Routes `ask` on `setup`'s book with `router`, whose requests go through `wire` (nil for a
    /// router that asks no model). Throws `NoSite` on none.
    static func run(ask: String, setup: Setup, router: any SiteRouter, wire: LocalWire?) async throws -> RunRoute {
        let started = ContinuousClock.now
        let before = wire?.records.count ?? 0
        let route = try await router.route(ask: ask, book: setup.book.descriptors)
        guard let host = route.host else { throw NoSite(sites: setup.book.sites.count, book: setup.book.report) }
        let scenario = setup.scenario.flatMap { $0.host == host ? $0 : nil }
        return RunRoute(family: try setup.book.family(host, expect: scenario?.expect, variant: scenario?.variant), route: route, router: router.name, sites: setup.book.sites.count,
                        book: setup.book.report, requests: (wire?.records.count ?? 0) - before, took: started.duration(to: .now))
    }

    /// The report's line: the site by its host, its kind and how sure, never the ask.
    @MainActor func report(_ run: RoomCheck) {
        run.note("route: \(router) picked \(family.host) (\(family.kind.rawValue)) of \(sites) sites, p \(String(format: "%.2f", route.confidence)), "
                 + "none p \(String(format: "%.2f", route.none)), in \(took.brief), \(requests) request\(requests == 1 ? "" : "s") through the local wire")
        run.note("     \(book)")
    }

    /// The report of a run the route stopped: it passes, as nothing went wrong and nothing was
    /// sent. `opening` is the report's first lines.
    @MainActor static func stoppedAtNone(_ error: NoSite, router: String, out: URL, opening: [String], requests: Int) -> [String] {
        let run = RoomCheck(out: out, tag: "run", host: DemoShop.host)
        for line in opening { run.note(line) }
        run.note("route: \(router), \(requests) request\(requests == 1 ? "" : "s") through the local wire")
        if !error.book.isEmpty { run.note("     \(error.book)") }
        run.check(true, "the local layer routed the ask before anything was sent: \(error)")
        run.note("the run stopped before reading any context or starting any room, and nothing was sent anywhere")
        try? run.finish()
        return run.report
    }
}
