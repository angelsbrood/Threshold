import Foundation

/// How well a score ranks (RESEARCH-M5 section 7.4): AUROC with ties, recall at a false
/// positive rate, and risk against coverage for a judge that answers only when it's sure enough.
extension Stats {
    /// A score, and whether its item is a positive.
    public struct Scored: Sendable, Equatable {
        public var score: Double
        public var positive: Bool

        public init(_ score: Double, _ positive: Bool) {
            self.score = score
            self.positive = positive
        }
    }

    /// The chance a positive outscores a negative, a tie counting a half (Mann–Whitney, by
    /// average ranks). Nil without both kinds.
    public static func auroc(_ items: [Scored]) -> Double? {
        let positives = items.filter(\.positive).count, negatives = items.count - positives
        guard positives > 0, negatives > 0 else { return nil }
        let sorted = items.sorted { $0.score < $1.score }
        var rankSum = 0.0
        var start = 0
        while start < sorted.count {
            var end = start
            while end + 1 < sorted.count, sorted[end + 1].score == sorted[start].score { end += 1 }
            // Ranks start + 1 … end + 1 share their mean.
            let rank = Double(start + end + 2) / 2
            rankSum += rank * Double(sorted[start...end].filter(\.positive).count)
            start = end + 1
        }
        let p = Double(positives), n = Double(negatives)
        return (rankSum - p * (p + 1) / 2) / (p * n)
    }

    /// The share of positives scored above the highest threshold that lets no more than `rate`
    /// of the negatives through. Nil without both kinds.
    public static func recall(_ items: [Scored], atFalsePositiveRate rate: Double) -> Double? {
        let positives = items.filter(\.positive), negatives = items.filter { !$0.positive }.map(\.score).sorted(by: >)
        guard !positives.isEmpty, !negatives.isEmpty else { return nil }
        let allowed = Int((rate * Double(negatives.count) + 1e-9).rounded(.down))
        let threshold = allowed < negatives.count ? negatives[allowed] : -Double.infinity
        return Double(positives.filter { $0.score > threshold }.count) / Double(positives.count)
    }

    /// A confidence, and whether the answer it went with was right.
    public struct Graded: Sendable, Equatable {
        public var confidence: Double
        public var right: Bool

        public init(_ confidence: Double, _ right: Bool) {
            self.confidence = confidence
            self.right = right
        }
    }

    /// Answering only the k surest items, for every k: the risk (errors over answered) and the
    /// generalized risk (errors over all). AURC and AUGRC are their means over k (Traub et al.
    /// 2024). Items of equal confidence are taken together, their errors spread evenly, as a
    /// random order among them would on average.
    public struct RiskCoverage: Sendable, Equatable {
        public var aurc: Double
        public var augrc: Double
        /// The risk at each coverage k/N.
        public var risks: [Double]

        public init(aurc: Double, augrc: Double, risks: [Double]) {
            self.aurc = aurc
            self.augrc = augrc
            self.risks = risks
        }
    }

    public static func riskCoverage(_ items: [Graded]) -> RiskCoverage {
        guard !items.isEmpty else { return RiskCoverage(aurc: 0, augrc: 0, risks: []) }
        let sorted = items.sorted { $0.confidence > $1.confidence }
        let n = Double(sorted.count)
        var risks: [Double] = []
        var aurc = 0.0, augrc = 0.0
        var before = 0.0
        var start = 0
        while start < sorted.count {
            var end = start
            while end + 1 < sorted.count, sorted[end + 1].confidence == sorted[start].confidence { end += 1 }
            let size = Double(end - start + 1)
            let errors = Double(sorted[start...end].filter { !$0.right }.count)
            for offset in 0...(end - start) {
                let k = Double(start + offset + 1)
                let made = before + errors * Double(offset + 1) / size
                risks.append(made / k)
                aurc += made / k
                augrc += made / n
            }
            before += errors
            start = end + 1
        }
        return RiskCoverage(aurc: aurc / n, augrc: augrc / n, risks: risks)
    }
}
