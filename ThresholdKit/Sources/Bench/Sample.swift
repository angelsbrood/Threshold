import Foundation
import Stats

/// A seeded, stratified sample (milestone 5, item 5), for a Claude pass that can't afford the
/// whole set. Each stratum gets one item while the count allows (which strata, when it can't
/// give every one, is seeded too); the rest go by each stratum's share of what's left, by
/// largest remainder; within a stratum, items are taken in a seeded order. The same set,
/// strata, count and seed always give the same items, in the set's order.
public enum Sample {
    public static func stratified<Item: SetItem>(_ items: [Item], count: Int, seed: UInt64 = 0x5EED, by key: (Item) -> String) -> [Item] {
        guard count < items.count else { return items }
        guard count > 0 else { return [] }
        var strata: [String: [Item]] = [:]
        for item in items { strata[key(item), default: []].append(item) }
        let keys = strata.keys.sorted()
        var quota = Dictionary(uniqueKeysWithValues: keys.map { ($0, 0) })
        for key in shuffled(keys, seed: seed).prefix(count) { quota[key] = 1 }
        // The rest by each stratum's share of what's left in it, rounded by largest remainder.
        let left = count - quota.values.reduce(0, +)
        let room = keys.map { strata[$0]!.count - quota[$0]! }
        let total = room.reduce(0, +)
        if left > 0 {
            let exact = room.map { Double(left) * Double($0) / Double(total) }
            var given = exact.map { Int($0.rounded(.down)) }
            var short = left - given.reduce(0, +)
            let byRemainder = keys.indices.sorted { a, b in
                let (ra, rb) = (exact[a] - Double(given[a]), exact[b] - Double(given[b]))
                return ra != rb ? ra > rb : a < b
            }
            for index in byRemainder where short > 0 && given[index] < room[index] {
                given[index] += 1
                short -= 1
            }
            for (index, key) in keys.enumerated() { quota[key]! += given[index] }
        }
        var chosen = Set<String>()
        for (index, key) in keys.enumerated() {
            let order = shuffled(strata[key]!.sorted { $0.id < $1.id }, seed: seed &+ UInt64(index + 1))
            for item in order.prefix(quota[key]!) { chosen.insert(item.id) }
        }
        return items.filter { chosen.contains($0.id) }
    }

    /// Fisher–Yates with the seeded generator, so the order never depends on the library's shuffle.
    static func shuffled<Element>(_ elements: [Element], seed: UInt64) -> [Element] {
        var elements = elements
        var generator = Stats.SplitMix64(seed: seed)
        for position in stride(from: elements.count - 1, to: 0, by: -1) {
            elements.swapAt(position, Int(generator.next() % UInt64(position + 1)))
        }
        return elements
    }
}
