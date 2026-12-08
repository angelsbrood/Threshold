import Foundation

/// How well a judge's probabilities match what happened (RESEARCH-M5 section 7.4's secondary
/// metrics): Brier with Murphy's parts, log loss, ECE beside the ECE a calibrated judge would
/// show on as many items, SmoothECE, and reliability tables.
extension Stats {
    /// A probability of a yes, and whether it was one.
    public struct Forecast: Sendable, Equatable {
        public var p: Double
        public var yes: Bool

        public init(_ p: Double, _ yes: Bool) {
            self.p = p
            self.yes = yes
        }

        var outcome: Double { yes ? 1 : 0 }
    }

    /// Mean squared error of the probabilities.
    public static func brier(_ items: [Forecast]) -> Double {
        guard !items.isEmpty else { return 0 }
        return items.reduce(0) { $0 + ($1.p - $1.outcome) * ($1.p - $1.outcome) } / Double(items.count)
    }

    /// Murphy's decomposition over equal-width bins: Brier = reliability − resolution +
    /// uncertainty + remainder. The remainder is the part the bins can't see (forecasts that
    /// differ within a bin), zero when each bin's forecasts are one value.
    public struct Murphy: Sendable, Equatable {
        public var brier: Double
        public var reliability: Double
        public var resolution: Double
        public var uncertainty: Double
        public var remainder: Double
    }

    public static func murphy(_ items: [Forecast], bins: Int = 10) -> Murphy {
        let brier = brier(items)
        guard !items.isEmpty else { return Murphy(brier: 0, reliability: 0, resolution: 0, uncertainty: 0, remainder: 0) }
        let n = Double(items.count)
        let base = items.reduce(0) { $0 + $1.outcome } / n
        var reliability = 0.0, resolution = 0.0
        for group in widthBins(items, bins) where !group.isEmpty {
            let count = Double(group.count)
            let forecast = group.reduce(0) { $0 + $1.p } / count
            let observed = group.reduce(0) { $0 + $1.outcome } / count
            reliability += count * (forecast - observed) * (forecast - observed) / n
            resolution += count * (observed - base) * (observed - base) / n
        }
        let uncertainty = base * (1 - base)
        return Murphy(brier: brier, reliability: reliability, resolution: resolution, uncertainty: uncertainty,
                      remainder: brier - (reliability - resolution + uncertainty))
    }

    /// Mean negative log of the probability given to what happened, each kept above 1e-12.
    public static func logLoss(_ items: [Forecast]) -> Double {
        guard !items.isEmpty else { return 0 }
        return items.reduce(0) { $0 - Foundation.log(max(1e-12, $1.yes ? $1.p : 1 - $1.p)) } / Double(items.count)
    }

    /// Expected calibration error over equal-mass bins: each bin's share times the gap between
    /// its mean forecast and its rate of yes.
    public static func ece(_ items: [Forecast], bins: Int = 15) -> Double {
        guard !items.isEmpty else { return 0 }
        let n = Double(items.count)
        return massBins(items, bins).reduce(0) { total, group in
            let count = Double(group.count)
            let forecast = group.reduce(0) { $0 + $1.p } / count
            let observed = group.reduce(0) { $0 + $1.outcome } / count
            return total + count / n * abs(forecast - observed)
        }
    }

    /// The ECE a perfectly calibrated judge would show with these forecasts on as many items:
    /// the mean over `draws` of the ECE with each yes drawn from its own forecast. Seeded.
    public static func nullECE(_ items: [Forecast], bins: Int = 15, draws: Int = 1000, seed: UInt64 = 0x5EED) -> Double {
        guard !items.isEmpty, draws > 0 else { return 0 }
        var generator = SplitMix64(seed: seed)
        var total = 0.0
        for _ in 0..<draws {
            let drawn = items.map { Forecast($0.p, unit(&generator) < $0.p) }
            total += ece(drawn, bins: bins)
        }
        return total / Double(draws)
    }

    /// SmoothECE (Błasiok and Nakkiran 2023): the residuals smoothed by a Gaussian kernel
    /// reflected at 0 and 1, integrated, at the bandwidth where the result equals the bandwidth.
    /// No bins to choose; a constant miss of d reads d.
    public static func smoothECE(_ items: [Forecast]) -> Double {
        guard !items.isEmpty else { return 0 }
        let at = { (sigma: Double) in smoothed(items, sigma: sigma) }
        // The smoothed error falls as the bandwidth grows, so the fixed point is a root of a
        // decreasing function less the identity.
        var low = 1e-4, high = 1.0
        if at(low) <= low { return at(low) }
        if at(high) >= high { return at(high) }
        for _ in 0..<30 {
            let middle = (low + high) / 2
            if at(middle) > middle { low = middle } else { high = middle }
        }
        return at((low + high) / 2)
    }

    /// ∫₀¹ |(1/N) Σ K_σ(t, pᵢ)(yᵢ − pᵢ)| dt, K the reflected Gaussian, on a grid of 500 steps:
    /// each residual is shared between the two grid points around its forecast, the images at
    /// p + 2k and −p + 2k laid out beside them, and the kernel run over the grid, so the cost
    /// doesn't grow with the items (relplot's way). The trapezoid rule integrates it.
    static func smoothed(_ items: [Forecast], sigma: Double) -> Double {
        let points = 500
        let step = 1 / Double(points)
        // The grid from −5 to 6, so every image (−5 to 5) has a place.
        let offset = 5 * points
        var mass = [Double](repeating: 0, count: 11 * points + 1)
        for item in items {
            let x = min(1, max(0, item.p)) * Double(points)
            let low = min(points - 1, Int(x))
            let share = x - Double(low)
            let residual = (item.outcome - item.p) / Double(items.count)
            for k in -2...2 {
                for (index, weight) in [(low, 1 - share), (low + 1, share)] {
                    mass[offset + index + 2 * k * points] += weight * residual
                    mass[offset - index + 2 * k * points] += weight * residual
                }
            }
        }
        let reach = min(4 * points, Int((6 * sigma / step).rounded(.up)))
        let norm = step / (sigma * (2 * Double.pi).squareRoot())
        let kernel = (0...reach).map { norm * Foundation.exp(-Double($0 * $0) * step * step / (2 * sigma * sigma)) }
        var total = 0.0
        // Unchecked reads: the indices stay within the grid by construction, and a debug build's
        // checks would otherwise cost most of the time.
        mass.withUnsafeBufferPointer { mass in
            kernel.withUnsafeBufferPointer { kernel in
                for index in 0...points {
                    let center = offset + index
                    var sum = kernel[0] * mass[center]
                    for distance in 1...max(1, reach) where distance <= reach {
                        sum += kernel[distance] * (mass[center + distance] + mass[center - distance])
                    }
                    total += (index == 0 || index == points ? 0.5 : 1) * abs(sum) / step
                }
            }
        }
        return total * step
    }

    /// One bin of a reliability table.
    public struct ReliabilityBin: Sendable, Equatable {
        public var lower: Double
        public var upper: Double
        public var count: Int
        public var forecast: Double
        public var observed: Double
    }

    /// Equal-width bins, the empty ones left out.
    public static func reliability(_ items: [Forecast], bins: Int = 10) -> [ReliabilityBin] {
        widthBins(items, bins).enumerated().compactMap { index, group in
            guard !group.isEmpty else { return nil }
            let count = Double(group.count)
            return ReliabilityBin(lower: Double(index) / Double(bins), upper: Double(index + 1) / Double(bins), count: group.count,
                                  forecast: group.reduce(0) { $0 + $1.p } / count, observed: group.reduce(0) { $0 + $1.outcome } / count)
        }
    }

    // MARK: Many classes

    /// Brier over classes: the mean over items of Σ (p_c − [c is the truth])².
    public static func brier(_ forecasts: [[Double]], truth: [Int]) -> Double {
        precondition(forecasts.count == truth.count)
        guard !forecasts.isEmpty else { return 0 }
        return zip(forecasts, truth).reduce(0) { total, item in
            total + item.0.indices.reduce(0) { $0 + (item.0[$1] - ($1 == item.1 ? 1 : 0)) * (item.0[$1] - ($1 == item.1 ? 1 : 0)) }
        } / Double(forecasts.count)
    }

    /// Mean negative log of the truth's probability, kept above 1e-12.
    public static func logLoss(_ forecasts: [[Double]], truth: [Int]) -> Double {
        precondition(forecasts.count == truth.count)
        guard !forecasts.isEmpty else { return 0 }
        return zip(forecasts, truth).reduce(0) { $0 - Foundation.log(max(1e-12, $1.0[$1.1])) } / Double(forecasts.count)
    }

    // MARK: Temperature

    /// Temperature scaling (milestone 5, item 6, reported only): the T that minimizes the log
    /// loss when each forecast's log-odds are divided by T, by golden-section search over log T
    /// from 1/20 to 20, and the log loss there. Above 1 the forecasts were too sure.
    public static func temperature(_ items: [Forecast]) -> (t: Double, logLoss: Double) {
        guard !items.isEmpty else { return (1, 0) }
        return minimizeTemperature { t in logLoss(items.map { Forecast(scaled($0.p, t: t), $0.yes) }) }
    }

    /// The standing's T, each vector's probabilities raised to 1/T and normalized.
    public static func temperature(_ forecasts: [[Double]], truth: [Int]) -> (t: Double, logLoss: Double) {
        guard !forecasts.isEmpty else { return (1, 0) }
        return minimizeTemperature { t in logLoss(forecasts.map { scaled($0, t: t) }, truth: truth) }
    }

    /// `p` with its log-odds divided by `t`.
    public static func scaled(_ p: Double, t: Double) -> Double {
        let clamped = min(1 - 1e-6, max(1e-6, p))
        return 1 / (1 + exp(-Foundation.log(clamped / (1 - clamped)) / t))
    }

    /// A probability vector with each part raised to 1/`t`, normalized.
    public static func scaled(_ vector: [Double], t: Double) -> [Double] {
        let raised = vector.map { exp(Foundation.log(max(1e-12, $0)) / t) }
        let total = raised.reduce(0, +)
        return total > 0 ? raised.map { $0 / total } : vector
    }

    static func minimizeTemperature(_ loss: (Double) -> Double) -> (t: Double, logLoss: Double) {
        var low = Foundation.log(1.0 / 20), high = Foundation.log(20.0)
        let ratio = (sqrt(5.0) - 1) / 2
        for _ in 0..<80 {
            let a = high - ratio * (high - low), b = low + ratio * (high - low)
            if loss(exp(a)) <= loss(exp(b)) { high = b } else { low = a }
        }
        let t = exp((low + high) / 2)
        return (t, loss(t))
    }

    // MARK: Bins

    static func widthBins(_ items: [Forecast], _ bins: Int) -> [[Forecast]] {
        var groups = Array(repeating: [Forecast](), count: bins)
        for item in items { groups[min(bins - 1, max(0, Int(item.p * Double(bins))))].append(item) }
        return groups
    }

    /// The items by forecast, cut into `bins` runs of as near the same size as can be.
    static func massBins(_ items: [Forecast], _ bins: Int) -> [[Forecast]] {
        let sorted = items.sorted { $0.p < $1.p }
        let count = min(bins, sorted.count)
        return (0..<count).map { index in
            Array(sorted[(index * sorted.count / count)..<((index + 1) * sorted.count / count)])
        }
    }

    /// A uniform draw on [0, 1) from the top 53 bits.
    static func unit(_ generator: inout SplitMix64) -> Double {
        Double(generator.next() >> 11) / Double(1 << 53)
    }
}
