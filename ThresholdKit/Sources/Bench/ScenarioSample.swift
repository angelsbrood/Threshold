import Foundation

/// Stage 1's stratified sample (milestone 7, B7: "three scenarios a cell, about 40 in all"):
/// every axis value and every domain covered at least `least` times where the scenarios hold
/// that many, chosen greedily from a seeded order, then filled to `count` from the domains
/// least picked. A question-ended scenario counts for its cells but the kind's, as in the
/// coverage report; the only "before" turns are theirs, so the sample holds `least` of them
/// (they stop before any room, and S1 leaves them out), and the filling takes none. The same
/// scenarios, settings and seed always give the same sample, in the scenarios' order.
public enum ScenarioSample {
    /// A scenario's cells: "axis:value" for each axis (the kind's left out for one that ends at
    /// the question) and "domain:<domain>".
    public static func cells(_ scenario: Scenario) -> [String] {
        Taxonomy.Axis.allCases.filter { $0 != .kind || !scenario.endsAtQuestion }.map { "\($0.rawValue):\(scenario.value($0))" }
            + ["domain:\(scenario.domain.rawValue)"]
    }

    public static func stratified(_ scenarios: [Scenario], least: Int = 3, count: Int = 40, seed: UInt64 = 0x5EED) -> [Scenario] {
        guard count < scenarios.count else { return scenarios }
        let order = Sample.shuffled(scenarios.sorted { $0.id < $1.id }, seed: seed)
        // What each cell can have: `least`, or every scenario holding it when fewer do.
        var available: [String: Int] = [:]
        for scenario in scenarios { for cell in cells(scenario) { available[cell, default: 0] += 1 } }
        var deficit = available.mapValues { min(least, $0) }
        var chosen: [Scenario] = [], picked = Set<String>()
        func take(_ scenario: Scenario) {
            chosen.append(scenario)
            picked.insert(scenario.id)
            for cell in cells(scenario) { deficit[cell] = max(0, (deficit[cell] ?? 0) - 1) }
        }
        // The scenario filling the most open cells, a rare cell counting for more; ties go to the
        // seeded order.
        while deficit.values.contains(where: { $0 > 0 }) {
            var best: (scenario: Scenario, gain: Double)?
            for scenario in order where !picked.contains(scenario.id) {
                let gain = cells(scenario).reduce(0.0) { sum, cell in (deficit[cell] ?? 0) > 0 ? sum + 1 / Double(available[cell] ?? 1) : sum }
                if gain > (best?.gain ?? 0) { best = (scenario, gain) }
            }
            guard let best else { break }
            take(best.scenario)
        }
        // Then to `count`, from the domains least picked.
        while chosen.count < count {
            var picks: [Taxonomy.Domain: Int] = [:]
            for scenario in chosen { picks[scenario.domain, default: 0] += 1 }
            guard let next = order.filter({ !picked.contains($0.id) && !$0.endsAtQuestion }).min(by: { (picks[$0.domain] ?? 0) < (picks[$1.domain] ?? 0) })
            else { break }
            take(next)
        }
        return scenarios.filter { picked.contains($0.id) }
    }
}
