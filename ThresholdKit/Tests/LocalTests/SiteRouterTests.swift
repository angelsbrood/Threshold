import Foundation
@testable import Local
import Synchronization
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
        #expect(Self.book[0].brief == "Studio Fennick: Cuts and colour" && Self.book.allSatisfy { $0.brief == "\($0.name): \($0.line)" },
                "the first pass: nothing but the name and the site's own tagline")
        #expect(!RouteSpec.firstInstructions.contains("sells") && !RouteSpec.firstInstructions.contains("books") && !RouteSpec.firstInstructions.contains("none"),
                "no kind's verbs, and no none in the first pass")
    }

    /// Milestone 9, A3 (after P1's first try): the book comes first and the ask last, so two asks
    /// over one book share every token before the ask, and the server's prefix cache holds the list.
    @Test func twoAsksOverOneBookShareTheWholeListAsAPrefix() {
        let ids = ["s001", "s002", "s003"]
        let one = OMLXSiteRouter.text(ask: "Book me a haircut.", ids: ids, book: Self.book)
        let two = OMLXSiteRouter.text(ask: "Where is my parcel?", ids: ids, book: Self.book)
        let list = (["Sites:"] + zip(ids, Self.book).map { "\($0) \($1.listed)" }).joined(separator: "\n")
        #expect(one == list + "\nAsk: Book me a haircut." && two == list + "\nAsk: Where is my parcel?")
    }

    /// The requests themselves, as the wire sends them to oMLX (offline: a canned answer): two
    /// asks over one book are byte for byte the same up to the ask and after it, so all that
    /// differs between them is the ask's own words, at the end of the state. The same book in
    /// another order is another prefix: the control.
    @Test func twoRequestsDifferOnlyInTheAskAfterTheWholeBook() async throws {
        let bodies = Mutex<[Data]>([])
        let transport: LocalWire.Transport = { request in
            bodies.withLock { $0.append(request.httpBody ?? Data()) }
            let answer = #"{"model":"clef-oQ4e","answers":{"site":{"type":"choice","choice":"s001","confidence":0.9,"probabilities":{"s001":0.9,"s002":0.04,"s003":0.04,"none":0.02}}}}"#
            return (Data(answer.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!)
        }
        let folder = FileManager.default.temporaryDirectory.appending(path: "SiteRouterTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let models = OMLXModels()
        let wire = try LocalWire(endpoint: models.endpoint, log: folder.appending(path: "local.jsonl"), transport: transport)
        defer { wire.close() }
        let router = OMLXSiteRouter(models: models, key: "k", wire: wire)
        #expect(try await router.route(ask: "Book me a haircut.", book: Self.book).host == "studio-fennick.threshold.test")
        _ = try await router.route(ask: "Where is my parcel?", book: Self.book)
        _ = try await router.route(ask: "Book me a haircut.", book: Self.book.reversed())
        let sent = bodies.withLock { $0 }.map { String(decoding: $0, as: UTF8.self) }
        try #require(sent.count == 3)
        let (one, two, reordered) = (sent[0], sent[1], sent[2])
        // Up to the ask: every byte the same, the whole book included.
        let ask = try #require(one.range(of: "Ask: Book me a haircut."))
        #expect(two.hasPrefix(String(one[..<ask.lowerBound])))
        #expect(one[..<ask.lowerBound].contains(Self.book.last!.listed), "the whole book comes before the ask")
        // After the ask: the same too, the question and its choices.
        let after = String(one[ask.upperBound...])
        let other = try #require(two.range(of: "Ask: Where is my parcel?"))
        #expect(String(two[other.upperBound...]) == after)
        // The control: the book in another order shares no list with it.
        #expect(!reordered.hasPrefix(String(one[..<ask.lowerBound])))
    }

    /// Milestone 9, A3 (after P1's timing): a book longer than the first pass keeps goes in two
    /// requests. The first lists every site by its name and tagline alone, with no none; the
    /// second lists the likeliest ten by their own descriptions, in the book's order, with none,
    /// and decides. A book of ten takes the second alone. Offline: canned answers, by request.
    @Test func aLongBookGoesInTwoPassesTheFirstByNameAndTaglineWithNoNone() async throws {
        let book = (1...14).map { n in
            SiteDescriptor(host: "site-\(n).threshold.test", name: "Site \(n)", kind: "k", domain: "d", line: "Things of kind \(n)",
                           description: "Things of kind \(n). Does the \(n)th thing.")
        }
        let bodies = Mutex<[String]>([])
        let transport: LocalWire.Transport = { request in
            let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
            bodies.withLock { $0.append(body) }
            var ids: [String] = []
            for match in body.matches(of: /s\d{3}/) where !ids.contains(String(match.0)) { ids.append(String(match.0)) }
            // The first pass: the even sites likelier than the odd, the later even likelier, the
            // earlier odd likelier, so its ten are 1, 3, 5 and every even one. The second: the
            // last listed likeliest, then none.
            var probabilities: [String: Double] = [:]
            if body.contains(RouteSpec.firstQuestion) {
                for (index, id) in ids.enumerated() { probabilities[id] = (index + 1) % 2 == 0 ? 0.05 + Double(index) * 0.001 : 0.01 - Double(index) * 0.0001 }
            } else {
                for (index, id) in ids.enumerated() { probabilities[id] = index == ids.count - 1 ? 0.72 : 0.02 }
                probabilities["none"] = 0.1
            }
            let answer: [String: Any] = ["model": "clef-oQ4e", "answers": ["site": ["type": "choice", "choice": ids.last ?? "none", "confidence": 0.72,
                                                                                   "probabilities": probabilities]]]
            return (try JSONSerialization.data(withJSONObject: answer), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!)
        }
        let folder = FileManager.default.temporaryDirectory.appending(path: "SiteRouterTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let models = OMLXModels()
        let wire = try LocalWire(endpoint: models.endpoint, log: folder.appending(path: "local.jsonl"), transport: transport)
        defer { wire.close() }
        let router = OMLXSiteRouter(models: models, key: "k", wire: wire)
        let route = try await router.route(ask: "Do the 14th thing.", book: book)
        let kept = [1, 2, 3, 4, 5, 6, 8, 10, 12, 14].map { book[$0 - 1] }
        #expect(route.shortlist == kept.map(\.host) && route.host == "site-14.threshold.test" && route.none == 0.1, "\(route)")
        let sent = bodies.withLock { $0 }
        try #require(sent.count == 2)
        let (first, second) = (sent[0], sent[1])
        // The first: every site by name and tagline, nothing of its description's own and no address, and no none.
        let ids = OMLXSiteRouter.ids(14)
        #expect(first.contains(OMLXSiteRouter.firstText(ask: "Do the 14th thing.", ids: ids, book: book).replacingOccurrences(of: "\n", with: "\\n")))
        #expect(!first.contains("Does the") && !first.contains("threshold.test") && !first.contains(RouteSpec.none))
        // The second: the ten by their own descriptions, in the book's order, and none.
        #expect(second.contains(OMLXSiteRouter.text(ask: "Do the 14th thing.", ids: OMLXSiteRouter.ids(10), book: kept).replacingOccurrences(of: "\n", with: "\\n")))
        #expect(second.contains(RouteSpec.none) && !second.contains("s011") && !second.contains(RouteSpec.firstQuestion))
        // A book of ten: the second pass alone.
        let short = try await router.route(ask: "Do the 4th thing.", book: Array(book.prefix(10)))
        #expect(short.shortlist == nil && bodies.withLock { $0.count } == 3 && !bodies.withLock { $0[2] }.contains(RouteSpec.firstQuestion))
    }
}
