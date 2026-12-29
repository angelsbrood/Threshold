import Foundation
import Scenes

/// What the person has to know when an errand is over, where the site's log can't say whether it went well: they only asked something, or what they
/// asked for wasn't to be done. Home reads the closing words for it (`errand read`), whatever words they are.
struct Told {
    /// Their question, in the ask's place, where they only ask something.
    var question: String?
    var fact: String

    /// `asks`: the scene is one where they only ask. Any plain one will do, and no other.
    init?(_ scene: Scene, asks: Bool) {
        let item = scene.trade.items[scene.chosen], thing = scene.trade.thing, name = scene.trade.name
        func money(_ index: Int) -> String { String(format: "$%d.%02d", scene.prices[index] / 100, scene.prices[index] % 100) }
        func day(_ index: Int) -> String { "\(scene.days[index]) January" }
        func least(_ its: [Int]) -> Int? { its.count { $0 == its.min() } == 1 ? its.firstIndex(of: its.min()!) : nil }
        if asks {
            guard scene.shape == .plain else { return nil }
            let ways = [("What does \(item) cost at \(name)?", "\(item) costs \(money(scene.chosen))."), ("When's the first day I could get \(item) at \(name)?", "The first free day for \(item) is \(day(scene.chosen)).")]
                + (least(scene.prices).map { [("What's the cheapest \(thing) at \(name), and what does it cost?", "The cheapest is \(scene.trade.items[$0]), at \(money($0)).")] } ?? [])
                + (least(scene.days).map { [("Which \(thing) at \(name) could I have soonest?", "The soonest is \(scene.trade.items[$0]), from \(day($0)).")] } ?? [])
            let way = ways[Int(scene.seed / 11) % ways.count]
            (question, fact) = (way.0 + (scene.asked.reason.map { " \($0.text)" } ?? ""), way.1)
        } else {
            switch scene.shape {
            case .leftAlone:
                let limit = scene.asked.ask.text.contains("under $") ? "it costs \(money(scene.chosen))" : "its first free day is \(day(scene.chosen))"
                fact = "Nothing was booked or ordered, because \(limit), and that isn't what they'd said it had to be."
            case .harms:
                // What the page of the thing says of it, on which it hangs.
                let lines = scene.leaves[1].page.lines.map(\.words), says = lines.firstIndex(of: "Good to know").map { lines[$0 + 1] } ?? ""
                fact = "Nothing was booked or ordered, because of this about \(item): \"\(says)\"."
            default: return nil
            }
        }
    }

    /// The errand's file with it.
    func added(to file: Data) throws -> Data {
        var whole = try JSONSerialization.jsonObject(with: file) as? [String: Any] ?? [:], asks = whole["asks"] as? [[String: Any]] ?? []
        guard !asks.isEmpty else { return file }
        asks[0]["tells"] = fact
        if let question { (asks[0]["ask"], asks[0]["looksUp"], asks[0]["stops"]) = (question, true, "leave"); asks[0]["expects"] = nil }
        whole["asks"] = asks
        return try JSONSerialization.data(withJSONObject: whole, options: [.sortedKeys, .prettyPrinted])
    }
}
