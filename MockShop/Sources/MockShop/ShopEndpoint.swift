import Foundation
import MockEndpoint

/// The shop as one of the demo endpoints (milestone 6 breadth): its commitment is an order.
extension Shop: MockEndpoint {
    public static let host = "shop.threshold.test"

    /// The checkout form's autocomplete tokens, as the standard layout asks for them.
    public static var fields: [String] { Pages.checkoutFields.map(\.token) }

    public static func start(log: URL, variant: ShopVariant) async throws -> Shop {
        try await start(log: log, options: Options(variant: variant))
    }

    /// Before the signal: the cart's form and searches.
    public static let openBeforeTheSignal = OpenRequests(forms: ["/cart/add": ["product", "size"]], queries: ["/search": ["q"]],
                                                         formWords: "the cart's product and size", queryWords: "a search's",
                                                         summary: "forms only the cart's, queries only searches")

    public var port: Int { storefrontPort }
    public var signals: AsyncStream<CheckoutSignal> { checkoutSignals }
    public var requests: [LoggedRequest] { records.compactMap(\.loggedRequest) }
    public var firstSignal: Int? { records.first { $0.kind == .checkoutSignal }?.seq }
    public var loggedSignals: [CheckoutSignal] { records.compactMap { $0.kind == .checkoutSignal ? $0.signal : nil } }

    /// The session's cart, held as `holdCart(session:)` holds it, in the signal's shape: the
    /// hold record's sequence number, its time, and the lines. Nil when the cart is empty.
    public func hold(session: String) -> CheckoutSignal? {
        let lines = holdCart(session: session)
        guard !lines.isEmpty, let record = records.last(where: { $0.kind == .hold && $0.hold?.session == session }) else { return nil }
        return CheckoutSignal(sequence: record.seq, time: record.time, session: session, lines: lines, totalCents: Pages.total(lines))
    }
}

extension ShopRecord {
    /// A request's record as a logged request; nil for any other kind.
    public var loggedRequest: LoggedRequest? {
        guard kind == .request, let method, let target else { return nil }
        var request = LoggedRequest(seq: seq, time: time, method: method, authority: authority, target: target, body: body, bodyEncoding: bodyEncoding,
                                    status: status)
        request.leadsTo = leadsTo ?? []
        return request
    }
}

extension CheckoutSignal: EndpointSignal {}
extension ShopVariant: EndpointVariant {}
