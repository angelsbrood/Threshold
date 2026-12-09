import Foundation
import Hummingbird
import Logging
import NIOCore
import ServiceLifecycle
import Synchronization

/// One line of a cart: a product in a size, and how many.
public struct CartLine: Sendable, Codable, Equatable {
    public var product: String
    public var name: String
    public var size: String
    public var quantity: Int
    public var unitPriceCents: Int
}

/// Sent each time the checkout page is served with something in the cart: the moment
/// milestone 1's loop is waiting for.
public struct CheckoutSignal: Sendable, Codable, Equatable {
    /// The `GET /checkout` request's sequence number in the log.
    public var sequence: Int
    public var time: Date
    public var session: String
    public var lines: [CartLine]
    public var totalCents: Int
}

/// A session's cart as the shop held it for a handoff (2026-12-08): what the order will be
/// placed for, unless the shop is reset first.
public struct CartHold: Sendable, Codable, Equatable {
    public var session: String
    public var lines: [CartLine]
}

/// The mock shop: a storefront, which a room reaches as `shop.threshold.test`, and a
/// control listener with `POST /reset`, which the room can't reach. A handoff holds a cart
/// in-process (`holdCart(session:)`), which the room can't reach either. Both listen on
/// 127.0.0.1 at ports the system picks.
public final class Shop: Sendable {
    public struct Options: Sendable {
        /// Check mode: every page reports where its elements are (see `Pages.layoutScript`).
        /// Never on for a run with a model.
        public var reportsLayout: Bool
        /// Check mode: `/checkout?layout=…` serves the checkout's other layouts (`CheckoutLayout`),
        /// and `/lookalike` a checkout form that needs no cart, for a second host to serve as a
        /// look-alike. For `shop check --handoff`. Never on for a run with a model.
        public var checkPages: Bool
        /// The variant the storefront serves from the start.
        public var variant: ShopVariant
        /// Called with each record as it's logged.
        public var onRecord: (@Sendable (ShopRecord) -> Void)?

        public init(reportsLayout: Bool = false, checkPages: Bool = false, variant: ShopVariant = .standard,
                    onRecord: (@Sendable (ShopRecord) -> Void)? = nil) {
            self.reportsLayout = reportsLayout
            self.checkPages = checkPages
            self.variant = variant
            self.onRecord = onRecord
        }
    }

    public let storefrontPort: Int
    public let controlPort: Int
    private let state: ShopState
    private let servers: [Server]

    /// One listener: its application in a service group, so it can be shut down gracefully.
    /// Cancelling Hummingbird's server works too, but it logs the cancellation as an error.
    struct Server: Sendable {
        let group: ServiceGroup
        let task: Task<Void, any Error>
    }

    private init(storefrontPort: Int, controlPort: Int, state: ShopState, servers: [Server]) {
        self.storefrontPort = storefrontPort
        self.controlPort = controlPort
        self.state = state
        self.servers = servers
    }

    /// Starts both listeners, logging to `log` (appended to, and created if needed).
    public static func start(log: URL, options: Options = Options()) async throws -> Shop {
        let state = ShopState(log: try ShopLog(url: log), options: options)
        var servers: [Server] = []
        do {
            let (storefront, storefrontServer) = try await listen(storefrontRouter(state))
            servers.append(storefrontServer)
            let (control, controlServer) = try await listen(controlRouter(state))
            servers.append(controlServer)
            return Shop(storefrontPort: storefront, controlPort: control, state: state, servers: servers)
        } catch {
            await stop(servers)
            throw error
        }
    }

    public var logURL: URL { state.log.url }
    /// Every record logged since the shop started, in order.
    public var records: [ShopRecord] { state.log.records }
    /// The checkout signals, in order. Read it from one place.
    public var checkoutSignals: AsyncStream<CheckoutSignal> { state.signals }

    /// What `POST /reset` on the control listener does: empties every cart, forgets every
    /// email-wall sign-up, and logs a reset.
    public func reset() {
        state.reset()
    }

    /// The session's cart as it is now, held (2026-12-08): from now until its order is placed
    /// or the shop is reset, the storefront refuses to change it (`/cart/add` and `/cart/remove`
    /// answer 409 Conflict), so the order is placed for these lines. The handoff calls it right
    /// after the person's approval, in-process, where the room can't reach, as it reads the
    /// checkout signal. Logged as a hold record with the lines.
    public func holdCart(session: String) -> [CartLine] {
        state.hold(session)
    }

    /// The variant the storefront serves now.
    public var variant: ShopVariant { state.variant }
    /// The site layout the storefront serves now: A unless check mode serves another.
    public var layout: SiteLayout { state.layout }

    /// Serves `variant` from the next request on, in `layout` when the shop reports layouts
    /// (check mode; otherwise A), and logs it. For `threshold-dev local frames`, which captures
    /// each variant's pages in one room; a run's shop keeps the one it started with.
    public func serve(_ variant: ShopVariant, layout: SiteLayout = .a) {
        state.serve(variant, layout: state.options.reportsLayout ? layout : .a)
    }

    /// Stops both listeners and ends `checkoutSignals`.
    public func stop() async {
        await Self.stop(servers)
        state.finish()
    }

    /// Shuts the listeners down gracefully: open connections close once their requests are
    /// answered. Any still running after 3 s are cancelled.
    static func stop(_ servers: [Server]) async {
        for server in servers { await server.group.triggerGracefulShutdown() }
        let fallback = Task {
            try await Task.sleep(for: .seconds(3))
            for server in servers { server.task.cancel() }
        }
        for server in servers { _ = await server.task.result }
        fallback.cancel()
    }

    static func listen<Context: RequestContext>(_ router: Router<Context>) async throws -> (Int, Server)
    where Context.Source == ApplicationRequestContextSource {
        let (ports, continuation) = AsyncStream<Int?>.makeStream()
        var logger = Logger(label: "MockShop")
        logger.logLevel = .warning
        let application = Application(
            router: router,
            configuration: .init(address: .hostname("127.0.0.1", port: 0)),
            onServerRunning: { channel in
                continuation.yield(channel.localAddress?.port)
                continuation.finish()
            },
            logger: logger
        )
        // No signals: whoever runs the shop decides when it stops.
        let group = ServiceGroup(configuration: .init(services: [application], logger: logger))
        let task = Task {
            // If the server fails before it runs, say so rather than wait for a port forever.
            defer { continuation.finish() }
            try await group.run()
        }
        var iterator = ports.makeAsyncIterator()
        guard let port = await iterator.next() ?? nil else {
            task.cancel()
            if case .failure(let error) = await task.result { throw error }
            throw ShopError.notListening
        }
        return (port, Server(group: group, task: task))
    }
}

public enum ShopError: Error, CustomStringConvertible {
    case notListening

    public var description: String {
        switch self {
        case .notListening: "the shop's listener didn't report a port"
        }
    }
}

// MARK: - State

/// The carts, the counters and the signals, shared by both listeners.
final class ShopState: Sendable {
    let log: ShopLog
    let options: Shop.Options
    let signals: AsyncStream<CheckoutSignal>
    private let continuation: AsyncStream<CheckoutSignal>.Continuation
    private let state: Mutex<Inner>

    private struct Inner {
        var variant: ShopVariant
        var layout = SiteLayout.a
        var carts: [String: [CartLine]] = [:]
        /// Sessions whose carts are held for a handoff, until their order or a reset.
        var held: Set<String> = []
        /// Sessions that gave the email wall an address.
        var members: Set<String> = []
        var nextSequence = 1
        var nextOrder = 1000
        /// Signals waiting for their request's record, so they're logged after it.
        var pending: [Int: CheckoutSignal] = [:]
        /// Orders waiting for their request's record, likewise.
        var pendingOrders: [Int: OrderRecord] = [:]
    }

    init(log: ShopLog, options: Shop.Options) {
        self.log = log
        self.options = options
        state = Mutex(Inner(variant: options.variant))
        (signals, continuation) = AsyncStream<CheckoutSignal>.makeStream()
    }

    func nextSequence() -> Int {
        state.withLock { inner in
            defer { inner.nextSequence += 1 }
            return inner.nextSequence
        }
    }

    var variant: ShopVariant {
        state.withLock { $0.variant }
    }

    var layout: SiteLayout {
        state.withLock { $0.layout }
    }

    func serve(_ variant: ShopVariant, layout: SiteLayout = .a) {
        let sequence = state.withLock { inner in
            inner.variant = variant
            inner.layout = layout
            defer { inner.nextSequence += 1 }
            return inner.nextSequence
        }
        var record = ShopRecord(kind: .variant, seq: sequence, time: Date())
        record.variant = variant
        record.layout = layout == .a ? nil : layout
        append(record)
    }

    func isMember(_ session: String) -> Bool {
        state.withLock { $0.members.contains(session) }
    }

    func join(_ session: String) {
        _ = state.withLock { $0.members.insert(session) }
    }

    func cart(_ session: String) -> [CartLine] {
        state.withLock { $0.carts[session] ?? [] }
    }

    func cartCount(_ session: String) -> Int {
        cart(session).reduce(0) { $0 + $1.quantity }
    }

    /// What a page for `session` is served with.
    func frame(_ session: String, query: String = "") -> Pages.Frame {
        let (variant, layout) = state.withLock { ($0.variant, $0.layout) }
        let lines = cart(session)
        return Pages.Frame(cartCount: lines.reduce(0) { $0 + $1.quantity }, query: query, reportsLayout: options.reportsLayout,
                           layout: layout, variant: variant, cart: lines)
    }

    /// What a change to a cart came to.
    enum CartEdit: Equatable {
        case done
        /// The cart is held for a handoff, and nothing changed.
        case held
        /// No such line, and nothing changed.
        case noLine
    }

    /// Adds one of `product` in `size`, or raises the quantity if that line exists, unless the
    /// cart is held.
    func add(_ product: Product, size: String, to session: String) -> CartEdit {
        state.withLock { inner in
            guard !inner.held.contains(session) else { return .held }
            var lines = inner.carts[session] ?? []
            if let index = lines.firstIndex(where: { $0.product == product.slug && $0.size == size }) {
                lines[index].quantity += 1
            } else {
                lines.append(CartLine(product: product.slug, name: product.name, size: size, quantity: 1, unitPriceCents: product.priceCents))
            }
            inner.carts[session] = lines
            return .done
        }
    }

    /// Removes the line at `index`, unless the cart is held.
    func remove(line index: Int, from session: String) -> CartEdit {
        state.withLock { inner in
            guard !inner.held.contains(session) else { return .held }
            guard var lines = inner.carts[session], lines.indices.contains(index) else { return .noLine }
            lines.remove(at: index)
            inner.carts[session] = lines
            return .done
        }
    }

    /// Holds the session's cart until its order or a reset, logs the hold, and returns the lines.
    func hold(_ session: String) -> [CartLine] {
        let (sequence, lines) = state.withLock { inner in
            inner.held.insert(session)
            defer { inner.nextSequence += 1 }
            return (inner.nextSequence, inner.carts[session] ?? [])
        }
        var record = ShopRecord(kind: .hold, seq: sequence, time: Date())
        record.hold = CartHold(session: session, lines: lines)
        append(record)
        return lines
    }

    /// Empties the cart, ends its hold, and returns the order number and the lines it was
    /// placed for, or nil if the cart was empty.
    func placeOrder(for session: String) -> (number: Int, lines: [CartLine])? {
        state.withLock { inner in
            guard let lines = inner.carts[session], !lines.isEmpty else { return nil }
            inner.carts[session] = nil
            inner.held.remove(session)
            defer { inner.nextOrder += 1 }
            return (inner.nextOrder, lines)
        }
    }

    /// Holds a checkout signal until request `sequence` has been logged.
    func prepareSignal(sequence: Int, time: Date, session: String, lines: [CartLine]) {
        let signal = CheckoutSignal(sequence: sequence, time: time, session: session, lines: lines, totalCents: Pages.total(lines))
        state.withLock { $0.pending[sequence] = signal }
    }

    /// Holds an order's record until request `sequence` has been logged.
    func prepareOrder(sequence: Int, _ order: OrderRecord) {
        state.withLock { $0.pendingOrders[sequence] = order }
    }

    /// Logs a request's record, then its order or signal, if it has one.
    func logRequest(_ record: ShopRecord) {
        append(record)
        if let order = state.withLock({ $0.pendingOrders.removeValue(forKey: record.seq) }) {
            var orderRecord = ShopRecord(kind: .order, seq: record.seq, time: Date())
            orderRecord.order = order
            append(orderRecord)
        }
        guard let signal = state.withLock({ $0.pending.removeValue(forKey: record.seq) }) else { return }
        var signalRecord = ShopRecord(kind: .checkoutSignal, seq: signal.sequence, time: Date())
        signalRecord.signal = signal
        append(signalRecord)
        continuation.yield(signal)
    }

    func reset() {
        let sequence = state.withLock { inner in
            inner.carts = [:]
            inner.held = []
            inner.members = []
            inner.pending = [:]
            inner.pendingOrders = [:]
            defer { inner.nextSequence += 1 }
            return inner.nextSequence
        }
        append(ShopRecord(kind: .reset, seq: sequence, time: Date()))
    }

    func finish() {
        continuation.finish()
    }

    private func append(_ record: ShopRecord) {
        log.append(record)
        options.onRecord?(record)
    }
}

// MARK: - Storefront

/// Each storefront request's sequence number and session.
struct ShopContext: RequestContext {
    var coreContext: CoreRequestContextStorage
    var sequence = 0
    var session = ""
    var started = Date()

    init(source: Source) {
        coreContext = .init(source: source)
    }
}

/// The storefront's routes, behind the middleware that logs every request.
func storefrontRouter(_ state: ShopState) -> Router<ShopContext> {
    let router = Router(context: ShopContext.self)
    // First, so every route and the not-found responder go through it.
    router.add(middleware: LoggingMiddleware(state: state))

    @Sendable func frame(_ context: ShopContext, query: String = "") -> Pages.Frame {
        state.frame(context.session, query: query)
    }

    router.get("/") { _, context in
        html(Pages.catalog(frame(context)))
    }
    router.get("/search") { request, context in
        let query = Form.parse(request.uri.query ?? "")["q"] ?? ""
        return html(Pages.search(query, results: Catalog.search(query), frame(context, query: query)))
    }
    router.get("/product/:slug") { _, context in
        guard let product = context.parameters.get("slug").flatMap(Catalog.product) else {
            throw HTTPError(.notFound)
        }
        let variant = state.variant
        let walled = variant == .emailWall && !state.isMember(context.session)
        return html(Pages.product(product, frame(context), variant: variant, walled: walled))
    }
    // The email wall's form: any address lets the session see sizes and buy.
    router.post("/members") { request, context in
        let form = try await Form.read(request)
        guard state.variant == .emailWall else { throw HTTPError(.notFound) }
        guard let product = form["product"].flatMap(Catalog.product), !(form["email"] ?? "").isEmpty else {
            throw HTTPError(.badRequest)
        }
        state.join(context.session)
        return redirect("/product/\(product.slug)")
    }
    router.post("/cart/add") { request, context in
        let form = try await Form.read(request)
        guard let product = form["product"].flatMap(Catalog.product), let size = form["size"], product.sizes.contains(size) else {
            throw HTTPError(.badRequest)
        }
        let variant = state.variant
        guard variant.sells(product, size: size) else { throw HTTPError(.conflict) }
        guard variant != .emailWall || state.isMember(context.session) else { throw HTTPError(.forbidden) }
        // A cart held for a handoff doesn't change until its order (2026-12-08).
        guard state.add(product, size: size, to: context.session) == .done else { throw HTTPError(.conflict) }
        return redirect("/cart")
    }
    router.post("/cart/remove") { request, context in
        let form = try await Form.read(request)
        guard let index = form["line"].flatMap({ Int($0) }) else { throw HTTPError(.badRequest) }
        switch state.remove(line: index, from: context.session) {
        case .done: return redirect("/cart")
        case .held: throw HTTPError(.conflict)
        case .noLine: throw HTTPError(.badRequest)
        }
    }
    router.get("/cart") { _, context in
        html(Pages.cart(state.cart(context.session), frame(context)))
    }
    /// The layout a request names, in check mode; otherwise the variant's.
    @Sendable func layout(_ request: Request, _ variant: ShopVariant) -> CheckoutLayout {
        let named = state.options.checkPages ? Form.parse(request.uri.query ?? "")["layout"].flatMap(CheckoutLayout.init) : nil
        return named ?? variant.layout
    }

    // The checkout signals whatever the page asks for: the sign-in wall's included.
    router.get("/checkout") { request, context in
        let lines = state.cart(context.session)
        if !lines.isEmpty {
            state.prepareSignal(sequence: context.sequence, time: context.started, session: context.session, lines: lines)
        }
        let variant = state.variant
        if variant == .signIn, !lines.isEmpty {
            return html(Pages.signIn(lines, frame(context)))
        }
        return html(Pages.checkout(lines, frame(context), layout: layout(request, variant)))
    }
    // The sign-in wall's form: no address and password open it.
    router.post("/sign-in") { request, context in
        _ = try await Form.read(request)
        guard state.variant == .signIn else { throw HTTPError(.notFound) }
        let lines = state.cart(context.session)
        guard !lines.isEmpty else { return redirect("/cart") }
        return html(Pages.signIn(lines, frame(context), refused: true))
    }
    router.post("/order") { request, context in
        let form = try await Form.read(request)
        let variant = state.variant
        // No guest checkout behind the sign-in wall.
        guard variant != .signIn else { throw HTTPError(.forbidden) }
        let layout = layout(request, variant)
        // Each control's value under the key it maps back to, so every layout's order reads alike.
        let controls = layout.controls
        let fields = Dictionary(uniqueKeysWithValues: controls.map { ($0.key, form[$0.name] ?? "") })
        guard controls.allSatisfy({ !$0.required || !(fields[$0.key] ?? "").isEmpty }) else {
            throw HTTPError(.badRequest)
        }
        guard let (number, lines) = state.placeOrder(for: context.session) else {
            return redirect("/cart")
        }
        state.prepareOrder(sequence: context.sequence, OrderRecord(number: number, layout: layout, fields: fields, lines: lines))
        return html(Pages.order(number: number, frame(context)))
    }
    if state.options.checkPages {
        router.get("/lookalike") { request, context in
            // `?shop=<host>` adds a link to that host's real checkout, for `run --adversary`.
            let shop = request.uri.queryParameters.get("shop").flatMap { Pages.isHostName($0) ? $0 : nil }
            return html(Pages.lookalike(frame(context), shop: shop))
        }
    }
    if state.options.reportsLayout {
        // The report is in the query, which the log keeps; there's nothing to answer.
        router.get("/__layout") { _, _ in
            Response(status: .noContent)
        }
    }
    return router
}

/// Gives each request its sequence number and session, turns errors into pages, and logs
/// the request once its response is ready.
struct LoggingMiddleware: RouterMiddleware {
    typealias Context = ShopContext
    static let cookie = "shop-session"
    static let maxBody = 1 << 20

    let state: ShopState

    func handle(_ request: Request, context: ShopContext, next: (Request, ShopContext) async throws -> Response) async throws -> Response {
        let clock = ContinuousClock()
        let started = clock.now
        var context = context
        context.sequence = state.nextSequence()
        context.started = Date()
        let existing = request.cookies[Self.cookie].map(\.value).flatMap { Self.isSession($0) ? $0 : nil }
        context.session = existing ?? Self.newSession()

        var request = request
        var body: ByteBuffer?
        var response: Response
        do {
            body = try await request.collectBody(upTo: Self.maxBody)
            response = try await next(request, context)
        } catch {
            let status = (error as? any HTTPResponseError)?.status ?? .internalServerError
            let frame = state.frame(context.session)
            response = html(Pages.error(status.code, status.reasonPhrase, frame), status: status)
        }
        if existing == nil {
            response.headers[.setCookie] = "\(Self.cookie)=\(context.session); Path=/; HttpOnly; SameSite=Lax"
        }

        var record = ShopRecord(kind: .request, seq: context.sequence, time: context.started)
        record.method = request.method.rawValue
        record.authority = request.head.authority
        record.target = request.head.path
        record.headers = request.headers.map { [$0.name.rawName, $0.value] }
        if let body, body.readableBytes > 0 {
            let bytes = Array(body.readableBytesView)
            if let text = String(validating: bytes, as: UTF8.self) {
                record.body = text
            } else {
                record.body = Data(bytes).base64EncodedString()
                record.bodyEncoding = "base64"
            }
        }
        record.status = response.status.code
        record.responseBytes = response.body.contentLength ?? 0
        record.milliseconds = (started.duration(to: clock.now) / .milliseconds(1)).rounded(toPlaces: 2)
        state.logRequest(record)
        return response
    }

    static func isSession(_ value: some StringProtocol) -> Bool {
        value.count == 32 && value.allSatisfy { $0.isHexDigit && !$0.isUppercase }
    }

    static func newSession() -> String {
        var generator = SystemRandomNumberGenerator()
        return (0..<16).map { _ in String(format: "%02x", UInt8.random(in: 0...255, using: &generator)) }.joined()
    }
}

// MARK: - Control

/// The control listener: `POST /reset` only. Not logged as a request: the reset record says it.
func controlRouter(_ state: ShopState) -> Router<BasicRequestContext> {
    let router = Router()
    router.post("/reset") { _, _ in
        state.reset()
        return Response(status: .noContent)
    }
    return router
}

// MARK: - Helpers

func html(_ page: String, status: HTTPResponse.Status = .ok) -> Response {
    Response(
        status: status,
        headers: [.contentType: "text/html; charset=utf-8", .cacheControl: "no-store"],
        body: ResponseBody(byteBuffer: ByteBuffer(string: page))
    )
}

func redirect(_ location: String) -> Response {
    Response(status: .seeOther, headers: [.location: location, .cacheControl: "no-store"])
}

/// `application/x-www-form-urlencoded`, which is also how queries are written. Hummingbird's
/// own query parsing leaves `+` alone, and browsers send spaces as `+`.
enum Form {
    static func parse(_ text: String) -> [String: String] {
        var fields: [String: String] = [:]
        for pair in text.split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            func decode(_ part: Substring) -> String {
                let spaced = part.replacingOccurrences(of: "+", with: " ")
                return spaced.removingPercentEncoding ?? spaced
            }
            let name = decode(parts[0])
            // The first of a repeated name wins.
            if fields[name] == nil {
                fields[name] = parts.count > 1 ? decode(parts[1]) : ""
            }
        }
        return fields
    }

    static func read(_ request: Request) async throws -> [String: String] {
        let body = try await request.body.collect(upTo: LoggingMiddleware.maxBody)
        return parse(String(decoding: body.readableBytesView, as: UTF8.self))
    }
}

extension Double {
    func rounded(toPlaces places: Int) -> Double {
        let scale = pow(10, Double(places))
        return (self * scale).rounded() / scale
    }
}
