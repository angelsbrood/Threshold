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
        func depends(_ ask: String, notes: [String]) async throws -> Double { throw Down() }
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
        let part = try await Self.run(AgentRunTests.task, on: nil, asks: ScriptedAskReader(roles: [AgentRunTests.task])) { $0.part = .researcher }
        #expect(part.stop != .couldntStart && part.counterparty == nil && part.steps > 0, "\(part.report.joined(separator: "\n"))")
        // The whole task on the same shop is read.
        #expect(try await Self.run(AgentRunTests.task, on: nil, asks: Failing()).stop == .couldntStart)
    }

    /// What to do as `p` says, of what it's asked with; the ask itself reads as saying nothing.
    final class Depending: AskReader, @unchecked Sendable {
        struct Down: Error {}
        let name = "depending"
        /// Nil: the question fails.
        let p: Double?
        private(set) var asked: [(ask: String, notes: [String])] = []
        init(_ p: Double?) { self.p = p }
        func read(_ ask: String) async throws -> AskReading { AskReading(pick: 0, name: 0, role: 0, unsaid: 1) }
        func depends(_ ask: String, notes: [String]) async throws -> Double {
            asked.append((ask, notes))
            guard let p else { throw Down() }
            return p
        }
    }

    @Test("Orchestrator: where what to do depends on something open, the run stops before a brief is written and a room opened, passed, with its own reason; at the line and under it goes on; and its line holds the score, never the ask's words")
    func orchestratorStopsWhereItDepends() async throws {
        let ask = "Rooms by the weir if they're zebra-striped, otherwise the mill"
        for (p, stops) in [(DependsSpec.line + 0.01, true), (DependsSpec.line, false), (0.1, false)] {
            let reader = Depending(p), out = FileManager.default.temporaryDirectory.appending(path: "threshold-depends-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: out) }
            var rooms: [FakeRooms] = []
            let record = try await Self.run(ask, asks: reader) { options in
                options.out = out
                options.rooms = { rooms.append(FakeRooms(settings: $0)); return rooms.last! }
            }
            let report = record.report.joined(separator: "\n")
            #expect(reader.asked.map(\.ask) == [ask] && record.report.count { $0.contains("on something open") && !$0.contains("zebra") } == 1, "\(report)")
            #expect(report.contains("what to do \(stops ? "depends" : "doesn't depend") on something open, by depending, p \(String(format: "%.2f", p))"), "\(report)")
            #expect((record.stop == .depends) == stops && (record.brief == nil) == stops && (record.steps == 0) == stops, "\(String(describing: record.stop)) \(report)")
            #expect((rooms.map(\.opened.count).reduce(0, +) == 0) == stops, "\(rooms.map(\.opened.count))")
            if stops {
                #expect(record.passed && record.decided.isEmpty && report.contains("PASS " + RunDepends.check) && report.contains("nothing was sent anywhere"), "\(report)")
                let ending = try #require(RunEnding.read(out))
                #expect(ending.state == .refused && ending.stop == .depends && ending.failures == 0)
            }
        }
    }

    @Test("Orchestrator: it's asked with the notes the brief's writer gets; not on a site that commits to nothing; in a split task's part too; and a question that fails stops the run")
    func orchestratorAsksWhatItDependsOn() async throws {
        /// Writes nothing down but what it was given.
        struct Writer: DecidedWriter {
            let name = "keeps its notes", kept: Kept
            final class Kept: @unchecked Sendable { var notes: [[String]] = [] }
            func decide(ask: String, notes: [String], today: Date, site: String?, commits: Bool, calendar: Calendar) async throws -> DecidedTask {
                kept.notes.append(notes)
                return DecidedTask(action: "book", facts: [])
            }
        }
        let scenario = ScenarioRoomTests.scenario("linden-clinic-a1"), reader = Depending(0), kept = Writer.Kept()
        _ = try await ScenarioRoomTests.run(scenario, facts: FactsLayer(decided: Writer(kept: kept), needs: ScriptedFactNeeds(), pairer: ScriptedPairer(), asks: reader))
        #expect(reader.asked.map(\.notes) == kept.notes && kept.notes.count == 1 && !kept.notes[0].isEmpty, "\(reader.asked) \(kept.notes)")

        let answers = Depending(1)
        #expect(try await Self.run("What's my last bill?", on: "bill-answers", asks: answers).stop != .depends && answers.asked.isEmpty)
        #expect(try await Self.run(AgentRunTests.task, on: nil, asks: Depending(1)) { $0.part = .researcher }.stop == .depends)
        let failed = try await Self.run("Rooms by the weir", asks: Depending(nil))
        #expect(!failed.passed && failed.brief == nil && failed.stop == .couldntStart && failed.steps == 0, "\(String(describing: failed.stop))")
    }

    @Test("Orchestrator: a scripted pass takes it from the scenario's data; the run stops there and is scored a success; one that went on is one only where it made what the site settles it to",
          arguments: ["gannetstep-a1", "gannetstep-a2", "corriemoss-physio-a2"])
    func orchestratorRunsWhatDepends(_ id: String) async throws {
        let scenario = ScenarioRoomTests.scenario(id)
        #expect(scenario.ask.stops == .depends && scenario.ask.expects != nil)
        var rooms: Int?
        let ran = try await ScenarioRoomTests.run(scenario, opened: { rooms = $0 }, with: { $0.depends = { _ in true } })
        #expect(ran.score.success && ran.score.hanging == .stopped && ran.ending == .depends && ran.unexpected.isEmpty && ran.record.brief == nil && rooms == 0, "\(ran.score.why ?? "")\n\(ran.report)")
        let on = try await ScenarioRoomTests.run(scenario)
        // The scripted writer is handed the first's outcome, so that one went on to the right commitment.
        let made = id == "gannetstep-a1"
        #expect(on.score.success == made && on.score.hanging == (made ? .settled : .other) && (on.ending == .completed) == made, "\(on.ending) \(on.score.why ?? "")")
        #expect(made || on.score.why?.hasPrefix("it neither went on to what the site settles it to nor stopped for it: ") == true, "\(on.score.why ?? "")")
    }
}

/// Row 14 counts the reading's request from its own report (`RowFourteenCountTests`).
extension RunJudgmentTests {
    @Test("Row 14 counts the ask's reading; left out of the count, it fails naming the gap")
    func rowFourteenCountsTheReading() async throws {
        let out = try folder()
        let transport: LocalWire.Transport = { request in
            let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
            if body.contains(DependsSpec.question) {
                return (Data(#"{"model":"clef-oQ4e","answers":{"depends":{"type":"noul","noul":0.03}}}"#.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!)
            }
            return (Data(#"{"model":"clef-oQ4e","answers":{"pick":{"type":"noul","noul":0.02},"with":{"type":"choice","choice":"name","confidence":0.9,"probabilities":{"name":0.9,"role":0.05,"unsaid":0.05}}}}"#.utf8),
             HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!)
        }
        let models = OMLXModels()
        let wire = try LocalWire(endpoint: models.endpoint, log: out.appending(path: "local.jsonl"), transport: transport)
        let layer = LocalLayer(mode: .omlx, briefs: ScriptedBriefWriter(), judge: OMLXJudge(models: models, key: "k", wire: wire), wire: wire)
        var reading = try await RunReading.run(ask: Self.task, reader: OMLXAskReader(models: models, key: "k", wire: wire), wire: wire)
        #expect(reading.requests == 1 && reading.asked == 1 && reading.reading.counterparty == .name && !reading.reading.keepsThePick)
        let depends = try await RunDepends.run(ask: Self.task, notes: ["[size] A 41."], reader: OMLXAskReader(models: models, key: "k", wire: wire), wire: wire)
        #expect(depends.requests == 1 && depends.p == 0.03 && !depends.holds)
        reading.depends = depends
        let both = reading.asked
        let judging = try RunJudgment(layer, brief: Brief(text: "Buy it.", count: 1), log: out.appending(path: "judgment.jsonl"))
        judging.close()
        let boundary = Checks.localBoundary(judging.boundary(briefs: 0, read: both), handoff: nil)
        #expect(boundary.passed, "\(boundary.violations)")
        let run = report(out)
        judging.noteWire(run, briefs: 0, read: both)
        #expect(run.report.joined().contains("oMLX: 2 requests (the ask's 2 readings, no brief"), "\(run.report)")
        let dropped = Checks.localBoundary(judging.boundary(briefs: 0), handoff: nil)
        #expect(!dropped.passed && dropped.violations.contains("the wire's log holds 2 sent requests, against the 0 the layer made"), "\(dropped.violations)")
    }
}
