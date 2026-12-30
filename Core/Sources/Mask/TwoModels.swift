/// A model that says how likely an answer is, and so shows where it isn't sure.
public protocol Weighing: Picking {
    func likely(_ question: Question, of things: [String]) async throws -> [Double]
    /// For each note how likely each of its cases is, and last that none is.
    func likely(_ question: Question, in notes: [Note]) async throws -> [[Double]]
}

/// The two local models as one: a quick one that says how sure it is, and a careful one that reasons. Whose word counts is decided here and nowhere else.
public struct TwoModels: Picking {
    public enum Way: Sendable {
        /// The careful one's where the quick one is less than this from its bar, and it's asked only then.
        case unsure(within: Double)
        /// Both are asked everything, and where they part it's this one's: the careful one with more room to think, say.
        case parting(any Picking)
    }
    private let quick: any Weighing, careful: any Picking, way: Way
    public init(_ quick: any Weighing, _ careful: any Picking, _ way: Way) { (self.quick, self.careful, self.way) = (quick, careful, way) }

    public func picks(_ question: Question, from things: [String]) async throws -> Set<Int> {
        let found = try await settled(things.count, isYes: { $0 }) {
            try await quick.likely(question, of: things).map { ($0 >= question.least, abs($0 - question.least)) }
        } slowly: { model, _ in
            // Of all of them, however few are open: what it says of one hangs on what stands beside it.
            let picks = try await model.picks(question, from: things)
            return Dictionary(uniqueKeysWithValues: things.indices.map { ($0, picks.contains($0)) })
        }
        return Set(found.indices.filter { found[$0] })
    }

    public func cases(_ question: Question, in notes: [Note]) async throws -> [Case] {
        try await settled(notes.count, isYes: { $0 != .none }) {
            try await quick.likely(question, in: notes).map { likely in
                let none = likely.last ?? 1, own = likely.dropLast()
                return (none < 0.5 ? own.max().flatMap(own.firstIndex).map { .one($0) } ?? .none : .none, abs(none - 0.5))
            }
        } slowly: { model, open in Dictionary(uniqueKeysWithValues: zip(open, try await model.cases(question, in: open.map { notes[$0] }))) }
    }

    /// `quickly`: what the quick one says of each, and how far that is from its bar. `slowly`: what another one says of those that are open.
    private func settled<One: Sendable>(_ count: Int, isYes: (One) -> Bool, quickly: () async throws -> [(one: One, lead: Double)], slowly: @Sendable (any Picking, [Int]) async throws -> [Int: One]) async throws -> [One] {
        guard count > 0 else { return [] }
        let all = Array(0..<count), first: [(one: One, lead: Double)], open: [Int], judge: any Picking
        switch way {
        case .unsure(let within):
            first = try await quickly()
            (open, judge) = (all.filter { first[$0].lead < within }, careful)
        case .parting(let last):
            async let second = slowly(careful, all)
            first = try await quickly()
            let its = try await second
            (open, judge) = (all.filter { its[$0].map(isYes) != isYes(first[$0].one) }, last)
        }
        let settled = open.isEmpty ? [:] : try await slowly(judge, open)
        return all.map { open.contains($0) ? settled[$0] ?? first[$0].one : first[$0].one }
    }
}
