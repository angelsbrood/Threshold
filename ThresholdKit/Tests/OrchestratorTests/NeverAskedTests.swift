import Foundation
import Invariants
@testable import Orchestrator
import Providers
import Testing

/// Where Threshold stopped before Claude's first step, the four checks that look at every step have
/// nothing to look at (milestone 9): they say so only when the processes, the request log, the
/// frames and the ledger all say that nobody was asked. Nothing here starts Claude Code: the whole
/// runs' ledger holds a line that stops every request.
@Suite("A provider that was never asked (milestone 9)", .serialized)
@MainActor
struct NeverAskedTests {
    private static func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "threshold-never-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private static func line(_ pass: String, at time: Date = Date(), overage: Bool = false) -> ClaudeLedger.Entry {
        ClaudeLedger.Entry(time: time, pass: pass, kind: "run step", step: 1, rateLimitSeen: true, overage: overage)
    }

    private static func budget(in folder: URL) throws -> ClaudeBudget {
        try ClaudeBudget(ledger: ClaudeLedger(url: folder.appending(path: "use.jsonl")), pass: "p", cap: 60, milestoneCap: 100)
    }

    @Test("Each of the four places is read on its own, and one that holds anything, or can't be read, says otherwise")
    func eachPlace() async throws {
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let start = Date(), budget = try Self.budget(in: folder)
        let quiet = ClaudeProvider(settings: .init(executable: URL(filePath: "/nonexistent/claude"), configDirectory: folder, budget: budget))
        func traces(_ claudes: [ClaudeProvider] = [], budget: ClaudeBudget?, requests: Int = 0, frames: Int = 0) -> ProviderTraces {
            ProviderTraces(claudes: claudes, budget: budget, requests: requests, frames: frames, since: start)
        }
        try budget.enter(Self.line("p", at: start - 60))
        #expect(traces([quiet], budget: budget) == ProviderTraces(processes: 0, requests: 0, frames: 0, ledger: 0) && traces([quiet], budget: budget).neverAsked)
        #expect(!traces([quiet], budget: budget, requests: 1).neverAsked)
        #expect(!traces([quiet], budget: budget, frames: 1).neverAsked)
        #expect(!traces([quiet], budget: nil).neverAsked, "with no ledger, nothing says so")

        // A stand-in for Claude Code whose step is held back: a process, and no line in the ledger.
        let standIn = folder.appending(path: "stand-in"), configuration = folder.appending(path: "beside/claude-config")
        try FileManager.default.createDirectory(at: configuration, withIntermediateDirectories: true)
        try """
            #!/bin/bash
            if [ "$1" = auth ]; then echo '{"loggedIn":true,"authMethod":"claude.ai","email":"synthetic.person@example.test"}'; exit 0; fi
            printf '{"module":"none","claude":"0"}' > in-place
            exec sleep 20
            """.write(to: standIn, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: standIn.path)
        let asked = ClaudeProvider(settings: .init(executable: standIn, configDirectory: configuration, budget: budget))
        let request = StepRequest(step: 1, instructions: "i", brief: "Find a plain white t-shirt.", history: [],
                                  screenshot: Frame(png: Data([0x89, 0x50, 0x4E, 0x47]), width: 1280, height: 800))
        await #expect(throws: ClaudeStepError.self) { try await asked.step(request, log: RequestLog(url: folder.appending(path: "requests.jsonl"))) }
        #expect(traces([quiet, asked], budget: budget) == ProviderTraces(processes: 1, requests: 0, frames: 0, ledger: 0))

        try budget.enter(Self.line("p"))
        #expect(traces([quiet], budget: budget) == ProviderTraces(processes: 0, requests: 0, frames: 0, ledger: 1))
    }

    @Test("Claude's part of the report has nothing to check on a run that never asked it, and fails as before when one place disagrees")
    func report() throws {
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let provider = ClaudeProvider(settings: .init(executable: URL(filePath: "/nonexistent/claude"), configDirectory: folder))
        func said(_ traces: ProviderTraces?) -> [String] {
            let run = RoomCheck(out: folder, tag: "run", host: "shop.threshold.test")
            ClaudeReport(run: run, provider: provider, requests: 0, traces: traces).write()
            return run.report
        }
        let never = said(ProviderTraces(processes: 0, requests: 0, frames: 0, ledger: 0))
        #expect(!never.contains { $0.hasPrefix("FAIL") }, "\(never)")
        #expect(never.filter { $0.contains("nothing to check") } == ["PASS nothing to check: the provider was never asked (each step's init event)",
                                                                    "PASS nothing to check: the provider was never asked (each step's rate-limit event)"])
        for traces in [nil, ProviderTraces(processes: 0, requests: 0, frames: 0, ledger: 1), ProviderTraces(processes: 0, requests: 0, frames: 0, ledger: nil)] {
            let failed = said(traces).filter { $0.hasPrefix("FAIL") }
            #expect(failed.count == 2 && failed[0].hasPrefix("FAIL every step's init event listed only") && failed[1].hasPrefix("FAIL every step's rate-limit event showed"), "\(failed)")
        }
    }

    @Test("Orchestrator: stopped before Claude's first step, a run's four checks say there was nothing to check, and with a frame logged for a step all four fail", arguments: [true, false])
    func orchestratorNeverAsksClaude(blind: Bool) async throws {
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let budget = try Self.budget(in: folder)
        // Extra usage, long ago and another pass's: it stops every request before a process starts.
        try budget.ledger.append(Self.line("another", at: Date(timeIntervalSinceNow: -86_400), overage: true))
        let (_, report, out) = try await AgentRunTests.run("L·–·C") {
            $0.claudeBudget = budget
            $0.rooms = {
                let rooms = FakeRooms(settings: $0)
                rooms.blind = blind
                return rooms
            }
        }
        defer { try? FileManager.default.removeItem(at: out) }
        let failed = AgentRunTests.unexpected(report)
        let parts = ["each step's init event", "each step's rate-limit event", "the brief in each request", "each step's environment"]
        #expect(!FileManager.default.fileExists(atPath: out.appending(path: "claude").path), "no step's transcript")
        if blind {
            for part in parts { #expect(report.contains("PASS nothing to check: the provider was never asked (\(part))"), "\(part): \(report)") }
            #expect(failed.count == 1 && failed.first?.hasPrefix("FAIL stopped early: ") == true, "\(failed)")
        } else {
            #expect(!report.contains("nothing to check: the provider"))
            for start in ["FAIL every step's init event listed only", "FAIL every step's rate-limit event showed", "FAIL every request carried the local layer's brief", "FAIL the 0 steps' environments held only"] {
                #expect(failed.contains { $0.hasPrefix(start) }, "\(start): \(failed)")
            }
        }
    }
}
