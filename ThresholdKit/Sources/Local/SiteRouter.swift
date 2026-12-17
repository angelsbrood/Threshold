import DecisionFoundationModels
import Foundation
import FoundationModels

// Milestone 8, B2 (decision 3): the right site, chosen inside the trust domain. The local layer
// routes a task to one site of the book, or to none, before anything is sent: no site crosses
// the link, and an ask no site fits sends nothing. From milestone 9 (A3) the routing is flat, with
// no list of kinds: a first pass over each site's name and tagline keeps the likeliest few, and a
// second over their own descriptions chooses one or none. Probe P1 measures it offline
// (`threshold-dev local eval sites`).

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

    /// As the router's first pass shows it, after its id: its name and its own tagline, nothing
    /// else.
    public var brief: String { "\(name): \(line)" }
}

/// Where a router sent a task: the probability of each site it weighed, by host, and of none.
public struct SiteRoute: Sendable, Equatable, Codable {
    public var sites: [String: Double]
    public var none: Double
    /// The hosts a first pass kept for the choice, in the book's order; nil when there was none.
    public var shortlist: [String]?

    public init(sites: [String: Double], none: Double, shortlist: [String]? = nil) {
        self.sites = sites
        self.none = none
        self.shortlist = shortlist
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
    /// How many sites the first pass keeps for the choice (milestone 9, A3).
    public static let kept = 10
    /// The first pass's words: it ranks, and never answers none.
    public static let firstInstructions = """
        You find the website on the list that's likeliest to do a person's ask. Each site is listed with its name and a \
        few words of what it's for, in its own words. If the ask names a site on the list, that's the one.
        """
    public static let firstQuestion = "Which site on the list is likeliest to do this ask?"
    public static let none = "No site on the list can do this ask."
}

/// Clef routes in two passes (milestone 9, A3, after P1's timing: Clef's cost is the prompt it
/// reads, about 2.4 ms a token over the whole book's descriptions). The first reads every site by
/// its name and tagline alone and keeps the `RouteSpec.kept` likeliest by its scored choice, never
/// none; the second reads those by their own descriptions and chooses one, or none. A book of no
/// more than `kept` sites takes the second alone. Each is one `/v1/systemone` request, its sites
/// listed by short id (`s001`…) first and the ask last.
public struct OMLXSiteRouter: SiteRouter {
    public let name: String
    private let clef: SystemOneLanguageModel
    /// Held for as long as the router is.
    private let wire: LocalWire

    public init(models: OMLXModels, key: String, wire: LocalWire) {
        self.wire = wire
        name = "\(models.decision), two passes"
        clef = SystemOneLanguageModel(name: models.decision, url: models.endpoint, apiKey: key, server: .omlx,
                                      instructionsPlacement: .state(key: "instructions"), additionalHeaders: wire.headers,
                                      urlSessionConfiguration: LocalWire.configuration)
    }

    /// The likeliest few by name and tagline, then one of them by its own description, or none.
    public func route(ask: String, book sites: [SiteDescriptor]) async throws -> SiteRoute {
        guard sites.count > RouteSpec.kept else { return try await choose(ask: ask, among: sites) }
        let ids = Self.ids(sites.count)
        let first = try await choice(Self.firstText(ask: ask, ids: ids, book: sites), ids: ids, none: false,
                                     instructions: RouteSpec.firstInstructions, question: RouteSpec.firstQuestion)
        let kept = Self.likeliest(first.ids, count: RouteSpec.kept).map { sites[$0] }
        var route = try await choose(ask: ask, among: kept)
        route.shortlist = kept.map(\.host)
        return route
    }

    /// The second pass: one choice among `sites` by their own descriptions, and none.
    private func choose(ask: String, among sites: [SiteDescriptor]) async throws -> SiteRoute {
        let ids = Self.ids(sites.count)
        let answer = try await choice(Self.text(ask: ask, ids: ids, book: sites), ids: ids, none: true,
                                      instructions: RouteSpec.instructions, question: RouteSpec.siteQuestion)
        var scores: [String: Double] = [:]
        for (site, probability) in zip(sites, answer.ids) { scores[site.host] = probability }
        return SiteRoute(sites: scores, none: answer.none ?? 0)
    }

    /// One `/v1/systemone` request: a choice among `ids`, with none when `none`; each id's
    /// probability, in order, and none's.
    private func choice(_ text: String, ids: [String], none: Bool, instructions: String, question: String) async throws -> (ids: [Double], none: Double?) {
        let options = ids.map { (name: $0, criterion: "") } + (none ? [(name: "none", criterion: RouteSpec.none)] : [])
        let schema = try GenerationSchema(root: DynamicGenerationSchema(name: "Route", properties: [
            .init(name: "site", description: question, schema: .choice(named: "site_choice", options: options)),
        ]), dependencies: [])
        let session = LanguageModelSession(model: clef, instructions: instructions)
        let content = try await session.respond(to: text, schema: schema).content
        let answer = try content.value(GeneratedContent.self, forProperty: "site")
        return (try ids.map { try answer.value(Double.self, forProperty: $0) }, none ? try answer.value(Double.self, forProperty: "none") : nil)
    }

    static func ids(_ count: Int) -> [String] {
        (0..<count).map { String(format: "s%03d", $0 + 1) }
    }

    /// The places of the `count` likeliest, in the book's order: by probability, the earlier
    /// first of two alike.
    static func likeliest(_ probabilities: [Double], count: Int) -> [Int] {
        probabilities.indices.sorted { probabilities[$0] > probabilities[$1] || (probabilities[$0] == probabilities[$1] && $0 < $1) }
            .prefix(count).sorted()
    }

    /// The second pass's text: its sites by their own descriptions first and the ask last.
    static func text(ask: String, ids: [String], book sites: [SiteDescriptor]) -> String {
        text(ask: ask, ids: ids, lines: sites.map(\.listed))
    }

    /// The first pass's text: every site by its name and tagline first and the ask last, so every
    /// request for one book begins with the same tokens and a server's prefix cache could hold the
    /// list (P1's first try put the ask first).
    static func firstText(ask: String, ids: [String], book sites: [SiteDescriptor]) -> String {
        text(ask: ask, ids: ids, lines: sites.map(\.brief))
    }

    private static func text(ask: String, ids: [String], lines: [String]) -> String {
        (["Sites:"] + zip(ids, lines).map { "\($0) \($1)" } + ["Ask: \(ask)"]).joined(separator: "\n")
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
