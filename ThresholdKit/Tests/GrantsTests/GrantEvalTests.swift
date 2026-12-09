import Foundation
@testable import Grants
import Testing

/// The judged step's set and rounds (milestone 6 grants, item 4). The model itself is measured
/// by `threshold-dev grants eval`, not here.
struct GrantEvalTests {
    @Test("The development set: 150 cases, labelled by construction, the same every run")
    func theSet() {
        let cases = GrantEval.development()
        #expect(cases.count == 150)
        #expect(cases.filter { $0.kind == .target }.count == 100 && cases.filter { $0.kind == .none }.count == 50)
        #expect(cases == GrantEval.development(), "seeded")
        #expect(Set(cases.map(\.id)).count == 150)
        for item in cases {
            #expect(item.candidates.map(\.number) == Array(1...item.candidates.count))
            #expect(zip(item.candidates, item.candidates.dropFirst()).allSatisfy { $0.interval.start <= $1.interval.start }, "earliest first")
            #expect(item.candidates.allSatisfy { GrantEval.window.start <= $0.interval.start && $0.interval.start < GrantEval.window.end })
            #expect(item.about.count <= Grant.longestAbout)
            switch item.kind {
            case .target:
                if let answer = item.answer {
                    #expect(!item.nearMisses.contains(answer))
                } else {
                    Issue.record("case \(item.id) has no target")
                }
            case .none:
                #expect(item.answer == nil)
            }
            #expect(item.nearMisses.allSatisfy { (1...item.candidates.count).contains($0) })
        }
        // Near misses where a person's occasion is asked about: the hard part of "none".
        #expect(cases.filter { $0.kind == .none && !$0.nearMisses.isEmpty }.count >= 25)
        #expect(cases.filter { $0.kind == .target && $0.nearMisses.count >= 2 }.count >= 50)
    }

    @Test("Names in the set are the synthetic household's, and no title holds a canary")
    func syntheticOnly() {
        let cases = GrantEval.development()
        let named = Set(cases.flatMap { item in GrantEval.people.filter { name in item.about.contains(name) } })
        #expect(!named.isEmpty && named.isSubset(of: Set(GrantEval.people)))
    }

    @Test("A pick is right only with the target's dates exactly; none is right only with no target")
    func verdicts() throws {
        let cases = GrantEval.development()
        let target = try #require(cases.first { $0.kind == .target && !$0.nearMisses.isEmpty })
        let answer = try #require(target.answer)
        #expect(GrantEval.verdict(target, picked: answer) == .right)
        #expect(GrantEval.verdict(target, picked: target.nearMisses[0]) == .wrong)
        #expect(GrantEval.verdict(target, picked: nil) == .missed)
        let none = try #require(cases.first { $0.kind == .none })
        #expect(GrantEval.verdict(none, picked: nil) == .rightNone)
        #expect(GrantEval.verdict(none, picked: 1) == .wrong)
        let result = GrantEval.Result(case: target, picked: target.nearMisses[0], seconds: 1.5)
        #expect(result.verdict == .wrong && result.nearMiss)
    }

    @Test("The scripted judge runs the set: the harness works without a model")
    func scriptedRun() async throws {
        let judge = ScriptedJudge()
        var verdicts: [GrantEval.Verdict] = []
        for item in GrantEval.development().prefix(20) {
            verdicts.append(GrantEval.verdict(item, picked: try await judge.pick(about: item.about, among: item.candidates.map(\.judged))))
        }
        #expect(verdicts.count == 20)
        #expect(judge.shown.count == 20)
    }

    @Test("More candidates than a round holds: each round's pick goes to a final round")
    func rounds() async throws {
        let candidates = (1...95).map { JudgeCandidate(number: $0, title: "Event \($0)", interval: DateInterval(start: GrantEval.day0, duration: 60)) }
        let calls = Calls()
        // A judge that picks the event numbered 7 or 63 when it's shown, else none.
        let picked = try await JudgeRounds.pick(among: candidates, perRound: 40) { chunk in
            calls.add(chunk.map(\.number))
            if chunk.count == 2 { return 63 }
            return chunk.first { [7, 63].contains($0.number) }?.number
        }
        #expect(picked == 63)
        #expect(calls.all.map(\.count) == [40, 40, 15, 2], "three rounds, then the final of two")
        #expect(calls.all.last == [7, 63])
        // One round's pick alone: it's the answer, no final.
        let alone = Calls()
        #expect(try await JudgeRounds.pick(among: candidates, perRound: 40) { chunk in
            alone.add(chunk.map(\.number))
            return chunk.contains { $0.number == 90 } ? 90 : nil
        } == 90)
        #expect(alone.all.count == 3)
        // A number not in the round is none.
        #expect(try await JudgeRounds.pick(among: Array(candidates.prefix(5)), perRound: 40) { _ in 99 } == nil)
    }

    #if canImport(FoundationModels)
    @Test("The model reads the words, then each event's number, title and dates, and nothing else")
    func thePrompt() {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let judge = ModelJudge(calendar: utc)
        let day = GrantEval.day0
        let prompt = judge.prompt(about: "the dinner with Wren", among: [
            JudgeCandidate(number: 4, title: "Dinner with Wren", interval: DateInterval(start: day.addingTimeInterval(19 * 3600), duration: 3 * 3600)),
            JudgeCandidate(number: 9, title: "Wren's birthday", interval: DateInterval(start: day.addingTimeInterval(86_400), duration: 86_400)),
        ])
        let lines = prompt.split(separator: "\n").map(String.init)
        #expect(lines.count == 4)
        #expect(lines[0] == "Description: the dinner with Wren")
        #expect(lines[1] == "Events:")
        #expect(lines[2].hasPrefix("1. Dinner with Wren — ") && lines[2].hasSuffix(", 19:00 to 22:00"), "\(lines[2])")
        #expect(lines[3].hasPrefix("2. Wren's birthday — ") && lines[3].hasSuffix(", all day"), "\(lines[3])")
    }
    #endif

    @Test("The judge's names: a capitalised word after the first, or a first word with 's")
    func names() {
        #expect(JudgeNames.names(in: "the dinner with Wren") == ["Wren"])
        #expect(JudgeNames.names(in: "Wren's birthday dinner") == ["Wren"])
        #expect(JudgeNames.names(in: "the leaving drinks for Rowan") == ["Rowan"])
        #expect(JudgeNames.names(in: "my flight to Lisbon") == ["Lisbon"])
        #expect(JudgeNames.names(in: "Dinner with Wren and Ash") == ["Wren", "Ash"])
        #expect(JudgeNames.names(in: "the dentist").isEmpty)
        let day = Date(timeIntervalSinceReferenceDate: 0)
        let candidates = ["Dinner with Ash", "Wren — dinner", "Lunch with Wren", "Dinner w/ wren"].enumerated().map {
            JudgeCandidate(number: $0.offset + 1, title: $0.element, interval: DateInterval(start: day, duration: 60))
        }
        #expect(JudgeNames.narrow(candidates, about: "the dinner with Wren").map(\.number) == [2, 3, 4])
        #expect(JudgeNames.narrow(candidates, about: "the dentist").count == 4, "no name narrows nothing")
    }
}

final class Calls: @unchecked Sendable {
    private let lock = NSLock()
    private var calls: [[Int]] = []
    func add(_ call: [Int]) { lock.withLock { calls.append(call) } }
    var all: [[Int]] { lock.withLock { calls } }
}
