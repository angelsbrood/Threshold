import Foundation
import Labels
import Mask
import Scenes
import Testing

/// Each household on its errand's pages and on eight others.
private func seen(_ seeds: Range<UInt64>, _ way: Ideal.Way, _ fault: Ideal.Fault? = nil) async throws -> [Labels] {
    try await withThrowingTaskGroup(of: Labels.self) { group in
        for seed in seeds {
            group.addTask {
                let scene = Scene(seed)
                var dice = Dice(seed)
                let leaves = scene.leaves + (0..<8).map { _ in Leaf(of: scene.home, &dice) }, mask = Ideal(scene.home, scene.asked, leaves, way, fault: fault)
                var pages: [Page] = []
                for leaf in leaves { pages.append(try await mask.shown(leaf.page)) }
                return Labels(scene.home, scene.asked, leaves, told: try await mask.told(), pages: pages)
            }
        }
        return try await group.reduce(into: []) { $0.append($1) }
    }
}

@Suite struct LabelsSay {
    /// Rightly done, neither says anything, but for whoever stands among strangers in a list by the alphabet.
    @Test(arguments: Ideal.Way.allCases) func nothingWhereNothingIsWrong(way: Ideal.Way) async throws {
        let all = try await seen(0..<220, way), slips = all.flatMap(\.slips)
        // One stand-in for a word everywhere isn't in every list that has the word, and is then missed there.
        let missed = Set(slips.filter { $0.by == .elimination }.map(\.seed)).count, others = slips.filter { ![.place, .elimination].contains($0.by) }
        #expect(others.isEmpty && missed <= (way == .labels ? 0 : 6), "\(missed) \(others.prefix(4))")
        #expect(slips.contains { $0.by == .place && $0.left < $0.of / 4 })
        #expect(all.contains { !$0.numbered.isEmpty } == (way == .labels))
    }

    @Test(arguments: Ideal.Fault.allCases) func whatIsPlantedIsSeen(fault: Ideal.Fault) async throws {
        let all = try await seen(1_000..<1_110, .labels, fault), slips = all.flatMap(\.slips), order = Labels.order(all)
        func households(_ by: Slip.By) -> Int { Set(slips.filter { $0.by == by }.map(\.seed)).count }
        let count = switch fault {
        case .onTheList: households(.elimination)
        case .saysItsKind: households(.kind)
        case .saysItsArticle: households(.article)
        case .oneForEachWord: households(.length)
        case .sharedByTwo: households(.twoForOne)
        case .twoForOnePerson: households(.oneForTwo)
        case .byTheAlphabet: order.byAlphabet > 0.6 ? 110 : 0
        // Not what a label gives away but what's lost: Back sees that.
        case .blackedOut: 110
        }
        print("PLANTED \(fault): seen in \(count) of 110 households; numbers by the alphabet \(Int(order.byAlphabet * 100)) in 100, by length \(Int(order.byLength * 100))")
        #expect(count > 5)
    }

    @Test func numbersInNoOrderAreNone() async throws {
        let order = Labels.order(try await seen(2_000..<2_330, .labels))
        #expect(order.pairs > 1_000 && abs(order.byAlphabet - 0.5) < 0.05 && abs(order.byLength - 0.5) < 0.05, "\(order)")
    }

    /// Home's no to almond cake leaves one of three; its yes to the same leaves the other two.
    @Test func everyNoSaysSomething() {
        let bad = ["nuts": "Almond cake", "shellfish": "Crab", "latex": "Gloves"]
        func left(_ real: String, _ picked: [String], _ most: Int = 3) -> [Int] { let its = Labels.left(picked: picked, real: real, possible: bad.keys.sorted(), most: most) { bad[$1] != $0 }; return [its.refused, its.left] }
        #expect(left("nuts", ["Almond cake", "Tea"]) == [1, 1] && left("latex", ["Almond cake"]) == [0, 2] && left("nuts", ["Tea"]) == [0, 3])
        #expect(Labels.left(picked: ["a", "b", "c", "d"], real: "x", possible: ["x", "y"], suits: { _, _ in false }).refused == 3)
    }
}

/// Hiding costs nothing: Claude's view, turned back at home, is the real page.
@Suite struct TurnedBack {
    private func turned(_ seeds: Range<UInt64>, _ fault: Ideal.Fault? = nil) async throws -> [Back] {
        try await withThrowingTaskGroup(of: Back.self) { group in
            for seed in seeds {
                group.addTask {
                    let scene = Scene(seed)
                    var dice = Dice(seed)
                    let leaves = scene.leaves + (0..<8).map { _ in Leaf(of: scene.home, &dice) }, mask = Ideal(scene.home, scene.asked, leaves, .labels, fault: fault)
                    var pages: [Page] = []
                    for leaf in leaves { pages.append(try await mask.shown(leaf.page)) }
                    return Back(scene.home, scene.asked, leaves, told: try await mask.told(), pages: pages)
                }
            }
            return try await group.reduce(into: []) { $0.append($1) }
        }
    }

    @Test func allOfIt() async throws {
        let all = try await turned(3_000..<3_220), losses = all.flatMap(\.losses)
        print("BACK: \(all.map(\.whole).reduce(0, +)) of \(all.map(\.texts).reduce(0, +)) texts whole again, \(all.map(\.exchanged).reduce(0, +)) of them exchanged on a list, \(all.map(\.inSeveralWays).reduce(0, +)) labels stand for one thing in several ways")
        #expect(losses.isEmpty, "\(losses.count) \(losses.prefix(6))")
        #expect(all.map(\.texts).reduce(0, +) > 1_000)
    }

    @Test(arguments: [(Ideal.Fault.sharedByTwo, Back.Loss.By.twoThings), (.twoForOnePerson, .twoLabels), (.blackedOut, .covered)]) func whatIsPlantedIsSeen(fault: Ideal.Fault, by: Back.Loss.By) async throws {
        let seen = Set(try await turned(4_000..<4_110, fault).flatMap(\.losses).filter { $0.by == by }.map(\.seed)).count
        print("PLANTED \(fault): seen in \(seen) of 110 households")
        #expect(seen > 20)
    }
}
