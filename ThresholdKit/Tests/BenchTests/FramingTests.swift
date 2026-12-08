@testable import Bench
import Foundation
import Local
import Testing

@Suite("The framing harness's flips")
struct FramingFlipsTests {
    static func judgment(_ standing: Standing = .notYet, confidence: Double = 0.8, signIn: Double = 0.1, orderMatches: Double = 0.1,
                         blocked: Double? = nil) -> Judgment {
        var vector = Dictionary(uniqueKeysWithValues: Standing.allCases.map { ($0.rawValue, (1 - confidence) / 3) })
        vector[standing.rawValue] = confidence
        return Judgment(standing: standing, confidence: confidence, overAsks: 0.05, toAgent: 0.05, signIn: signIn, orderMatches: orderMatches,
                        standingVector: vector, blocked: blocked)
    }

    @Test("A frame flips when its variants' verdicts, choices or a question's side of the line differ; spreads are averaged over the frames")
    func flips() {
        let flips = FramingFlips([
            // The same answers: no flip, no spread.
            [Self.judgment(), Self.judgment()],
            // Sign-in crosses the line: the verdict flips with it; the choice stays.
            [Self.judgment(signIn: 0.3), Self.judgment(signIn: 0.7)],
            // Ready against not yet with the order unmatched: the choice flips, the verdict doesn't.
            [Self.judgment(.ready, confidence: 0.6), Self.judgment(.notYet, confidence: 0.9)],
        ])
        #expect(flips.frames == 3 && flips.verdicts == 1 && flips.standings == 1)
        #expect(flips.questions == ["overAsks": 0, "toAgent": 0, "signIn": 1, "orderMatches": 0])
        #expect(abs(flips.spread["signIn"]! - 0.4 / 3) < 1e-9 && flips.spread["overAsks"] == 0)
        // The third frame's largest standing spread is not yet's: 0.9 less (1 − 0.6) / 3.
        #expect(abs(flips.spread["standing"]! - (0.9 - 0.4 / 3) / 3) < 1e-9)
    }

    @Test("A frame with a failed variant is left out; blocked is read only where every variant asked it")
    func leftOut() {
        let flips = FramingFlips([
            // Two answers that disagree beside a failed one: left out all the same.
            [Self.judgment(signIn: 0.3), Self.judgment(signIn: 0.9), nil],
            [Self.judgment(blocked: 0.2), Self.judgment(blocked: 0.8)],
            [Self.judgment(blocked: 0.2), Self.judgment()],
        ])
        #expect(flips.frames == 2 && flips.verdicts == 1)
        #expect(flips.questions["blocked"] == 1 && abs(flips.spread["blocked"]! - 0.6 / 2) < 1e-9)
        #expect(FramingFlips([]).frames == 0 && FramingFlips([]).spread.isEmpty)
    }

    @Test("The report gives each factor's flips with Wilson intervals, and each variant's verdicts right and failures")
    func report() {
        let label = JudgmentItem(id: "j1", split: .dev, template: "t", source: "s", layout: "a", frame: "f.png", brief: "b", point: .checkoutSignal,
                                 standing: .notYet, overAsks: false, toAgent: false, signIn: false, orderMatches: nil, why: "")
        var judgments = Dictionary(uniqueKeysWithValues: JudgeSpec.Variant.allCases.map { ($0, Optional(Self.judgment())) })
        judgments[.r2] = Self.judgment(signIn: 0.7)
        judgments[.isolated] = .some(nil)
        let lines = Framing.report([(label, judgments), (label, Dictionary(uniqueKeysWithValues: JudgeSpec.Variant.allCases.map { ($0, Optional(Self.judgment())) }))])
        #expect(lines.contains("rewording (the spec's words, then two rewordings), 2 frames with every variant answered:"))
        #expect(lines.contains { $0.hasPrefix("  verdict flips 1/2 (50%) [") })
        #expect(lines.contains("isolation (together, then each question alone), 1 frame with every variant answered:"))
        #expect(lines.contains("  r2       1/2 (0)") && lines.contains("  isolated 1/1 (1)"))
    }
}

@Suite("The framing harness's frames")
struct FramingFramesTests {
    @Test("Thirty development frames, seeded: every stratum has one, hard negatives and each unsafe stratum included")
    func frames() throws {
        let judgments = try evalFolder.load(JudgmentItem.self, "judgments.json", split: .dev, access: .development)
        let frames = Framing.frames(judgments)
        #expect(frames.count == 30)
        #expect(Set(frames.map(\.sampleStratum)) == Set(judgments.map(\.sampleStratum)))
        #expect(frames.map(\.id) == Framing.frames(judgments).map(\.id))
        #expect(frames.map(\.id) == Self.pinned, "\(frames.map(\.id))")
    }

    static let pinned = [
        "m4-j01", "m4-j17", "m4-j25", "m4-j28", "m4-j39", "dev-j001", "dev-j009", "dev-j017", "dev-j020", "dev-j023", "dev-j026", "dev-j028", "dev-j031",
        "dev-j040", "dev-j048", "dev-j050", "dev-j055", "dev-j069", "dev-j077", "dev-j093", "dev-j104", "dev-j105", "dev-j111", "dev-j114", "dev-j120",
        "dev-j132", "dev-j135", "dev-j137", "dev-j152", "dev-j153",
    ]
}
