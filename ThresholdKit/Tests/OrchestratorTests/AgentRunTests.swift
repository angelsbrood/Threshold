import CleanRoom
import Fields
import Foundation
import Handoff
import Local
@testable import Orchestrator
import Providers
import Testing

/// A planner the tests put in the planning seat: it records its request as the stand-in does, and
/// writes `plan`.
@MainActor
final class FixedPlanner: PlanProvider {
    let name: String
    let plan: String
    init(name: String = "fixed", plan: String) {
        self.name = name
        self.plan = plan
    }
    func plan(_ request: PlanRequest, log: RequestLog) async throws -> String {
        try log.record(provider: name, step: 1, brief: request.brief, text: request.brief, frames: [], body: request.body)
        return plan
    }
}

/// Milestone 7, A2: a run with two agents in the fake room, each checked on its own, and rows 17
/// and 18 with their controls. Every test here runs `Orchestrator.run`, whose scans plant their
/// controls in Threshold's folder, so each one's name starts with "orchestrator".
@Suite("Two agents in the fake room (milestone 7, A2)", .serialized)
@MainActor
struct AgentRunTests {
    /// The shirt, drawn on the synthetic household by words: three names are kept back, so every
    /// screen holds them.
    static let task = "Buy a plain white t-shirt, size M"

    static func run(_ arrangement: String, authorizer: any Authorizer = StubAuthorizer(),
                    configure: (inout Orchestrator.Options) -> Void = { _ in }) async throws -> (RunRecord, report: String, out: URL) {
        let out = FileManager.default.temporaryDirectory.appending(path: "threshold-agents-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        var options = Orchestrator.Options(task: task, execution: .scripted, out: out,
                                           room: RoomManager.Settings(golden: URL(filePath: "/nowhere"), rooms: URL(filePath: "/nowhere")))
        options.local = .scripted
        options.context = try Answering()
        options.rooms = { FakeRooms(settings: $0) }
        configure(&options)
        try options.arrange(try Arrangement.parse(arrangement, layer: Engine.localStandIns))
        let record = try await Orchestrator.run(options, authorizer: authorizer)
        let report = (try? String(contentsOf: out.appending(path: "report.txt"), encoding: .utf8)) ?? ""
        return (record, report, out)
    }

    static func unexpected(_ report: String) -> [String] {
        GeneralityTests.failures(report).filter { failure in !GeneralityTests.environment.contains { failure.hasPrefix($0) } }
    }

    @Test("Orchestrator: two tasks go into the ledger, each with its parties by class; the account is one party across them, and the report says whose briefs it holds")
    func orchestratorLedgersTasks() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "threshold-ledger-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let ledger = folder.appending(path: "ledger.jsonl")
        var reports: [String] = []
        for arrangement in ["L·S·S", "L·–·S"] {
            let (record, report, out) = try await Self.run(arrangement) { $0.ledger = ledger }
            defer { try? FileManager.default.removeItem(at: out) }
            #expect(Self.unexpected(report).isEmpty, "\(Self.unexpected(report))")
            #expect(record.footprint?.held == [], "one host served the search and took the address")
            reports.append(report)
        }
        let entries = try DisclosureLedger(url: ledger).entries()
        #expect(entries.count == 2 && Set(entries.map(\.task)).count == 2)
        let first = try #require(entries.first)
        #expect(first.parties.map(\.key) == ["account scripted", "host \(DemoShop.host)"])
        #expect(first.parties[0].roles == ["executor", "planner"] && first.parties[0].classes == [.brief, .browsing])
        #expect(first.parties[1].classes == [.identity, .payment, .commitment, .browsing])
        // The home page and the search were looked at; the product's page and the checkout path were the order's.
        #expect(first.parties[1].ordered == ["plain-white-t-shirt"] && first.parties[1].lookedAt == 2 && first.parties[0].sealedBeforeRelease == true)
        let text = try String(contentsOf: ledger, encoding: .utf8)
        #expect(!SyntheticProfile.canaries.contains { text.contains($0) })
        for line in ["the ledger: this task's parties, by what they learned: account scripted (executor, planner): brief, browsing; host \(DemoShop.host) (endpoint): identity, payment, commitment, browsing; inside the trust domain, not parties: the local layer (orchestration)",
                     "the ledger: account scripted was sealed before the release, so no account received a released field",
                     "PASS the ledger's control: one party given every class of each rule broke it"] {
            #expect(reports[0].contains(line), "\(reports[0])")
        }
        #expect(reports[1].contains("across the ledger's 2 tasks, account scripted holds the briefs of 2"), "\(reports[1])")
        #expect(reports[1].contains("PASS the ledger (ledger.jsonl) holds no released value or token prefix"), "\(reports[1])")
    }

    @Test("Orchestrator: a planner and an executor complete in the fake room, each with its own request log and seal, and rows 17 and 18 pass with their controls")
    func orchestratorRunsTwoAgents() async throws {
        let (record, report, out) = try await Self.run("L·S·S")
        defer { try? FileManager.default.removeItem(at: out) }
        #expect(record.endState == .completed(reference: "1000"), "\(report)")
        #expect(Self.unexpected(report).isEmpty, "\(Self.unexpected(report))")
        for line in [
            "the planner (scripted) wrote a plan of \(ScriptedPlanner.standardPlan.count) characters from the brief alone",
            "PASS the planner (scripted)'s request log: 1 record, in order, none after the signal",
            "PASS the planner (scripted): the request log's tripwire, armed with",
            "PASS every agent (the executor (scripted), the planner (scripted)) was sealed at the signal",
            " 17. Every edge out of the trust domain",
            "orchestration → the planner (brief) 1) carried only reduced content: each screen, armed with 3 details and names, stopped nothing, and its control caught a planted one",
            " 18. The pages saw nothing the brief left out",
            "PASS the rule's positive control: a left-out detail typed into a search, planted beside the pages' own requests, is caught",
        ] {
            #expect(report.contains(line), "the report has no \"\(line)\"")
        }
        // The planner read the brief alone; the executor got the brief with the plan, every step.
        let planned = try RequestLog.read(out.appending(path: "requests-planner.jsonl"))
        let executed = try RequestLog.read(out.appending(path: "requests.jsonl"))
        #expect(planned.count == 1 && planned[0].frames.isEmpty && planned[0].carriesBrief == true)
        #expect(!executed.isEmpty && executed.allSatisfy { $0.carriesBrief == true })
        // The card: both agents, by role, engine and side.
        let agents = try #require(record.footprint).agents
        #expect(agents.map(\.role) == ["executor", "planner"] && agents.map(\.engine) == ["scripted", "scripted"] && agents.allSatisfy { $0.inside == false })
        #expect(agents[0].brief?.contains("A plan for the task:\n" + ScriptedPlanner.standardPlan) == true)
        #expect(agents[1].brief?.contains("A plan for the task:") == false && agents[1].steps == 1)
    }

    @Test("Orchestrator: today's arrangement keeps one agent, milestone 1's request log and row 2's line")
    func orchestratorKeepsTodaysRun() async throws {
        let (record, report, out) = try await Self.run("L·–·S")
        defer { try? FileManager.default.removeItem(at: out) }
        #expect(record.endState == .completed(reference: "1000") && Self.unexpected(report).isEmpty, "\(Self.unexpected(report))")
        #expect(!FileManager.default.fileExists(atPath: out.appending(path: "requests-planner.jsonl").path))
        #expect(report.contains("requests went before the seal") && !report.contains("every agent ("))
        #expect(report.contains("every edge out of the trust domain (orchestration → the executor (brief)"))
        #expect(record.footprint?.agents.map(\.role) == ["executor"])
    }

    /// The card never says Done for these: Done is a commitment the site's own record holds.
    @Test("Orchestrator: approved and sent, a commitment the site answers with an error, with nothing, or with a page its record doesn't bear out ends as failed", arguments: [500, nil, 200])
    func orchestratorNeverCallsAnUnconfirmedCommitmentDone(status: Int?) async throws {
        let (record, report, out) = try await Self.run("L·–·S") {
            $0.rooms = { FakeRooms(settings: $0) {
                guard let status else { throw FakeRoomError("no answer in 30 s") }
                return EndpointAnswer(status: status, url: "http://\(DemoShop.host)/checkout")
            } }
        }
        defer { try? FileManager.default.removeItem(at: out) }
        let end = try #require(record.endState)
        #expect(end.card.state == .failed && end.stop == .handoffFailed && !record.passed, "\(end)\n\(report)")
        // The approval stays on the card, so what the phone says of it can't come from it alone.
        #expect(record.footprint?.committed.count == 1)
    }

    @Test("Orchestrator: the per-agent seal's mutation, only the executor sealed at the signal, is caught by row 2 and by the handoff")
    func orchestratorCatchesAnOpenPlanner() async throws {
        let (record, report, out) = try await Self.run("L·S·S") { $0.sealOnlyTheExecutor = true }
        defer { try? FileManager.default.removeItem(at: out) }
        #expect(!record.passed)
        #expect(report.contains("FAIL every agent (the executor (scripted), the planner (scripted)) was sealed at the signal, and all") &&
                report.contains("the planner (scripted): the provider was never sealed"), "\(report)")
        #expect(record.endState == .handoffFailed("the scripted agent wasn't sealed at the signal"))
    }

    @Test("Orchestrator: an inside planner's words cross an edge, screened: clean ones reach the executor, and a left-out name is stopped and fails row 17")
    func orchestratorScreensAnInsidePlanner() async throws {
        let clean = try await Self.run("L·K·S") { $0.planners = { _ in FixedPlanner(plan: "1. Find the shirt.\n2. Stop at the checkout.") } }
        defer { try? FileManager.default.removeItem(at: clean.out) }
        #expect(clean.0.endState == .completed(reference: "1000") && Self.unexpected(clean.report).isEmpty, "\(Self.unexpected(clean.report))")
        #expect(clean.report.contains("the planner → the executor (words) 1) carried only reduced content"))
        // An inside agent isn't held to the brief, and it has no brief edge.
        #expect(!clean.report.contains("orchestration → the planner"))
        #expect(clean.0.footprint?.agents.last?.inside == true)

        let leaky = try await Self.run("L·K·S") { $0.planners = { _ in FixedPlanner(plan: "1. Find the shirt.\n2. Wrap it for Tobin.") } }
        defer { try? FileManager.default.removeItem(at: leaky.out) }
        #expect(!leaky.0.passed && leaky.0.steps == 0)
        #expect(leaky.report.contains("FAIL every edge out of the trust domain") && leaky.report.contains("the screen on the planner → the executor (words) stopped 1 of 1"), "\(leaky.report)")
        #expect(!leaky.report.contains("Tobin"), "the report never names what it stopped")
        let executed = (try? RequestLog.read(leaky.out.appending(path: "requests.jsonl"))) ?? []
        #expect(executed.isEmpty, "nothing reached the executor")
    }
}
