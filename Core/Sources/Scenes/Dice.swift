import Foundation

/// A draw that gives the same things each time it's started with the same number, so that a scenario is its seed.
public struct Dice: RandomNumberGenerator, Sendable {
    private var state: UInt64

    public init(_ seed: UInt64) { state = seed }

    /// SplitMix64.
    public mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }

    /// One of `things`, which can't be empty.
    mutating func one<T>(of things: [T]) -> T { things[Int.random(in: things.indices, using: &self)] }

    mutating func some<T>(_ count: Int, of things: [T]) -> [T] { Array(things.shuffled(using: &self).prefix(count)) }

    /// Yes, so many times in a hundred.
    mutating func chance(_ percent: Int) -> Bool { Int.random(in: 0..<100, using: &self) < percent }

    mutating func digits(_ count: Int) -> String { (0..<count).map { _ in String(Int.random(in: 0...9, using: &self)) }.joined() }
}
