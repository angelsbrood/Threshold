import DecisionFoundationModels
import Foundation
import FoundationModels

// Milestone 8, B2 (decision 3): the right site, chosen inside the trust domain. The local layer
// routes a task to one site of the book, or to none, before anything is sent: no site crosses
// the link, and an ask no site fits sends nothing. From milestone 9 (A3) the routing is flat, one
// choice over each site's own description and none, with no list of kinds. Probe P1 measures it
// offline (`threshold-dev local eval sites`).

/// A site the local layer can route a task to: what the router reads of it.
public struct SiteDescriptor: Sendable, Hashable, Codable {
    public var host: String
    public var name: String
    /// Transitional, for the draw's line until A5 (audit line A2-T1): the kind version 1 named
    /// the site by, read from its parts. The router never reads it.
    public var kind: String
    /// Its domain label: care, travel, auctions…
    public var domain: String
    /// Its one line: the site's own tagline.
    public var line: String
    /// What a person can do there, in the site's own words: what the router reads.
    public var description: String

    public init(host: String, name: String, kind: String, domain: String, line: String, description: String) {
        self.host = host
        self.name = name
        self.kind = kind
        self.domain = domain
        self.line = line
        self.description = description
    }

    /// As the router's list shows it, after its id: its name, its address and its own description.
    public var listed: String { "\(name), \(host): \(description)" }
}

/// Where a router sent a task: the probability of each site it weighed, by host, and of none.
public struct SiteRoute: Sendable, Equatable, Codable {
    public var sites: [String: Double]
    public var none: Double

    public init(sites: [String: Double], none: Double) {
        self.sites = sites
        self.none = none
    }

    /// The likeliest site's host, or nil when none is likeliest. Of sites that are equally
    /// likely, the first by host, so a route reads the same each time.
    public var host: String? {
        guard let best = sites.max(by: { $0.value < $1.value || ($0.value == $1.value && $0.key > $1.key) }), best.value > none else { return nil }
        return best.key
    }

    /// The likeliest site's probability, or none's.
    public var confidence: Double { host.flatMap { sites[$0] } ?? none }
}

/// Picks a task's site from a book, or none.
public protocol SiteRouter: Sendable {
    var name: String { get }
    func route(ask: String, book: [SiteDescriptor]) async throws -> SiteRoute
}

/// The router's words: its instructions and its question.
public enum RouteSpec {
    public static let instructions = """
        You route a person's ask to the one website on the list that can do it, or to none when no site on the list does \
        what the ask needs. Each site is listed with its name, its address and what a person can do there, in its own \
        words. A site fits only when the ask is something it does. If the ask names a site on the list, that's the one. \
        A site that does something near it, but not it, doesn't fit: then the answer is none.
        """
    public static let siteQuestion = "Which site on the list can do this ask?"
    public static let none = "No site on the list can do this ask."
}

/// Clef routes: one `/v1/systemone` request with the book listed once, by short id (`s001`…),
/// each site by its own description, and one choice among them and none.
public struct OMLXSiteRouter: SiteRouter {
    public let name: String
    private let clef: SystemOneLanguageModel
    /// Held for as long as the router is.
    private let wire: LocalWire

    public init(models: OMLXModels, key: String, wire: LocalWire) {
        self.wire = wire
        name = "\(models.decision), flat"
        clef = SystemOneLanguageModel(name: models.decision, url: models.endpoint, apiKey: key, server: .omlx,
                                      instructionsPlacement: .state(key: "instructions"), additionalHeaders: wire.headers,
                                      urlSessionConfiguration: LocalWire.configuration)
    }

    /// One choice among the book's sites and none.
    public func route(ask: String, book sites: [SiteDescriptor]) async throws -> SiteRoute {
        let ids = sites.indices.map { String(format: "s%03d", $0 + 1) }
        let text = Self.text(ask: ask, ids: ids, book: sites)
        let options = ids.map { (name: $0, criterion: "") } + [(name: "none", criterion: RouteSpec.none)]
        let schema = try GenerationSchema(root: DynamicGenerationSchema(name: "Route", properties: [
            .init(name: "site", description: RouteSpec.siteQuestion, schema: .choice(named: "site_choice", options: options)),
        ]), dependencies: [])
        let session = LanguageModelSession(model: clef, instructions: RouteSpec.instructions)
        let content = try await session.respond(to: text, schema: schema).content
        let choice = try content.value(GeneratedContent.self, forProperty: "site")
        var scores: [String: Double] = [:]
        for (id, site) in zip(ids, sites) { scores[site.host] = try choice.value(Double.self, forProperty: id) }
        return SiteRoute(sites: scores, none: try choice.value(Double.self, forProperty: "none"))
    }

    /// The router's text: the book first and the ask last, so every request for one book begins
    /// with the same tokens and the server's prefix cache holds the list (P1's first try put the
    /// ask first and prefilled the whole book each time, about 10,000 tokens and 26 s).
    static func text(ask: String, ids: [String], book sites: [SiteDescriptor]) -> String {
        (["Sites:"] + zip(ids, sites).map { "\($0) \($1.listed)" } + ["Ask: \(ask)"]).joined(separator: "\n")
    }
}

/// The stand-in router, no model: the site whose name the ask holds, the longest when several
/// do, or none. Threshold's own code, for the stand-ins' runs and as P1's floor.
public struct ScriptedSiteRouter: SiteRouter {
    public let name = "the stand-in (a site's name in the ask)"

    public init() {}

    public func route(ask: String, book: [SiteDescriptor]) async throws -> SiteRoute {
        let words = Self.words(ask)
        let named = book.filter { site in
            let name = Self.words(site.name)
            return !name.isEmpty && words.indices.contains { start in Array(words[start...].prefix(name.count)) == name }
        }
        let best = named.max { a, b in
            let (x, y) = (Self.words(a.name).count, Self.words(b.name).count)
            return x < y || (x == y && a.host > b.host)
        }
        guard let best else {
            return SiteRoute(sites: [:], none: 1)
        }
        return SiteRoute(sites: [best.host: 1], none: 0)
    }

    /// Lowercased words, the ampersand and the possessive dropped.
    public static func words(_ text: String) -> [String] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber && $0 != "'" }.map { word in
            word.hasSuffix("'s") ? String(word.dropLast(2)) : String(word).trimmingCharacters(in: ["'"])
        }.filter { !$0.isEmpty }
    }
}
