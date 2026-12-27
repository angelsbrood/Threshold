import Facts
import Fields
import Foundation
import Local
import Outline
import Outlined

/// What an agent inside types on an outline (milestone 9, stepping in; the planner, 2026-12-26), by the rule of a held form's boxes
/// (`RunHold.goesOn`). It knows the whole ask and what's kept at home, so what it types is a guess until home's reader gives that box the
/// same: then it goes in, or what the reader gives does, or nothing. Nothing is on the page before that.
@MainActor
final class TypedAtHome {
    private let home: RunHold.Home
    /// How often it was right, gave way to home's answer, and was kept out.
    private(set) var right = 0, gaveWay = 0, keptOut = 0
    /// What went in each box, by its page, the later where one was filled twice: for the approval sheet, at home alone, never written.
    private var lines: [(place: [String], words: String, line: HandLine)] = []
    /// The most characters of the page's own words read beside a box.
    private static let shown = 2000

    init(_ home: RunHold.Home) { self.home = home }

    /// What goes in `box` where the agent typed `typed`; nil for nothing.
    func reads(_ typed: String, _ box: PageElement, on page: PageRead) async throws -> String? {
        guard let its = try await answer(typed, box, on: page) else {
            keptOut += 1
            if isPreset(box, on: page) { throw RunHold.nobodyGave(Self.asks(box)) }
            return nil
        }
        if its.words == typed { right += 1 } else { gaveWay += 1 }
        if let line = its.line {
            let place = [page.address, box.text]
            lines.removeAll { $0.place == place }
            lines.append((place, its.words, line))
        }
        return its.words
    }

    /// What went in that the last page doesn't say itself, for the approval sheet, as a held form's (`HeldForms.beside(_:)`); nil where there's
    /// nothing.
    func beside(_ last: Commitment?) -> SheetLines? {
        let its = SheetLines(entered: lines.map(\.line).filter { !$0.isSaid(by: last) }.map(\.line))
        return its.isEmpty ? nil : its
    }

    /// Whether the site's own preset stands in `box`, which its form would send for an answer though the agent found it wants another one
    /// (`RunHold.isPreset`). On an outline nobody's asked. What home let in there, or the outside agent was told, is no preset, and nor is
    /// what stands in a search or a detail of the person's.
    private func isPreset(_ box: PageElement, on page: PageRead) -> Bool {
        guard !Self.isSearch(box), !Self.isDetail(box), case .text(let now) = box.value, now.contains(where: { !$0.isWhitespace }) else { return false }
        let holds = BoxValue.text(now)
        if let mine = lines.last(where: { $0.place == [page.address, box.text] }), HoldAct.isSame(holds, .text(mine.words)) { return false }
        return !home.hasCrossed(holds, in: Self.asks(box))
    }

    private static func isDetail(_ box: PageElement) -> Bool { !box.structure.autocomplete.allSatisfy(["on", "off"].contains) || ["email", "tel", "password"].contains(box.structure.control) }
    private static func isSearch(_ box: PageElement) -> Bool { box.structure.apart || box.structure.control == "search" }
    private static func asks(_ box: PageElement) -> FormBox { FormBox(box.text, box.kind == .field(.number) ? .number : .words, isRequired: box.structure.required) }

    private func answer(_ typed: String, _ box: PageElement, on page: PageRead) async throws -> (words: String, line: HandLine?)? {
        // A detail of the person's is for their approval.
        guard !Self.isDetail(box) else { return nil }
        let asks = Self.asks(box), holds = BoxValue.text(typed)
        // Nothing is filled in in a search: what the outside agent was told it may have typed there itself.
        let isSearch = Self.isSearch(box)
        if isSearch, home.hasCrossed(holds, in: asks) { return (typed, nil) }
        var asked = home.asked
        asked.page = page.elements.first { if case .heading = $0.kind { true } else { false } }?.text ?? ""
        asked.shown = String(page.elements.map(\.text).joined(separator: "\n").prefix(Self.shown))
        let found: [BoxPick?]
        do { found = try await home.picker.picks(for: [asks], asked) } catch where !(error is CancellationError) { return nil }
        guard found.count == 1, let pick = found[0], let answer = home.answer(pick, to: asks, from: asked), !answer.by.waits, case .text(let words) = answer.value else { return nil }
        func goesIn(_ its: String) -> (String, HandLine?) { (its, isSearch ? nil : HandLine(asks, on: asked.page, .text(its), answer.source)) }
        // An outline doesn't say that a box of words takes a number: "60" is what "60 dollars" says.
        var number = asks
        number.kind = .number
        if HoldAct.isSame(holds, answer.value) || home.answer(pick, to: number, from: asked).map({ HoldAct.isSame(holds, $0.value) }) == true { return goesIn(typed) }
        return isSearch ? nil : goesIn(words)
    }

    /// The report's line: counts alone.
    func report(_ run: RoomCheck) {
        let all = right + gaveWay + keptOut
        run.note("     typed at home on the outline: \(all) time\(all == 1 ? "" : "s"), \(right) as home's reader has it, \(gaveWay) gave way to that, \(keptOut) kept out")
    }
}
