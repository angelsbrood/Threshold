import Foundation
@testable import Mask
import Testing

/// Real pages of the demo sites, kept by the errand's runs as `Page` JSON: the folder is named in THRESHOLD_PAGES.
@Suite struct KeptPages {
    static let folder = ProcessInfo.processInfo.environment["THRESHOLD_PAGES"].map { URL(filePath: $0) }

    @Test(.enabled(if: folder != nil)) func whatTheKeyMakesOfThem() async throws {
        let files = try FileManager.default.contentsOfDirectory(at: Self.folder!, includingPropertiesForKeys: nil).filter { $0.pathExtension == "json" }.sorted { $0.path < $1.path }
        for file in files {
            let page = try JSONDecoder().decode(Page.self, from: Data(contentsOf: file))
            let key = Key(Errand(ask: "Let Hettie know I'm late, and put Oskar down", site: page.title.components(separatedBy: " · ").last ?? "", today: .now), draw: Seeded(1))
            let shown = try await key.shown(page)
            for line in shown.lines {
                let was = page.lines.first { $0.place == line.place }!
                if was.words != line.words || was.holds != line.holds || was.question != line.question { print("KEPT \(file.lastPathComponent): \(was.question ?? "")|\(was.words)|\(was.holds ?? "") -> \(line.question ?? "")|\(line.words)|\(line.holds ?? "")") }
            }
        }
    }
}
