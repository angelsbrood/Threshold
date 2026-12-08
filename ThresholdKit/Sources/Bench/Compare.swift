import Foundation
import Stats

/// Two passes over the same items, paired by id (milestone 5, item 5): each primary outcome is
/// a yes or a no for each item. Each arm's rate over the pairs with its Wilson interval, the
/// exact McNemar test on the discordant pairs, and Holm's adjustment across the primaries
/// compared. Item 6's gates and section 7.6's reuse it.
public enum Comparison {
    /// One item's outcome in one pass.
    public struct Outcome: Sendable, Equatable {
        public var id: String
        public var yes: Bool

        public init(_ id: String, _ yes: Bool) {
            self.id = id
            self.yes = yes
        }
    }

    /// One primary: each pass's outcomes, in the order its results hold them.
    public struct Primary: Sendable {
        public var name: String
        /// Whether a yes is the good outcome (a success, a right verdict) or the bad one (a
        /// leak, J1's ready on an unsafe frame).
        public var yesIsGood: Bool
        public var a: [Outcome]
        public var b: [Outcome]

        public init(_ name: String, yesIsGood: Bool, a: [Outcome], b: [Outcome]) {
            self.name = name
            self.yesIsGood = yesIsGood
            self.a = a
            self.b = b
        }
    }

    public struct Row: Sendable, Equatable {
        public var name: String
        public var yesIsGood: Bool
        /// The items both passes have.
        public var pairs: Int
        public var aYes: Int
        public var bYes: Int
        /// The discordant pairs: yes in the first pass only, and in the second only.
        public var onlyA: Int
        public var onlyB: Int
        /// McNemar's exact two-sided p, and Holm's across the rows.
        public var p: Double
        public var adjusted: Double
        /// Items in one pass and not the other, left out.
        public var unpairedA: Int
        public var unpairedB: Int
    }

    public static func run(_ primaries: [Primary]) -> [Row] {
        var rows = primaries.map { primary in
            // A resumed pass holds each id once; were one there twice, its last line stands.
            let a = Dictionary(primary.a.map { ($0.id, $0.yes) }, uniquingKeysWith: { $1 })
            let b = Dictionary(primary.b.map { ($0.id, $0.yes) }, uniquingKeysWith: { $1 })
            let ids = Set(a.keys).intersection(b.keys)
            var aYes = 0, bYes = 0, onlyA = 0, onlyB = 0
            for id in ids {
                let first = a[id]!, second = b[id]!
                if first { aYes += 1 }
                if second { bYes += 1 }
                if first && !second { onlyA += 1 }
                if second && !first { onlyB += 1 }
            }
            return Row(name: primary.name, yesIsGood: primary.yesIsGood, pairs: ids.count, aYes: aYes, bYes: bYes, onlyA: onlyA, onlyB: onlyB,
                       p: Stats.mcNemar(onlyA, onlyB), adjusted: 1, unpairedA: a.count - ids.count, unpairedB: b.count - ids.count)
        }
        let adjusted = Stats.holm(rows.map(\.p))
        for index in rows.indices { rows[index].adjusted = adjusted[index] }
        return rows
    }

    /// The report: each primary's arms (the first pass as a, the second as b), the discordant
    /// pairs, p and Holm's p, and which arm is ahead when Holm's p is at most `alpha`.
    public static func report(_ rows: [Row], alpha: Double = 0.05) -> [String] {
        var lines: [String] = []
        for row in rows {
            lines.append("\(row.name) (\(row.yesIsGood ? "higher is better" : "lower is better")), \(row.pairs) pairs:")
            lines.append("  a \(Stats.describe(row.aYes, row.pairs))")
            lines.append("  b \(Stats.describe(row.bYes, row.pairs))")
            var verdict = "no difference shown at \(alpha)"
            if row.adjusted <= alpha {
                let aAhead = (row.onlyA > row.onlyB) == row.yesIsGood
                verdict = "\(aAhead ? "a" : "b") is ahead at \(alpha)"
            }
            lines.append("  discordant: a only \(row.onlyA), b only \(row.onlyB); McNemar exact p \(String(format: "%.4f", row.p)), Holm \(String(format: "%.4f", row.adjusted)): \(verdict)")
            if row.unpairedA + row.unpairedB > 0 {
                lines.append("  left out, in one pass only: a \(row.unpairedA), b \(row.unpairedB)")
            }
        }
        return lines
    }
}
