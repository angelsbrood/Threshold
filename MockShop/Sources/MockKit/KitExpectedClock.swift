import Facts
import Foundation

extension KitExpected {
    /// The times of day `expected` admits, in minutes from midnight (milestone 9, A4): from its
    /// latest `atLeast` clock to its earliest `atMost` one, inclusive, an `equal` clock both;
    /// nil when no fact holds a clock. Read by relation and value, whatever the label, for a walk
    /// that chooses a time by its time of day alone.
    public static func clockWindow(_ expected: [KitExpected]) -> ClosedRange<Int>? {
        var low: Int?, high: Int?
        for fact in expected {
            guard fact.values.count == 1, case .clock(let clock) = fact.values[0] else { continue }
            switch fact.relation {
            case .atLeast: low = max(low ?? 0, clock.minutes)
            case .atMost: high = min(high ?? 24 * 60 - 1, clock.minutes)
            case .equal: (low, high) = (max(low ?? 0, clock.minutes), min(high ?? 24 * 60 - 1, clock.minutes))
            default: continue
            }
        }
        guard low != nil || high != nil else { return nil }
        let (from, to) = (low ?? 0, high ?? 24 * 60 - 1)
        return from <= to ? from...to : nil
    }
}
