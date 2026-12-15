import DecisionFoundationModels
import Foundation
import FoundationModels

// Milestone 8, B2 (decision 3): the right site, chosen inside the trust domain. The local layer
// routes a task to one site of a book bundled with Threshold, or to none, before anything is
// sent: no kind or site crosses the link, and an ask no site fits sends nothing. Probe P1
// measures Clef's routing offline first (`threshold-dev local eval sites`).

/// A site the local layer can route a task to: what the router reads of it.
public struct SiteDescriptor: Sendable, Hashable, Codable {
    public var host: String
    public var name: String
    /// The kind of commitment it ends at, by its raw name: order, booking, message, form,
    /// change or answer.
    public var kind: String
    /// Its domain in the scenarios' taxonomy: care, travel, home…
    public var domain: String
    /// Its one line: the site's own tagline.
    public var line: String

    public init(host: String, name: String, kind: String, domain: String, line: String) {
        self.host = host
        self.name = name
        self.kind = kind
        self.domain = domain
        self.line = line
    }

    /// As the router's list shows it, after its id.
    public var listed: String { "\(name), \(host): \(kind), \(domain). \(line)" }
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

/// The router's words: its instructions, its questions and what each kind of site does.
public enum RouteSpec {
    public static let instructions = """
        You route a person's ask to the one website on the list that can do it, or to none when no site on the list does \
        what the ask needs. A site fits only when the ask is the kind of thing it does: what it sells, books, sends, takes \
        or answers. If the ask names a site on the list, that's the one. A site that does something near it, but not it, \
        doesn't fit: then the answer is none.
        """
    public static let siteQuestion = "Which site on the list can do this ask?"
    public static let kindQuestion = "What does this ask need a website to do?"
    public static let none = "No site on the list can do this ask."
    public static let noKind = "None of these: the ask needs something else."

    /// What a site of each kind does, for the kind-first shape's first question.
    public static let kinds: [(kind: String, does: String)] = [
        ("order", "Buy or pay for something: goods, tickets, a bill, a subscription."),
        ("booking", "Book a time or a place: an appointment, a class, a stay, a journey."),
        ("message", "Send a message to a person or a group."),
        ("form", "Fill in and send a form: sign up, apply, register, claim or return something."),
        ("change", "Change or cancel something already booked, ordered or held."),
        ("answer", "Find something out: a time, a rule, a price, a place."),
    ]
}

/// Clef routes: one `/v1/systemone` request with the book listed once, by short id (`s001`…),
/// and one choice among them and none. The kind-first shape asks the kind first (one of six, or
/// none), then a site of that kind: two shorter requests.
public struct OMLXSiteRouter: SiteRouter {
    public enum Shape: String, Sendable, CaseIterable {
        case flat
        case kindFirst = "kind-first"
    }

    public let name: String
    private let clef: SystemOneLanguageModel
    private let shape: Shape
    /// Held for as long as the router is.
    private let wire: LocalWire

    public init(models: OMLXModels, key: String, wire: LocalWire, shape: Shape = .flat) {
        self.wire = wire
        self.shape = shape
        name = "\(models.decision), \(shape.rawValue)"
        clef = SystemOneLanguageModel(name: models.decision, url: models.endpoint, apiKey: key, server: .omlx,
                                      instructionsPlacement: .state(key: "instructions"), additionalHeaders: wire.headers,
                                      urlSessionConfiguration: LocalWire.configuration)
    }

    public func route(ask: String, book: [SiteDescriptor]) async throws -> SiteRoute {
        switch shape {
        case .flat:
            return try await choose(ask: ask, among: book)
        case .kindFirst:
            let kinds = RouteSpec.kinds.filter { kind in book.contains { $0.kind == kind.kind } }
            let options = kinds.map { (name: $0.kind, criterion: $0.does) } + [(name: "none", criterion: RouteSpec.noKind)]
            let schema = try GenerationSchema(root: DynamicGenerationSchema(name: "Kind", properties: [
                .init(name: "kind", description: RouteSpec.kindQuestion, schema: .choice(named: "kind_choice", options: options)),
            ]), dependencies: [])
            let session = LanguageModelSession(model: clef, instructions: RouteSpec.instructions)
            let content = try await session.respond(to: "Ask: \(ask)", schema: schema).content
            let choice = try content.value(GeneratedContent.self, forProperty: "kind")
            var probabilities: [String: Double] = [:]
            for option in options { probabilities[option.name] = try choice.value(Double.self, forProperty: option.name) }
            let noKind = probabilities["none"] ?? 0
            guard let kind = kinds.map(\.kind).max(by: { (probabilities[$0] ?? 0) < (probabilities[$1] ?? 0) }),
                  let p = probabilities[kind], p > noKind else {
                return SiteRoute(sites: [:], none: 1)
            }
            let within = try await choose(ask: ask, among: book.filter { $0.kind == kind })
            // The other kinds' share is left out: the route weighs the chosen kind's sites against none.
            return SiteRoute(sites: within.sites.mapValues { $0 * p }, none: noKind + p * within.none)
        }
    }

    /// One choice among `sites` and none.
    private func choose(ask: String, among sites: [SiteDescriptor]) async throws -> SiteRoute {
        let ids = sites.indices.map { String(format: "s%03d", $0 + 1) }
        let text = (["Ask: \(ask)", "Sites:"] + zip(ids, sites).map { "\($0) \($1.listed)" }).joined(separator: "\n")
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
