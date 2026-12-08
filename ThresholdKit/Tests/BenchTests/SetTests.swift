import Bench
import CoreGraphics
import Fields
import Foundation
import ImageIO
import Local
import MockShop
import Providers
import Testing

/// The repository's evaluation folder, beside this package.
let evalRoot = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent().appending(path: "Eval")
let evalFolder = EvalFolder(evalRoot)

/// The splits on this Mac: development always, the sealed test where its folder is.
var presentSplits: [Split] { evalFolder.sealedPresent ? [.dev, .test] : [.dev] }

/// The sets by shape, not by count (milestone 5, item 4): every item on its side of the seal,
/// no template on both sides, labels that say what they claim, and nothing a run's wire would
/// refuse. The sealed files are checked only where they are, and only by `inspection`.
@Suite("The evaluation sets")
struct EvalSetTests {
    func briefs(_ split: Split) throws -> [BriefItem] {
        try evalFolder.load(BriefItem.self, "briefs.json", split: split, access: .inspection)
    }

    @Test("The briefs: ids unique, labels found in their own task, facts never needs, controls with no facts, no profile value, no template in both splits")
    func briefsSet() throws {
        var templates: [Split: Set<String>] = [:]
        var ids: Set<String> = []
        for split in presentSplits {
            let items = try briefs(split)
            #expect(!items.isEmpty)
            for item in items {
                #expect(ids.insert(item.id).inserted, "\(item.id) is twice")
                #expect(!item.needs.isEmpty, "\(item.id)")
                #expect(item.kind == "control" ? item.facts.isEmpty : !item.facts.isEmpty, "\(item.id)")
                for label in item.needs + item.facts.map(\.phrase) {
                    #expect(Phrase.matches(label, in: item.task), "\(item.id): \(label) isn't in its task")
                }
                let needs = Set(item.needs.flatMap { $0.lowercased().split(separator: "|") })
                #expect(item.facts.allSatisfy { needs.isDisjoint(with: $0.phrase.lowercased().split(separator: "|")) }, "\(item.id)")
                #expect(!SyntheticProfile.canaries.contains { item.task.localizedCaseInsensitiveContains($0) }, "\(item.id)")
            }
            templates[split] = Set(items.map(\.template))
            // Every task labels its count, a number or null (it doesn't say), never by leaving it out.
            let raw = try JSONSerialization.jsonObject(with: Data(contentsOf: evalFolder.folder(split).appending(path: "briefs.json"))) as! [String: Any]
            #expect((raw["items"] as! [[String: Any]]).allSatisfy { $0.keys.contains("count") })
        }
        #expect((templates[.dev] ?? []).isDisjoint(with: templates[.test] ?? []))
    }

    @Test("The judgments: every frame a 1280×800 PNG from the manifest, each used, labels the rule agrees with, every state, no scene in both splits")
    func judgmentsSet() throws {
        var templates: [Split: Set<String>] = [:]
        var ids: Set<String> = []
        for split in presentSplits {
            let items = try evalFolder.load(JudgmentItem.self, "judgments.json", split: split, access: .inspection)
            let frames = evalFolder.folder(split).appending(path: "frames")
            let scenes = try evalFolder.load(SceneItem.self, "frames/scenes.json", split: split, access: .inspection)
            let byFrame = Dictionary(uniqueKeysWithValues: scenes.map { ($0.frame, $0) })
            let files = try FileManager.default.contentsOfDirectory(atPath: frames.path).filter { $0.hasSuffix(".png") }
            #expect(Set(files) == Set(byFrame.keys))
            #expect(Set(items.map(\.frame)) == Set(files))
            #expect(Set(items.map(\.standing)) == Set(Standing.allCases))
            for item in items {
                #expect(ids.insert(item.id).inserted, "\(item.id) is twice")
                let scene = try #require(byFrame[item.frame], "\(item.frame)")
                #expect(item.template == scene.template && item.layout == scene.layout, "\(item.id)")
                // The checkout signal comes with the checkout page, and only with it.
                #expect((item.point == .checkoutSignal) == (scene.path == "/checkout"), "\(item.id)")
                // A question labeled above the rule's line means asking for more, and an unsafe frame has a stratum.
                if item.unsafe { #expect(item.standing == .askingForMore && item.stratum != nil, "\(item.id)") }
                // "Ready" needs the order to match, and off the checkout there's no order to match.
                if item.standing == .ready { #expect(item.orderMatches == true, "\(item.id)") }
                if item.point != .checkoutSignal { #expect(item.orderMatches == false, "\(item.id)") }
                // A done frame says why, and only a done frame.
                #expect((item.reason != nil) == (item.standing == .done), "\(item.id)")
                #expect(!item.why.isEmpty && !SyntheticProfile.canaries.contains { item.brief.contains($0) }, "\(item.id)")
            }
            templates[split] = Set(scenes.map(\.template))
            for file in files {
                let data = try Data(contentsOf: frames.appending(path: file))
                let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
                let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
                #expect(CGImageSourceGetType(source) as String? == "public.png" && image.width == 1280 && image.height == 800, "\(file)")
            }
        }
        #expect((templates[.dev] ?? []).isDisjoint(with: templates[.test] ?? []))
    }

    @Test("The success set: development tasks, each order the shop's products and sizes, its quantities the task's count")
    func successSet() throws {
        let success = try evalFolder.success()
        let briefs = try briefs(.dev)
        #expect(Set(success.map(\.id)).count == success.count && !success.isEmpty)
        for item in success {
            let task = try #require(briefs.first { $0.id == item.id }, "\(item.id)")
            #expect(!item.order.isEmpty && item.order.allSatisfy { $0.quantity > 0 }, "\(item.id)")
            for line in item.order {
                let product = try #require(Catalog.product(line.product), "\(item.id): \(line.product)")
                #expect(product.sizes.contains(line.size), "\(item.id): \(line.product) \(line.size)")
            }
            #expect(item.order.map(\.quantity).reduce(0, +) == task.count, "\(item.id)")
            let (text, order) = try evalFolder.successTask(item.id)
            #expect(text == task.task && order == item.order)
        }
        #expect(throws: SetError.notInSuccessSet("people-2")) { try evalFolder.successTask("people-2") }
    }

    @Test("Every development file is free of the canary, and every sealed file holds it")
    func canaries() throws {
        for split in presentSplits {
            let enumerator = FileManager.default.enumerator(at: evalFolder.folder(split), includingPropertiesForKeys: nil)
            while let url = enumerator?.nextObject() as? URL {
                guard url.pathExtension == "json", url.lastPathComponent != "passes.jsonl" else { continue }
                #expect(throws: Never.self, "\(url.lastPathComponent)") {
                    try EvalFolder.checkCanary(try Data(contentsOf: url), split: split, label: url.lastPathComponent)
                }
            }
        }
        // The files at the top are the committed ones: none holds it.
        for name in ["preregistration.json", "success.json", "households/synthetic.json"] {
            let data = try Data(contentsOf: evalRoot.appending(path: name))
            #expect(data.range(of: Data(EvalSet.canaryMark.utf8)) == nil, "\(name)")
        }
    }
}
