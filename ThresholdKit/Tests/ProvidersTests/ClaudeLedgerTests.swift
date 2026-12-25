import Foundation
@testable import Providers
import Testing

private func ledger() throws -> ClaudeLedger {
    try ClaudeLedger(url: FileManager.default.temporaryDirectory.appending(path: "ledger-\(UUID().uuidString)/claude-use.jsonl"))
}

private func entry(_ pass: String = "p", step: Int = 1, fiveHour: Double? = 0.2, at time: Date = Date(), seen: Bool = true, overage: Bool = false) -> ClaudeLedger.Entry {
    ClaudeLedger.Entry(time: time, pass: pass, kind: "judgment", step: step, fiveHour: fiveHour, sevenDay: 0.1, rateLimitSeen: seen, overage: overage)
}

/// A stand-in for Claude Code: it reads the message, says it drew on extra usage, and ends.
func overageStandIn() throws -> URL {
    let folder = URL.temporaryDirectory.appending(path: "threshold-test-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let executable = folder.appending(path: "stand-in")
    let event = #"{"type":"rate_limit_event","rate_limit_info":{"isUsingOverage":true,"status":"allowed_warning"}}"#
    try "#!/bin/sh\nprintf '{\"module\":\"\(ClaudeStepModule.version)\",\"claude\":\"2.1.334\"}' > in-place\nread line\necho '\(event)'\necho '{\"type\":\"result\",\"subtype\":\"success\"}'\n".write(to: executable, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
    return executable
}

/// Milestone 5's ledger of Claude requests (decision 5): about 400 in all, in stopping passes.
@Suite("Claude's ledger")
struct ClaudeLedgerTests {
    @Test("Each request is one line with no text; another ledger on the file reads them all")
    func lines() throws {
        let first = try ledger()
        try first.append(entry(step: 1))
        try first.append(ClaudeLedger.Entry(pass: "p", kind: "L2", step: 2, rateLimitSeen: false, overage: false, failure: "the step timed out"))
        let second = try ClaudeLedger(url: first.url)
        #expect(second.used == 2 && second.entries.map(\.kind) == ["judgment", "L2"])
        #expect(second.entries[1].failure == "the step timed out" && second.entries[1].fiveHour == nil)
        let keys = try String(contentsOf: first.url, encoding: .utf8).split(separator: "\n").map {
            Set((try JSONSerialization.jsonObject(with: Data($0.utf8)) as! [String: Any]).keys)
        }
        #expect(keys[0] == ["time", "pass", "kind", "step", "fiveHour", "sevenDay", "rateLimitSeen", "overage"])
    }

    @Test("A pass stops on extra usage anywhere, its own last request with no rate-limit event, the five-hour window at 90% within five hours, and either cap, sized by what the next item needs")
    func stops() {
        let now = Date()
        func stop(_ entries: [ClaudeLedger.Entry], asked: [ClaudeLedger.Entry] = [], cap: Int? = 10, needing: Int = 1) -> String? {
            ClaudeBudget.stop(entries, asked: asked, cap: cap, needing: needing, now: now, milestoneCap: 6)
        }
        let clean = entry(at: now)
        #expect(stop([clean]) == nil)
        // Another pass's extra usage stops every pass after it.
        #expect(stop([entry("q", overage: true), clean]) == "a request of q drew on extra usage: nothing more goes without the person's yes")
        // A request with no rate-limit event stops its own pass; another pass's failure doesn't.
        let blind = entry(step: 3, seen: false)
        #expect(stop([blind], asked: [blind]) == "step 3 had no rate-limit event, so it can't say whether it drew on extra usage")
        #expect(stop([blind]) == nil)
        #expect(stop([entry(fiveHour: 0.9, at: now.addingTimeInterval(-60))]) == "the five-hour window was at 90% at the last request")
        #expect(stop([entry(fiveHour: 0.89, at: now)]) == nil)
        // Five hours on, the window has moved.
        #expect(stop([entry(fiveHour: 0.95, at: now.addingTimeInterval(-5 * 3600 - 1))]) == nil)
        // The milestone's 6: five used leaves room for one request, not two.
        let five = Array(repeating: clean, count: 5)
        #expect(stop(five) == nil)
        #expect(stop(five, needing: 2) == "the milestone's 6 Claude requests can't cover the next 2")
        #expect(stop(five + [clean]) == "the milestone's 6 Claude requests can't cover the next 1")
        // The pass's own cap, counting only its requests.
        #expect(stop([clean, clean], asked: [clean, clean], cap: 3) == nil)
        #expect(stop([clean, clean], asked: [clean, clean], cap: 3, needing: 2) == "this pass's cap of 3 requests can't cover the next 2")
        #expect(stop([clean, clean, clean], asked: [clean, clean, clean], cap: 3) == "this pass's cap of 3 requests can't cover the next 1")
        #expect(stop([clean, clean, clean], asked: [clean, clean, clean], cap: nil) == nil)
    }

    @Test("A pass whose cap the ledger can't cover never starts, nor one after extra usage; each request it enters counts")
    func budget() throws {
        let ledger = try ledger()
        for step in 1...3 { try ledger.append(entry("before", step: step)) }
        #expect(throws: ClaudeBudgetError.notEnough(asked: 3, left: 2)) { try ClaudeBudget(ledger: ledger, pass: "p", cap: 3, milestoneCap: 5) }
        let budget = try ClaudeBudget(ledger: ledger, pass: "p", cap: 2, milestoneCap: 5)
        #expect(budget.stop(needing: 2) == nil && budget.requests == 0)
        try budget.enter(entry())
        #expect(budget.requests == 1 && ledger.used == 4)
        #expect(budget.stop(needing: 2) == "the milestone's 5 Claude requests can't cover the next 2")
        #expect(budget.stop() == nil)
        try budget.enter(entry(overage: true))
        #expect(budget.stop() == "a request of p drew on extra usage: nothing more goes without the person's yes")
        #expect(throws: ClaudeBudgetError.stopped("a request of p drew on extra usage: nothing more goes without the person's yes")) {
            try ClaudeBudget(ledger: ledger, pass: "next", cap: 0, milestoneCap: 50)
        }
    }

    @Test("What a pass entered since a run began: its own lines from that second on, and no answer from a ledger that can't be read whole")
    func requestsSince() throws {
        let ledger = try ledger()
        let start = Date(timeIntervalSince1970: 1_800_000_000.7)
        for (pass, seconds) in [("run", -60.0), ("run", -1.7), ("another", 5)] {
            try ledger.append(ClaudeLedger.Entry(time: start + seconds, pass: pass, kind: "run step", step: 1, rateLimitSeen: true, overage: false))
        }
        #expect(ledger.requests(of: "run", since: start) == 0)
        // The file holds whole seconds: a line entered 0.1 s after the start reads as before it.
        try ledger.append(ClaudeLedger.Entry(time: start + 0.1, pass: "run", kind: "run step", step: 1, rateLimitSeen: true, overage: false))
        #expect(ledger.requests(of: "run", since: start) == 1 && ledger.requests(of: "another", since: start) == 1)
        let handle = try FileHandle(forWritingTo: ledger.url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("{\"pass\":\"run\"\n".utf8))
        try handle.close()
        #expect(ledger.requests(of: "run", since: start) == nil && ledger.used == 4, "a line that can't be read could be anyone's")
        try FileManager.default.removeItem(at: ledger.url)
        #expect(ledger.requests(of: "run", since: start) == nil && ledger.used == 0)
    }

    @Test("A run's step the ledger stops sends nothing: no process, no request logged, nothing entered")
    @MainActor
    func runStep() async throws {
        let ledger = try ledger()
        let budget = try ClaudeBudget(ledger: ledger, pass: "run", cap: 1, milestoneCap: 10)
        try budget.enter(entry("run"))
        let folder = FileManager.default.temporaryDirectory.appending(path: "ledger-run-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let provider = ClaudeProvider(settings: .init(executable: URL(filePath: "/nonexistent/claude"), configDirectory: folder, budget: budget))
        let log = try RequestLog(url: folder.appending(path: "requests.jsonl"))
        let frame = Frame(png: Data([0x89, 0x50, 0x4E, 0x47]), width: 1280, height: 800)
        let request = StepRequest(step: 2, instructions: "i", brief: "Find a plain white t-shirt.", history: [], screenshot: frame)
        await #expect(throws: ClaudeStepError.stopped("this pass's cap of 1 requests can't cover the next 1")) {
            try await provider.step(request, log: log)
        }
        let records = provider.records
        #expect(ledger.used == 1 && records.isEmpty)
        #expect(((try? String(contentsOf: folder.appending(path: "requests.jsonl"), encoding: .utf8)) ?? "").isEmpty)
    }

    @Test("A run's step is entered whatever it ends as: one that drew on extra usage stops the next, and one that never ran stops it too")
    @MainActor
    func runStepsEntered() async throws {
        let frame = Frame(png: Data([0x89, 0x50, 0x4E, 0x47]), width: 1280, height: 800)
        let request = StepRequest(step: 1, instructions: "i", brief: "Find a plain white t-shirt.", history: [], screenshot: frame)
        for (executable, failure) in [(try overageStandIn(), false), (URL(filePath: "/nonexistent/claude"), true)] {
            let ledger = try ledger()
            let budget = try ClaudeBudget(ledger: ledger, pass: "run", cap: 5, milestoneCap: 10)
            let folder = ledger.url.deletingLastPathComponent()
            let provider = ClaudeProvider(settings: .init(executable: executable, configDirectory: folder, budget: budget, account: ClaudeAccount(address: "synthetic.person@example.test")))
            let log = try RequestLog(url: folder.appending(path: "requests.jsonl"))
            await #expect(throws: (any Error).self) { try await provider.step(request, log: log) }
            #expect(ledger.used == 1 && ledger.entries[0].kind == "run step" && ledger.entries[0].pass == "run")
            #expect(ledger.entries[0].overage == !failure && ledger.entries[0].rateLimitSeen == !failure)
            let why = failure ? "step 1 had no rate-limit event, so it can't say whether it drew on extra usage"
                : "a request of run drew on extra usage: nothing more goes without the person's yes"
            await #expect(throws: ClaudeStepError.stopped(why)) { try await provider.step(request, log: log) }
            #expect(ledger.used == 1)
        }
    }

    @Test("Milestone 7 counts its own lines by seat; the lines before read and write as they did (A2)")
    func byMilestoneAndSeat() throws {
        let ledger = try ledger()
        // Milestones 5 and 6's lines carry neither field.
        for step in 1...5 { try ledger.append(entry(step: step)) }
        let old = try String(contentsOf: ledger.url, encoding: .utf8)
        #expect(!old.contains("milestone") && !old.contains("seat"))
        let budget = try ClaudeBudget(ledger: ledger, pass: "m7", cap: 3, milestoneCap: 4, milestone: 7)
        #expect(budget.used == 0, "milestone 7's budget is its own")
        try budget.enter(ClaudeLedger.Entry(pass: "m7", kind: "run step", step: 1, fiveHour: 0.2, rateLimitSeen: true, overage: false, seat: Seat.execution.rawValue))
        try budget.enter(ClaudeLedger.Entry(pass: "m7", kind: "run step", step: 2, fiveHour: 0.2, rateLimitSeen: true, overage: false, seat: Seat.planning.rawValue))
        #expect(ledger.used == 7 && ledger.used(milestone: 7) == 2 && ledger.used(milestone: nil) == 7)
        #expect(ledger.bySeat(milestone: 7) == ["execution": 1, "planning": 1])
        #expect(ledger.entries.suffix(2).allSatisfy { $0.milestone == 7 })
        #expect(try String(contentsOf: ledger.url, encoding: .utf8).hasPrefix(old), "the old lines are untouched")
        // The milestone's cap counts its own lines: 2 used of 4. The pass's own cap of 3 leaves 1.
        #expect(budget.stop(needing: 1) == nil)
        #expect(budget.stop(needing: 2) == "this pass's cap of 3 requests can't cover the next 2")
        #expect(budget.stop(needing: 3) == "the milestone's 4 Claude requests can't cover the next 3")
        #expect(throws: ClaudeBudgetError.notEnough(asked: 3, left: 2)) { try ClaudeBudget(ledger: ledger, pass: "m7b", cap: 3, milestoneCap: 4, milestone: 7) }
        // Counted over every line, as milestones 5 and 6 did, the same file is full.
        #expect(throws: ClaudeBudgetError.self) { try ClaudeBudget(ledger: ledger, pass: "m5", cap: 1, milestoneCap: 7) }
        // Extra usage on any line stops every milestone's pass: the plan is one.
        try ledger.append(entry(step: 9, overage: true))
        #expect(throws: ClaudeBudgetError.self) { try ClaudeBudget(ledger: ledger, pass: "m7c", cap: 1, milestoneCap: 100, milestone: 7) }
    }

    @Test("Milestone 9's budget is the current one, 2,500: a pass counts milestone 9's lines alone, and is refused past 2,500 (the person, 2026-12-24; 400 at first, PLAN-M9 decision 1)")
    func milestone9() throws {
        #expect(ClaudeBudget.current == ClaudeBudget.milestone9 && ClaudeBudget.milestone9 == (milestone: 9, cap: 2_500))
        let (nine, cap) = ClaudeBudget.current
        let ledger = try ledger()
        // Milestone 8's lines, and an older line with no milestone, count nothing against milestone 9.
        for step in 1...3 {
            try ledger.append(ClaudeLedger.Entry(pass: "m8", kind: "run step", step: step, fiveHour: 0.2, rateLimitSeen: true, overage: false, milestone: 8))
        }
        try ledger.append(entry(step: 4))
        let first = try ClaudeBudget(ledger: ledger, pass: "m9", cap: cap, milestoneCap: cap, milestone: nine)
        #expect(first.used == 0, "milestone 9's budget is its own")
        try first.enter(ClaudeLedger.Entry(pass: "m9", kind: "run step", step: 1, fiveHour: 0.2, rateLimitSeen: true, overage: false))
        #expect(ledger.entries.last?.milestone == 9 && ledger.used(milestone: 9) == 1 && ledger.used(milestone: 8) == 3)
        // Up to 2,498 of milestone 9's lines: a pass asking 3 is refused before anything is sent, 2 still fit.
        for step in 2...2_498 {
            try ledger.append(ClaudeLedger.Entry(pass: "m9", kind: "run step", step: step, fiveHour: 0.2, rateLimitSeen: true, overage: false, milestone: nine))
        }
        #expect(throws: ClaudeBudgetError.notEnough(asked: 3, left: 2)) { try ClaudeBudget(ledger: ledger, pass: "m9b", cap: 3, milestoneCap: cap, milestone: nine) }
        let last = try ClaudeBudget(ledger: ledger, pass: "m9c", cap: 2, milestoneCap: cap, milestone: nine)
        #expect(last.stop(needing: 2) == nil)
        #expect(last.stop(needing: 3) == "the milestone's 2500 Claude requests can't cover the next 3")
        for step in 1...2 { try last.enter(ClaudeLedger.Entry(pass: "m9c", kind: "run step", step: step, fiveHour: 0.2, rateLimitSeen: true, overage: false)) }
        // At 2,500, nothing more goes: not one request, while milestone 8's lines stay where they were.
        #expect(ledger.used(milestone: 9) == 2_500 && ledger.used(milestone: 8) == 3)
        #expect(throws: ClaudeBudgetError.notEnough(asked: 1, left: 0)) { try ClaudeBudget(ledger: ledger, pass: "m9d", cap: 1, milestoneCap: cap, milestone: nine) }
        #expect(throws: ClaudeBudgetError.self) { try ClaudeBudget(ledger: ledger, pass: "m9e", cap: nil, milestoneCap: cap, milestone: nine) }
    }
}
