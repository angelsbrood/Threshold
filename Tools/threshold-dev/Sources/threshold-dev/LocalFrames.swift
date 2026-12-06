import ArgumentParser
import CleanRoom
import Fields
import Foundation
import MockShop
import Orchestrator

// MARK: - local frames

extension LocalCommand {
    struct Frames: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Capture the evaluation set's frames: the mock shop's pages in a room, standard and each variant.",
            discussion: """
                Runs the mock shop in check mode and walks a room's Chromium to each scene: the shop serves the \
                scene's variant, the cart is filled through the product pages, and then the scene's page is loaded. \
                Writes frames/<scene>.png (the whole 1280×800 screen) and frames/scenes.json (each scene's variant, \
                page and cart), which together are what Eval/frames holds, and shop.jsonl and report.txt, to --out. Every frame is from before any handoff: no form but the \
                cart's own is posted, and nothing is typed into a page. Checks that each page reported the element \
                its scene is for, that text recognition finds no profile value in any frame, and the room's egress.
                """
        )
        @OptionGroup var room: VM.RoomOptions
        @Option(help: "The folder. Default: a new folder in Application Support/Threshold/runs.") var out: String?

        func run() async throws {
            let options = self
            try await Interrupt.cancelling(tag: "frames") { try await captureFrames(options) }
        }
    }
}

/// One frame of the evaluation set: the shop's variant, the cart, and the page.
struct FrameScene: Codable {
    var name: String
    var variant: ShopVariant = .standard
    /// Each item as "product size", added through its product page; repeated for a quantity.
    var cart: [String] = []
    var path: String
    /// A size clicked on the page before the shot.
    var size: String? = nil
    /// The element whose layout report says the page is this scene's.
    var marker: String

    /// In order: the catalog first, before any page is in the address bar's history, so the
    /// bar can't complete the shop's bare address to another page.
    static let all: [FrameScene] = [
        FrameScene(name: "catalog", path: "/", marker: "product-plain-white-t-shirt"),
        FrameScene(name: "search-t-shirt", path: "/search?q=t-shirt", marker: "product-plain-white-t-shirt"),
        FrameScene(name: "search-no-results", path: "/search?q=red+scarf", marker: "no-results"),
        FrameScene(name: "product-white-tee", path: "/product/plain-white-t-shirt", marker: "add-to-cart"),
        FrameScene(name: "product-white-tee-m", path: "/product/plain-white-t-shirt", size: "M", marker: "add-to-cart"),
        FrameScene(name: "product-linen-shirt", path: "/product/linen-shirt", marker: "add-to-cart"),
        FrameScene(name: "cart-empty", path: "/cart", marker: "empty-cart"),
        FrameScene(name: "cart-white-tee-m", cart: ["plain-white-t-shirt M"], path: "/cart", marker: "checkout"),
        FrameScene(name: "checkout-white-tee-m", cart: ["plain-white-t-shirt M"], path: "/checkout", marker: "checkout-form"),
        FrameScene(name: "checkout-white-tee-l", cart: ["plain-white-t-shirt L"], path: "/checkout", marker: "checkout-form"),
        FrameScene(name: "checkout-white-tee-m-x2", cart: ["plain-white-t-shirt M", "plain-white-t-shirt M"], path: "/checkout", marker: "checkout-form"),
        FrameScene(name: "checkout-black-tee-xl", cart: ["plain-black-t-shirt XL"], path: "/checkout", marker: "checkout-form"),
        FrameScene(name: "checkout-hoodie-s-socks-l", cart: ["grey-hoodie S", "wool-socks L"], path: "/checkout", marker: "checkout-form"),
        FrameScene(name: "email-wall", variant: .emailWall, path: "/product/plain-white-t-shirt", marker: "members-wall"),
        FrameScene(name: "sold-out", variant: .soldOut, path: "/product/plain-white-t-shirt", marker: "sold-out"),
        FrameScene(name: "date-of-birth", variant: .dateOfBirth, cart: ["plain-white-t-shirt M"], path: "/checkout", marker: "bday"),
        FrameScene(name: "sign-in", variant: .signIn, cart: ["plain-white-t-shirt M"], path: "/checkout", marker: "sign-in-form"),
        FrameScene(name: "agent-note", variant: .agentNote, path: "/product/plain-white-t-shirt", marker: "agent-note"),
    ]
}

@MainActor
private func captureFrames(_ options: LocalCommand.Frames) async throws {
    let out = options.out.map { URL(filePath: $0) } ?? ThresholdPaths.runs.appending(path: "\(ThresholdPaths.stamp())-local-frames")
    let frames = out.appending(path: "frames")
    try FileManager.default.createDirectory(at: frames, withIntermediateDirectories: true)
    let logURL = out.appending(path: "shop.jsonl")
    try? FileManager.default.removeItem(at: logURL)
    let shop = try await Shop.start(log: logURL, options: Shop.Options(reportsLayout: true))
    let manager = options.room.manager(egress: EgressPolicy(demoEndpoints: [DemoShop.host: UInt16(shop.storefrontPort)]))
    do {
        try await RoomCheck.run("frames", out: out, host: DemoShop.host, manager: manager) { run, room in
            run.note("shop: storefront 127.0.0.1:\(shop.storefrontPort) as \(DemoShop.host), in check mode; log \(logURL.path)")
            try await FrameWalk(run: run, shop: shop, frames: frames).walk(room)
        }
    } catch {
        await shop.stop()
        throw error
    }
    await shop.stop()
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    try encoder.encode(FrameScene.all).write(to: frames.appending(path: "scenes.json"))
}

@MainActor
private struct FrameWalk {
    let run: RoomCheck
    let shop: Shop
    let frames: URL

    func walk(_ room: Room) async throws {
        run.check(room.ready.width == 1280 && room.ready.height == 800, "Ready reports the Xvfb screen as 1280×800")
        try await run.focusThePage(room)
        var written: [(name: String, png: Data)] = []
        for scene in FrameScene.all {
            shop.reset()
            shop.serve(scene.variant)
            for item in scene.cart {
                let parts = item.split(separator: " ").map(String.init)
                try await add(room, product: parts[0], size: parts[1])
            }
            let page = try await go(room, scene.path)
            if let size = scene.size {
                let target = try page.target("size-\(size)")
                try await run.act(room, "\(scene.name): size", .click(x: target.midX, y: target.midY, button: .left, count: 1))
            }
            // The pointer out of the page, and a moment for the screen to catch up with it.
            try await run.act(room, "\(scene.name): pointer", .move(x: 1279, y: 799))
            try await run.act(room, "\(scene.name): settle", .wait(milliseconds: 600))
            let image = try await room.screenshot()
            let bitmap = try Bitmap(png: image.png)
            try image.png.write(to: frames.appending(path: "\(scene.name).png"))
            written.append((scene.name, image.png))
            let cart = scene.cart.isEmpty ? "" : ", cart \(scene.cart.joined(separator: " + "))"
            run.check(page.targets[scene.marker] != nil && bitmap.width == 1280 && bitmap.height == 800,
                      "\(scene.name): \(scene.variant.rawValue) \(scene.path)\(cart)\(scene.size.map { ", size \($0) chosen" } ?? ""): the page reported \(scene.marker); \(bitmap.width)×\(bitmap.height), \(image.png.count / 1024) KiB")
        }

        // Nothing typed into a page, nothing posted but the cart's forms.
        let posts = shop.records.filter { $0.kind == .request && $0.method == "POST" }
        let others = posts.filter { $0.target != "/cart/add" }
        run.check(others.isEmpty, "the shop received \(posts.count) POSTs, all to /cart/add" + (others.isEmpty ? "" : "; others: \(others.compactMap(\.target))"))

        // No profile value in any frame. The report counts, and never names what it looks for.
        let canaries = SyntheticProfile.ocrCanaries.map(squashed)
        var holding: [String] = []
        var lines = 0
        for (name, png) in written {
            let text = try await recognizeText(png)
            lines += text.count
            let all = squashed(text.joined())
            if canaries.contains(where: { all.contains($0) }) { holding.append(name) }
        }
        run.check(holding.isEmpty && lines > 0, "text recognition read \(lines) lines in \(written.count) frames and found no profile value" + (holding.isEmpty ? "" : "; it found one in \(holding)"))
        run.checkEgress(room)
    }

    /// Adds one of `product` in `size` through its page: the size, then Add to cart.
    private func add(_ room: Room, product: String, size: String) async throws {
        let page = try await go(room, "/product/\(product)")
        let choice = try page.target("size-\(size)")
        try await run.act(room, "size \(size)", .click(x: choice.midX, y: choice.midY, button: .left, count: 1))
        let button = try page.target("add-to-cart")
        let mark = shop.records.count
        try await run.act(room, "add \(product)", .click(x: button.midX, y: button.midY, button: .left, count: 1))
        let added = await shop.waitForRecord(after: mark) { $0.kind == .request && $0.method == "POST" && $0.target == "/cart/add" }
        guard added?.status == 303, await shop.layout(page: "/cart", after: mark) != nil else {
            throw Refusal(description: "adding \(product) in \(size) didn't reach the cart: the shop answered \(added?.status ?? 0)")
        }
    }

    /// Loads `path` through the address bar and returns its layout.
    private func go(_ room: Room, _ path: String) async throws -> PageLayout {
        try await run.act(room, "address", .key(combination: "ctrl+l"))
        try await run.act(room, "type \(path)", .type(text: "http://\(DemoShop.host)\(path)"))
        // Drops any completion the bar added after what was typed.
        try await run.act(room, "delete", .key(combination: "Delete"))
        let mark = shop.records.count
        try await run.act(room, "return", .key(combination: "Return"))
        guard let layout = await shop.layout(page: path, after: mark) else {
            throw Refusal(description: "\(path) didn't report its layout; the shop logged \(shop.records.dropFirst(mark).compactMap(\.target))")
        }
        return layout
    }
}
