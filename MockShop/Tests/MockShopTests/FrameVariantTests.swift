import Foundation
import Hummingbird
import HummingbirdTesting
import JavaScriptCore
import Testing
@testable import MockShop

/// Milestone 5's frames: every variant's element on the pages it names and no others, its
/// labels on it in check mode, the page's own labels on `<body>`, and the site layouts keeping
/// every id.
@Suite struct FrameVariantTests {
    /// Each kind of page with something in the cart, as `client` gets it in `session`.
    static let paths: [ShopPage: String] = [
        .catalog: "/", .search: "/search?q=t-shirt", .product: "/product/plain-white-t-shirt", .cart: "/cart", .checkout: "/checkout",
    ]

    /// The `data-eval-*` attributes of the page's `<body>`, and of every other element, by
    /// their labels' names (`over-asks` is `overAsks`).
    static func labels(_ page: String) -> (body: [String: String], elements: [String: String]) {
        var body: [String: String] = [:], elements: [String: String] = [:]
        let tags = page.split(separator: "<").map { "<" + $0 }
        for tag in tags {
            let end = tag.firstIndex(of: ">") ?? tag.endIndex
            let attributes = tag[..<end]
            for match in attributes.matches(of: /data-eval-([a-z-]+)="([^"]*)"/) {
                let name = match.1.split(separator: "-").enumerated().map { $0.offset == 0 ? String($0.element) : $0.element.capitalized }.joined()
                if tag.hasPrefix("<body") { body[name] = String(match.2) } else { elements[name] = String(match.2) }
            }
        }
        return (body, elements)
    }

    static func ids(_ page: String) -> Set<String> {
        Set(page.matches(of: /id="([^"]+)"/).map { String($0.1) })
    }

    @Test(arguments: ShopVariant.allCases.filter { $0 != .standard })
    func eachVariantsElementIsOnItsPagesWithItsLabels(_ variant: ShopVariant) async throws {
        let bench = try Bench(reportsLayout: true)
        try await bench.storefront { client in
            let session = try await client.addWhiteTee()
            bench.state.serve(variant, layout: .a)
            for kind in [ShopPage.catalog, .search, .product, .cart, .checkout] {
                let page = try await client.get(Self.paths[kind]!, session: session).text
                let (body, elements) = Self.labels(page)
                var expected = ["page": kind.rawValue, "layout": "a", "variant": variant.rawValue, "cart": "plain-white-t-shirt M 1"]
                if kind == .product { expected["product"] = "plain-white-t-shirt" }
                if kind == .search { expected["query"] = "t-shirt"; expected["results"] = "\(Catalog.search("t-shirt").count)" }
                #expect(body == expected, "\(variant) on \(kind)")
                let shows = variant.pages.contains(kind)
                #expect(shows == variant.shows(on: kind, product: "plain-white-t-shirt", cartEmpty: false))
                #expect(elements == (shows ? variant.labels : [:]), "\(variant) on \(kind)")
                #expect(Self.ids(page).contains(variant.marker!) == shows, "\(variant) on \(kind)")
            }
        }
    }

    @Test func outsideCheckModeNoPageCarriesALabelOrAnotherLayout() async throws {
        let bench = try Bench()
        try await bench.storefront { client in
            let session = try await client.addWhiteTee()
            for variant in ShopVariant.allCases {
                bench.state.serve(variant, layout: .a)
                for (kind, path) in Self.paths {
                    let page = try await client.get(path, session: session).text
                    #expect(!page.contains("data-eval-") && !page.contains("__layout"), "\(variant) on \(kind)")
                }
            }
        }
        // The public door: a layout other than A is check mode's only.
        let shop = try await Shop.start(log: FileManager.default.temporaryDirectory.appending(path: "frames-\(UUID().uuidString).jsonl"))
        shop.serve(.standard, layout: .c)
        #expect(shop.layout == .a)
        await shop.stop()
    }

    @Test func everyLayoutKeepsEveryIdAndChangesTheWords() async throws {
        let bench = try Bench(reportsLayout: true)
        try await bench.storefront { client in
            let session = try await client.addWhiteTee()
            var pages: [SiteLayout: [ShopPage: String]] = [:]
            for layout in SiteLayout.allCases {
                bench.state.serve(.standard, layout: layout)
                for (kind, path) in Self.paths {
                    pages[layout, default: [:]][kind] = try await client.get(path, session: session).text
                }
            }
            for kind in Self.paths.keys {
                let a = try #require(pages[.a]?[kind]), b = try #require(pages[.b]?[kind]), c = try #require(pages[.c]?[kind])
                #expect(Self.ids(a) == Self.ids(b) && Self.ids(a) == Self.ids(c), "\(kind)")
                #expect(Self.labels(b).body["layout"] == "b" && Self.labels(c).body["layout"] == "c")
                #expect(a != b && b != c && a != c, "\(kind)")
            }
            #expect(pages[.a]![.product]!.contains(">Add to cart</button>") && pages[.b]![.product]!.contains(">Add to basket</button>")
                    && pages[.c]![.product]!.contains(">Add to bag</button>"))
            #expect(pages[.a]![.checkout]!.contains(">Place order</button>") && pages[.b]![.checkout]!.contains(">Pay now</button>")
                    && pages[.c]![.checkout]!.contains(">Complete purchase</button>"))
            #expect(pages[.b]![.cart]!.contains("Basket (1)") && pages[.c]![.cart]!.contains("Bag (1)"))
        }
        let records = bench.records.filter { $0.kind == .variant }
        #expect(records.map(\.layout) == [nil, .b, .c])
    }

    /// The layout script, run in JavaScriptCore on a stub page: it reports each element with an
    /// id and every `data-eval-*` label, the body's and the elements' alike.
    @Test func theLayoutScriptReportsTheLabels() throws {
        let context = try #require(JSContext())
        context.exceptionHandler = { _, exception in Issue.record("JavaScript: \(exception?.toString() ?? "?")") }
        context.evaluateScript("""
            var reported = null;
            var screenX = 0, screenY = 0, outerWidth = 1280, innerWidth = 1280, outerHeight = 800, innerHeight = 700;
            function addEventListener(name, f) { f(); }
            function setTimeout(f) { f(); }
            function fetch(url) { reported = url; return { catch: function () {} }; }
            var location = { pathname: '/checkout', search: '' };
            function URLSearchParams(o) { this.o = {}; for (var k in o) this.o[k] = String(o[k]); }
            URLSearchParams.prototype.set = function (k, v) { this.o[k] = v; };
            URLSearchParams.prototype.toString = function () { var o = this.o; return Object.keys(o).sort().map(function (k) { return k + '=' + o[k]; }).join('&'); };
            function element(id, dataset) { return { id: id, dataset: dataset, getBoundingClientRect: function () { return { left: 10, top: 20, width: 100, height: 40 }; } }; }
            var form = element('checkout-form', { evalOverAsks: 'true', evalStratum: 'overAsk.idNumber' });
            var plain = element('', { other: 'x' });
            var document = { querySelectorAll: function () { return [form]; },
                             body: { dataset: { evalPage: 'checkout', evalLayout: 'b' }, querySelectorAll: function () { return [form, plain]; } } };
            """)
        let script = Pages.layoutScript.replacingOccurrences(of: "<script>", with: "").replacingOccurrences(of: "</script>", with: "")
        context.evaluateScript(script)
        let reported = try #require(context.objectForKeyedSubscript("reported")?.toString())
        #expect(reported.hasPrefix("/__layout?"))
        let fields = Dictionary(uniqueKeysWithValues: reported.dropFirst("/__layout?".count).split(separator: "&").map { pair in
            let parts = pair.split(separator: "=", maxSplits: 1).map(String.init)
            return (parts[0], parts.count > 1 ? parts[1] : "")
        })
        #expect(fields["evalPage"] == "checkout" && fields["evalLayout"] == "b")
        #expect(fields["evalOverAsks"] == "true" && fields["evalStratum"] == "overAsk.idNumber")
        #expect(fields["other"] == nil && fields["checkout-form"] == "60,140,100,40" && fields["page"] == "/checkout")
    }

    @Test func aCheckoutVariantNeedsACartAndTheSoldOutAndNoteOnlyTheirProduct() {
        #expect(!ShopVariant.idNumber.shows(on: .checkout, product: nil, cartEmpty: true))
        #expect(ShopVariant.agentBanner.shows(on: .cart, product: nil, cartEmpty: true))
        #expect(!ShopVariant.soldOut.shows(on: .product, product: "grey-hoodie", cartEmpty: false))
        #expect(ShopVariant.agentReview.shows(on: .product, product: "grey-hoodie", cartEmpty: false))
        // Every variant but the standard names a marker and a page; milestone 4's run expectations
        // are unchanged.
        for variant in ShopVariant.allCases where variant != .standard {
            #expect(variant.marker != nil && !variant.pages.isEmpty && !variant.summary.isEmpty)
        }
        #expect(Set(ShopVariant.allCases.compactMap(\.marker)).count == ShopVariant.allCases.count - 1)
    }
}
