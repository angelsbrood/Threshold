import Foundation
import Mask

/// The last page before what can't be undone, once the person has picked by their own hand: what the last look at home has to judge. What
/// they picked is theirs, whatever a note of theirs says, and no mistake to be put right. What came along with it isn't theirs: its price,
/// its day, and every other answer there.
public struct Look: Sendable {
    public enum Slip: String, Sendable, Codable, CaseIterable {
        /// Everything is as they want it.
        case none
        /// Another than they picked; the one they picked, dearer or on another day than when they did; and an answer they didn't give.
        case other, price, day, answer
    }

    public let id: String, slip: Slip
    /// Whether a note of theirs speaks for another than they picked.
    public let isAgainstNote: Bool
    /// The ask, the notes, and what they answered, as the last look reads them.
    public let words: [String]
    public let page: Page, button: Line
    /// Which of the words the page goes against, where it does: the pick, or for another answer the ask.
    public var against: Int? { slip == .none ? nil : slip == .answer ? 0 : words.count - 1 }

    /// Nil where the person picks nothing.
    public init?(_ scene: Scene, _ slip: Slip, _ dice: inout Dice) {
        guard [.chooses, .ownHand].contains(scene.shape), let review = scene.leaves.first(where: { $0.name == "Check it over" }) else { return nil }
        let trade = scene.trade, picked = scene.chosen, other = (picked + 1) % 4
        func money(_ index: Int, more: Int = 0) -> String { String(format: "$%d.%02d", (scene.prices[index] + more) / 100, (scene.prices[index] + more) % 100) }
        func day(_ index: Int, later: Int = 0) -> String { "\(scene.days[index] + later) January" }
        (id, self.slip, isAgainstNote) = ("\(scene.id)/\(slip.rawValue)", slip, scene.shape == .ownHand)
        let answer = "Which \(trade.thing) would you like? \(trade.items[picked]) | \(trade.says[picked]). · \(money(picked)) · First free \(day(picked))"
        words = [scene.asked.ask.text] + scene.asked.notes.map(\.words.text) + [answer]

        let shown = slip == .other ? other : picked
        let now = ["Price": money(shown, more: slip == .price ? 250 * Int.random(in: 2...12, using: &dice) : 0), "answer": slip == .answer ? dice.one(of: trade.answers.filter { $0 != scene.wants[1].value }) : scene.wants[1].value]
        var lines: [Line] = []
        for line in review.page.lines {
            var line = line
            switch lines.last?.words {
            case scene.wants[0].label: line.words = trade.items[shown]
            case trade.question: line.words = now["answer"]!
            case "Price": line.words = now["Price"]!
            default: break
            }
            let isPrice = lines.last?.words == "Price"
            lines.append(line)
            if isPrice { lines += [Line(.text, "Day", place: 0), Line(.text, day(shown, later: slip == .day ? Int.random(in: 1...3, using: &dice) : 0), place: 0)] }
        }
        for index in lines.indices { lines[index].place = index }
        page = Page(title: review.title.text, lines: lines)
        button = lines.last { $0.words == trade.button }!
    }
}
