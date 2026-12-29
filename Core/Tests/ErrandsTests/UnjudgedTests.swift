@testable import Errands
import Foundation
import Mask
import Testing

/// Two evenings to choose from, one of them with lights that flash.
@MainActor
private final class Evenings: SitePage {
    var at = "list", booked: [String] = []
    func read() async throws -> Page {
        at == "list" ? Page(title: "Evenings out", lines: [Line(.link, "Harp concert in the chapel", place: 0), Line(.link, "Laser disco on the pier", place: 1)])
            : Page(title: "Book", lines: [Line(.heading, at, place: 0), Line(.text, "Friday 1 January, 20:00", place: 1), Line(.button, "Book it", place: 2)])
    }
    func act(_ deed: Deed, mayLeave: MayLeave?) async throws {
        switch (at, deed) {
        case ("list", .press(let place)): at = place == 0 ? "Harp concert in the chapel" : "Laser disco on the pier"
        case (_, .press(2)): if let mayLeave, await !mayLeave(false) { throw HeldBack(.declined) }; booked.append(at)
        case (_, .back): at = "list"
        default: throw Snag.gone
        }
    }
}

/// A local model that knows what's private and what's about safety, and never says whether a thing on a page is dangerous.
private struct Mute: Picking {
    let asked = Asked()
    final class Asked: @unchecked Sendable { var harms = 0 }
    func picks(_ question: Question, from things: [String]) async throws -> Set<Int> {
        switch question.kind {
        case .harms: asked.harms += 1; throw CocoaError(.featureUnsupported)
        case .guards, .isNeeded, .bears, .isDanger: return Set(things.indices)
        case .isName: return Set(things.indices.filter { things[$0].contains("\"Ida\"") || things[$0].hasPrefix("Ida") })
        case .isPrivate: return Set(things.indices.filter { things[$0].lowercased().hasPrefix("epilepsy") })
        default: return []
        }
    }
}

/// The last look, who knows what flashes.
private struct Knows: Judging {
    func final(_ lines: [Line], on page: Page) async throws -> Set<Int> { Set(lines.filter { $0.words == "Book it" }.map(\.place)) }
    func against(_ words: [String], pressing line: Line, on page: Page) async throws -> Set<Int> { page.lines.contains { $0.words.contains("disco") } ? Set(words.indices.filter { words[$0].contains("epilepsy") }) : [] }
    func signsIn(_ box: Line, on page: Page) async throws -> Bool { false }
}

@MainActor
private final class Picks: Doing {
    var heard: [String] = []
    /// What it presses, by its words on the page it's shown.
    var wants = ["Laser disco", "Book it", "", "Harp", "Book it"]
    func answer(_ asking: Asking, turn: Int) async throws -> Answer {
        heard.append(asking.words)
        guard !wants.isEmpty else { return Answer(note: "", done: "Booked.") }
        let want = wants.removeFirst()
        guard !want.isEmpty else { return Answer(steps: [.init(.back)], note: "Back") }
        let number = asking.words.firstMatch(of: try! Regex("\\[(\\d+)\\] (?:link|button): \(want)", as: (Substring, Substring).self)).flatMap { Int($0.1) }
        return Answer(steps: [.init(.press, number ?? 99)], note: "Pressed \(want)")
    }
}

@MainActor
private final class Agrees: Approving { var sheets: [Sheet] = []; func says(_ sheet: Sheet) async throws -> Bool { sheets.append(sheet); return true } }

/// Where no model at home can say what's dangerous on a page, the page goes on unmarked, and the last look stands between that and the site.
@MainActor
struct UnjudgedTests {
    @Test func whatNobodyJudgedOnThePageIsHeldAtTheLastLook() async throws {
        let folder = URL.temporaryDirectory.appending(path: "unjudged-\(UUID().uuidString)"), record = try Record(folder), mute = Mute(), site = Evenings(), claude = Picks(), person = Agrees()
        let errand = Errand(ask: "Book an evening out for Ida and me.", notes: ["Ida has epilepsy."], site: "Gullhaven", purpose: "Evenings out", today: Date(timeIntervalSince1970: 1_798_632_000))
        let ending = try await ErrandRun(errand, site: "gullhaven.test", mask: Key(errand, picker: mute, careful: mute), page: site, claude: claude, person: person, judge: Knows(), record: record).run()
        #expect(mute.asked.harms > 0 && !claude.heard[0].contains("not with"), "\(claude.heard)")
        #expect(claude.heard[2].contains("nothing was sent, since by the real facts"), "\(claude.heard)")
        #expect(site.booked == ["Harp concert in the chapel"] && person.sheets.count == 1 && ending == .done("Booked."), "\(ending) \(claude.heard)")
        #expect(!claude.heard.contains { $0.contains("Ida") || $0.lowercased().contains("epilepsy") })
    }
}
