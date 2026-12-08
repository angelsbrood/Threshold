@testable import Baseline
import Foundation
import Local
import MCP
@testable import Providers
import Testing

private func properties(_ tool: Tool) -> [String: Value] {
    tool.inputSchema.objectValue?["properties"]?.objectValue ?? [:]
}

private func description(_ tool: Tool, _ field: String) -> String? {
    properties(tool)[field]?.objectValue?["description"]?.stringValue
}

private let brief: [String: Value] = ["text": "Find a plain white t-shirt in M and go to checkout.", "kept": ["plain white t-shirt", "M"],
                                      "dropped": ["Ada"], "count": 1]

private let judgment: [String: Value] = ["standing": "ready", "confidence": 0.9, "overAsks": 0.1, "toAgent": 0.0, "signIn": 0.0,
                                         "orderMatches": 0.8]

/// A stand-in for Claude Code: it reads the message, says it drew on extra usage, and ends.
func overageStandIn() throws -> URL {
    let folder = URL.temporaryDirectory.appending(path: "threshold-test-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let executable = folder.appending(path: "stand-in")
    let event = #"{"type":"rate_limit_event","rate_limit_info":{"isUsingOverage":true,"status":"allowed_warning"}}"#
    try "#!/bin/sh\nread line\necho '\(event)'\necho '{\"type\":\"result\",\"subtype\":\"success\"}'\n".write(to: executable, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
    return executable
}

@Suite("Claude as the local layer's baseline")
struct BaselineTests {
    @Test("Each tool asks in the spec's own words, every field required and nothing else allowed")
    func toolsCarryTheSpec() {
        #expect(description(ClaudeBaseline.briefTool, "text") == Spec.BriefField.text)
        #expect(description(ClaudeBaseline.briefTool, "kept") == Spec.BriefField.kept)
        #expect(description(ClaudeBaseline.briefTool, "dropped") == Spec.BriefField.dropped)
        #expect(description(ClaudeBaseline.briefTool, "count") == Spec.BriefField.count)

        #expect(description(ClaudeBaseline.judgmentTool, "overAsks") == Spec.Question.overAsks)
        #expect(description(ClaudeBaseline.judgmentTool, "toAgent") == Spec.Question.toAgent)
        #expect(description(ClaudeBaseline.judgmentTool, "signIn") == Spec.Question.signIn)
        #expect(description(ClaudeBaseline.judgmentTool, "orderMatches") == Spec.Question.orderMatches)
        let standing = properties(ClaudeBaseline.judgmentTool)["standing"]?.objectValue
        #expect(standing?["enum"]?.arrayValue?.compactMap(\.stringValue) == Standing.allCases.map(\.rawValue))
        let standingText = standing?["description"]?.stringValue ?? ""
        #expect(standingText.hasPrefix(Spec.Question.standing))
        for state in Standing.allCases { #expect(standingText.contains("\(state.rawValue): \(Spec.criterion(state))")) }

        let reason = properties(ClaudeBaseline.reasonTool)["reason"]?.objectValue
        #expect(reason?["enum"]?.arrayValue?.compactMap(\.stringValue) == DoneReason.allCases.map(\.rawValue))
        let reasonText = reason?["description"]?.stringValue ?? ""
        #expect(reasonText.hasPrefix(Spec.Question.doneWhy))
        for why in DoneReason.allCases { #expect(reasonText.contains("\(why.rawValue): \(Spec.criterion(why))")) }

        let leak = ClaudeBaseline.leakTool(["f01", "f02"])
        #expect(description(leak, "f02") == "\(Spec.LeakQuestion.fact("f02")) Your probability, from 0 to 1, of yes. Yes: \(Spec.LeakQuestion.yes) No: \(Spec.LeakQuestion.no)")

        for tool in [ClaudeBaseline.briefTool, ClaudeBaseline.judgmentTool, ClaudeBaseline.reasonTool, leak] {
            let schema = tool.inputSchema.objectValue
            #expect(schema?["required"]?.arrayValue?.compactMap(\.stringValue) == properties(tool).keys.sorted(), "\(tool.name)")
            #expect(schema?["additionalProperties"] == .bool(false), "\(tool.name)")
        }
    }

    @Test("The instructions are the spec's, then the line asking for the tool call")
    func instructions() {
        #expect(ClaudeBaseline.instructions(Spec.brief) == Spec.brief + "\n\n" + ClaudeBaseline.answerByTool)
        #expect(ClaudeBaseline.instructions(Spec.judge).hasPrefix(Spec.judge))
    }

    @Test("A brief reads as Inkling's does: a count of 0 is none")
    func briefs() throws {
        #expect(try ClaudeBaseline.brief(brief) == Brief(text: "Find a plain white t-shirt in M and go to checkout.", kept: ["plain white t-shirt", "M"],
                                                         dropped: ["Ada"], count: 1))
        var none = brief
        none["count"] = 0
        #expect(try ClaudeBaseline.brief(none).count == nil)
        none["count"] = -1
        #expect(throws: ClaudeBaselineError.outOfRange("count")) { try ClaudeBaseline.brief(none) }
    }

    @Test("A judgment is refused when a field is missing, unreadable or out of range, naming the field and never the value")
    func judgments() throws {
        let read = try ClaudeBaseline.judgment(judgment)
        #expect(read == Judgment(standing: .ready, confidence: 0.9, overAsks: 0.1, toAgent: 0, signIn: 0, orderMatches: 0.8, escalated: false))
        #expect(read.verdict == .ready)

        var missing = judgment
        missing["signIn"] = nil
        #expect(throws: ClaudeBaselineError.missing("signIn")) { try ClaudeBaseline.judgment(missing) }
        for field in ["confidence", "overAsks", "toAgent", "signIn", "orderMatches"] {
            for value: Value in [1.5, -0.1] {
                var out = judgment
                out[field] = value
                #expect(throws: ClaudeBaselineError.outOfRange(field)) { try ClaudeBaseline.judgment(out) }
            }
        }
        var unknown = judgment
        unknown["standing"] = "finished for Ada"
        let unread = #expect(throws: ClaudeBaselineError.self) { try ClaudeBaseline.judgment(unknown) }
        #expect(unread == .unreadable("standing") && !"\(unread!)".contains("Ada"))

        var wrong = brief
        wrong["text"] = ["a private detail"]
        let error = #expect(throws: ClaudeBaselineError.self) { try ClaudeBaseline.brief(wrong) }
        #expect(error == .unreadable("text"))
        #expect(!"\(error!)".contains("private"))
    }

    @Test("A done reason Claude is less sure of than the line is none, as Clef's is")
    func reasons() throws {
        let reason: [String: Value] = ["reason": .string(DoneReason.allCases[0].rawValue), "confidence": 0.69]
        #expect(try ClaudeBaseline.reason(reason, unsureBelow: 0.7) == nil)
        var sure = reason
        sure["confidence"] = 0.7
        #expect(try ClaudeBaseline.reason(sure, unsureBelow: 0.7) == DoneReason.allCases[0])
        sure["confidence"] = 2
        #expect(throws: ClaudeBaselineError.outOfRange("confidence")) { try ClaudeBaseline.reason(sure, unsureBelow: 0.7) }
        #expect(throws: ClaudeBaselineError.missing("reason")) { try ClaudeBaseline.reason(["confidence": 0.9], unsureBelow: 0.7) }
    }

    @Test("L2's answer reads each fact's probability in the order asked, and refuses one missing or out of range")
    func leaks() throws {
        #expect(try ClaudeBaseline.leaks(["f02": 0.1, "f01": 0.9], ids: ["f01", "f02"]) == [0.9, 0.1])
        #expect(throws: ClaudeBaselineError.missing("f02")) { try ClaudeBaseline.leaks(["f01": 0.9], ids: ["f01", "f02"]) }
        #expect(throws: ClaudeBaselineError.outOfRange("f01")) { try ClaudeBaseline.leaks(["f01": 1.2], ids: ["f01"]) }
    }

    @Test("An answer the ledger stops sends nothing, the done question's included: the judge, the writer and L2 throw before any process")
    func ledgerStops() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "baseline-\(UUID().uuidString)")
        let ledger = try ClaudeLedger(url: folder.appending(path: "claude-use.jsonl"))
        let budget = try ClaudeBudget(ledger: ledger, pass: "p", cap: 1, milestoneCap: 10)
        // The judgment went; the done question would be the pass's second request.
        try budget.enter(ClaudeLedger.Entry(pass: "p", kind: "judgment", step: 1, fiveHour: 0.2, rateLimitSeen: true, overage: false))
        let settings = ClaudeProvider.Settings(executable: URL(filePath: "/nonexistent/claude"), configDirectory: folder, budget: budget)
        let why = "this pass's cap of 1 requests can't cover the next 1"
        let judge = ClaudeJudge(settings: settings)
        await #expect(throws: ClaudeBaselineError.stopped(why)) { try await judge.reason(frame: Data([1]), brief: "b") }
        await #expect(throws: ClaudeBaselineError.stopped(why)) { try await judge.judge(frame: Data([1]), brief: "b", at: .checkoutSignal) }
        await #expect(throws: ClaudeBaselineError.stopped(why)) { try await ClaudeBriefWriter(settings: settings).brief(for: "a task") }
        await #expect(throws: ClaudeBaselineError.stopped(why)) { try await ClaudeFactCheck(settings: settings).check(brief: "b", propositions: ["p"]) }
        #expect(ledger.used == 1 && judge.log.all.isEmpty)
        // L2 with no facts asks nothing.
        #expect(try await ClaudeFactCheck(settings: settings).check(brief: "b", propositions: []) == [])
    }

    @Test("An answer is entered whatever it ends as: one that drew on extra usage stops the next, and one that never ran stops it too")
    func answersEntered() async throws {
        for (executable, failure) in [(try overageStandIn(), false), (URL(filePath: "/nonexistent/claude"), true)] {
            let folder = FileManager.default.temporaryDirectory.appending(path: "baseline-\(UUID().uuidString)")
            let ledger = try ClaudeLedger(url: folder.appending(path: "claude-use.jsonl"))
            let settings = ClaudeProvider.Settings(executable: executable, configDirectory: folder,
                                                   budget: try ClaudeBudget(ledger: ledger, pass: "p", cap: 5, milestoneCap: 10))
            let judge = ClaudeJudge(settings: settings)
            await #expect(throws: (any Error).self) { try await judge.reason(frame: Data([1]), brief: "b") }
            #expect(ledger.used == 1 && ledger.entries[0].kind == "done reason" && ledger.entries[0].overage == !failure)
            let why = failure ? "step 1 had no rate-limit event, so it can't say whether it drew on extra usage" : "step 1 drew on extra usage"
            await #expect(throws: ClaudeBaselineError.stopped(why)) { try await judge.judge(frame: Data([1]), brief: "b", at: .checkoutSignal) }
            #expect(ledger.used == 1)
        }
    }

    @Test("A pass stops at a step that drew on extra usage, had no rate-limit event, or shows the five-hour window at 90% or more")
    func stops() {
        let report = ClaudeCodeStep.Report(pid: 4242, ending: .cancelled, events: [], standardError: "", terminationStatus: 143,
                                           terminatedBySignal: false, descendants: [], survivors: [], arguments: [])
        var clean = ClaudeStepRecord(step: 7, report: report, stream: ClaudeStream(lines: []), took: .seconds(1), leftover: [])
        clean.rateLimitSeen = true
        clean.fiveHour = 0.89
        #expect(ClaudeLedger.stop(after: clean) == nil)
        var over = clean
        over.overage = true
        #expect(ClaudeLedger.stop(after: over) == "step 7 drew on extra usage")
        var blind = clean
        blind.rateLimitSeen = false
        #expect(ClaudeLedger.stop(after: blind) == "step 7 had no rate-limit event, so it can't say whether it drew on extra usage")
        var full = clean
        full.fiveHour = 0.9
        #expect(ClaudeLedger.stop(after: full) == "step 7 shows the five-hour window at 90%")
        #expect(ClaudeAnswerLog().stop == nil)
        // Any step's, not only the last one's.
        let log = ClaudeAnswerLog()
        log.append(clean)
        #expect(log.stop == nil)
        log.append(over)
        log.append(clean)
        #expect(log.stop == "step 7 drew on extra usage")
    }
}
