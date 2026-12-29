import ArgumentParser
import Errands
import Foundation
import Mask

/// The real pages of a record through a new key, in their order and without Claude: what Claude would have been shown of them, and how long
/// that took. So two keys are held against each other on the same pages.
struct Again: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Shows the real pages of an errand's record through a new key. Asks no Claude.")
    @Argument(help: "The record.") var record: String
    @Option(help: "Which errand it is: its id.") var ask: String
    @Option(help: "The folder of its site's file.") var scenes: String
    @Option(help: "The local models: \"clef\" alone, or \"both\". Go through model.py. Without it, none.") var local: String?
    @Flag(help: "With a label for all that's hidden.") var labels = false
    @Option(help: "Where what's shown goes, as JSON.") var out: String

    struct Shown: Codable { var told: String, toldIn: Double, pages: [One], never: [String], real: [String], wants: [[String]]; struct One: Codable { var seconds: Double, real: Page, shown: Page } }

    @MainActor func run() async throws {
        let file = URL(filePath: out), stage = try await Stage.of(ask, scenes: URL(filePath: scenes), signIn: nil, vault: true, log: file.appendingPathExtension("site")), timed = Timed.Log(file.appendingPathExtension("home"))
        do {
            func asked(_ model: String, _ picker: any Picking) -> any Picking { Timed(whom: "key", model: model, picker: picker, log: timed) }
            let key = Key(stage.errand, picker: local == nil ? nil : asked("clef", Clef(key: Local.key)), careful: local == "both" ? asked("inkling", Inkling(key: Local.key)) : nil, labels: labels)
            let folder = URL(filePath: record).appending(path: "pages")
            let pages = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix("-real.json") }.sorted().map { try JSONDecoder().decode(Page.self, from: Data(contentsOf: folder.appending(path: $0))) }
            func timing<T>(_ its: () async throws -> T) async rethrows -> (T, Double) { let start = ContinuousClock.now, one = try await its(); return (one, start.duration(to: .now) / .seconds(1)) }
            // As an errand does it: the first page is looked at before anything's told.
            let (told, toldIn) = try await timing { if let first = pages.first { _ = try await key.shown(first) }; return try await key.told() }
            var shown = Shown(told: told, toldIn: toldIn, pages: [], never: stage.never ?? [], real: stage.person.details.map(\.value) + stage.person.kept, wants: stage.wants.map { [$0.0, $0.1] })
            for page in pages {
                let (its, seconds) = try await timing { try await key.shown(page) }
                shown.pages.append(.init(seconds: seconds, real: page, shown: its))
            }
            try JSONEncoder().encode(shown).write(to: file)
        } catch {
            await stage.stop()
            throw error
        }
        await stage.stop()
    }
}
