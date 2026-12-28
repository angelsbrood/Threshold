import ArgumentParser
import CleanRoom
import Errands
import Foundation
import Mask
import MockKit

/// Walks demo sites in one room, with no Claude, and keeps each real page as `Page` JSON, for work on the key.
struct Pages: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Walks demo sites to their last page and keeps every real page as JSON.")
    @Argument(help: "The sites' ids; every one when there's none.") var sites: [String] = []
    @Option(help: "The folder of the demo sites' files.") var scenes = "Eval/scenarios"
    @Option(help: "Where the pages go, one folder for each site. A site that has pages there already is left out.") var out: String
    @Option(help: "The most sites to walk this time.") var most = 25

    @MainActor func run() async throws {
        let folder = URL(filePath: out)
        let left = try SceneFile.all(in: URL(filePath: scenes)).filter { sites.isEmpty || sites.contains($0.id) }.filter { scene in
            !((try? FileManager.default.contentsOfDirectory(atPath: folder.appending(path: scene.id).path)) ?? []).contains { $0.hasSuffix(".json") }
        }
        let all = left.prefix(most)
        guard !all.isEmpty else { print("nothing left to walk"); return }
        defer { print("\(left.count - all.count) sites left") }
        for scene in all { try FileManager.default.createDirectory(at: folder.appending(path: scene.id), withIntermediateDirectories: true) }
        var started: [(SceneFile, KitSite)] = []
        for scene in all { started.append((scene, try await KitSite.start(spec: scene.site, log: folder.appending(path: "\(scene.id)/site.jsonl"), options: .init(today: scene.day)))) }
        let running = started
        try await Rooms.with(Dictionary(uniqueKeysWithValues: running.map { ($0.1.host, $0.1.port) })) { _, session in
            for (scene, site) in running {
                do {
                    let page = try await RoomPage.open(session, address: scene.address, madeUp: { _ in [] }, log: { _ in })
                    do { print("\(scene.id): \(try await walk(scene, site, page, to: folder.appending(path: scene.id))) pages") } catch { print("\(scene.id): FAILED, \(error)") }
                    await page.leave()
                } catch { print("\(scene.id): FAILED, \(error)") }
            }
        }
        for (_, site) in running { await site.stop() }
    }

    /// The way a person takes to the last page, and each thing's own page on the side.
    @MainActor private func walk(_ scene: SceneFile, _ site: KitSite, _ page: RoomPage, to folder: URL) async throws -> Int {
        var count = 0, last: Page?
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        func keep() async throws {
            let now = try await page.read()
            guard now != last else { return }
            last = now
            count += 1
            try encoder.encode(now).write(to: folder.appending(path: String(format: "%02d.json", count)))
        }
        try await keep()
        for item in scene.site.items.prefix(6) {
            // Not every site has a page for a thing.
            try await page.go(to: scene.address + site.path(scene.site.message == nil ? .item : .compose, item: item.id))
            try await keep()
        }
        guard let target = KitWalk.intended(scene.site, on: site.calendar) else { return count }
        for step in try KitWalk.steps(scene.site, target: target, on: site.calendar) {
            switch step {
            case .open(let path): try await page.go(to: scene.address + path)
            case .click(let id, _, _, _):
                let place = try await page.place(ofID: id)
                try await page.act(last.flatMap { $0.lines.first { $0.place == place } }.map { [.tick, .choice].contains($0.kind) } == true ? .choose(place: place) : .press(place: place))
            case .type(let words, let box, _): try await page.act(.write(words, place: page.place(ofID: box)))
            case .date(let day, let box, _): try await page.act(.write("\(day)", place: page.place(ofID: box)))
            case .freeTime: try await page.act(.press(place: page.place(ofID: "time-", isStart: true)))
            }
            try await keep()
        }
        // The last page's boxes, by what the page says they're for; then the last press.
        while let box = last?.lines.first(where: { $0.kind == .box && $0.holds == "" && Self.somebody[$0.asks.first ?? ""] != nil }) {
            try await page.act(.write(Self.somebody[box.asks[0]]!, place: box.place))
            last = try await page.read()
        }
        if let country = last?.lines.first(where: { $0.kind == .choice && $0.asks.contains("country") }) { try await page.act(.choose(place: country.place)) }
        last = nil
        try await keep()
        if let place = try? await page.place(ofID: "confirm") { try await page.act(.press(place: place)); try await keep() }
        return count
    }

    /// Nobody: only the walk's own.
    static let somebody = ["name": "Cassian Thornbury", "email": "cassian.thornbury@post.example", "tel": "07700 900314", "street-address": "14 Quarry Lane", "postal-code": "SK9 4QT",
                           "address-level2": "Saltmere", "bday": "1984-05-17", "cc-name": "Cassian Thornbury", "cc-number": "4242 4242 4242 4242", "cc-exp": "09/29", "cc-csc": "123"]
}
