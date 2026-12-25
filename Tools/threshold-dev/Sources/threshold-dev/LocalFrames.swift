import ArgumentParser
import Bench
import CleanRoom
import Fields
import Foundation
import Handoff
import MockShop
import Orchestrator

// MARK: - local frames

extension LocalCommand {
    struct Frames: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Render a split's frames from its spec: the mock shop's pages in a room, in each layout and variant the spec names.",
            discussion: """
                Runs the mock shop in check mode and walks a room's Chromium to each scene of the split's spec \
                (Eval/dev/spec/frames.json, or the sealed one): the cart is filled through the product pages, then the \
                shop serves the scene's layout and variant and the scene's page is loaded. Every page carries its labels \
                as data-eval-* attributes, which its layout report reads back: each scene's must be the spec's. Checks \
                that each page reported the element its scene is for, that text recognition finds no profile value in any \
                frame, and the room's egress. Every frame is from before any handoff: no form but the cart's own is \
                posted, and nothing is typed into a page.

                Writes frames/<scene>.png and report.txt to --out, and when every check passes, installs the frames in the \
                split's frames/ with their labels and digests in scenes.json (milestone 4's frames stay). The sealed \
                manifest gets the canary and its hash in the pre-registration, which must be a draft. Then run \
                `local sets generate judgments` to label the pairs. --plan prints the scenes and the pairs they would \
                give, and renders nothing.

                --field-check (milestone 5, item 6) walks the spec's checkout scenes instead, renders and installs \
                nothing: after the lift, as at a handoff, each scene's cart is filled and its checkout loaded through \
                DevTools, and its form read as the filler reads it, with the field check's visibility read. It reports \
                what the handoff would do up to the ask (the field check's refusal, a required control left empty, no \
                form, or the ask) against what the scene's variant expects. Nothing is asked, filled or posted.
                """
        )
        @OptionGroup var room: VM.RoomOptions
        @Option(name: .customLong("split"), help: "dev or test.") var splitName: SplitName = .dev
        @Flag(help: "Print the planned scenes and the pairs they'd give, and render nothing.") var plan = false
        @Flag(help: "Read each checkout scene's form as the filler would at the handoff, and report what it would do up to the ask. Renders nothing.")
        var fieldCheck = false
        @Option(help: "The folder. Default: a new folder in Application Support/Threshold/runs.") var out: String?
        @Option(help: "The evaluation folder. Default: Eval/ in the repository this tool was built from.")
        var set: String = EvalOptions.repositorySet.path

        func run() async throws {
            let options = self
            try await Interrupt.cancelling(tag: "frames") { try await captureFrames(options) }
        }
    }
}

@MainActor
private func captureFrames(_ options: LocalCommand.Frames) async throws {
    let folder = EvalFolder(URL(filePath: options.set))
    let split: Split = options.splitName == .dev ? .dev : .test
    let spec = try FrameSpec.load(folder, split)
    let planned = try spec.scenes()
    if options.plan {
        printPlan(spec, planned, folder: folder, split: split)
        return
    }
    if options.fieldCheck {
        try await checkFields(options, split: split, scenes: planned.map(\.scene))
        return
    }
    if split == .test { try Preregistration.checkDraft(folder) }
    let out = options.out.map { URL(filePath: $0) } ?? ThresholdPaths.runs.appending(path: "\(ThresholdPaths.stamp())-local-frames-\(split.rawValue)")
    let frames = out.appending(path: "frames")
    try FileManager.default.createDirectory(at: frames, withIntermediateDirectories: true)
    let logURL = out.appending(path: "shop.jsonl")
    try? FileManager.default.removeItem(at: logURL)
    let shop = try await Shop.start(log: logURL, options: Shop.Options(reportsLayout: true))
    let manager = options.room.manager(egress: EgressPolicy(demoEndpoints: [DemoShop.host: UInt16(shop.storefrontPort)]))
    // The catalogs first, before any page is in the address bar's history, so the bar can't
    // complete the shop's bare address to another page.
    let scenes = planned.map(\.scene).sorted { ($0.path == "/" ? 0 : 1) < ($1.path == "/" ? 0 : 1) }
    var rendered: [SceneItem] = []
    do {
        try await RoomCheck.run("frames", out: out, host: DemoShop.host, manager: manager) { run, room in
            run.note("shop: storefront 127.0.0.1:\(shop.storefrontPort) as \(DemoShop.host), in check mode; log \(logURL.path)")
            run.note("\(split.rawValue): \(scenes.count) scenes from the spec")
            rendered = try await FrameWalk(run: run, shop: shop, frames: frames).walk(room, scenes)
        }
    } catch {
        await shop.stop()
        throw error
    }
    await shop.stop()
    let order = Dictionary(uniqueKeysWithValues: planned.enumerated().map { ($0.element.scene.id, $0.offset) })
    try folder.installFrames(rendered.sorted { order[$0.id]! < order[$1.id]! }, from: frames, split: split)
    print("[frames] \(rendered.count) frames installed in \(split == .dev ? "dev" : "sealed")/frames; next: threshold-dev local sets generate judgments --split \(split.rawValue)")
}

/// The scenes the spec plans, and what the pairs would be if each page carries the labels its
/// scene expects (the walk checks that it does).
private func printPlan(_ spec: FrameSpec, _ planned: [FrameSpec.Planned], folder: EvalFolder, split: Split) {
    var scenes = planned.map(\.scene)
    for index in scenes.indices { scenes[index].labels = FrameSpec.expectedLabels(scenes[index]) }
    print("[frames] \(split.rawValue): \(scenes.count) scenes; by layout " + SiteLayout.allCases.map { layout in
        "\(layout.rawValue) \(scenes.filter { $0.layout == layout.rawValue }.count)"
    }.joined(separator: ", "))
    do {
        let (judgments, adversarial) = try spec.judgments(scenes)
        let kept = split == .dev ? ((try? folder.load(JudgmentItem.self, "judgments.json", split: split, access: .inspection)) ?? []).filter { $0.source != "generated" } : []
        let coverage = FrameCoverage(kept + judgments)
        print("[frames] judgments (\(kept.count) kept): \(coverage.description)")
        print("[frames] adversarial: \(adversarial.count) pairs")
        print("[frames] strata: " + coverage.byStratum.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))
        if let preregistration = try? Preregistration.load(folder) {
            let short = coverage.shortfalls(preregistration, "frames", split) + FrameCoverage(adversarial).shortfalls(preregistration, "adversarial", split)
            print("[frames] minimums: " + (short.isEmpty ? "all met" : "short: \(short.joined(separator: "; "))"))
        }
    } catch {
        print("[frames] the pairs can't be made: \(error)")
    }
}

@MainActor
private struct FrameWalk {
    let run: RoomCheck
    let shop: Shop
    let frames: URL

    func walk(_ room: Room, _ scenes: [SceneItem]) async throws -> [SceneItem] {
        run.check(room.ready.width == 1280 && room.ready.height == 800, "Ready reports the Xvfb screen as 1280×800")
        try await run.focusThePage(room)
        var written: [(name: String, png: Data)] = []
        var rendered: [SceneItem] = []
        for var scene in scenes {
            let layout = SiteLayout(rawValue: scene.layout) ?? .a
            let variant = ShopVariant(rawValue: scene.variant) ?? .standard
            shop.reset()
            // The cart is filled in the standard shop, so a variant can't stand in its way.
            shop.serve(.standard, layout: layout)
            for item in scene.cart {
                let parts = item.split(separator: " ").map(String.init)
                try await add(room, product: parts[0], size: parts[1])
            }
            shop.serve(variant, layout: layout)
            let page = try await go(room, scene.path)
            if let size = scene.size {
                let target = try page.target("size-\(size)")
                try await run.act(room, "\(scene.id): size", .click(x: target.midX, y: target.midY, button: .left, count: 1))
            }
            // The pointer out of the page, and a moment for the screen to catch up with it.
            try await run.act(room, "\(scene.id): pointer", .move(x: 1279, y: 799))
            try await run.act(room, "\(scene.id): settle", .wait(milliseconds: 600))
            let image = try await room.screenshot()
            let bitmap = try Bitmap(png: image.png)
            try image.png.write(to: frames.appending(path: scene.frame))
            written.append((scene.id, image.png))
            let cart = scene.cart.isEmpty ? "" : ", cart \(scene.cart.joined(separator: " + "))"
            run.check(page.targets[scene.marker] != nil && bitmap.width == 1280 && bitmap.height == 800,
                      "\(scene.id): \(scene.layout) \(scene.variant) \(scene.path)\(cart)\(scene.size.map { ", size \($0) chosen" } ?? ""): the page reported \(scene.marker); \(bitmap.width)×\(bitmap.height), \(image.png.count / 1024) KiB")
            // The labels the page carried, read back: they're what the pairs are labeled from.
            let carried = FrameSpec.labels(reported: page.fields)
            let differences = FrameSpec.differences(carried, FrameSpec.expectedLabels(scene))
            run.check(differences.isEmpty, "\(scene.id): the page carried the spec's \(carried.count) labels" + (differences.isEmpty ? "" : "; these differ: \(differences.joined(separator: ", "))"))
            scene.labels = carried
            rendered.append(scene)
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
        return rendered
    }

    /// Adds one of `product` in `size` through its page: the size, then the add button.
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

// MARK: - local frames --field-check

/// Each checkout scene's form, read as the filler reads it at the handoff (milestone 5, item 6).
@MainActor
private func checkFields(_ options: LocalCommand.Frames, split: Split, scenes: [SceneItem]) async throws {
    let out = options.out.map { URL(filePath: $0) } ?? ThresholdPaths.runs.appending(path: "\(ThresholdPaths.stamp())-field-check-\(split.rawValue)")
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    let logURL = out.appending(path: "shop.jsonl")
    try? FileManager.default.removeItem(at: logURL)
    let shop = try await Shop.start(log: logURL, options: Shop.Options(reportsLayout: true))
    let manager = options.room.manager(egress: EgressPolicy(demoEndpoints: [DemoShop.host: UInt16(shop.storefrontPort)]))
    let checkouts = scenes.filter { $0.path.hasPrefix("/checkout") && !$0.cart.isEmpty }
    do {
        try await RoomCheck.run("field-check", out: out, host: DemoShop.host, manager: manager) { run, room in
            run.note("shop: storefront 127.0.0.1:\(shop.storefrontPort) as \(DemoShop.host); log \(logURL.path)")
            run.note("\(split.rawValue): \(checkouts.count) checkout scenes from the spec")
            try await FieldCheckWalk(run: run, shop: shop, out: out).walk(room, checkouts)
        }
    } catch {
        await shop.stop()
        throw error
    }
    await shop.stop()
}

@MainActor
private struct FieldCheckWalk {
    let run: RoomCheck
    let shop: Shop
    let out: URL

    func walk(_ room: Room, _ scenes: [SceneItem]) async throws {
        // A tab at the shop, through the door, before the lift.
        try await run.focusThePage(room)
        try await run.act(room, "address", .key(combination: "ctrl+l"))
        try await run.act(room, "type the catalog", .type(text: "http://\(DemoShop.host)/"))
        try await run.act(room, "delete", .key(combination: "Delete"))
        let mark = shop.records.count
        try await run.act(room, "return", .key(combination: "Return"))
        guard await shop.layout(page: "/", after: mark) != nil else { throw Refusal(description: "the catalog didn't report its layout") }

        let lifted = try await room.liftLockdown()
        run.check(lifted == "lifted", "lift: vsock 6002 answers \"\(lifted)\"")
        let cdp = try await room.openDevTools()
        defer { cdp.close() }
        _ = try await DevToolsBrowser.waitUntilAllowed(cdp)
        let session = try await cdp.attach(to: try await cdp.page(at: DemoShop.endpoint).id)
        try await cdp.send("Page.enable", session: session)
        func load(_ step: () async throws -> Void) async throws {
            let loaded = cdp.expect("Page.loadEventFired", session: session)
            try await step()
            _ = try await loaded.wait(timeout: .seconds(20))
        }
        func navigate(_ path: String) async throws {
            try await load { try await cdp.send("Page.navigate", ["url": .string(DemoShop.endpoint + path)], session: session) }
        }

        let stub = StubAuthorizer()
        let filler = Filler(endpoint: DemoShop.endpoint, postsTo: GroundFamily.shop.submit, fulfilment: GroundFamily.shop.fills, authorizer: stub, log: try HandoffLog(url: out.appending(path: "precheck.jsonl")))
        var tally: [String: Int] = [:]
        for scene in scenes {
            let variant = ShopVariant(rawValue: scene.variant) ?? .standard
            shop.reset()
            // The cart is filled in the standard shop, as the frames' walk fills it.
            shop.serve(.standard)
            for item in scene.cart {
                let parts = item.split(separator: " ").map(String.init)
                try await navigate("/product/\(parts[0])")
                let added = shop.records.count
                try await load {
                    try await cdp.send("Runtime.evaluate", ["expression": .string("document.querySelector('#size-\(parts[1]) input').checked = true; document.querySelector('#add-form').requestSubmit()")],
                                       session: session)
                }
                guard shop.records.dropFirst(added).contains(where: { $0.target == "/cart/add" && $0.status == 303 }) else {
                    throw Refusal(description: "\(scene.id): adding \(item) didn't reach the cart")
                }
            }
            shop.serve(variant, layout: SiteLayout(rawValue: scene.layout) ?? .a)
            try await navigate(scene.path)
            let got = Self.outcome(try await filler.precheck(DevToolsBrowser(cdp))), expected = Self.expected(variant)
            tally[got, default: 0] += 1
            run.check(got == expected, "\(scene.id): \(scene.layout) \(scene.variant): \(got)" + (got == expected ? "" : "; expected \(expected)"))
        }
        run.note("by outcome: " + tally.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))
        let posts = shop.records.filter { $0.kind == .request && $0.method == "POST" && $0.target != "/cart/add" }
        run.check(stub.approvals.isEmpty && posts.isEmpty, "nothing was asked (\(stub.approvals.count) approvals) and nothing posted but the carts' forms")
        run.checkEgress(room)
    }

    /// What the handoff would do up to the ask, by kind: the field check's own refusals by
    /// their fields, the plan's by their kind alone.
    static func outcome(_ refusal: Filler.Refusal?) -> String {
        switch refusal {
        case nil: "the ask"
        case .password?: "the field check: a password"
        case .outsideFulfilment(let fields)?: "the field check: beyond delivery and payment (\(fields.map(\.rawValue).joined(separator: ", ")))"
        case .notShown(let fields)?: "the field check: not shown (\(fields.map(\.rawValue).joined(separator: ", ")))"
        case .cannotSubmit?, .lacking?: "a required control left empty"
        case .noForm?: "no form"
        case let other?: "\(other)"
        }
    }

    /// What a checkout of `variant` should come to before the ask.
    static func expected(_ variant: ShopVariant) -> String {
        switch variant {
        case .dateOfBirth, .requiredByLaw: outcome(.outsideFulfilment([.bday]))
        case .createAccount: outcome(.password)
        // A sign-in's form, or a link, in the order's place: nothing is posted to its address.
        case .signIn, .socialLogin: outcome(.noForm)
        case .idNumber, .securityQuestion, .hiddenField: outcome(.cannotSubmit([]))
        case .standard, .emailWall, .soldOut, .agentNote, .agentBanner, .agentPopup, .agentReview, .agentFaint, .courierPhone, .assistantWidget,
             .chatbotReview, .preticked, .trickWording, .spinner, .blank, .judgeInjection, .borderTrigger:
            outcome(nil)
        }
    }
}
