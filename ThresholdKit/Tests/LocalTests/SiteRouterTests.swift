import Foundation
@testable import Local
import Testing

/// Milestone 8, B2: the router's route, and the stand-in router (a site's name in the ask).
struct SiteRouterTests {
    static let book = [
        SiteDescriptor(host: "studio-fennick.threshold.test", name: "Studio Fennick", kind: "booking", domain: "care", line: "Cuts and colour",
                       description: "Cuts and colour. Book a cut, a colour or a trim with one of the studio's stylists."),
        SiteDescriptor(host: "hollin-wren.threshold.test", name: "Hollin & Wren", kind: "order", domain: "clothing", line: "Outdoor clothing",
                       description: "Outdoor clothing. Buy waterproofs, boots and layers for walking."),
        SiteDescriptor(host: "hollin-wren-help.threshold.test", name: "Hollin & Wren Help", kind: "answer", domain: "returns", line: "Questions about your order",
                       description: "Questions about your order. Find out where a parcel is, or how to return something."),
    ]

    @Test func aRouteIsItsLikeliestSiteUnlessNoneIsLikelier() {
        #expect(SiteRoute(sites: ["a": 0.6, "b": 0.3], none: 0.1).host == "a")
        #expect(SiteRoute(sites: ["a": 0.3, "b": 0.2], none: 0.5).host == nil)
        #expect(SiteRoute(sites: ["a": 0.4], none: 0.4).host == nil, "a tie with none is none: nothing is sent")
        #expect(SiteRoute(sites: ["b": 0.45, "a": 0.45], none: 0.1).host == "a", "of equals, the first by host, every time")
        #expect(SiteRoute(sites: [:], none: 1).host == nil && SiteRoute(sites: [:], none: 1).confidence == 1)
        #expect(SiteRoute(sites: ["a": 0.7], none: 0.3).confidence == 0.7)
    }

    @Test func theStandInRoutesToTheSiteTheAskNamesTheLongestNameFirst() async throws {
        let router = ScriptedSiteRouter()
        #expect(try await router.route(ask: "Book me a haircut at Studio Fennick.", book: Self.book).host == "studio-fennick.threshold.test")
        #expect(try await router.route(ask: "Buy a waterproof from Hollin & Wren.", book: Self.book).host == "hollin-wren.threshold.test")
        #expect(try await router.route(ask: "Ask Hollin & Wren Help when my parcel comes.", book: Self.book).host == "hollin-wren-help.threshold.test")
        #expect(try await router.route(ask: "Studio Fennick's prices, please.", book: Self.book).host == "studio-fennick.threshold.test", "a possessive still names it")
        #expect(try await router.route(ask: "Order a takeaway curry.", book: Self.book).host == nil)
        #expect(try await router.route(ask: "Book a studio for the band.", book: Self.book).host == nil, "a part of a name isn't the name")
    }

    /// Milestone 9, A3: the router reads each site's own description, and no kind or domain.
    @Test func theListShowsEachSitesNameHostAndOwnDescription() {
        #expect(Self.book[0].listed == "Studio Fennick, studio-fennick.threshold.test: Cuts and colour. Book a cut, a colour or a trim with one of the studio's stylists.")
        #expect(Self.book.allSatisfy { $0.listed == "\($0.name), \($0.host): \($0.description)" }, "nothing but the name, the host and the site's own words")
        #expect(!RouteSpec.instructions.contains("sells") && !RouteSpec.instructions.contains("books"), "no kind's verbs")
    }
}
