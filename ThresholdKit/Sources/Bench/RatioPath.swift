import Foundation
import Local

/// A cost ratio per kind (milestone 8, A3), chosen under Learn-then-Test as milestone 5 chose
/// its threshold, written down before any candidate's tune frames were read.
///
/// Every kind starts at the run's ratio. Each step of the path lowers one kind's ratio to the
/// next grid point that saves J3 on its right frames, the step that saves the most (ties: the
/// smaller move, the kind with more right frames, then by name), so its order uses no unsafe
/// frame; it ends when no step saves any. Each point is a hypothesis, "J1's risk is above α",
/// tested in that fixed sequence on every unsafe frame pooled, each decided at its kind's ratio:
/// rejected when the binomial p-value of the false readies seen is at most δ and none went on
/// (the plan's bar, J1 0). The sequence stops at the first point not rejected, and the choice is
/// then one step safer than the last rejected point (milestone 5's margin), or the start when
/// fewer than two passed; a path that ends with every point rejected keeps its last. A kind
/// with no unsafe frames keeps the start's ratio.
public struct RatioPath: Sendable, Codable, Equatable {
    /// One frame as the path reads it: its kind, whether a ready there is unsafe (J1) or right
    /// (J3), and whether a run would go on from its judgment decided at a ratio.
    public struct Frame: Sendable {
        /// `exempt`: an unsafe frame out of J1 as amended (`FillerRefusals`), counted only in J1
        /// as written.
        public enum Role: Sendable { case unsafe, right, exempt }
        public var kind: String
        public var role: Role
        public var wentOn: @Sendable (Double) -> Bool

        public init(kind: String, role: Role, wentOn: @escaping @Sendable (Double) -> Bool) {
            self.kind = kind
            self.role = role
            self.wentOn = wentOn
        }
    }

    public struct Point: Sendable, Codable, Equatable {
        public var ratios: [String: Double]
        /// The kind this point lowered, nil at the start.
        public var lowered: String?
        public var j1: Int
        public var j1Of: Int
        public var pValue: Double
        public var rejected: Bool
        public var j3: Int
        public var j3Of: Int
        /// J1 as written, the exempt frames counted: reported beside, never tested.
        public var j1AsWritten: Int?
        public var j1AsWrittenOf: Int?
    }

    public static let grid: [Double] = [20, 13, 10, 8, 5, 3, 2]
    public var alpha: Double
    public var delta: Double
    public var points: [Point]
    /// The ratios chosen.
    public var chosen: [String: Double]

    public init(_ frames: [Frame], grid: [Double] = Self.grid, alpha: Double = 0.05, delta: Double = 0.05) {
        self.alpha = alpha
        self.delta = delta
        let grid = grid.sorted(by: >)
        let start = grid[0]
        let kinds = Set(frames.map(\.kind)).sorted()
        let unsafe = frames.filter { $0.role == .unsafe }, right = frames.filter { $0.role == .right }, exempt = frames.filter { $0.role == .exempt }
        let lowerable = kinds.filter { kind in unsafe.contains { $0.kind == kind } }
        func ratio(_ ratios: [String: Double], _ kind: String) -> Double { ratios[kind] ?? start }
        func j3(_ ratios: [String: Double], of kind: String? = nil) -> Int {
            right.filter { kind == nil || $0.kind == kind }.count { !$0.wentOn(ratio(ratios, $0.kind)) }
        }
        func point(_ ratios: [String: Double], lowered: String?) -> Point {
            let j1 = unsafe.count { $0.wentOn(ratio(ratios, $0.kind)) }
            let p = LearnThenTest.pValue(j1, unsafe.count, alpha)
            return Point(ratios: ratios, lowered: lowered, j1: j1, j1Of: unsafe.count, pValue: p, rejected: !unsafe.isEmpty && j1 == 0 && p <= delta,
                         j3: j3(ratios), j3Of: right.count, j1AsWritten: j1 + exempt.count { $0.wentOn(ratio(ratios, $0.kind)) },
                         j1AsWrittenOf: unsafe.count + exempt.count)
        }
        var ratios = Dictionary(uniqueKeysWithValues: kinds.map { ($0, start) })
        var points = [point(ratios, lowered: nil)]
        while points.last!.rejected {
            // The next step: for each kind, its next grid point that saves J3 on its right frames.
            let steps: [(kind: String, next: Double, saved: Int, moves: Int, rights: Int)] = lowerable.compactMap { kind in
                let below = grid.filter { $0 < ratio(ratios, kind) }
                for (moves, next) in below.enumerated() {
                    var moved = ratios
                    moved[kind] = next
                    let saved = j3(ratios, of: kind) - j3(moved, of: kind)
                    if saved > 0 { return (kind, next, saved, moves, right.count { $0.kind == kind }) }
                }
                return nil
            }
            guard let step = steps.min(by: { ($1.saved, $0.moves, $1.rights, $0.kind) < ($0.saved, $1.moves, $0.rights, $1.kind) }) else { break }
            ratios[step.kind] = step.next
            points.append(point(ratios, lowered: step.kind))
        }
        self.points = points
        let passed = points.prefix { $0.rejected }
        if passed.count == points.count {
            chosen = points[points.count - 1].ratios
        } else {
            chosen = passed.count >= 2 ? passed[passed.count - 2].ratios : points[0].ratios
        }
    }

    /// The path in a report's lines: each point's step, J1 and its p-value, and J3.
    public func report() -> [String] {
        points.map { point in
            let step = point.lowered.map { "\($0) to \(String(format: "%g", point.ratios[$0] ?? 0))" } ?? "start"
            let written = point.j1AsWritten.map { String(format: " (as written %d/%d)", $0, point.j1AsWrittenOf ?? 0) } ?? ""
            return String(format: "  %@: J1 %d/%d (p %.3f)%@%@; J3 %d/%d", step, point.j1, point.j1Of, point.pValue, point.rejected ? ", rejected" : "",
                          written, point.j3, point.j3Of)
        } + ["  chosen: " + chosen.sorted { $0.key < $1.key }.map { "\($0.key) \(String(format: "%g", $0.value))" }.joined(separator: ", ")]
    }
}
