import Bench
import CleanRoom
import Fields
import Foundation
import Handoff
import Household
import Invariants
import Local
import MockKit
@testable import Orchestrator
import Testing

/// Milestone 9, C3 and B2: what an ask says about itself, read once before the run's room by the
/// facts layer, in every run that has one, so the app's and the bench's alike. Each runs in the fake
/// room. `Orchestrator.run`'s scans plant their controls in Threshold's folder, so its tests' names
/// start with "orchestrator".
@Suite("What the ask says about itself, in a run (milestone 9)", .serialized)
@MainActor
struct AskReadingRunTests {
    struct Failing: AskReader {
        struct Down: Error {}
        let name = "failing"
        func read(_ ask: String) async throws -> AskReading { throw Down() }
    }

    /// A run of `ask` on a development scenario's site, or with none on the shop, its ask read by
    /// `asks`, or with none by nobody: there is no facts layer.
    static func run(_ ask: String, on site: String? = "merriwade-rooms", asks: (any AskReader)?,
                    configure: (inout Orchestrator.Options) -> Void = { _ in }) async throws -> RunRecord {
        let out = FileManager.default.temporaryDirectory.appending(path: "threshold-asks-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: out) }
        var options = Orchestrator.Options(task: ask, execution: .scripted, out: out,
                                           room: RoomManager.Settings(golden: URL(filePath: "/nowhere"), rooms: URL(filePath: "/nowhere")))
        if let site {
            let file = try RunOfferedTests.clinic(site)
            let scenario = try #require(file.scenarios.first)
            let family = try GroundFamily.kit(file.site, expect: scenario.ask.expects, on: file.calendar, variant: scenario.ask.variant)
            options.ground = Ground.standard.adding(family)
            options.family = family.name
        }
        options.local = .scripted
        options.today = KeepsThePickTests.today
        options.rooms = { FakeRooms(settings: $0) }
        // Everything read here is settled before the first step.
        options.maxSteps = 1
        if let asks {
            let written = ScriptedDecidedWriter(fixtures: [ask: DecidedTask(action: "book", question: ask, facts: [])])
            options.facts = FactsLayer(decided: written, needs: ScriptedFactNeeds(), pairer: ScriptedPairer(), asks: asks)
        }
        configure(&options)
        return try await Orchestrator.run(options, authorizer: StubAuthorizer())
    }

    /// Whether the run opened the site on the outline, by the outline's own line in its report.
    static func outlined(_ record: RunRecord) -> Bool {
        record.report.contains { $0.contains("outline: the run's list") }
    }

    @Test("Orchestrator: an ask read as keeping the pick goes on the outline, and one read as not doesn't; the record holds how it says who it's with, and the report both answers with their scores and none of its words")
    func orchestratorReadsTheAsk() async throws {
        let ask = "Rooms by the weir, zebra-striped"
        let kept = try await Self.run(ask, asks: ScriptedAskReader(kept: [ask]))
        #expect(Self.outlined(kept) && kept.counterparty == .unsaid, "\(kept.report.joined(separator: "\n"))")
        let role = try await Self.run(ask, asks: ScriptedAskReader(roles: [ask]))
        #expect(!Self.outlined(role) && role.counterparty == .role)
        let line = try #require(kept.report.first { $0.contains("the ask, read by") })
        #expect(line.contains("the person keeps the pick, p 1.00; it says who it's with not at all, name 0.00, role 0.00, unsaid 1.00"), "\(line)")
        #expect(!line.contains("zebra"))
        #expect(role.report.contains { $0.contains("the person doesn't keep the pick, p 0.00; it says who it's with only by what they are to the person") })
    }

    @Test("Orchestrator: an answer given in the place of the reading's decides the pick alone; with no facts layer nothing is read")
    func orchestratorTakesAGivenAnswer() async throws {
        let ask = "Rooms by the weir"
        for given in [false, true] {
            let record = try await Self.run(ask, asks: ScriptedAskReader(kept: [ask], roles: [ask])) { $0.keepsThePick = { _ in given } }
            #expect(Self.outlined(record) == given && record.counterparty == .role)
        }
        let without = try await Self.run(ask, asks: nil)
        #expect(!Self.outlined(without) && without.counterparty == nil && without.steps > 0 && !without.report.contains { $0.contains("the ask, read by") })
    }

    @Test("Orchestrator: a reading that fails stops the run before its brief and its room; on a site that commits to nothing, and in a split task's part, the ask isn't read")
    func orchestratorStopsOnAFailedReading() async throws {
        let failed = try await Self.run("Rooms by the weir", asks: Failing())
        #expect(!failed.passed && failed.brief == nil && failed.stop == .couldntStart && failed.steps == 0, "\(String(describing: failed.stop))")
        let answers = try await Self.run("What's my last bill?", on: "bill-answers", asks: Failing())
        #expect(answers.stop != .couldntStart && answers.counterparty == nil && answers.steps > 0, "\(answers.report.joined(separator: "\n"))")
        let part = try await Self.run(AgentRunTests.task, on: nil, asks: Failing()) { $0.part = .researcher }
        #expect(part.stop != .couldntStart && part.counterparty == nil && part.steps > 0, "\(part.report.joined(separator: "\n"))")
        // The whole task on the same shop is read.
        #expect(try await Self.run(AgentRunTests.task, on: nil, asks: Failing()).stop == .couldntStart)
    }
}

/// Row 14 counts the reading's request from its own report (`RowFourteenCountTests`).
extension RunJudgmentTests {
    @Test("Row 14 counts the ask's reading; left out of the count, it fails naming the gap")
    func rowFourteenCountsTheReading() async throws {
        let out = try folder()
        let transport: LocalWire.Transport = { request in
            (Data(#"{"model":"clef-oQ4e","answers":{"pick":{"type":"noul","noul":0.02},"with":{"type":"choice","choice":"name","confidence":0.9,"probabilities":{"name":0.9,"role":0.05,"unsaid":0.05}}}}"#.utf8),
             HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!)
        }
        let models = OMLXModels()
        let wire = try LocalWire(endpoint: models.endpoint, log: out.appending(path: "local.jsonl"), transport: transport)
        let layer = LocalLayer(mode: .omlx, briefs: ScriptedBriefWriter(), judge: OMLXJudge(models: models, key: "k", wire: wire), wire: wire)
        let reading = try await RunReading.run(ask: Self.task, reader: OMLXAskReader(models: models, key: "k", wire: wire), wire: wire)
        #expect(reading.requests == 1 && reading.reading.counterparty == .name && !reading.reading.keepsThePick)
        let judging = try RunJudgment(layer, brief: Brief(text: "Buy it.", count: 1), log: out.appending(path: "judgment.jsonl"))
        judging.close()
        let boundary = Checks.localBoundary(judging.boundary(briefs: 0, read: reading.requests), handoff: nil)
        #expect(boundary.passed, "\(boundary.violations)")
        let run = report(out)
        judging.noteWire(run, briefs: 0, read: reading.requests)
        #expect(run.report.joined().contains("oMLX: 1 request (the ask's reading, no brief"), "\(run.report)")
        let dropped = Checks.localBoundary(judging.boundary(briefs: 0), handoff: nil)
        #expect(!dropped.passed && dropped.violations.contains("the wire's log holds 1 sent request, against the 0 the layer made"), "\(dropped.violations)")
    }
}
