@testable import Bench
import Foundation
import Testing

private struct Thing: SetItem {
    var id: String
    var split: Split = .dev
    var template: String
    var source = "generated"
    var stratum: String
}

/// 30 in a, 15 in b, 5 in c, ids interleaved so the set's order isn't the strata's.
private let things: [Thing] = (0..<50).map { index in
    let stratum = index % 10 == 9 ? "c" : index % 10 < 6 ? "a" : "b"
    return Thing(id: String(format: "t%02d", index), template: "x\(index)", stratum: stratum)
}

/// The seeded, stratified sample of a Claude pass (milestone 5, item 5).
@Suite("The stratified sample")
struct SampleTests {
    @Test("Shares by largest remainder, one per stratum at least, in the set's order, the same for the same seed")
    func shares() {
        let sample = Sample.stratified(things, count: 10, by: \.stratum)
        let counts = Dictionary(grouping: sample, by: \.stratum).mapValues(\.count)
        // One each, then 7 by what's left (29, 14, 4 of 47): 4.32, 2.09, 0.60 → 4, 2, 1.
        #expect(counts == ["a": 5, "b": 3, "c": 2])
        #expect(sample.map(\.id) == sample.map(\.id).sorted())
        #expect(Sample.stratified(things, count: 10, by: \.stratum).map(\.id) == sample.map(\.id))
        #expect(Sample.stratified(things, count: 10, seed: 7, by: \.stratum).map(\.id) != sample.map(\.id))
        #expect(Sample.stratified(things.reversed(), count: 10, by: \.stratum).map(\.id) == sample.map(\.id).reversed())
    }

    @Test("Fewer than the strata gets one from as many, seeded; the whole set or more gets everything; none gets nothing")
    func edges() {
        let two = Sample.stratified(things, count: 2, by: \.stratum)
        #expect(two.count == 2 && Set(two.map(\.stratum)).count == 2)
        #expect(Sample.stratified(things, count: 50, by: \.stratum).count == 50)
        #expect(Sample.stratified(things, count: 80, by: \.stratum).count == 50)
        #expect(Sample.stratified(things, count: 0, by: \.stratum).isEmpty)
        let all = Sample.stratified(things, count: 49, by: \.stratum)
        #expect(all.count == 49 && Set(all.map(\.id)).count == 49)
    }

    @Test("The shuffle is a seeded permutation")
    func shuffle() {
        let numbers = Array(0..<20)
        #expect(Sample.shuffled(numbers, seed: 3).sorted() == numbers)
        #expect(Sample.shuffled(numbers, seed: 3) == Sample.shuffled(numbers, seed: 3))
        #expect(Sample.shuffled(numbers, seed: 3) != numbers)
    }
}
