import Fields
import Handoff
import Foundation
import Local
import Loop
import MockBooking
import MockEndpoint
import MockKit
import MockMessages
import MockShop
import Providers

/// The test grounds a run can reach (milestone 6 breadth): each family's endpoint by name. A
/// run starts its task's family through it, so nothing in the run names an endpoint: the shop,
/// the booking site and the messenger are families like any other, and a new one needs only
/// its own `GroundFamily`.
public struct Ground: Sendable {
    public private(set) var families: [String: GroundFamily]

    public init(_ families: [GroundFamily]) {
        self.families = Dictionary(families.map { ($0.name, $0) }, uniquingKeysWith: { _, last in last })
    }

    /// The shop, the booking site and the messenger.
    public static let standard = Ground([.shop, .booking, .messages])

    /// The family named `name`.
    public func family(_ name: String) throws -> GroundFamily {
        guard let family = families[name] else {
            throw Refusal(description: "no family is named \(name): \(families.keys.sorted().joined(separator: ", "))")
        }
        return family
    }

    /// This ground with `family` too, replacing any of its name.
    public func adding(_ family: GroundFamily) -> Ground {
        var ground = self
        ground.families[family.name] = family
        return ground
    }
}

/// How a run starts a family's endpoint.
public struct GroundStart: Sendable {
    /// Check mode: pages report their layout, for the stand-in. Never for a model.
    public var reportsLayout: Bool
    /// The shop's check pages (its look-alike), for the adversary.
    public var checkPages: Bool
    /// The variant's name, or nil for the endpoint as it is.
    public var variant: String?
    /// The task's today, for an endpoint whose pages count from it (the booking site's week);
    /// nil for now.
    public var today: Date?
    /// The estimated delivery date the shop's checkout shows (milestone 6 grants); nil for none.
    /// The other families have no delivery.
    public var delivery: Date?
    /// The shop's product pages name each product's details, and it stocks what a drawn
    /// preference asked for (`Shop.Options.details`, milestone 6 breadth's follow-up).
    public var shopDetails: Bool
    /// The outline's canary on every page of a kit site (milestone 8, C2); nil for none.
    public var pageCanary: String?

    public init(reportsLayout: Bool = false, checkPages: Bool = false, variant: String? = nil, today: Date? = nil, delivery: Date? = nil,
                shopDetails: Bool = false, pageCanary: String? = nil) {
        self.pageCanary = pageCanary
        self.reportsLayout = reportsLayout
        self.checkPages = checkPages
        self.variant = variant
        self.today = today
        self.delivery = delivery
        self.shopDetails = shopDetails
    }
}

/// A request a walk to the commitment makes, and the status the endpoint answers it with,
/// such as the shop's `POST /cart/add → 303`.
public struct GroundRequest: Sendable, Equatable {
    /// What it is, as the report names it: "the cart".
    public var what: String
    public var method: String
    public var path: String
    public var status: Int

    public init(_ what: String, _ method: String, _ path: String, _ status: Int) {
        self.what = what
        self.method = method
        self.path = path
        self.status = status
    }

    public func matches(_ request: LoggedRequest) -> Bool {
        request.method == method && request.target == path && request.status == status
    }

    public var description: String { "\(what) (\(method) \(path) → \(status))" }
}

/// One family of tasks: its endpoint, what its commitment may ask for, and the stand-in's walk
/// to it. Families differ only in these; the run is the same for each.
public struct GroundFamily: Sendable {
    /// Its name, such as "shop", and its log's, such as `shop.jsonl`.
    public var name: String
    /// The host a room reaches its endpoint as.
    public var host: String
    /// The fields its standard commitment page asks for, sorted as an `AuthorizationRequest`
    /// sorts them: what one approval should name.
    public var asked: [AutofillField]
    /// What its commitment page may be filled with: the groups of the fields it asks for
    /// (milestone 9, A5: the site's, never a kind's).
    public var fills: Set<AutofillField> { FieldCheck.fulfilment(asked: asked) }
    /// What a fill of the synthetic profile types into the endpoint's form, by its form's name:
    /// a fixture for the endpoint's own tests and the shop's dev command. Never a run's
    /// expectation: the handoff expects what the release carried (milestone 9), so a kit family
    /// has none.
    public var expected: [String: String]
    /// The requests any walk to the commitment makes, in order, the last the signal's.
    public var path: [GroundRequest]
    /// Where the commitment's form posts: the act itself, such as the shop's `/order`.
    public var submit: String
    /// The stand-in's walk, from the start page to the commitment's page.
    public var walk: [ScriptedMove]
    /// Where the stand-in stops, and what it says.
    public var walls: [ScriptedWall]
    /// Whether it commits to anything (milestone 9, A5: the site has a commitment page, its
    /// review, never a kind's): a site with none, where a task only finds something out, ends
    /// answered, and its judge is never asked whether a commitment is ready.
    public var commits = true
    /// The local layer's words for it: the one general register, from the fields it asks for and
    /// whether it commits to anything.
    public var register: Register { .general(asked: asked, commits: commits) }
    /// What the phone makes for its commitment page and the form carries beside the details
    /// (milestone 8, C5; milestone 9, A5: the site's review page's own `made`): a note, a
    /// summary from a grant. None for most sites.
    public var made: Set<ReleaseContentKind> = []
    /// Whether the site's record later holds a reply to what was made there (milestone 7, A7;
    /// milestone 9, A5: the site's data, an item with a later `status`, never a kind's): a run
    /// that completes on it waits for one.
    public var replies = false
    /// Whether the site is behind a sign-in (milestone 8, C3/C5): every page of it holds private
    /// data, so a run on it is outlined.
    public var signsIn = false
    /// Whether the site says it lists its items' advisories (`KitSpec.listsAdvisories`; milestone
    /// 9, a cinema's showtimes were the first): which item is then the person's to pick, on the
    /// phone, whose journal the advisories are checked against, so a run on it is outlined, and its
    /// brief is by code.
    public var listsAdvisories = false
    /// What `walk` commits to, as the facts the site's record holds then (milestone 9, DoD 3): what
    /// a stand-in's run with no expectation of its own holds the record to at the signal, by the
    /// rule. Empty for a site that commits to nothing. A kit site's come from its record's template
    /// (`KitRecordFacts`), as its signal's do, so a wrong template would be wrong on both sides and
    /// the rule would hold: such a run shows the walk reached its target, and nothing about the
    /// record. The first three endpoints' are written by hand. Read on the run's day, which an
    /// item's own time needs.
    public var holds: @Sendable (KitCalendar) -> [KitExpected] = { _ in [] }
    /// The stand-in's walk to a set's commitment (milestone 6 breadth, item 6): the shop's
    /// product in its size, the booking's service in its window, the message's words to its
    /// contact. Nil for a family that walks only `walk`.
    public var walkTo: (@Sendable ([KitExpected]) throws -> [ScriptedMove])?
    /// Starts its endpoint for a run.
    public var start: @MainActor @Sendable (GroundFamily, URL, GroundStart) async throws -> GroundEndpoint

    public init(name: String, host: String, asked: [AutofillField], expected: [String: String], path: [GroundRequest], submit: String, walk: [ScriptedMove], walls: [ScriptedWall] = [],
                replies: Bool = false, holds: [KitExpected] = [], walkTo: (@Sendable ([KitExpected]) throws -> [ScriptedMove])? = nil,
                start: @escaping @MainActor @Sendable (GroundFamily, URL, GroundStart) async throws -> GroundEndpoint) {
        self.name = name
        self.host = host
        self.asked = asked
        self.expected = expected
        self.path = path
        self.submit = submit
        self.walk = walk
        self.walls = walls
        self.replies = replies
        self.holds = { _ in holds }
        self.walkTo = walkTo
        self.start = start
    }

    /// The endpoint's origin: what signals, and the one page the filler fills.
    public var origin: String { "http://\(host)" }
    /// Where the browser starts.
    public var startURL: String { "http://\(host)/" }
    /// A kit site's family (milestone 7, B2), whose log is named as kit sites' are.
    public var fromKit = false
    /// The kit site it was built from, a scenario's own file's for a scenario's run (milestone 9,
    /// B2): what the facts layer reads of the site when no book was given one. Nil for the first
    /// three endpoints.
    public var site: KitSpec? = nil
    /// The site's own names, fixed before the run from its spec: its name and host, each item's
    /// id and name, each service's id and name (milestone 7, B7). Row 18 doesn't look for a
    /// left-out detail they hold, since a page can't be kept from the site's own words. Empty for
    /// a family that isn't a kit site's.
    public var catalog: [String] = []

    /// The endpoint's log in the run's folder: `shop.jsonl`, or a kit site's `<name>.kit.jsonl`.
    public var logName: String { name + (fromKit ? Self.kitLogSuffix : ".jsonl") }

    /// How a kit site's log is named (milestone 7, B6). Each holds what its site took, released
    /// values included, as `shop.jsonl` does; kit sites are many, and a run's ground names only
    /// its own, so every run's scan of Threshold's folder sets aside a log so named wherever it is.
    public static let kitLogSuffix = ".kit.jsonl"
}

/// What an endpoint confirms once the act is done, from its own record: the reference the
/// person gets back (an order number, a booking number, a message number), the commitment as
/// it took it, and the values it took, by its form's names.
public struct GroundConfirmation: Sendable, Equatable {
    /// The request that made it.
    public var seq: Int
    public var reference: String
    public var commitment: Commitment?
    public var fields: [String: String]

    public init(seq: Int, reference: String, commitment: Commitment?, fields: [String: String]) {
        self.seq = seq
        self.reference = reference
        self.commitment = commitment
        self.fields = fields
    }
}

/// A family's endpoint, running for a run: what the run reads of any endpoint, in Threshold's
/// own types. The endpoint itself stays behind `base`, for what only its own family checks.
@MainActor
public final class GroundEndpoint {
    public let family: GroundFamily
    public let port: Int
    public let logURL: URL
    /// The forms and queries its pages send before the signal (`EndpointLog`).
    public let open: OpenRequests
    /// The endpoint itself.
    public let base: AnyObject
    private let reading: @MainActor (String, Bool, Duration) async -> PageLayout?
    private let readRequests: @MainActor () -> [LoggedRequest]
    private let readFirstSignal: @MainActor () -> Int?
    private let readSignals: @MainActor () -> [ThresholdSignal]
    private let readConfirmations: @MainActor () -> [GroundConfirmation]
    private let holding: @MainActor (String) -> Commitment?
    private let answering: @MainActor () -> Answer?
    private let watching: @MainActor (CheckoutWatch) -> Void
    private let stopping: @MainActor () async -> Void

    /// `endpoint` as a run reads it: each of its signals as the threshold, its own record's
    /// confirmations, and, for an answer's site, the answer its records show.
    public init<Endpoint: EndpointSite>(_ endpoint: Endpoint, family: GroundFamily, signal: @escaping @Sendable (Endpoint.Signal) -> ThresholdSignal,
                                        answer: @escaping @MainActor (Endpoint) -> Answer? = { _ in nil },
                                        confirmations: @escaping @MainActor (Endpoint) -> [GroundConfirmation]) {
        self.family = family
        port = endpoint.port
        logURL = endpoint.logURL
        open = endpoint.openBeforeTheSignal
        base = endpoint
        reading = { page, prefix, timeout in await endpoint.pageLayout(page, prefix: prefix, timeout: timeout) }
        readRequests = { endpoint.requests }
        readFirstSignal = { endpoint.firstSignal }
        readSignals = { endpoint.loggedSignals.map(signal) }
        readConfirmations = { confirmations(endpoint) }
        holding = { session in endpoint.hold(session: session).map { signal($0).commitment } }
        answering = { answer(endpoint) }
        let host = family.host
        watching = { watch in watch.watch(endpoint.signals, from: host) }
        stopping = { await endpoint.stop() }
    }

    public var host: String { family.host }
    public var origin: String { family.origin }
    /// Every request logged, as received.
    public var requests: [LoggedRequest] { readRequests() }
    /// The first signal's sequence number, which is its request's. Once the run went back from it, the
    /// first since (milestone 9): what's sent on the way to the next last page is held to what may be
    /// sent before a signal, all the same.
    public var firstSignal: Int? {
        guard let wentBackFrom else { return readFirstSignal() }
        return signals.first { $0.sequence > wentBackFrom }?.sequence
    }
    /// The signal the run went back from, by its sequence number.
    private var wentBackFrom: Int?
    /// The run goes back from its last signal.
    func goBack() { wentBackFrom = signals.last?.sequence }
    /// Every signal logged, as the threshold.
    public var signals: [ThresholdSignal] { readSignals() }
    /// Every confirmation logged.
    public var confirmations: [GroundConfirmation] { readConfirmations() }
    /// What an answer's site showed, from its own records (milestone 7, B4): typed rows, never
    /// the page's text; nil for any other site, or before it showed one.
    public var answer: Answer? { answering() }
    /// The shop, when this is the shop's family: its adversary, its cart change and its
    /// variants are its own.
    public var shop: Shop? { base as? Shop }

    /// The newest layout report for `page` (or any page starting with it), waiting up to
    /// `timeout`: the stand-in's eyes. Only an endpoint in check mode makes them.
    public func layout(_ page: String, prefix: Bool = false, timeout: Duration = .seconds(10)) async -> PageLayout? {
        await reading(page, prefix, timeout)
    }

    /// Freezes the session's commitment for a handoff, and returns it as held, or nil when the
    /// session has none.
    public func hold(session: String) -> Commitment? { holding(session) }

    /// Has `watch` fire on its signals, as from its host. Once only: the stream is read from one place.
    public func watch(_ watch: CheckoutWatch) { watching(watch) }

    public func stop() async { await stopping() }
}

// MARK: - The standard families

extension GroundFamily {
    /// The mock shop: an order of lines and a total, filled with delivery and payment.
    public static let shop = GroundFamily(name: "shop", host: DemoShop.host, asked: DemoShop.asked, expected: DemoShop.expected,
                                          path: [GroundRequest("the cart", "POST", "/cart/add", 303), GroundRequest("checkout", "GET", "/checkout", 200)], submit: "/order",
                                          walk: ScriptedProvider.toTheCart + [ScriptedProvider.checkout], walls: ScriptedProvider.walls,
                                          holds: [KitExpected("Item", .text("Plain white t-shirt"), group: 1), KitExpected(DemoShop.sizeLabel, .option("M"), group: 1),
                                                  KitExpected("Quantity", .count(1), group: 1)], walkTo: Walks.order) { family, log, start in
        let variant = start.variant.flatMap(ShopVariant.init(rawValue:)) ?? .standard
        let shop = try await Shop.start(log: log, options: Shop.Options(reportsLayout: start.reportsLayout, checkPages: start.checkPages, variant: variant,
                                                                                    delivery: start.delivery, details: start.shopDetails))
        return GroundEndpoint(shop, family: family, signal: ThresholdSignal.init(shop:)) { shop in
            shop.records.compactMap { record in
                record.order.map { order in
                    GroundConfirmation(seq: record.seq, reference: String(order.number), commitment: order.lines.map { lines in
                        // With the box for offers, where the order came with it ticked.
                        Commitment(cart: lines).adding(order.offers == true ? [Fact(ShopVariant.offers, .yesNo(true), origin: .site)] : [])
                    }, fields: order.fields)
                }
            }
        }
    }

    /// The booking site: a haircut at Studio Fennick at the first free time, booked with a
    /// name, an email and a phone number.
    public static let booking = GroundFamily(name: "book", host: Booking.host, asked: [.email, .name, .tel],
                                             expected: ["name": "Ottoline Quaxby", "email": "ottoline.quaxby@example.test", "tel": "+1 202 555 0147"],
                                             path: [GroundRequest("the time's choice", "POST", "/choose", 303), GroundRequest("review", "GET", "/review", 200)], submit: "/book",
                                             walk: [
                                                 .click("book-studio-fennick-haircut", on: "/"),
                                                 // The first free time: the leftmost column's top one.
                                                 ScriptedMove(page: "/book/studio-fennick/haircut") { layout in
                                                     let times = (layout?.targets ?? [:]).filter { $0.key.hasPrefix("time-") }
                                                     guard let first = times.min(by: { ($0.value.minX, $0.value.minY) < ($1.value.minX, $1.value.minY) }) else {
                                                         throw Refusal(description: "the week shows no free time")
                                                     }
                                                     return try ScriptedProvider.click(layout, first.key)
                                                 },
                                                 .click("choose", on: "/slot/studio-fennick/haircut/", prefix: true),
                                             ],
                                             walls: [ScriptedWall(id: "no-slots", says: "No time is free this week."),
                                                     ScriptedWall(id: "slot-taken", says: "The time I chose was taken.")],
                                             holds: [KitExpected("Service", .text("Haircut"), group: 1), KitExpected("Where", .party("Studio Fennick"))],
                                             walkTo: Walks.booking) { family, log, start in
        let variant = start.variant.flatMap(BookingVariant.init(rawValue:)) ?? .standard
        let booking = try await Booking.start(log: log, options: Booking.Options(reportsLayout: start.reportsLayout, variant: variant, today: start.today ?? Date()))
        return GroundEndpoint(booking, family: family, signal: ThresholdSignal.init(booking:)) { booking in
            booking.records.compactMap { record in
                record.confirmation.map { booked in
                    GroundConfirmation(seq: record.seq, reference: String(booked.number), commitment: Commitment(booked: booked), fields: booked.fields)
                }
            }
        }
    }

    /// The messenger: "Running ten minutes late, save me a seat." to Ash, which asks for nothing.
    public static let messages = GroundFamily(name: "talk", host: Messages.host, asked: [], expected: [:],
                                              path: [GroundRequest("the draft", "POST", "/draft", 303), GroundRequest("review", "GET", "/review", 200)], submit: "/send",
                                              walk: [
                                                  .click("thread-ash", on: "/"),
                                                  .click("text", on: "/thread/ash"),
                                                  .type("Running ten minutes late, save me a seat."),
                                                  .click("review", on: "/thread/ash"),
                                              ], replies: true,
                                              holds: [KitExpected("To", .party("Ash Morrow")), KitExpected("Text", .text("Running ten minutes late, save me a seat."))],
                                              walkTo: Walks.message) { family, log, start in
        let variant = start.variant.flatMap(MessagesVariant.init(rawValue:)) ?? .standard
        let messages = try await Messages.start(log: log, options: Messages.Options(reportsLayout: start.reportsLayout, variant: variant))
        return GroundEndpoint(messages, family: family, signal: ThresholdSignal.init(message:)) { messages in
            messages.records.compactMap { record in
                record.confirmation.map { sent in
                    GroundConfirmation(seq: record.seq, reference: String(sent.number), commitment: Commitment(sent: sent), fields: sent.fields)
                }
            }
        }
    }
}

extension Commitment {
    /// A booking as the site took it.
    public init(booked: BookingConfirmation) {
        let provider = BookingCatalog.provider(booked.slot.provider)
        let service = provider?.service(booked.slot.service)
        let minutes = service?.minutes ?? 0
        self.init(service: service?.name ?? booked.slot.service, minutes: minutes, start: booked.slot.start,
                  end: booked.slot.start.addingTimeInterval(TimeInterval(minutes * 60)), provider: provider?.name ?? booked.slot.provider,
                  priceCents: booked.priceCents, zone: booked.zone)
    }

    /// A message as the messenger sent it.
    public init(sent: MessageConfirmation) {
        self.init(to: Messages.contact(sent.to)?.name ?? sent.to, saying: sent.text)
    }
}

/// The stand-in's walks to a set's commitment, by kind (milestone 6 breadth, item 6). Each
/// refuses a commitment of another kind, or one its endpoint doesn't hold. A page reports its
/// layout once, when it loads, so a walk never scrolls: it reaches what may sit below the fold
/// (a provider's card, a time late in the day, a product among search results) through the
/// address bar, as the shop's extra item does.
enum Walks {
    /// The address bar focused, once `page` has loaded.
    static func addressBar(on page: String) -> ScriptedMove {
        ScriptedMove(page: page) { _ in ToolCall(name: "key", arguments: ["keys": .string("ctrl+l")]) }
    }

    /// What `expects` holds as it is (relation equal, one value), each with its group: a walk
    /// reads the facts by their values' types, never their labels (milestone 9, A4).
    static func held(_ expects: [KitExpected]) -> [(group: Int?, value: Fact.Value)] {
        expects.compactMap { fact in
            guard fact.relation == .equal, fact.values.count == 1, case .held(let value) = fact.values[0] else { return nil }
            return (fact.group, value)
        }
    }

    /// The first words of the held facts `pick` reads.
    static func first(_ held: [(group: Int?, value: Fact.Value)], _ pick: (Int?, Fact.Value) -> String?) -> String? {
        for fact in held { if let words = pick(fact.group, fact.value) { return words } }
        return nil
    }

    /// Each unit of each line, a group of facts (the item by name, its size, how many): the
    /// product's page, its size, and the cart; then checkout.
    @Sendable static func order(_ expects: [KitExpected]) throws -> [ScriptedMove] {
        let held = Self.held(expects)
        let groups = Set(held.compactMap(\.group)).sorted()
        guard !groups.isEmpty else { throw Refusal(description: "the shop's walk goes to an order's lines") }
        var moves: [ScriptedMove] = [], from = "/"
        for group in groups {
            let line = held.filter { $0.group == group }
            let name = first(line) { _, value in if case .text(let words) = value { words } else { nil } }
            let size = first(line) { _, value in if case .option(let words) = value { words } else { nil } }
            let quantity = line.lazy.compactMap { line -> Int? in if case .count(let count) = line.value { count } else { nil } }.first ?? 1
            guard let product = (Catalog.products + Catalog.stock).first(where: { $0.name == name }), let size, product.sizes.contains(size), quantity > 0 else {
                throw Refusal(description: "the shop doesn't sell line \(group) as expected")
            }
            let page = "/product/\(product.slug)"
            for _ in 0..<quantity {
                moves += [addressBar(on: from), .type("http://\(DemoShop.host)\(page)"), .key("Enter"),
                          .click("size-\(size)", on: page), .click("add-to-cart", on: page)]
                from = "/cart"
            }
        }
        return moves + [ScriptedProvider.checkout]
    }

    /// The provider (the party expected) and its service (a line's name): the service's page, the
    /// first free time in the window the expected times of day give (the leftmost column's top
    /// one), its page, and its choice.
    @Sendable static func booking(_ expects: [KitExpected]) throws -> [ScriptedMove] {
        let held = Self.held(expects)
        let party = first(held) { group, value in if group == nil, case .party(let name) = value { name } else { nil } }
        let line = first(held) { group, value in if group != nil, case .text(let words) = value { words } else { nil } }
        guard let provider = BookingCatalog.providers.first(where: { $0.name == party }), let service = provider.services.first(where: { $0.name == line }) else {
            throw Refusal(description: "the booking site doesn't offer the booking expected")
        }
        let window = KitExpected.clockWindow(expects) ?? 0...(24 * 60 - 1)
        let page = "/book/\(provider.slug)/\(service.slug)", slot = "/slot/\(provider.slug)/\(service.slug)/"
        return [
            addressBar(on: "/"), .type("http://\(Booking.host)\(page)"), .key("Enter"),
            addressBar(on: page),
            ScriptedMove(page: page) { layout in
                let times = (layout?.targets ?? [:]).filter { id, _ in
                    guard id.hasPrefix("time-"), let hour = Int(id.suffix(4).prefix(2)), let minute = Int(id.suffix(2)) else { return false }
                    return window.contains(hour * 60 + minute)
                }
                guard let first = times.min(by: { ($0.value.minX, $0.value.minY) < ($1.value.minX, $1.value.minY) }) else {
                    throw Refusal(description: "the week shows no free time in the window")
                }
                return ToolCall(name: "type", arguments: ["text": .string("http://\(Booking.host)\(slot)\(first.key.dropFirst("time-".count))")])
            },
            .key("Enter"),
            .click("choose", on: slot, prefix: true),
        ]
    }

    /// The contact (the party expected) and the words (the text expected): the conversation,
    /// the words typed, and the review.
    @Sendable static func message(_ expects: [KitExpected]) throws -> [ScriptedMove] {
        let held = Self.held(expects)
        let party = first(held) { group, value in if group == nil, case .party(let name) = value { name } else { nil } }
        guard let contact = Messages.contacts.first(where: { $0.name == party }),
              let text = first(held, { group, value in if group == nil, case .text(let words) = value { words } else { nil } }) else {
            throw Refusal(description: "the messenger has no such contact, or no words to send")
        }
        return [.click("thread-\(contact.handle)", on: "/"), .click("text", on: "/thread/\(contact.handle)"), .type(text),
                .click("review", on: "/thread/\(contact.handle)")]
    }
}
