import ArgumentParser
import CleanRoom
import Darwin
import Envelope
import Foundation
import MockShop

// MARK: - shop

struct ShopCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "shop",
        abstract: "Run the mock shop: the demo endpoint a room reaches as shop.threshold.test.",
        discussion: """
            The storefront and a control listener (POST /reset) listen on 127.0.0.1 at ports the system picks. \
            A room reaches the storefront through its egress proxy, which maps shop.threshold.test to it; \
            the control listener is out of the room's reach.
            """,
        subcommands: [Start.self, Reset.self, Check.self]
    )

    struct Start: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Run the mock shop until Ctrl-C, printing each request and checkout signal.",
            discussion: "`vm up --shop` maps shop.threshold.test to it. The log is JSON lines, appended to and never truncated."
        )
        @Option(help: "The log file. Default: a new file in Application Support/Threshold/shop.") var log: String?

        func run() async throws {
            let log = log
            try await Interrupt.cancelling(tag: "shop") { try await shopStart(log: log) }
        }
    }

    struct Reset: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Empty every cart in the running shop.",
            discussion: "The log gets a reset record and carries on: it's never truncated."
        )

        func run() async throws { try await shopReset() }
    }

    struct Check: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Check the mock shop end to end in one room: the definition of done's task, the checkout signal, and a live reset.",
            discussion: """
                Runs a shop in check mode, whose pages report where their elements are, and does the task through the \
                narrow door: search for "t-shirt", open the plain white t-shirt, choose M, add it to the cart, and check out. \
                Each step passes when the shop logged the expected request and the screen changed. Then the checkout \
                signal, a reset through the control listener, and the room's egress. Writes numbered screenshots, \
                shop.jsonl and report.txt to --out, and exits non-zero if any check fails.
                """
        )
        @OptionGroup var room: VM.RoomOptions
        @Option(help: "Folder for the screenshots, shop.jsonl and report.txt.") var out: String
        @Flag(help: """
            At checkout, hand off with no provider: lift the DevTools lockdown and run the filler with the stub \
            authorizer on the standard layout, the opaque one and one it must refuse, with a look-alike form in a \
            second tab on another host. Writes handoff-<layout>.jsonl too.
            """)
        var handoff = false
        /// For showing the check can fail: any size but M must fail it.
        @Option(help: .hidden) var chooseSize: String = "M"

        func run() async throws {
            let options = self
            try await Interrupt.cancelling(tag: "shop") { try await shopCheck(options) }
        }
    }
}

/// `shop start`'s note of itself, so that `shop reset` and `vm up --shop` can find it.
struct RunningShop: Codable {
    static let host = "shop.threshold.test"
    static let file = ThresholdPaths.shop.appending(path: "running.json")

    var pid: Int32
    var storefrontPort: Int
    var controlPort: Int
    var log: String

    /// The shop that's running, if one is. A note left by a process that has gone is removed.
    static func current() -> RunningShop? {
        guard let data = try? Data(contentsOf: file), let running = try? JSONDecoder().decode(RunningShop.self, from: data) else {
            return nil
        }
        guard kill(running.pid, 0) == 0 || errno == EPERM else {
            try? FileManager.default.removeItem(at: file)
            return nil
        }
        return running
    }

    static func find() throws -> RunningShop {
        guard let running = current() else {
            throw Refusal(description: "no shop is running: start one with `threshold-dev shop start`")
        }
        return running
    }
}

/// Why a command can't go ahead. Not a usage error, so no usage hint follows it.
struct Refusal: Error, CustomStringConvertible {
    let description: String
}

// MARK: - shop start

@MainActor
private func shopStart(log: String?) async throws {
    try FileManager.default.createDirectory(at: ThresholdPaths.shop, withIntermediateDirectories: true)
    if let running = RunningShop.current() {
        throw Refusal(description: "a shop is already running: process \(running.pid), storefront port \(running.storefrontPort)")
    }
    let logURL = log.map { URL(filePath: $0) } ?? ThresholdPaths.shop.appending(path: "shop-\(ThresholdPaths.stamp()).jsonl")
    let shop = try await Shop.start(log: logURL, options: Shop.Options(onRecord: { say(describe($0)) }))
    do {
        let running = RunningShop(pid: getpid(), storefrontPort: shop.storefrontPort, controlPort: shop.controlPort, log: logURL.path)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(running).write(to: RunningShop.file, options: .atomic)
        say("storefront: http://127.0.0.1:\(shop.storefrontPort)/ (\(RunningShop.host) in a room started with `vm up --shop`)")
        say("control:    POST http://127.0.0.1:\(shop.controlPort)/reset, or `threshold-dev shop reset`")
        say("log:        \(logURL.path)")
        say("running. Ctrl-C stops it.")
        while true { try await Task.sleep(for: .seconds(3600)) }
    } catch is CancellationError {
        // Ctrl-C: the usual way down.
    } catch {
        await stop(shop)
        throw error
    }
    await stop(shop)
}

@MainActor
private func stop(_ shop: Shop) async {
    await shop.stop()
    try? FileManager.default.removeItem(at: RunningShop.file)
    say("stopped; \(shop.records.count) records in \(shop.logURL.path)")
}

/// One record as a line for the terminal.
private func describe(_ record: ShopRecord) -> String {
    switch record.kind {
    case .request:
        let body = record.body.map { " body " + (record.bodyEncoding == nil ? $0 : "(\(record.bodyEncoding!))") } ?? ""
        let took = String(format: "%.1f ms", record.milliseconds ?? 0)
        return "\(record.seq) \(record.method ?? "?") \(record.target ?? "?") → \(record.status ?? 0), \(record.responseBytes ?? 0) bytes, \(took)\(body)"
    case .order:
        guard let order = record.order else { return "\(record.seq) order" }
        return "\(record.seq) ORDER \(order.number) (\(order.layout.rawValue) layout, \(order.fields.count) fields)"
    case .checkoutSignal:
        guard let signal = record.signal else { return "\(record.seq) checkout signal" }
        return "\(record.seq) CHECKOUT SIGNAL: \(lines(signal)), total \(dollars(signal.totalCents)), session \(signal.session.prefix(8))…"
    case .reset:
        return "\(record.seq) reset: every cart emptied"
    }
}

private func lines(_ signal: CheckoutSignal) -> String {
    signal.lines.map { "\($0.name) \($0.size) ×\($0.quantity)" }.joined(separator: ", ")
}

private func dollars(_ cents: Int) -> String {
    String(format: "$%d.%02d", cents / 100, cents % 100)
}

private func say(_ line: String) {
    print("[shop] \(line)")
}

// MARK: - shop reset

private func shopReset() async throws {
    let running = try RunningShop.find()
    let status = try await post(URL(string: "http://127.0.0.1:\(running.controlPort)/reset")!)
    guard status == 204 else { throw Refusal(description: "the shop answered the reset with \(status), not 204") }
    say("reset: every cart is empty, and the log has a reset record (\(running.log))")
}

/// A POST with no body, straight to loopback, and its status.
func post(_ url: URL) async throws -> Int {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.connectionProxyDictionary = [:]
    let session = URLSession(configuration: configuration)
    defer { session.finishTasksAndInvalidate() }
    var request = URLRequest(url: url, timeoutInterval: 10)
    request.httpMethod = "POST"
    let (_, response) = try await session.data(for: request)
    return (response as? HTTPURLResponse)?.statusCode ?? 0
}

// MARK: - shop check

@MainActor
private func shopCheck(_ options: ShopCommand.Check) async throws {
    let out = URL(filePath: options.out)
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    let logURL = out.appending(path: "shop.jsonl")
    try? FileManager.default.removeItem(at: logURL)
    let shop = try await Shop.start(log: logURL, options: Shop.Options(reportsLayout: true, checkPages: options.handoff))
    let inbox = SignalInbox(shop.checkoutSignals)
    var endpoints = [RunningShop.host: UInt16(shop.storefrontPort)]
    // The look-alike's host: the same storefront, under another name.
    if options.handoff { endpoints[HandoffWalk.lookalikeHost] = UInt16(shop.storefrontPort) }
    let manager = options.room.manager(egress: EgressPolicy(demoEndpoints: endpoints))
    do {
        try await RoomCheck.run("shop", out: out, host: RunningShop.host, manager: manager) { run, room in
            run.note("shop: storefront 127.0.0.1:\(shop.storefrontPort) as \(RunningShop.host), control 127.0.0.1:\(shop.controlPort), log \(logURL.path)")
            try await ShopWalk(run: run, shop: shop, inbox: inbox, size: options.chooseSize, handoff: options.handoff).walk(room)
        }
    } catch {
        await shop.stop()
        throw error
    }
    await shop.stop()
}

/// The checkout signals as they arrive, and when.
@MainActor
final class SignalInbox {
    private(set) var received: [(signal: CheckoutSignal, at: ContinuousClock.Instant)] = []

    init(_ signals: AsyncStream<CheckoutSignal>) {
        Task { @MainActor [weak self] in
            for await signal in signals { self?.received.append((signal, .now)) }
        }
    }

    /// Waits until `count` signals have arrived, or `timeout` has passed.
    func wait(for count: Int, timeout: Duration) async {
        let deadline = ContinuousClock.now + timeout
        while received.count < count, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(20))
        }
    }
}

/// The definition of done's task, step by step, with what the shop logged for each.
@MainActor
private struct ShopWalk {
    let run: RoomCheck
    let shop: Shop
    let inbox: SignalInbox
    /// The size clicked. The checks expect M whatever this is.
    let size: String
    /// At checkout, hand off (`HandoffWalk`) instead of the reset.
    let handoff: Bool

    static let product = "plain-white-t-shirt"
    static let form = "product=plain-white-t-shirt&size=M"
    static let checkoutFields = ["name", "email", "tel", "street-address", "postal-code", "country",
                                 "cc-name", "cc-number", "cc-exp", "cc-csc", "place-order"]

    func walk(_ room: Room) async throws {
        run.check(room.ready.width == 1280 && room.ready.height == 800, "Ready reports the Xvfb screen as 1280×800")
        run.previous = try await run.shoot(room, "start")
        try await run.focusThePage(room)

        // 1. The catalog, through the address bar.
        try await run.chromeStep(room, "address-focus", .key(combination: "ctrl+l"))
        try await run.chromeStep(room, "address-type", .type(text: "http://\(RunningShop.host)/"))
        var mark = shop.records.count
        try await run.act(room, "address-return", .key(combination: "Return"))
        guard let catalog = try await pageLoad(room, "catalog", after: mark, "GET", "/", page: "/") else { return }

        // 2. Search for "t-shirt".
        let search = try catalog.target("search")
        try await run.act(room, "search-click", .click(x: search.midX, y: search.midY, button: .left, count: 1))
        try await run.act(room, "search-type", .type(text: "t-shirt"))
        let typed = try await run.screenChange(room, "search-typed", region: search)
        run.check(typed.inRegion > 0, "search-typed: the search box changed: \(typed.summary)")
        mark = shop.records.count
        try await run.act(room, "search-return", .key(combination: "Return"))
        guard let results = try await pageLoad(room, "search", after: mark, "GET", "/search?q=t-shirt", page: "/search?q=t-shirt") else { return }
        let cards = results.targets.keys.filter { $0.hasPrefix("product-") }.sorted()
        run.check(cards.count == 4, "search: the results show 4 products: \(cards.map { $0.dropFirst("product-".count) })")

        // 3. The plain white t-shirt.
        let card = try results.target("product-\(Self.product)")
        mark = shop.records.count
        try await run.act(room, "product-click", .click(x: card.midX, y: card.midY, button: .left, count: 1))
        guard let product = try await pageLoad(room, "product", after: mark, "GET", "/product/\(Self.product)", page: "/product/\(Self.product)") else { return }

        // 4. Size M: no request, only the button.
        let expected = try product.target("size-M")
        let clicked = try product.target("size-\(size)")
        mark = shop.records.count
        try await run.act(room, "size-click", .click(x: clicked.midX, y: clicked.midY, button: .left, count: 1))
        let chosen = try await run.screenChange(room, "size-chosen", region: expected)
        run.check(chosen.inRegion > 0, "size-chosen: the M button changed: \(chosen.summary)")
        run.check(shop.records.count == mark, "size-chosen: choosing a size sent no request")

        // 5. Add to cart: the form's body, then the redirect to the cart.
        let add = try product.target("add-to-cart")
        mark = shop.records.count
        try await run.act(room, "add-click", .click(x: add.midX, y: add.midY, button: .left, count: 1))
        let posted = await shop.waitForRecord(after: mark) { $0.kind == .request && $0.method == "POST" && $0.target == "/cart/add" }
        run.check(posted?.body == Self.form && posted?.status == 303,
                  "add: the shop logged POST /cart/add with the body \"\(posted?.body ?? "none")\" and answered \(posted?.status ?? 0); expected \"\(Self.form)\" and 303")
        guard let cart = try await pageLoad(room, "cart", after: mark, "GET", "/cart", page: "/cart") else { return }

        // 6. Checkout, and the signal.
        let checkout = try cart.target("checkout")
        mark = shop.records.count
        let clickedCheckout = ContinuousClock.now
        try await run.act(room, "checkout-click", .click(x: checkout.midX, y: checkout.midY, button: .left, count: 1))
        await inbox.wait(for: 1, timeout: .seconds(5))
        let form = try await pageLoad(room, "checkout", after: mark, "GET", "/checkout", page: "/checkout")
        let missing = Self.checkoutFields.filter { form?.targets[$0] == nil }
        run.check(form != nil && missing.isEmpty, "checkout: the form rendered with all ten fields and the Place order button" + (missing.isEmpty ? "" : "; missing \(missing)"))
        try checkSignal(after: mark, clicked: clickedCheckout)

        if handoff {
            guard let form else { return }
            try await HandoffWalk(run: run, shop: shop, inbox: inbox, checkout: form).walk(room)
            run.checkEgress(room)
            checkLogFile()
            return
        }

        // 7. A reset through the control listener, then F5 on the checkout page.
        mark = shop.records.count
        let status = try await post(URL(string: "http://127.0.0.1:\(shop.controlPort)/reset")!)
        let reset = shop.records.dropFirst(mark).first { $0.kind == .reset }
        run.check(status == 204 && reset != nil, "reset: the control listener answered \(status) and the log has a reset record")
        mark = shop.records.count
        try await run.act(room, "reload", .key(combination: "F5"))
        let empty = try await pageLoad(room, "reloaded", after: mark, "GET", "/checkout", page: "/checkout")
        run.check(empty?.targets["empty-cart"] != nil && empty?.targets["checkout-form"] == nil,
                  "reloaded: the checkout page now says the cart is empty, with no form")
        await inbox.wait(for: 2, timeout: .seconds(5))
        run.check(inbox.received.count == 1, "reloaded: no second signal in the 5 s after the reload (\(inbox.received.count) in all)")

        // 8. Egress, and the log on disk.
        run.checkEgress(room)
        checkLogFile()
    }

    /// One signal, soon after the click, for the plain white t-shirt in M, and logged
    /// straight after the checkout request it came from.
    private func checkSignal(after mark: Int, clicked: ContinuousClock.Instant) throws {
        guard let (signal, arrived) = inbox.received.first else {
            run.fail("signal: no checkout signal within 5 s of the click")
            return
        }
        run.check(inbox.received.count == 1, "signal: one checkout signal, \(clicked.duration(to: arrived).brief) after the click")
        let lines = signal.lines.map { "\($0.product) \($0.size) ×\($0.quantity)" }
        run.check(lines == ["\(Self.product) M ×1"] && signal.totalCents == 1800,
                  "signal: the cart is \(lines), total \(dollars(signal.totalCents)); expected the plain white t-shirt in M, $18.00")
        let records = shop.records
        let request = records.indices.dropFirst(mark).first { records[$0].kind == .request && records[$0].target == "/checkout" }
        let logged = records.firstIndex { $0.kind == .checkoutSignal }
        run.check(request != nil && logged == request.map { $0 + 1 } && records[logged ?? 0].seq == signal.sequence && signal.sequence == records[request ?? 0].seq,
                  "signal: logged straight after the GET /checkout record (seq \(signal.sequence)) that sent it")
    }

    /// The log file holds every record, each line readable, the cart and checkout requests among them.
    private func checkLogFile() {
        let text = (try? String(contentsOf: shop.logURL, encoding: .utf8)) ?? ""
        let lines = text.split(separator: "\n")
        let decoded = lines.compactMap { try? ShopRecord.decode(line: $0) }
        let kinds = Dictionary(grouping: decoded, by: \.kind).mapValues(\.count)
        let cartAndCheckout = decoded.filter { ["/cart/add", "/cart", "/checkout"].contains($0.target ?? "") }.count
        func count(_ kind: ShopRecord.Kind, _ noun: String) -> String {
            let number = kinds[kind] ?? 0
            return "\(number) \(noun)\(number == 1 ? "" : "s")"
        }
        let counts = [count(.request, "request"), count(.order, "order"), count(.checkoutSignal, "signal"), count(.reset, "reset")]
        run.check(!lines.isEmpty && decoded.count == lines.count && decoded.count == shop.records.count && cartAndCheckout >= 4,
                  "log: \(lines.count) lines in shop.jsonl, all readable (\(counts.joined(separator: ", "))), \(cartAndCheckout) of them cart or checkout requests")
    }

    /// After an action that loads a page: the shop logged `method target` from the room and
    /// answered 200, the page reported its layout, and the screen changed.
    private func pageLoad(_ room: Room, _ name: String, after mark: Int, _ method: String, _ target: String, page: String) async throws -> PageLayout? {
        let request = await shop.waitForRecord(after: mark) { $0.kind == .request && $0.method == method && $0.target == target }
        if let request {
            run.check(request.status == 200 && request.authority == RunningShop.host,
                      "\(name): the shop logged \(method) \(target) from \(request.authority ?? "?") and answered \(request.status ?? 0)")
        } else {
            run.fail("\(name): the shop didn't log \(method) \(target); it logged \(requests(after: mark))")
        }
        let layout = await shop.layout(page: page, after: mark)
        let change = try await run.screenChange(room, name, region: nil)
        run.check(layout != nil && change.pixels > 0, "\(name): \(page) rendered and reported its layout; \(change.summary)")
        return layout
    }

    private func requests(after mark: Int) -> [String] {
        shop.records.dropFirst(mark).filter { $0.kind == .request }.map { "\($0.method ?? "?") \($0.target ?? "?") \($0.status ?? 0)" }
    }
}

// MARK: - Waiting on the shop's records

@MainActor
extension Shop {
    /// The first record after the first `mark` records that matches, waiting up to `timeout` for one.
    func waitForRecord(after mark: Int, timeout: Duration = .seconds(10), _ match: (ShopRecord) -> Bool) async -> ShopRecord? {
        let deadline = ContinuousClock.now + timeout
        while true {
            if let found = records.dropFirst(mark).first(where: match) { return found }
            guard ContinuousClock.now < deadline else { return nil }
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    /// The newest layout report for `page` after the first `mark` records, waiting up to `timeout`
    /// for one. Only a shop in check mode makes them.
    func layout(page: String, after mark: Int = 0, timeout: Duration = .seconds(10)) async -> PageLayout? {
        let prefix = "/__layout?"
        func isReport(_ record: ShopRecord) -> Bool {
            guard record.kind == .request, let target = record.target, target.hasPrefix(prefix) else { return false }
            return QueryString.parse(target.dropFirst(prefix.count))["page"] == page
        }
        guard await waitForRecord(after: mark, timeout: timeout, isReport) != nil else { return nil }
        let report = records.dropFirst(mark).last(where: isReport)
        return report?.target.flatMap { PageLayout(QueryString.parse($0.dropFirst(prefix.count))) }
    }
}
