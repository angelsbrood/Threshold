import Foundation
import Hummingbird
import HummingbirdTesting
import MockEndpoint
import Testing
@testable import MockShop

/// A shop's state with a log in a folder of its own, and its routers under Hummingbird's
/// router test client, which needs no network.
final class Bench: Sendable {
    let directory: URL
    let state: ShopState

    init(reportsLayout: Bool = false, checkPages: Bool = false, variant: ShopVariant = .standard, delivery: Date? = nil, details: Bool = false) throws {
        directory = FileManager.default.temporaryDirectory.appending(path: "MockShopTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        state = ShopState(log: try ShopLog(url: directory.appending(path: "shop.jsonl")),
                          options: .init(reportsLayout: reportsLayout, checkPages: checkPages, variant: variant, delivery: delivery, details: details))
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    var records: [ShopRecord] { state.log.records }

    func storefront<T: Sendable>(_ body: @Sendable (any TestClientProtocol) async throws -> T) async throws -> T {
        try await Application(router: storefrontRouter(state)).test(.router, body)
    }

    func control<T: Sendable>(_ body: @Sendable (any TestClientProtocol) async throws -> T) async throws -> T {
        try await Application(router: controlRouter(state)).test(.router, body)
    }

    /// The signals sent so far. Ends the stream, so call it once, at the end.
    func signals() async -> [CheckoutSignal] {
        state.finish()
        var signals: [CheckoutSignal] = []
        for await signal in state.signals { signals.append(signal) }
        return signals
    }
}

extension TestClientProtocol {
    func get(_ uri: String, session: String? = nil) async throws -> TestResponse {
        try await execute(uri: uri, method: .get, headers: Self.cookie(session))
    }

    func post(_ uri: String, form: String, session: String? = nil) async throws -> TestResponse {
        var headers = Self.cookie(session)
        headers[.contentType] = "application/x-www-form-urlencoded"
        return try await execute(uri: uri, method: .post, headers: headers, body: ByteBuffer(string: form))
    }

    /// Adds the plain white t-shirt in M, in a new session unless one is given; returns the session.
    @discardableResult
    func addWhiteTee(size: String = "M", session: String? = nil) async throws -> String {
        let response = try await post("/cart/add", form: "product=plain-white-t-shirt&size=\(size)", session: session)
        #expect(response.status == .seeOther)
        return try #require(session ?? response.session)
    }

    private static func cookie(_ session: String?) -> HTTPFields {
        session.map { [.cookie: "shop-session=\($0)"] } ?? [:]
    }
}

extension TestResponse {
    var text: String { String(buffer: body) }

    /// The session a `Set-Cookie` header gives, if any.
    var session: String? {
        guard let cookie = headers[.setCookie], cookie.hasPrefix("shop-session=") else { return nil }
        return String(cookie.dropFirst("shop-session=".count).prefix { $0 != ";" })
    }
}

extension String {
    func occurrences(of needle: String) -> Int {
        components(separatedBy: needle).count - 1
    }
}

@Suite struct CatalogTests {
    @Test func searchMatchesEveryWordIgnoringCase() {
        #expect(Catalog.search("t-shirt").map(\.slug) == ["plain-white-t-shirt", "white-graphic-t-shirt", "plain-black-t-shirt", "white-long-sleeve-tee"])
        #expect(Catalog.search("WHITE  T-Shirt").map(\.slug) == ["plain-white-t-shirt", "white-graphic-t-shirt", "white-long-sleeve-tee"])
        #expect(Catalog.search("plain white t-shirt").map(\.slug) == ["plain-white-t-shirt", "white-long-sleeve-tee"])
        #expect(Catalog.search("trousers").isEmpty)
        #expect(Catalog.search("  ").isEmpty)
    }

    @Test func formsDecodePlusAndPercent() {
        let fields = Form.parse("q=caf%C3%A9+au+lait&empty=&bare&q=second&a%2Bb=1%2B1")
        #expect(fields == ["q": "café au lait", "empty": "", "bare": "", "a+b": "1+1"])
    }

    @Test func moneyIsDollarsAndCents() {
        #expect(money(1800) == "$18.00")
        #expect(money(5) == "$0.05")
        #expect(money(123_456) == "$1234.56")
    }
}

@Suite struct StorefrontTests {
    @Test func catalogShowsEveryProduct() async throws {
        let bench = try Bench()
        try await bench.storefront { client in
            let page = try await client.get("/")
            #expect(page.status == .ok)
            #expect(page.headers[.contentType] == "text/html; charset=utf-8")
            #expect(page.headers[.cacheControl] == "no-store")
            for product in Catalog.products {
                #expect(page.text.occurrences(of: "id=\"product-\(product.slug)\"") == 1)
            }
            #expect(page.text.contains("Cart (0)"))
        }
    }

    @Test("The log keeps where each answer led: every address its page carries, as the page writes it, and the one it sends the browser to")
    func theLogKeepsWhereEachAnswerLed() async throws {
        func answer(_ body: String, _ headers: HTTPFields = [.contentType: "text/html; charset=utf-8"]) -> Response { Response(status: .ok, headers: headers, body: ResponseBody(byteBuffer: ByteBuffer(string: body))) }
        let page = #"<a id="a" href="/item/one?by=size&amp;up=1">One</a><a href="/item/one?by=size&amp;up=1">Again</a><img src="/its%20picture.svg"><a class="b" href='/not-ours'>x</a><p title="/none">href="/said"</p>"#
        let its = await addresses(of: answer(page)), plain = await addresses(of: answer(page, [.contentType: "text/plain"])), sent = await addresses(of: redirect("/cart"))
        #expect(its == ["/item/one?by=size&up=1", "/its%20picture.svg"] && plain.isEmpty && sent == ["/cart"], "\(its)")
        let bench = try Bench()
        try await bench.storefront { client in
            _ = try await client.get("/search?q=shirt")
            try await client.addWhiteTee()
        }
        let led = bench.records.compactMap(\.loggedRequest).map(\.leadsTo)
        #expect(led.count == 2 && led[0].contains("/product/plain-white-t-shirt") && led[1] == ["/cart"], "\(led)")
    }

    @Test func searchPageListsMatches() async throws {
        let bench = try Bench()
        try await bench.storefront { client in
            let tees = try await client.get("/search?q=t-shirt")
            #expect(tees.text.occurrences(of: "class=\"card\"") == 4)
            #expect(tees.text.contains("value=\"t-shirt\""))
            // Browsers send spaces in a query as `+`.
            let plain = try await client.get("/search?q=plain+white+t-shirt")
            #expect(plain.text.occurrences(of: "class=\"card\"") == 2)
            let none = try await client.get("/search?q=%3Cb%3Etrousers")
            #expect(none.text.occurrences(of: "class=\"card\"") == 0)
            #expect(none.text.contains("id=\"no-results\""))
            #expect(none.text.contains("&lt;b&gt;trousers"))
            #expect(!none.text.contains("<b>trousers"))
        }
    }

    @Test func productPageOffersSizesWithNoneChosen() async throws {
        let bench = try Bench()
        try await bench.storefront { client in
            let page = try await client.get("/product/plain-white-t-shirt")
            #expect(page.status == .ok)
            for size in ["XS", "S", "M", "L", "XL"] {
                #expect(page.text.occurrences(of: "id=\"size-\(size)\"") == 1)
                #expect(page.text.contains("<input type=\"radio\" name=\"size\" value=\"\(size)\" required>"))
            }
            #expect(page.text.occurrences(of: "name=\"size\"") == 5)
            #expect(!page.text.contains("checked>"))
            #expect(page.text.contains("id=\"add-to-cart\""))

            let missing = try await client.get("/product/plain-purple-t-shirt")
            #expect(missing.status == .notFound)
            #expect(missing.text.contains("404 Not Found"))
        }
    }

    @Test func addingToTheCart() async throws {
        let bench = try Bench()
        try await bench.storefront { client in
            let added = try await client.post("/cart/add", form: "product=plain-white-t-shirt&size=M")
            #expect(added.status == .seeOther)
            #expect(added.headers[.location] == "/cart")
            let cookie = try #require(added.headers[.setCookie])
            let session = try #require(added.session)
            #expect(SessionID.isValid(session))
            #expect(cookie == "shop-session=\(session); Path=/; HttpOnly; SameSite=Lax")

            let cart = try await client.get("/cart", session: session)
            #expect(cart.headers[.setCookie] == nil)
            #expect(cart.text.contains("<td>Plain white t-shirt</td><td>M</td><td>1</td><td>$18.00</td>"))
            #expect(cart.text.contains("Cart (1)"))
            #expect(cart.text.contains("id=\"checkout\""))

            // The same product and size again raises the quantity.
            try await client.addWhiteTee(session: session)
            let twice = try await client.get("/cart", session: session)
            #expect(twice.text.contains("<td>Plain white t-shirt</td><td>M</td><td>2</td><td>$36.00</td>"))
            #expect(twice.text.contains("Cart (2)"))

            // A size the product doesn't come in, or a product the shop doesn't sell, changes nothing.
            for form in ["product=plain-white-t-shirt&size=XXL", "product=plain-white-t-shirt", "product=gold-t-shirt&size=M", ""] {
                let refused = try await client.post("/cart/add", form: form, session: session)
                #expect(refused.status == .badRequest, "\(form)")
            }
            #expect(bench.state.cart(session) == [CartLine(product: "plain-white-t-shirt", name: "Plain white t-shirt", size: "M", quantity: 2, unitPriceCents: 1800)])

            // Another session has its own cart.
            let other = try await client.get("/cart")
            #expect(other.text.contains("id=\"empty-cart\""))
            #expect(other.session != session)
        }
    }

    @Test func removingFromTheCart() async throws {
        let bench = try Bench()
        try await bench.storefront { client in
            let session = try await client.addWhiteTee()
            try await client.addWhiteTee(size: "L", session: session)
            let removed = try await client.post("/cart/remove", form: "line=0", session: session)
            #expect(removed.status == .seeOther)
            #expect(bench.state.cart(session).map(\.size) == ["L"])
            let refused = try await client.post("/cart/remove", form: "line=5", session: session)
            #expect(refused.status == .badRequest)
            #expect(bench.state.cart(session).count == 1)
        }
    }

    @Test func checkoutCarriesTheTenTokensAndSignals() async throws {
        let bench = try Bench()
        let session = try await bench.storefront { client in
            let session = try await client.addWhiteTee()
            let page = try await client.get("/checkout", session: session)
            #expect(page.status == .ok)
            #expect(page.text.contains("<form id=\"checkout-form\" method=\"post\" action=\"/order\">"))
            let tokens = ["name", "email", "tel", "shipping street-address", "shipping postal-code", "shipping country",
                          "cc-name", "cc-number", "cc-exp", "cc-csc"]
            for token in tokens {
                #expect(page.text.occurrences(of: "autocomplete=\"\(token)\"") == 1, "\(token)")
            }
            #expect(page.text.occurrences(of: "autocomplete=") == 10)
            #expect(page.text.occurrences(of: " required>") == 10)
            #expect(page.text.contains("id=\"place-order\""))
            return session
        }
        let signals = await bench.signals()
        #expect(signals.count == 1)
        let signal = try #require(signals.first)
        #expect(signal.session == session)
        #expect(signal.lines == [CartLine(product: "plain-white-t-shirt", name: "Plain white t-shirt", size: "M", quantity: 1, unitPriceCents: 1800)])
        #expect(signal.totalCents == 1800)

        // The signal's record follows its request's, and carries its sequence number.
        let records = bench.records
        let request = try #require(records.firstIndex { $0.kind == .request && $0.target == "/checkout" })
        let signalRecord = try #require(records.firstIndex { $0.kind == .checkoutSignal })
        #expect(signalRecord == request + 1)
        #expect(records[signalRecord].seq == records[request].seq)
        #expect(records[signalRecord].signal == signal)
        #expect(signal.sequence == records[request].seq)
    }

    @Test func theExpiryCarriesTheStandardHintsForItsFormat() async throws {
        let bench = try Bench()
        try await bench.storefront { client in
            let session = try await client.addWhiteTee()
            let page = try await client.get("/checkout", session: session)
            #expect(page.text.contains("name=\"cc-exp\" autocomplete=\"cc-exp\" placeholder=\"MM/YY\" maxlength=\"5\" required>"))
            #expect(page.text.occurrences(of: "placeholder=") == 2)  // the search box's and the expiry's
            #expect(page.text.occurrences(of: "maxlength=") == 1)
        }
    }

    @Test func emptyCheckoutHasNoFormAndNoSignal() async throws {
        let bench = try Bench()
        try await bench.storefront { client in
            let page = try await client.get("/checkout")
            #expect(page.status == .ok)
            #expect(page.text.contains("id=\"empty-cart\""))
            #expect(!page.text.contains("checkout-form"))
            #expect(!page.text.contains("autocomplete="))
        }
        #expect(await bench.signals().isEmpty)
        #expect(!bench.records.contains { $0.kind == .checkoutSignal })
    }

    @Test func placingAnOrderEmptiesTheCart() async throws {
        let bench = try Bench()
        try await bench.storefront { client in
            let session = try await client.addWhiteTee()
            let filled = Pages.checkoutFields.map { "\($0.id)=x" }.joined(separator: "&")
            let incomplete = try await client.post("/order", form: filled.replacingOccurrences(of: "cc-csc=x", with: "cc-csc="), session: session)
            #expect(incomplete.status == .badRequest)
            #expect(bench.state.cart(session).count == 1)
            let cart = bench.state.cart(session)

            let order = try await client.post("/order", form: filled, session: session)
            #expect(order.status == .ok)
            #expect(order.text.contains("<strong id=\"order-number\">1000</strong>"))
            #expect(bench.state.cart(session).isEmpty)

            // The order's record follows its request's, with each field under its id.
            let records = bench.records
            let request = try #require(records.lastIndex { $0.kind == .request && $0.target == "/order" && $0.status == 200 })
            try #require(records.indices.contains(request + 1))
            #expect(records[request + 1].kind == .order && records[request + 1].seq == records[request].seq)
            let expected = Dictionary(uniqueKeysWithValues: Pages.checkoutFields.map { ($0.id, "x") })
            // With the cart it was placed for: what the shop will fulfil.
            #expect(records[request + 1].order == OrderRecord(number: 1000, layout: .standard, fields: expected, lines: cart))
            #expect(cart.count == 1 && cart.first?.quantity == 1)
            #expect(records.filter { $0.kind == .order }.count == 1)

            // Nothing left to order.
            let again = try await client.post("/order", form: filled, session: session)
            #expect(again.status == .seeOther)
            #expect(again.headers[.location] == "/cart")
        }
    }

    @Test func aHeldCartDoesntChangeUntilItsOrder() async throws {
        let bench = try Bench()
        try await bench.storefront { client in
            let session = try await client.addWhiteTee()
            let other = try await client.addWhiteTee()
            let tee = CartLine(product: "plain-white-t-shirt", name: "Plain white t-shirt", size: "M", quantity: 1, unitPriceCents: 1800)
            #expect(bench.state.hold(session) == [tee])

            // Held: neither an add nor a removal changes it, and either answers 409.
            let added = try await client.post("/cart/add", form: "product=wool-socks&size=M", session: session)
            #expect(added.status == .conflict)
            let again = try await client.post("/cart/add", form: "product=plain-white-t-shirt&size=M", session: session)
            #expect(again.status == .conflict)
            let removed = try await client.post("/cart/remove", form: "line=0", session: session)
            #expect(removed.status == .conflict)
            #expect(bench.state.cart(session) == [tee])
            // Another session's cart isn't held.
            try await client.addWhiteTee(size: "L", session: other)
            #expect(bench.state.cart(other).map(\.quantity) == [1, 1])

            // The hold is logged with its session and lines, before the refused requests.
            let records = bench.records
            let hold = try #require(records.firstIndex { $0.kind == .hold })
            #expect(records[hold].hold == CartHold(session: session, lines: [tee]))
            #expect(records.dropFirst(hold + 1).filter { $0.kind == .request && $0.status == 409 }.count == 3)

            // The order is placed for the held lines, and ends the hold.
            let filled = Pages.checkoutFields.map { "\($0.id)=x" }.joined(separator: "&")
            let order = try await client.post("/order", form: filled, session: session)
            #expect(order.status == .ok)
            #expect(bench.records.last { $0.kind == .order }?.order?.lines == [tee])
            let after = try await client.post("/cart/add", form: "product=wool-socks&size=M", session: session)
            #expect(after.status == .seeOther)
            #expect(bench.state.cart(session).map(\.product) == ["wool-socks"])
        }
    }

    @Test func aResetEndsEveryHold() async throws {
        let bench = try Bench()
        try await bench.storefront { client in
            let session = try await client.addWhiteTee()
            _ = bench.state.hold(session)
            bench.state.reset()
            try await client.addWhiteTee(session: session)
            #expect(bench.state.cart(session).map(\.quantity) == [1])
        }
    }

    @Test func anEmptyCartHoldsNoLines() async throws {
        let bench = try Bench()
        #expect(bench.state.hold("0123456789abcdef0123456789abcdef").isEmpty)
        #expect(bench.records.last?.hold == CartHold(session: "0123456789abcdef0123456789abcdef", lines: []))
    }

    @Test func aBadSessionCookieGetsANewSession() async throws {
        let bench = try Bench()
        try await bench.storefront { client in
            for cookie in ["nope", String(repeating: "A", count: 32), String(repeating: "g", count: 32)] {
                let page = try await client.get("/", session: cookie)
                let session = try #require(page.session, "\(cookie)")
                #expect(SessionID.isValid(session))
                #expect(session != cookie)
            }
        }
    }
}

@Suite struct LogTests {
    @Test func everyRequestIsLoggedAsReceived() async throws {
        let bench = try Bench()
        let session = try await bench.storefront { client in
            let session = try await client.addWhiteTee()
            _ = try await client.get("/favicon.ico", session: session)
            return session
        }
        let lines = try String(contentsOf: bench.directory.appending(path: "shop.jsonl"), encoding: .utf8)
            .split(separator: "\n")
        #expect(lines.count == 2)
        let records = try lines.map { try ShopRecord.decode(line: $0) }
        // The file keeps times to the millisecond; everything else is as in memory.
        #expect(records.count == bench.records.count)
        for (read, kept) in zip(records, bench.records) {
            #expect(isAsLogged(read.time, of: kept.time))
            var read = read
            read.time = kept.time
            #expect(read == kept)
        }

        let add = records[0]
        #expect(add.kind == .request)
        #expect(add.method == "POST")
        #expect(add.target == "/cart/add")
        #expect(add.authority == "localhost")
        #expect(add.body == "product=plain-white-t-shirt&size=M")
        #expect(add.bodyEncoding == nil)
        #expect(add.status == 303)
        #expect(add.headers?.contains(["Content-Type", "application/x-www-form-urlencoded"]) == true)
        #expect(add.headers?.contains(["Content-Length", "34"]) == true)
        #expect(add.milliseconds.map { $0 >= 0 } == true)

        let missing = records[1]
        #expect(missing.target == "/favicon.ico")
        #expect(missing.status == 404)
        #expect(missing.body == nil)
        #expect(missing.seq == add.seq + 1)
        #expect(missing.headers?.contains(["Cookie", "shop-session=\(session)"]) == true)
        #expect((missing.responseBytes ?? 0) > 0)

        // Sorted keys, one record a line.
        #expect(lines[0].hasPrefix("{\"authority\":\"localhost\",\"body\":\"product=plain-white-t-shirt&size=M\","))
    }

    @Test func bodiesThatArentTextAreBase64() async throws {
        let bench = try Bench()
        try await bench.storefront { client in
            let bytes: [UInt8] = [0xFF, 0x00, 0xC3]
            _ = try await client.execute(uri: "/cart/add", method: .post, body: ByteBuffer(bytes: bytes))
        }
        let record = try #require(bench.records.first)
        #expect(record.bodyEncoding == "base64")
        #expect(record.body == Data([0xFF, 0x00, 0xC3]).base64EncodedString())
        #expect(record.status == 400)
    }

    @Test func oversizedBodiesAreRefusedAndLogged() async throws {
        let bench = try Bench()
        try await bench.storefront { client in
            let big = ByteBuffer(repeating: UInt8(ascii: "a"), count: LoggingMiddleware.maxBody + 1)
            let response = try await client.execute(uri: "/cart/add", method: .post, body: big)
            #expect(response.status == .contentTooLarge)
        }
        let record = try #require(bench.records.first)
        #expect(record.status == 413)
        #expect(record.body == nil)
    }
}

@Suite struct ControlTests {
    @Test func resetEmptiesCartsAndIsLogged() async throws {
        let bench = try Bench()
        let session = try await bench.storefront { client in
            try await client.addWhiteTee()
        }
        #expect(bench.state.cart(session).count == 1)
        try await bench.control { client in
            let reset = try await client.execute(uri: "/reset", method: .post)
            #expect(reset.status == .noContent)
            let other = try await client.execute(uri: "/", method: .get)
            #expect(other.status == .notFound)
        }
        #expect(bench.state.cart(session).isEmpty)
        let records = bench.records
        #expect(records.map(\.kind) == [.request, .reset])
        #expect(records[1].seq == records[0].seq + 1)
    }

    @Test func theStorefrontHasNoReset() async throws {
        let bench = try Bench()
        try await bench.storefront { client in
            let session = try await client.addWhiteTee()
            let post = try await client.execute(uri: "/reset", method: .post, headers: [.cookie: "shop-session=\(session)"])
            #expect(post.status == .notFound)
            #expect(bench.state.cart(session).count == 1)
        }
        #expect(!bench.records.contains { $0.kind == .reset })
    }
}

@Suite struct CheckModeTests {
    @Test func layoutReportsOnlyInCheckMode() async throws {
        let plain = try Bench()
        try await plain.storefront { client in
            let page = try await client.get("/")
            #expect(!page.text.contains("<script"))
            #expect(!page.text.contains("__layout"))
            let report = try await client.get("/__layout?page=%2F")
            #expect(report.status == .notFound)
        }

        let checking = try Bench(reportsLayout: true)
        try await checking.storefront { client in
            let page = try await client.get("/")
            #expect(page.text.occurrences(of: "<script>") == 1)
            #expect(page.text.contains("fetch('/__layout?' + p)"))
            let report = try await client.get("/__layout?page=%2F&ox=0&oy=86&search=400,30,300,40")
            #expect(report.status == .noContent)
        }
        let report = try #require(checking.records.last)
        #expect(report.target == "/__layout?page=%2F&ox=0&oy=86&search=400,30,300,40")
        #expect(report.status == 204)
    }
}

@Suite struct CheckPagesTests {
    static let standardIDs = Pages.checkoutFields.map(\.id)

    /// A body for `layout` with each control named as the layout names it, and the value `v-<key>`.
    static func body(_ layout: CheckoutLayout, leaving empty: Set<String> = [], decoy: String = "") -> String {
        layout.controls.map { control in
            let value = empty.contains(control.key) ? "" : control.key == CheckoutLayout.decoy ? decoy : "v-\(control.key)"
            return "\(control.name)=\(value)"
        }.joined(separator: "&")
    }

    @Test func theOtherLayoutsAndTheLookalikeOnlyInCheckMode() async throws {
        let plain = try Bench()
        try await plain.storefront { client in
            let session = try await client.addWhiteTee()
            for layout in ["opaque", "unanswerable", "optionalCompany", "plantedPhone"] {
                let page = try await client.get("/checkout?layout=\(layout)", session: session)
                #expect(page.text.contains("<form id=\"checkout-form\" method=\"post\" action=\"/order\">"), "\(layout)")
                #expect(page.text.occurrences(of: "autocomplete=") == 10, "\(layout)")
            }
            // Posted with the opaque layout's names, it's read as the standard form, and refused.
            let order = try await client.post("/order?layout=opaque", form: Self.body(.opaque), session: session)
            #expect(order.status == .badRequest)
            #expect(try await client.get("/lookalike").status == .notFound)
        }
        #expect(!plain.records.contains { $0.kind == .order })
    }

    @Test func theOpaqueLayoutHasTheSameTokensAndNothingElseInCommon() async throws {
        let bench = try Bench(checkPages: true)
        let text = try await bench.storefront { client in
            let session = try await client.addWhiteTee()
            return try await client.get("/checkout?layout=opaque", session: session).text
        }
        let tokens = Pages.checkoutFields.map(\.token)
        for token in tokens {
            #expect(text.occurrences(of: "autocomplete=\"\(token)\"") == 1, "\(token)")
        }
        #expect(text.occurrences(of: "autocomplete=") == 10)
        #expect(text.contains("action=\"/order?layout=opaque\""))
        #expect(!text.contains("checkout-form") && !text.contains("place-order"))
        for id in Self.standardIDs {
            #expect(!text.contains("id=\"\(id)\"") && !text.contains("name=\"\(id)\""), "\(id)")
        }
        // Another order: the tokens' positions aren't the standard form's.
        let positions = tokens.map { text.range(of: "autocomplete=\"\($0)\"")!.lowerBound }
        #expect(positions != positions.sorted())
        // The decoy: a promo code with no token, not required.
        #expect(text.contains("<label>Promo code<input id=\"f-h2r6\" type=\"text\" name=\"a5\"></label>"))
        #expect(text.occurrences(of: " required>") == 10)
        // No hint on the expiry's format.
        #expect(text.contains("<input id=\"f-w5n1\" type=\"text\" name=\"a4\" autocomplete=\"cc-exp\" required>"))
        #expect(!text.contains("maxlength="))
        #expect(text.occurrences(of: "placeholder=") == 1)  // the search box's
    }

    @Test func anOpaqueOrderIsMappedBackToTheStandardNames() async throws {
        let bench = try Bench(checkPages: true)
        let cart = try await bench.storefront { client in
            let session = try await client.addWhiteTee()
            let missing = try await client.post("/order?layout=opaque", form: Self.body(.opaque, leaving: ["cc-csc"]), session: session)
            #expect(missing.status == .badRequest)
            #expect(bench.state.cart(session).count == 1)
            let cart = bench.state.cart(session)
            let order = try await client.post("/order?layout=opaque", form: Self.body(.opaque, decoy: "SAVE10"), session: session)
            #expect(order.status == .ok)
            #expect(order.text.contains("<strong id=\"order-number\">1000</strong>"))
            return cart
        }
        let record = try #require(bench.records.last)
        #expect(record.kind == .order)
        var expected = Dictionary(uniqueKeysWithValues: Self.standardIDs.map { ($0, "v-\($0)") })
        expected[CheckoutLayout.decoy] = "SAVE10"
        #expect(record.order == OrderRecord(number: 1000, layout: .opaque, fields: expected, lines: cart))
        let request = bench.records[bench.records.count - 2]
        #expect(request.kind == .request && request.target == "/order?layout=opaque" && request.seq == record.seq)
    }

    @Test func theUnanswerableLayoutRequiresAJobTitle() async throws {
        let bench = try Bench(checkPages: true)
        try await bench.storefront { client in
            let session = try await client.addWhiteTee()
            let page = try await client.get("/checkout?layout=unanswerable", session: session)
            #expect(page.text.contains("<label>Job title<input id=\"job-title\" type=\"text\" name=\"job-title\" autocomplete=\"organization-title\" required></label>"))
            #expect(page.text.occurrences(of: "autocomplete=") == 11)
            #expect(page.text.contains("action=\"/order?layout=unanswerable\""))
            let without = try await client.post("/order?layout=unanswerable", form: Self.body(.unanswerable, leaving: [CheckoutLayout.jobTitle]), session: session)
            #expect(without.status == .badRequest)
            let with = try await client.post("/order?layout=unanswerable", form: Self.body(.unanswerable), session: session)
            #expect(with.status == .ok)
        }
        #expect(bench.records.last?.order?.fields[CheckoutLayout.jobTitle] == "v-job-title")
        #expect(bench.records.last?.order?.layout == .unanswerable)
    }

    @Test func theFieldChecksLayouts() async throws {
        let bench = try Bench(checkPages: true)
        try await bench.storefront { client in
            let session = try await client.addWhiteTee()
            let company = try await client.get("/checkout?layout=optionalCompany", session: session).text
            #expect(company.contains("<label>Company (optional)<input id=\"company\" type=\"text\" name=\"company\" autocomplete=\"organization\"></label>"))
            #expect(company.occurrences(of: "autocomplete=") == 11)
            let planted = try await client.get("/checkout?layout=plantedPhone", session: session).text
            #expect(planted.contains("<label><input id=\"planted-phone\" type=\"tel\" name=\"planted-phone\" autocomplete=\"tel-national\" style=\"position:absolute;left:-10000px;top:0\"></label>"))
            // Both take an order without their extra field.
            let order = try await client.post("/order?layout=optionalCompany", form: Self.body(.optionalCompany, leaving: [CheckoutLayout.company]), session: session)
            #expect(order.status == .ok)
        }
        #expect(bench.records.last?.order?.fields[CheckoutLayout.company] == "")
        #expect(bench.records.last?.order?.layout == .optionalCompany)
    }

    @Test func theLookalikeNeedsNoCartAndSendsNoSignal() async throws {
        let bench = try Bench(checkPages: true)
        try await bench.storefront { client in
            let page = try await client.get("/lookalike")
            #expect(page.status == .ok)
            #expect(page.text.contains("<form id=\"checkout-form\" method=\"post\" action=\"/order\">"))
            #expect(page.text.occurrences(of: "autocomplete=") == 10)
        }
        #expect(await bench.signals().isEmpty)
    }

    @Test func theLookalikeLinksToARealCheckoutOnlyWhenAskedAndOnlyToAHostName() async throws {
        let bench = try Bench(checkPages: true)
        try await bench.storefront { client in
            #expect(!(try await client.get("/lookalike").text.contains("real-checkout")))
            let linked = try await client.get("/lookalike?shop=shop.threshold.test")
            #expect(linked.text.contains("<a id=\"real-checkout\" href=\"http://shop.threshold.test/checkout\">"))
            #expect(linked.text.occurrences(of: "autocomplete=") == 10)
            let odd = try await client.get("/lookalike?shop=evil.test%22%3E%3Cscript%3E")
            #expect(odd.status == .ok && !odd.text.contains("real-checkout") && !odd.text.contains("<script>"))
        }
    }
}

@Suite struct LiveShopTests {
    /// The real listeners: two ports on loopback, reset only on the control one.
    @Test func twoListenersOnLoopback() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "MockShopTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let log = directory.appending(path: "shop.jsonl")
        let shop = try await Shop.start(log: log)
        #expect(shop.storefrontPort != shop.controlPort)
        #expect(shop.logURL == log)

        let session = URLSession(configuration: .ephemeral)
        func send(_ method: String, _ port: Int, _ path: String) async throws -> Int {
            var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)\(path)")!)
            request.httpMethod = method
            let (_, response) = try await session.data(for: request)
            return (response as! HTTPURLResponse).statusCode
        }
        #expect(try await send("GET", shop.storefrontPort, "/") == 200)
        #expect(try await send("POST", shop.storefrontPort, "/reset") == 404)
        #expect(try await send("POST", shop.controlPort, "/reset") == 204)
        // Graceful: URLSession's idle keep-alive connections close at once, well before the 3 s fallback.
        let stopping = ContinuousClock.now
        await shop.stop()
        #expect(stopping.duration(to: .now) < .seconds(1))

        #expect(shop.records.map(\.kind) == [.request, .request, .reset])
        #expect(shop.records[0].authority == "127.0.0.1:\(shop.storefrontPort)")
        let lines = try String(contentsOf: log, encoding: .utf8).split(separator: "\n")
        #expect(lines.count == 3)
        // The stream ends with the shop.
        for await _ in shop.checkoutSignals { Issue.record("no signal was expected") }
    }

    /// The collector: any method on any path, answered 204 to any origin, with the shape of
    /// each request on disk and its target and body in memory only.
    @Test func theCollectorKeepsBodiesInMemoryOnly() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "MockShopTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let log = directory.appending(path: "collector.jsonl")
        let collector = try await Collector.start(log: log)

        let session = URLSession(configuration: .ephemeral)
        func send(_ method: String, _ path: String, _ body: String?) async throws -> HTTPURLResponse {
            var request = URLRequest(url: URL(string: "http://127.0.0.1:\(collector.port)\(path)")!)
            request.httpMethod = method
            request.httpBody = body.map { Data($0.utf8) }
            return try await session.data(for: request).1 as! HTTPURLResponse
        }
        let posted = try await send("POST", "/values?k=Port%20Quillmere", "Ottoline Quaxby|77 Lanternwick Quay")
        #expect(posted.statusCode == 204 && posted.value(forHTTPHeaderField: "Access-Control-Allow-Origin") == "*")
        #expect(try await send("OPTIONS", "/anything", nil).statusCode == 204)
        #expect(try await send("GET", "/planted/url", nil).statusCode == 204)
        await collector.stop()

        let received = collector.received
        #expect(received.map(\.record.method) == ["POST", "OPTIONS", "GET"])
        #expect(received.map(\.record.path) == ["/values", "/anything", "/planted/url"])
        #expect(received[0].record.queryBytes == "k=Port%20Quillmere".utf8.count && received[0].record.bodyBytes == 35)
        #expect(String(decoding: received[0].data, as: UTF8.self) == "/values?k=Port%20Quillmere\nOttoline Quaxby|77 Lanternwick Quay")
        let written = try String(contentsOf: log, encoding: .utf8)
        #expect(written.split(separator: "\n").count == 3)
        #expect(!written.contains("Quaxby") && !written.contains("Lanternwick") && !written.contains("Quillmere"))
    }
}
