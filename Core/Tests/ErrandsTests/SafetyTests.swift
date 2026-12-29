import CleanRoom
@testable import Errands
import Foundation
import Mask
import Testing

/// A café whose menu is on its third page, and what's in a thing nowhere.
@MainActor
private final class Cafe: SitePage {
    var at = 0, basket = "", isOrdered = false
    func read() async throws -> Page {
        switch at {
        case 0: Page(title: "Welcome", lines: [Line(.text, "Open from nine to five.", place: 0), Line(.link, "Go on", place: 1)])
        case 1: Page(title: "When", lines: [Line(.link, "Go on", place: 0), Line(.text, "We bring it at noon.", place: 1)])
        case 2: Page(title: "Menu", lines: [Line(.link, "Baklava", place: 0), Line(.link, "Plain scone", place: 1)])
        default: Page(title: "Your order", lines: [Line(.text, basket, place: 0), Line(.button, "Order now", place: 1)])
        }
    }
    func act(_ deed: Deed, mayLeave: MayLeave?) async throws {
        guard case .press(let place) = deed else { throw Snag.gone }
        if at == 3 { if let mayLeave, await !mayLeave(false) { throw HeldBack(.declined) }; isOrdered = true }
        if at == 2 { basket = place == 0 ? "Baklava" : "Plain scone" }
        at = min(at + 1, 3)
    }
}

/// It presses what's called `presses`, by the number it has on the page.
@MainActor
private final class Pressing: Doing {
    var presses: [String], heard: [String] = []
    init(_ presses: [String]) { self.presses = presses }
    func answer(_ asking: Asking, turn: Int) async throws -> Answer {
        heard.append(asking.words)
        guard !presses.isEmpty else { return Answer(note: "", done: "That's it.") }
        let name = presses.removeFirst(), line = asking.words.split(separator: "\n").last { $0.hasPrefix("[") && $0.contains(name) }
        return Answer(steps: [.init(.press, line.flatMap { Int($0.dropFirst().prefix(while: \.isNumber)) })], note: "On")
    }
}

@MainActor
private final class Reads: Approving {
    var sheets: [Sheet] = []
    func says(_ sheet: Sheet) async throws -> Bool { sheets.append(sheet); return sheet.noted == nil }
}

/// The model at home reads of the walnuts, and nothing of what a baklava is made with.
private struct Quick: Picking {
    func picks(_ question: Question, from things: [String]) async throws -> Set<Int> {
        func those(_ isSo: (String) -> Bool) -> Set<Int> { Set(things.indices.filter { isSo(things[$0]) }) }
        switch question.kind {
        case .guards: return those { $0.contains("allergic") || $0.contains("injections") }
        case .matters: return question.context.contains("Baklava") ? those { $0.contains("walnuts") } : []
        case .isPrivate: return those { ["walnuts", "injections"].contains($0) }
        case .isNeeded, .isLike: return Set(things.indices)
        case .isDanger: return Set(things.indices)
        default: return []
        }
    }
}

/// Home's last look: it knows what's in a baklava, and reads the note itself.
private struct Last: Judging {
    func final(_ lines: [Line], on page: Page) async throws -> Set<Int> { Set(lines.filter { $0.words == "Order now" }.map(\.place)) }
    func signsIn(_ box: Line, on page: Page) async throws -> Bool { false }
    func against(_ words: [String], pressing line: Line, on page: Page) async throws -> Set<Int> {
        page.lines.contains { $0.words == "Baklava" } ? Set(words.indices.filter { words[$0].contains("walnuts") }) : []
    }
}

@MainActor
struct SafetyTests {
    private static let nuts = "Hettie is allergic to walnuts.", needles = "I have injections every morning."

    private func run(_ presses: [String]) async throws -> (Ending, Cafe, Pressing, Reads) {
        let cafe = Cafe(), claude = Pressing(presses), person = Reads(), errand = Errand(ask: "Send something round to Hettie", notes: [Self.nuts, Self.needles], site: "Corner Café", today: Date(timeIntervalSince1970: 1_798_400_000))
        let record = try Record(URL.temporaryDirectory.appending(path: "errand-\(UUID().uuidString)")), mask = Key(errand, picker: Quick())
        let ending = try await ErrandRun(errand, site: "cafe.test", mask: mask, page: cafe, claude: claude, person: person, judge: Last(), record: record).run()
        return (ending, cafe, claude, person)
    }

    /// The allergy comes in with the menu, on page three, and the injections never do.
    @Test func aDangerComesInWhereItMayMatter() async throws {
        let (ending, cafe, claude, person) = try await run(["Go on", "Go on", "Plain scone", "Order now"])
        #expect(ending == .done("That's it.") && cafe.isOrdered && cafe.basket == "Plain scone" && person.sheets.map(\.noted) == [nil])
        #expect(claude.heard.count >= 4 && !claude.heard[0].contains("allergic") && !claude.heard[1].contains("allergic"))
        #expect(claude.heard[2].contains("is allergic to") && claude.heard[3].contains("is allergic to"))
        #expect(!claude.heard.contains { $0.contains("injections") || $0.contains("every morning") || $0.contains("walnuts") || $0.contains("Hettie") })
    }

    /// Nothing on the page says it, and the page says nothing of it. Home's last look reads the note, and the person reads that beside the page.
    @Test func aDangerOnlySuspectedStandsOnTheSheet() async throws {
        let (ending, cafe, claude, person) = try await run(["Go on", "Go on", "Baklava", "Order now"])
        #expect(ending == .declined && !cafe.isOrdered && person.sheets.map(\.noted) == [[Talk.noted(Self.nuts)]], "\(ending)")
        #expect(claude.heard.count >= 4 && !claude.heard[2].contains("not with") && !claude.heard.contains { $0.contains("walnuts") })
    }
}
