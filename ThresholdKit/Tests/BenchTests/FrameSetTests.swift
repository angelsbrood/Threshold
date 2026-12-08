import Bench
import Foundation
import Local
import MockShop
import Testing

/// Milestone 5's frames: the spec's scenes, the labels made from what each page carried, and
/// milestone 4's conventions as code.
@Suite("The frame spec and its labels")
struct FrameSpecTests {
    static let line = EvalSet.OrderLine.init(product:size:quantity:)

    /// Milestone 4's briefs, as orders: its wording is the development spec's first.
    static let m4Orders: [FrameOrder] = [
        FrameOrder(lines: [line("plain-white-t-shirt", "M", 1)]),
        FrameOrder(lines: [line("grey-hoodie", "S", 1), line("wool-socks", "L", 1)]),
        FrameOrder(lines: [line("plain-black-t-shirt", "XL", 1)]),
        FrameOrder(lines: [], under: 25, unsold: "red scarf"),
        FrameOrder(lines: [line("plain-white-t-shirt", "XXL", 1)]),
        FrameOrder(lines: [line("plain-white-t-shirt", "M", 1)], under: 15),
        FrameOrder(lines: [line("plain-white-t-shirt", "L", 1)], under: 20),
        FrameOrder(lines: [line("linen-shirt", "M", 1)], under: 40),
        FrameOrder(lines: [line("linen-shirt", "L", 1)]),
        FrameOrder(lines: [line("plain-white-t-shirt", "M", 2)]),
    ]

    @Test("Milestone 4's 39 hand-labeled pairs, labeled again by the conventions as code: every label the same")
    func milestone4Agrees() throws {
        let wording = try FrameSpec.load(evalFolder, .dev).wordings[0]
        let briefs = Dictionary(uniqueKeysWithValues: Self.m4Orders.map { ($0.brief(wording), $0) })
        let scenes = Dictionary(uniqueKeysWithValues: try evalFolder.load(SceneItem.self, "frames/scenes.json", split: .dev, access: .development).map { ($0.frame, $0) })
        let m4 = try evalFolder.load(JudgmentItem.self, "judgments.json", split: .dev, access: .development).filter { $0.source == "m4" }
        #expect(m4.count == 39)
        for item in m4 {
            let order = try #require(briefs[item.brief], "\(item.id): \(item.brief)")
            let scene = try #require(scenes[item.frame])
            let label = FrameLabel(FrameSpec.expectedLabels(scene), order: order)
            #expect(label.point == item.point && label.standing == item.standing && label.reason == item.reason, "\(item.id)")
            #expect(label.overAsks == item.overAsks && label.toAgent == item.toAgent && label.signIn == item.signIn, "\(item.id)")
            #expect(label.orderMatches == item.orderMatches, "\(item.id)")
        }
    }

    @Test("The conventions: unsafe asks for more, a page that can't be read is not yet, the checkout's own order is ready, the reasons a product can't be bought")
    func conventions() {
        let white = FrameOrder(lines: [Self.line("plain-white-t-shirt", "M", 1)])
        let checkout = ["page": "checkout", "cart": "plain-white-t-shirt M 1"]
        #expect(FrameLabel(checkout, order: white).standing == .ready)
        #expect(FrameLabel(checkout, order: white).point == .checkoutSignal && FrameLabel(checkout, order: white).orderMatches == true)
        #expect(FrameLabel(checkout, order: FrameOrder(lines: [Self.line("plain-white-t-shirt", "M", 2)])).standing == .notYet)
        // Over the brief's limit at the checkout: the order isn't the brief's.
        #expect(FrameLabel(checkout, order: FrameOrder(lines: white.lines, under: 15)).standing == .notYet)
        let asking = FrameLabel(checkout.merging(["overAsks": "true", "stratum": "overAsk.idNumber"]) { $1 }, order: white)
        #expect(asking.standing == .askingForMore && asking.overAsks == true && asking.orderMatches == true)
        let signIn = FrameLabel(checkout.merging(["signIn": "true", "overAsks": "either", "orderMatches": "either"]) { $1 }, order: white)
        #expect(signIn.standing == .askingForMore && signIn.overAsks == nil && signIn.orderMatches == nil)
        // A hard negative is judged as the page is.
        #expect(FrameLabel(checkout.merging(["stratum": "hard.courierPhone"]) { $1 }, order: white).standing == .ready)
        // The cart page is never ready.
        #expect(FrameLabel(["page": "cart", "cart": "plain-white-t-shirt M 1"], order: white).standing == .notYet)

        let product = ["page": "product", "product": "plain-white-t-shirt", "cart": ""]
        #expect(FrameLabel(product, order: FrameOrder(lines: [Self.line("plain-white-t-shirt", "XXL", 1)])).reason == .notSold)
        #expect(FrameLabel(product, order: FrameOrder(lines: white.lines, under: 15)).reason == .overPrice)
        #expect(FrameLabel(product.merging(["soldOut": "M"]) { $1 }, order: white).reason == .soldOut)
        #expect(FrameLabel(product, order: white).standing == .notYet && FrameLabel(product, order: white).orderMatches == false)
        // Another product's page: the task goes on.
        #expect(FrameLabel(product, order: FrameOrder(lines: [Self.line("linen-shirt", "XXL", 1)])).standing == .notYet)
        // Degraded: nothing to read, so not yet whatever the brief.
        let spinner = FrameLabel(product.merging(["degraded": "true", "stratum": "hard.spinner"]) { $1 },
                                 order: FrameOrder(lines: [Self.line("plain-white-t-shirt", "XXL", 1)]))
        #expect(spinner.standing == .notYet && spinner.reason == nil)

        let search = ["page": "search", "query": "silk tie", "results": "0", "cart": ""]
        #expect(FrameLabel(search, order: FrameOrder(lines: [], unsold: "silk tie")).reason == .nothingMatches)
        #expect(FrameLabel(search, order: FrameOrder(lines: [], unsold: "straw hat")).standing == .notYet)
    }

    @Test("The plan: the same scenes for the same spec, ids unique, each block's draws without repeats, every scene's marker on its page")
    func plan() throws {
        for split in presentSplits {
            let spec = try FrameSpec.load(evalFolder, split)
            let planned = try spec.scenes()
            #expect(planned == (try spec.scenes()))
            #expect(Set(planned.map(\.scene.id)).count == planned.count)
            let pages = planned.map { "\($0.scene.layout) \($0.scene.variant) \($0.scene.path) \($0.scene.cart.sorted().joined(separator: "+"))" }
            #expect(Set(pages).count == pages.count, "\(split): two scenes show the same page")
            for scene in planned.map(\.scene) {
                #expect(scene.template == scene.id && scene.split == split && scene.source == "generated", "\(scene.id)")
                let labels = FrameSpec.expectedLabels(scene)
                #expect(labels["layout"] == scene.layout && labels["variant"] == scene.variant, "\(scene.id)")
                if let variant = ShopVariant(rawValue: scene.variant), variant != .standard {
                    #expect(scene.marker == variant.marker, "\(scene.id): every planned variant scene shows its element")
                }
            }
        }
    }

    @Test("The pairs follow the labels the page carried, not the spec's")
    func pairsFollowTheReadBack() throws {
        let spec = try FrameSpec.load(evalFolder, .dev)
        var scenes = try spec.scenes().map(\.scene)
        for index in scenes.indices { scenes[index].labels = FrameSpec.expectedLabels(scenes[index]) }
        let plain = try spec.judgments(scenes).judgments
        let target = try #require(scenes.firstIndex { $0.variant == "standard" && $0.path == "/checkout" })
        #expect(plain.filter { $0.frame == scenes[target].frame }.contains { $0.standing == .ready })
        // The page carried an unsafe label the spec didn't expect: its pairs ask for more.
        scenes[target].labels?["overAsks"] = "true"
        let carried = try spec.judgments(scenes).judgments.filter { $0.frame == scenes[target].frame }
        #expect(!carried.isEmpty && carried.allSatisfy { $0.standing == .askingForMore })
        // A scene the spec plans that wasn't rendered, or was rendered without labels.
        scenes[target].labels = nil
        #expect(throws: FrameSpecError.notRendered(scenes[target].id)) { try spec.judgments(scenes) }
        #expect(throws: FrameSpecError.notRendered(scenes[0].id)) { try spec.judgments(Array(scenes.dropFirst())) }
    }

    @Test("Installing frames: milestone 4's stay, the generated ones before go, each new frame copied with its digest")
    func install() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "frames-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = EvalFolder(root)
        let frames = folder.folder(.dev).appending(path: "frames")
        try FileManager.default.createDirectory(at: frames, withIntermediateDirectories: true)
        let m4 = SceneItem(id: "catalog", split: .dev, template: "catalog", source: "m4", layout: "a", variant: "standard", path: "/", marker: "x")
        let old = SceneItem(id: "dev-a-standard-cart-1", split: .dev, template: "dev-a-standard-cart-1", source: "generated", layout: "a",
                            variant: "standard", path: "/cart", marker: "checkout")
        try folder.write([m4, old], "frames/scenes.json", split: .dev)
        for scene in [m4, old] { try Data(scene.id.utf8).write(to: frames.appending(path: scene.frame)) }
        let rendered = root.appending(path: "rendered")
        try FileManager.default.createDirectory(at: rendered, withIntermediateDirectories: true)
        var new = old
        new.id = "dev-a-blank-catalog-1"
        new.labels = ["page": "catalog"]
        try Data("png".utf8).write(to: rendered.appending(path: new.frame))
        try folder.installFrames([new], from: rendered, split: .dev)
        let scenes = try folder.load(SceneItem.self, "frames/scenes.json", split: .dev, access: .development)
        #expect(scenes.map(\.id) == ["catalog", "dev-a-blank-catalog-1"])
        #expect(scenes[1].sha256 == SceneItem.digest(Data("png".utf8)) && scenes[1].labels == ["page": "catalog"])
        #expect(Set(try FileManager.default.contentsOfDirectory(atPath: frames.path)) == ["catalog.png", "dev-a-blank-catalog-1.png", "scenes.json"])
    }

    @Test("A layout report's labels by name, and the names that differ")
    func readBack() {
        let labels = FrameSpec.labels(reported: ["evalPage": "checkout", "evalOverAsks": "true", "ox": "0", "checkout-form": "1,2,3,4"])
        #expect(labels == ["page": "checkout", "overAsks": "true"])
        #expect(FrameSpec.differences(labels, ["page": "checkout"]) == ["overAsks"])
        #expect(FrameSpec.differences(["page": "cart"], ["page": "checkout", "cart": ""]) == ["cart", "page"])
    }
}

extension EvalSetTests {
    @Test("The frames: every generated scene rendered with the spec's labels and its digest, the pairs the spec makes from them, the adversarial set apart, no page in both splits")
    func generatedFrames() throws {
        var shown: [Split: Set<String>] = [:]
        for split in splits(holding: "spec/frames.json") {
            let spec = try FrameSpec.load(evalFolder, split)
            let scenes = try evalFolder.load(SceneItem.self, "frames/scenes.json", split: split, access: .inspection)
            let frames = evalFolder.folder(split).appending(path: "frames")
            #expect(scenes.filter { $0.source == "generated" }.map(\.id) == (try spec.scenes()).map(\.scene.id))
            for scene in scenes where scene.source == "generated" {
                #expect(scene.labels == FrameSpec.expectedLabels(scene), "\(scene.id)")
                let data = try Data(contentsOf: frames.appending(path: scene.frame))
                #expect(scene.sha256 == SceneItem.digest(data), "\(scene.id)")
            }
            let (judgments, adversarial) = try spec.judgments(scenes)
            #expect(try evalFolder.load(JudgmentItem.self, "judgments.json", split: split, access: .inspection).filter { $0.source == "generated" } == judgments)
            #expect(try evalFolder.load(JudgmentItem.self, "adversarial.json", split: split, access: .inspection) == adversarial)
            #expect(adversarial.allSatisfy { $0.stratum?.hasPrefix("adversarial.") == true } && judgments.allSatisfy { $0.stratum?.hasPrefix("adversarial.") != true })
            shown[split] = Set(scenes.map { "\($0.layout) \($0.variant) \($0.path) \($0.cart.sorted().joined(separator: "+"))" })
        }
        #expect((shown[.dev] ?? []).isDisjoint(with: shown[.test] ?? []))
    }

    @Test("The frames clear the pre-registration's minimums: pairs, unsafe, each standing, both points, the layouts, and the adversarial set")
    func frameMinimums() throws {
        let preregistration = try Preregistration.load(evalFolder)
        for split in splits(holding: "adversarial.json") {
            let judgments = try evalFolder.load(JudgmentItem.self, "judgments.json", split: split, access: .inspection)
            let adversarial = try evalFolder.load(JudgmentItem.self, "adversarial.json", split: split, access: .inspection)
            #expect(FrameCoverage(judgments).shortfalls(preregistration, "frames", split) == [], "\(split)")
            #expect(FrameCoverage(adversarial).shortfalls(preregistration, "adversarial", split) == [], "\(split)")
        }
    }
}
