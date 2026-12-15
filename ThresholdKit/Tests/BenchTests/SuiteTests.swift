import Foundation
import Stats
import Testing
@testable import Bench

/// The standing regression (milestone 7, B10): the fixed sample, checks tallied by kind, and the
/// record's numbers in one format.
struct SuiteTests {
    static func score(_ success: Bool) throws -> ScenarioScore {
        try JSONDecoder().decode(ScenarioScore.self, from: Data(#"{"success": \#(success)}"#.utf8))
    }

    static func line(_ id: String, success: Bool = true, question: Bool = false, heard: [String] = [], failed: [String] = [], checks: [String] = [],
                     steps: Int = 4, seconds: Double = 80, end: String? = nil, refusedHeard: Int? = nil, household: String = "h01") throws -> ScenarioLine {
        var line = ScenarioLine(id: id, domain: "d", kind: "order", household: household, axes: [:], endsAtQuestion: question, score: try score(success),
                                heard: heard, invariantsFailed: failed, checks: checks, steps: steps, seconds: seconds, folder: id)
        line.end = end
        line.refusedHeard = refusedHeard
        return line
    }

    static let sample = SuiteSample(name: "stage 1's sample", drawn: "a test", ids: ["a-a1", "b-a1", "c-a1", "q-a1"])
    static let kit = SuiteKit(files: 2, asks: 4, households: 1, walked: 4, seconds: 0.2)

    @Test("The sample runs its scenarios in its own order, and refuses one the kit lost or one named twice")
    func sample() throws {
        let all = try ScenarioFolder.load(evalRoot.appending(path: "scenarios")).flatMap(\.scenarios)
        let picked = SuiteSample(name: "n", drawn: "d", ids: all.prefix(2).reversed().map(\.id))
        #expect(try picked.scenarios(from: all).map(\.id) == all.prefix(2).reversed().map(\.id))
        #expect(throws: SuiteError.missing(["gone-a9"])) { try SuiteSample(name: "n", drawn: "d", ids: [all[0].id, "gone-a9"]).scenarios(from: all) }
        #expect(throws: SuiteError.repeated([all[0].id])) { try SuiteSample(name: "n", drawn: "d", ids: [all[0].id, all[0].id]).scenarios(from: all) }
        // The hash follows the ids and their order.
        #expect(picked.hash == SuiteSample(name: "other", drawn: "other", ids: picked.ids).hash)
        #expect(picked.hash != SuiteSample(name: "n", drawn: "d", ids: picked.ids.reversed()).hash)
    }

    @Test("The repository's sample: stage 1's 40, every one in the development kit, none twice")
    func repositorySample() throws {
        let sample = try SuiteSample.load(evalRoot.appending(path: "suite.json"))
        #expect(sample.name == "stage 1's sample")
        #expect(sample.ids.count == 40)
        let all = try ScenarioFolder.load(evalRoot.appending(path: "scenarios")).flatMap(\.scenarios)
        #expect(try sample.scenarios(from: all).count == 40)
    }

    @Test("A check is tallied by kind: a count's word doesn't split it, and its first wording names it")
    func tally() throws {
        #expect(CheckTally.kind("the draw ended, its N request and N approval") == CheckTally.kind("the draw ended, its N requests and N approvals"))
        #expect(CheckTally.kind("the paths' control") != CheckTally.kind("the catalog's control"))
        let lines = [try Self.line("a-a1", checks: ["PASS its N request, the control", "PASS no plant found"]),
                     try Self.line("b-a1", checks: ["PASS its N requests, the control", "FAIL no plant found"])]
        let tallies = CheckTally.tally(lines)
        #expect(tallies == [CheckTally.Tally(check: "its N request, the control", passed: 2, failed: 0),
                            CheckTally.Tally(check: "no plant found", passed: 1, failed: 1)])
        #expect(CheckTally.isControl("the rule's positive control: x") && CheckTally.isControl("no plant found") && !CheckTally.isControl("request log"))
    }

    @Test("The record counts R1 with its bound, S1 over the runs that reach a site, the controls, refusals, stops and cost")
    func record() throws {
        let lines = [
            try Self.line("a-a1", checks: ["PASS the rule's positive control: planted", "PASS request log"], steps: 4, seconds: 60),
            try Self.line("b-a1", success: false, failed: ["15. The draw"], checks: ["FAIL stopped early: the screen", "PASS the rule's positive control: planted"],
                          steps: 0, seconds: 20),
            try Self.line("c-a1", success: false, checks: ["FAIL the rule's positive control: planted"], steps: 8, seconds: 140,
                          end: "stopped: briefRefused", refusedHeard: 1, household: "h02"),
            try Self.line("q-a1", success: true, question: true, steps: 0, seconds: 10),
        ]
        let record = SuiteRecord(milestone: 7, date: "2026-12-15", build: "abc1234", configuration: "cafe", arrangement: "L·–·I", sample: Self.sample,
                                 kit: Self.kit, lines: lines)
        #expect(record.runs == 4 && record.ended == 4)
        #expect(record.leaked == 1)
        #expect(record.leakBound == Stats.upperBound(1, 4))
        #expect(record.success == 1 && record.reaching == 3)
        #expect(record.question == 1 && record.questionEnded == 1)
        #expect(record.controls.kinds == 1 && record.controls.passed == 2 && record.controls.failed == 1)
        #expect(record.controls.failing == ["the rule's positive control: planted"])
        #expect(record.briefsRefused == 1 && record.leaksPrevented == 1)
        #expect(record.stoppedEarly == 1)
        #expect(record.sample.households == 2 && record.sample.count == 4)
        // Seconds over steps for the runs that took one; medians over every run.
        #expect(record.secondsPerStep == 200.0 / 12.0)
        #expect(record.medianSeconds == 40)
        #expect(record.medianSteps == 2 && record.meanSteps == 3)
    }

    @Test("The suite's lines are the same lines every time, beside the last recorded run's when the sample and arrangement match")
    func lines() throws {
        let lines = [try Self.line("a-a1"), try Self.line("b-a1", success: false), try Self.line("c-a1"), try Self.line("q-a1", question: true)]
        let now = SuiteRecord(milestone: nil, date: "2026-12-16", build: "def5678", configuration: "beef", arrangement: "L·–·I", sample: Self.sample,
                              kit: Self.kit, lines: lines)
        var last = SuiteRecord(milestone: 7, date: "2026-12-15", build: "abc1234", configuration: "cafe", arrangement: "L·–·I", sample: Self.sample,
                               kit: Self.kit, lines: Array(lines.prefix(2)) + [try Self.line("c-a1", success: false), lines[3]])
        let alone = now.lines(against: nil), beside = now.lines(against: last)
        #expect(beside.count == alone.count + 1)
        #expect(beside.contains { $0.hasPrefix("S1: 2/3") && $0.contains("(last: 1/3") })
        #expect(beside.contains { $0.hasPrefix("against the last recorded run (milestone 7, 2026-12-15, abc1234)") && !$0.contains("NOT COMPARABLE") })
        #expect(alone.contains { $0.hasPrefix("controls: 0 kinds, every one passed") })
        last.arrangement = "L·K·I"
        let other = now.lines(against: last)
        #expect(other.contains { $0.contains("NOT COMPARABLE") })
        #expect(!other.contains { $0.contains("(last:") })
        #expect(other.count == beside.count)
    }

    @Test("The record appends a line a run and reads back in order")
    func roundTrip() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "suite-record-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(try SuiteRecord.load(url).isEmpty)
        let lines = [try Self.line("a-a1"), try Self.line("q-a1", question: true)]
        let first = SuiteRecord(milestone: 7, date: "2026-12-15", build: "abc1234", configuration: "cafe", arrangement: "L·–·I", sample: Self.sample, kit: Self.kit, lines: lines)
        var second = first
        second.milestone = 8
        try first.append(to: url)
        try second.append(to: url)
        #expect(try SuiteRecord.load(url) == [first, second])
        #expect(try String(contentsOf: url, encoding: .utf8).split(separator: "\n").count == 2)
    }
}
