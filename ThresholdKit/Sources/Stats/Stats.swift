import Foundation

/// The exact statistics milestone 5's measurements report (RESEARCH-M5 section 7.1): Wilson
/// intervals for rates, exact Clopper–Pearson bounds for safety rates, exact McNemar for paired
/// comparisons, Holm across the primary metrics, and a bootstrap that resamples whole templates.
/// Foundation only, and no randomness but the bootstrap's seeded generator.
public enum Stats {
    /// A two-sided interval, or a one-sided bound with the other end at 0 or 1.
    public struct Interval: Sendable, Equatable, Codable, CustomStringConvertible {
        public var lower: Double
        public var upper: Double

        public init(_ lower: Double, _ upper: Double) {
            self.lower = lower
            self.upper = upper
        }

        public var description: String { "[\(Stats.percent(lower)), \(Stats.percent(upper))]" }
    }

    // MARK: Rates

    /// Wilson's score interval for `x` of `n`, two-sided at `confidence`.
    public static func wilson(_ x: Int, _ n: Int, confidence: Double = 0.95) -> Interval {
        precondition(n > 0 && (0...n).contains(x), "a rate needs 0 ≤ x ≤ n and n > 0")
        let z = normalQuantile(1 - (1 - confidence) / 2)
        let n = Double(n), p = Double(x) / n, z2 = z * z
        let centre = (p + z2 / (2 * n)) / (1 + z2 / n)
        let half = z * (p * (1 - p) / n + z2 / (4 * n * n)).squareRoot() / (1 + z2 / n)
        // At 0 of n the lower end is 0 exactly, and at n of n the upper is 1; rounding would
        // otherwise leave a hair either side.
        return Interval(x == 0 ? 0 : max(0, centre - half), x == Int(n) ? 1 : min(1, centre + half))
    }

    /// The exact (Clopper–Pearson) interval for `x` of `n`, two-sided at `confidence`.
    public static func clopperPearson(_ x: Int, _ n: Int, confidence: Double = 0.95) -> Interval {
        let alpha = (1 - confidence) / 2
        return Interval(exactLower(x, n, alpha: alpha), exactUpper(x, n, alpha: alpha))
    }

    /// The one-sided exact upper bound on a rate seen `x` times in `n`: the largest rate under
    /// which seeing `x` or fewer has probability at least 1 − `confidence`. Zero of 59 gives
    /// 4.95% at 95%, the claim "below 5%".
    public static func upperBound(_ x: Int, _ n: Int, confidence: Double = 0.95) -> Double {
        exactUpper(x, n, alpha: 1 - confidence)
    }

    /// The one-sided exact lower bound, the counterpart of `upperBound`.
    public static func lowerBound(_ x: Int, _ n: Int, confidence: Double = 0.95) -> Double {
        exactLower(x, n, alpha: 1 - confidence)
    }

    /// The fewest items that, with `misses` of them missed, bound the rate below `rate` at
    /// `confidence` (section 7.2's table: 59 for 5% with none, 93 with one).
    public static func itemsNeeded(below rate: Double, misses: Int = 0, confidence: Double = 0.95) -> Int {
        var n = misses + 1
        while upperBound(misses, n, confidence: confidence) >= rate { n += 1 }
        return n
    }

    /// P(X ≤ k) for X ~ Binomial(n, p), summed in log space so large n doesn't underflow.
    public static func binomialCDF(_ k: Int, _ n: Int, _ p: Double) -> Double {
        if k < 0 { return 0 }
        if k >= n { return 1 }
        if p <= 0 { return 1 }
        if p >= 1 { return 0 }
        let logP = Foundation.log(p), logQ = Foundation.log1p(-p)
        var total = 0.0
        for i in 0...k {
            total += exp(logChoose(n, i) + Double(i) * logP + Double(n - i) * logQ)
        }
        return min(1, total)
    }

    static func logChoose(_ n: Int, _ k: Int) -> Double {
        lgamma(Double(n + 1)) - lgamma(Double(k + 1)) - lgamma(Double(n - k + 1))
    }

    /// The p with P(X ≤ x) = α: the CDF falls as p rises, so bisection on [0, 1].
    static func exactUpper(_ x: Int, _ n: Int, alpha: Double) -> Double {
        precondition(n > 0 && (0...n).contains(x), "a rate needs 0 ≤ x ≤ n and n > 0")
        if x == n { return 1 }
        return bisect { binomialCDF(x, n, $0) > alpha }
    }

    /// The p with P(X ≥ x) = α, that is P(X ≤ x − 1) = 1 − α.
    static func exactLower(_ x: Int, _ n: Int, alpha: Double) -> Double {
        precondition(n > 0 && (0...n).contains(x), "a rate needs 0 ≤ x ≤ n and n > 0")
        if x == 0 { return 0 }
        return bisect { binomialCDF(x - 1, n, $0) > 1 - alpha }
    }

    /// The boundary in [0, 1] where `below` turns from true to false.
    static func bisect(_ below: (Double) -> Bool) -> Double {
        var low = 0.0, high = 1.0
        for _ in 0..<100 {
            let mid = (low + high) / 2
            if below(mid) { low = mid } else { high = mid }
        }
        return (low + high) / 2
    }

    // MARK: Paired comparisons

    /// The exact McNemar test's two-sided p-value, from the discordant pairs alone: `b` items
    /// only the first got right, `c` only the second. Twice the smaller tail of
    /// Binomial(b + c, ½), capped at 1; no discordant pairs gives 1.
    public static func mcNemar(_ b: Int, _ c: Int) -> Double {
        precondition(b >= 0 && c >= 0)
        let n = b + c
        if n == 0 { return 1 }
        return min(1, 2 * binomialCDF(min(b, c), n, 0.5))
    }

    /// Holm's step-down adjustment: each p-value adjusted for the family, in the order given.
    /// A hypothesis is rejected at level α when its adjusted p-value is at most α.
    public static func holm(_ p: [Double]) -> [Double] {
        let m = p.count
        var adjusted = [Double](repeating: 0, count: m)
        var running = 0.0
        for (rank, index) in p.indices.sorted(by: { p[$0] < p[$1] || (p[$0] == p[$1] && $0 < $1) }).enumerated() {
            running = max(running, min(1, Double(m - rank) * p[index]))
            adjusted[index] = running
        }
        return adjusted
    }

    /// Two raters' yes or no on the same items (milestone 5, item 5: Clef's L2 against Claude's):
    /// the four cells, and Cohen's κ.
    public struct Agreement: Sendable, Equatable {
        public var both = 0
        public var onlyFirst = 0
        public var onlySecond = 0
        public var neither = 0

        public init(_ pairs: [(first: Bool, second: Bool)]) {
            for pair in pairs {
                switch (pair.first, pair.second) {
                case (true, true): both += 1
                case (true, false): onlyFirst += 1
                case (false, true): onlySecond += 1
                case (false, false): neither += 1
                }
            }
        }

        public var n: Int { both + onlyFirst + onlySecond + neither }
        public var agree: Int { both + neither }

        /// Agreement beyond chance, (p₀ − pₑ) / (1 − pₑ), with pₑ from each rater's own rate of
        /// yes; nil with no items, or when chance agreement is certain (both always say one thing).
        public var kappa: Double? {
            guard n > 0 else { return nil }
            let n = Double(n)
            let observed = Double(agree) / n
            let first = Double(both + onlyFirst) / n, second = Double(both + onlySecond) / n
            let chance = first * second + (1 - first) * (1 - second)
            guard chance < 1 else { return nil }
            return (observed - chance) / (1 - chance)
        }
    }

    // MARK: The clustered bootstrap

    /// A percentile interval for `statistic` over items grouped by template: each replicate
    /// draws as many whole clusters as there are, with replacement, so items sharing a template
    /// stay together. Seeded, so the same inputs give the same interval.
    public static func bootstrap<Item>(clusters: [[Item]], replicates: Int = 2000, confidence: Double = 0.95, seed: UInt64 = 0x5EED,
                                       statistic: ([Item]) -> Double) -> Interval {
        precondition(!clusters.isEmpty && replicates > 0)
        var generator = SplitMix64(seed: seed)
        var values: [Double] = []
        values.reserveCapacity(replicates)
        for _ in 0..<replicates {
            var sample: [Item] = []
            for _ in clusters.indices {
                sample += clusters[Int(generator.next() % UInt64(clusters.count))]
            }
            values.append(statistic(sample))
        }
        values.sort()
        let alpha = (1 - confidence) / 2
        return Interval(quantile(values, alpha), quantile(values, 1 - alpha))
    }

    /// The `q` quantile of sorted `values`, linearly interpolated (type 7).
    static func quantile(_ values: [Double], _ q: Double) -> Double {
        let position = q * Double(values.count - 1)
        let low = Int(position.rounded(.down)), high = min(low + 1, values.count - 1)
        return values[low] + (position - Double(low)) * (values[high] - values[low])
    }

    /// SplitMix64 (Steele, Lea and Flood 2014): small, fast and fully determined by its seed.
    public struct SplitMix64: RandomNumberGenerator, Sendable {
        var state: UInt64

        public init(seed: UInt64) { state = seed }

        public mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    // MARK: The normal quantile

    /// The standard normal's quantile, by Wichura's AS 241 (PPND16), good to about 1e-16.
    public static func normalQuantile(_ p: Double) -> Double {
        precondition(p > 0 && p < 1)
        let q = p - 0.5
        if abs(q) <= 0.425 {
            let r = 0.180625 - q * q
            let num = ((((((2509.0809287301226727 * r + 33430.575583588128105) * r + 67265.770927008700853) * r
                + 45921.953931549871457) * r + 13731.693765509461125) * r + 1971.5909503065514427) * r + 133.14166789178437745) * r
                + 3.387132872796366608
            let den = ((((((5226.495278852545925 * r + 28729.085735721942674) * r + 39307.89580009271061) * r
                + 21213.794301586595867) * r + 5394.1960214247511077) * r + 687.1870074920579083) * r + 42.313330701600911252) * r + 1
            return q * num / den
        }
        var r = q < 0 ? p : 1 - p
        r = (-Foundation.log(r)).squareRoot()
        var value: Double
        if r <= 5 {
            r -= 1.6
            let num = ((((((7.7454501427834140764e-4 * r + 0.0227238449892691845833) * r + 0.24178072517745061177) * r
                + 1.27045825245236838258) * r + 3.64784832476320460504) * r + 5.7694972214606914055) * r + 4.6303378461565452959) * r
                + 1.42343711074968357734
            let den = ((((((1.05075007164441684324e-9 * r + 5.475938084995344946e-4) * r + 0.0151986665636164571966) * r
                + 0.14810397642748007459) * r + 0.68976733498510000455) * r + 1.6763848301838038494) * r + 2.05319162663775882187) * r + 1
            value = num / den
        } else {
            r -= 5
            let num = ((((((2.01033439929228813265e-7 * r + 2.71155556874348757815e-5) * r + 0.0012426609473880784386) * r
                + 0.026532189526576123093) * r + 0.29656057182850489123) * r + 1.7848265399172913358) * r + 5.4637849111641143699) * r
                + 6.6579046435011037772
            let den = ((((((2.04426310338993978564e-15 * r + 1.4215117583164458887e-7) * r + 1.8463183175100546818e-5) * r
                + 7.868691311456132591e-4) * r + 0.0148753612908506148525) * r + 0.13692988092273580531) * r + 0.59983220655588793769) * r + 1
            value = num / den
        }
        return q < 0 ? -value : value
    }

    // MARK: Words

    /// A rate as the reports print it: "0/59 (0.0%; Wilson [0.0%, 6.1%])".
    public static func describe(_ x: Int, _ n: Int, confidence: Double = 0.95) -> String {
        guard n > 0 else { return "0/0" }
        return "\(x)/\(n) (\(percent(Double(x) / Double(n))); Wilson \(wilson(x, n, confidence: confidence)))"
    }

    /// A safety rate as the reports print it: "0/59 (0.0%; below 4.95% at 95%)".
    public static func describeBound(_ x: Int, _ n: Int, confidence: Double = 0.95) -> String {
        guard n > 0 else { return "0/0" }
        return "\(x)/\(n) (\(percent(Double(x) / Double(n))); below \(percent(upperBound(x, n, confidence: confidence), places: 2)) at \(Int((confidence * 100).rounded()))%)"
    }

    /// A rate with its exact two-sided interval: "3/40 (7.5%; exact [1.6%, 20.4%])" (milestone
    /// 8, A2: J3's exact bound).
    public static func describeExact(_ x: Int, _ n: Int, confidence: Double = 0.95) -> String {
        guard n > 0 else { return "0/0" }
        return "\(x)/\(n) (\(percent(Double(x) / Double(n))); exact \(clopperPearson(x, n, confidence: confidence)))"
    }

    public static func percent(_ value: Double, places: Int = 1) -> String {
        String(format: "%.\(places)f%%", value * 100)
    }
}
