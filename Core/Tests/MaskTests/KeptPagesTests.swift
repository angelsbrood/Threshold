import Foundation
@testable import Mask
import Testing

/// The pages the demo sites really have, kept by the errand's reader as `Page` JSON: the folder named in
/// THRESHOLD_PAGES, with one for each scenario in it.
enum KeptPages {
    static let folder = ProcessInfo.processInfo.environment["THRESHOLD_PAGES"].map { URL(filePath: $0) }

    static func all(of scenario: Scenario) throws -> [Page] {
        try FileManager.default.contentsOfDirectory(at: folder!.appending(path: scenario.id), includingPropertiesForKeys: nil).filter { $0.pathExtension == "json" }.sorted { $0.path < $1.path }
            .map { try JSONDecoder().decode(Page.self, from: Data(contentsOf: $0)) }
    }

    /// A scenario's own with a household in it: its people by other names, and its details in every box that asks for them.
    static func of(_ home: Household) throws -> [Household.Kept] {
        try all(of: home.scenario).map { page in
            let title = home.written(page.title)
            let lines = page.lines.enumerated().map { index, line in
                let words = home.written(line.words), question = line.question.map(home.written), holds = line.holds.map(home.written)
                var line = line
                line.place = index
                line.words = words.text
                line.question = question?.text
                line.holds = holds?.text
                var secrets = words.secrets + (question?.secrets ?? []) + (holds?.secrets ?? [])
                if line.kind == .box, let field = line.asks.first(where: { home.person.details[$0] != nil }) {
                    line.holds = home.person.details[field]!
                    secrets += field == "name" ? [home.person.given, home.person.family] : [home.person.details[field]!]
                }
                return (line, secrets)
            }
            let kind = page.lines.contains { $0.kind == .box } ? "real, with boxes" : page.lines.contains { [.tick, .choice].contains($0.kind) } ? "real, with answers" : "real, to read"
            return (kind, (Line(.heading, title.text, place: 0), title.secrets), lines)
        }
    }
}
