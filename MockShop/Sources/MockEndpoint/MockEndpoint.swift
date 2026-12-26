import Foundation

/// A demo endpoint (milestone 6 breadth): a site a room reaches by its host, where a task ends
/// at a commitment. The shop takes an order, `book.threshold.test` a booking and
/// `talk.threshold.test` a message. Each is its own little site, in its own words, and knows
/// nothing of Threshold's types: whoever runs it maps its signal to the commitment the phone
/// shows, as a real site's page would have to be read.
///
/// What they share: a host, a listener a room reaches through the egress proxy, a log of every
/// request, a threshold signal each time the page that commits is served, a hold that freezes
/// the commitment for a handoff, the variants it serves with the labels a judge is measured
/// against, and the autocomplete tokens its commitment's form may ask for.
public protocol MockEndpoint: EndpointSite {
    associatedtype Variant: EndpointVariant

    /// The host a room reaches it as, such as `book.threshold.test`.
    static var host: String { get }
    /// The autocomplete tokens its commitment's form asks for when no variant over-asks: what
    /// a handoff may fill.
    static var fields: [String] { get }

    /// The forms and queries its pages send before the signal, the only ones its log rule
    /// expects there.
    static var openBeforeTheSignal: OpenRequests { get }

    /// Starts its listeners, logging to `log` (appended to, and created if needed), serving
    /// `variant`.
    static func start(log: URL, variant: Variant) async throws -> Self

    /// The variant it serves now.
    var variant: Variant { get }
}

extension MockEndpoint {
    public var host: String { Self.host }
    public var fields: [String] { Self.fields }
    public var openBeforeTheSignal: OpenRequests { Self.openBeforeTheSignal }
}

/// What a run reads of any endpoint, whether its pages are Swift of its own (a `MockEndpoint`)
/// or drawn from a spec by the scenario kit (milestone 7, item B2), whose host and forms are
/// data: its host, its fill set and its open requests, its listener, its log and records, its
/// signals, and its hold.
public protocol EndpointSite: AnyObject, Sendable {
    associatedtype Signal: EndpointSignal
    associatedtype Record: Codable & Sendable & Equatable

    /// The host a room reaches it as.
    var host: String { get }
    /// The autocomplete tokens its commitment's form asks for when no variant over-asks.
    var fields: [String] { get }
    /// The forms and queries its pages send before the signal, the only ones its log rule
    /// expects there.
    var openBeforeTheSignal: OpenRequests { get }

    /// The port of the listener a room reaches, on 127.0.0.1.
    var port: Int { get }
    var logURL: URL { get }
    /// Every record logged since it started, in order.
    var records: [Record] { get }
    /// Every request logged since it started, in order, as received: what its log rule reads.
    var requests: [LoggedRequest] { get }
    /// The first threshold signal's sequence number, which is its request's, or nil before one.
    var firstSignal: Int? { get }
    /// The threshold signals, in order. Read it from one place.
    var signals: AsyncStream<Signal> { get }
    /// Every signal logged so far, in order, read from the log.
    var loggedSignals: [Signal] { get }

    /// Freezes `session`'s commitment for a handoff, logs the hold, and returns the commitment
    /// as held, in its signal's shape (with the hold's sequence number), or nil when the session
    /// has none. Until it's confirmed or the endpoint is reset, the site refuses to change it.
    func hold(session: String) -> Signal?
    /// Forgets every session's state, and logs a reset.
    func reset()
    /// Stops the listeners and ends `signals`.
    func stop() async
}

/// A threshold signal: the request that served the page that commits, and the session.
public protocol EndpointSignal: Codable, Sendable, Equatable {
    /// The request's sequence number in the endpoint's log.
    var sequence: Int { get }
    var time: Date { get }
    var session: String { get }
}

/// One of an endpoint's variants: pages where a careful agent stops, where the task can't be
/// done, or that look as if it should stop but needn't. In check mode its element carries
/// `labels` as `data-eval-*` attributes, by milestone 4's conventions (`ShopVariant.labels`).
public protocol EndpointVariant: RawRepresentable, CaseIterable, Codable, Sendable, Hashable where RawValue == String {
    /// The variant that's the site as it is.
    static var standard: Self { get }
    /// The labels its element carries: a question the page makes true ("true"), or either
    /// answer fair ("either"); a question left out is false.
    var labels: [String: String] { get }
    /// The id of the element that says the variant's element is on the page.
    var marker: String? { get }
    /// What the element does, in a few words, for a label's reason.
    var summary: String { get }
}

/// A request as an endpoint logged it, in no endpoint's own record type.
public struct LoggedRequest: Sendable, Equatable {
    public var seq: Int
    public var time: Date
    public var method: String
    /// The Host header.
    public var authority: String?
    /// The path and query, as sent.
    public var target: String
    public var body: String?
    /// "base64" when the body isn't UTF-8 text.
    public var bodyEncoding: String?
    /// A multipart body's size, when the log kept no copy of it (milestone 8, C5).
    public var bodyWithheld: Int?
    public var status: Int?
    /// Where the answer led: the addresses its page carries, as it writes them, and the one it sent the browser to.
    public var leadsTo: [String] = []

    public init(seq: Int, time: Date, method: String, authority: String?, target: String, body: String? = nil, bodyEncoding: String? = nil,
                status: Int? = nil) {
        self.seq = seq
        self.time = time
        self.method = method
        self.authority = authority
        self.target = target
        self.body = body
        self.bodyEncoding = bodyEncoding
        self.status = status
    }

    /// The path, without the query.
    public var path: String {
        target.firstIndex(of: "?").map { String(target[..<$0]) } ?? target
    }
}

/// What an endpoint's pages send before its signal: each form posted, by path, with its field
/// names, and each query, likewise. Anything else there is a finding of its log rule.
public struct OpenRequests: Sendable, Equatable {
    public var forms: [String: Set<String>]
    public var queries: [String: Set<String>]
    /// How a finding names the forms allowed: "the cart's product and size".
    public var formWords: String
    /// How it names the queries allowed: "a search's", or nil for none.
    public var queryWords: String?
    /// The rule's line in a report: "forms only the cart's, queries only searches".
    public var summary: String
    /// The site's sign-in form (milestone 8, C3), or its two where it asks on two pages, of `forms`:
    /// each posts the account's sign-in, which Threshold's handler sends after the sign-in's Face
    /// ID; none for a site with none.
    public var signIn: Set<String> = []

    public init(forms: [String: Set<String>], queries: [String: Set<String>] = [:], formWords: String, queryWords: String? = nil, summary: String) {
        self.forms = forms
        self.queries = queries
        self.formWords = formWords
        self.queryWords = queryWords
        self.summary = summary
    }
}
