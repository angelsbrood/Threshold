import Bench
import Fields
import Foundation
import Grants
@testable import Handoff
import Household
@testable import Link
import Local
@testable import Orchestrator
import Providers
import Synchronization
import Testing

/// A run that keeps Inkling's words (milestone 9): what it sends is what it sends without, byte
/// for byte; the file holds every request its agent made and gives each back; and only a run on
/// stand-ins may. Those that call `Orchestrator.run` are named "orchestrator", as its scans plant
/// their controls in Threshold's folder.
@Suite("A run that keeps its words (milestone 9)", .serialized)
@MainActor
struct WordsKeptRunTests {
    /// Every option a refusal reads, as a practice run has it.
    static func practice(_ change: (inout Orchestrator.Options) throws -> Void = { _ in }) throws -> Orchestrator.Options {
        var options = Orchestrator.Options(task: AgentRunTests.task, execution: .scripted, out: RunSetupTests.out, room: RunSetupTests.room)
        options.local = .scripted
        options.context = try ScriptedContext(household: .synthetic, answers: [])
        options.words = { _ in }
        try change(&options)
        return options
    }

    static var phone: LinkDesk.Run {
        LinkDesk.Run(task: LinkWire.TaskSubmit(id: UUID(), text: "a task", source: .typed), desk: LinkDesk { _ in })
    }

    @Test("Orchestrator: the switch on and off, a run sends the same requests, byte for byte, and ends the same; on, its file holds each of Inkling's as it was sent, and its owner alone can read it; off, there's no file")
    func orchestratorSendsTheSame() async throws {
        var sent: [[Data]] = [], reports: [[String]] = []
        for keeping in [true, false] {
            let bodies = Mutex<[Data]>([])
            var kept: KeptWords?
            var failed: (any Error)?
            let (record, report, out) = try await LocalExecutorRunTests.run {
                // The run's own wire, over a transport that keeps what reached oMLX.
                $0.executors = { request in
                    let answers = try LocalExecutorRunTests.fakeOMLX(standIn: request.standIn, folder: request.folder, invalidAt: 2)
                    let wire = try LocalWire(endpoint: OMLXModels.run.endpoint, log: request.folder.appending(path: OMLXExecutor.logName)) { request in
                        bodies.withLock { $0.append(request.httpBody ?? Data()) }
                        return try await answers(request)
                    }
                    return OMLXExecutor(settings: .init(model: Engine.inkling), key: "k", wire: wire)
                }
                guard keeping else { return }
                do { kept = try KeptWords(in: $0.out) } catch { failed = error }
                $0.words = kept?.keep
            }
            defer { try? FileManager.default.removeItem(at: out) }
            #expect(failed == nil && record.endState == .completed(reference: "1000"), "\(report)")
            #expect(AgentRunTests.unexpected(report).isEmpty, "\(AgentRunTests.unexpected(report))")
            let mine = bodies.withLock { $0 }, wire = try JSONLines<LocalWire.Record>.read(out.appending(path: OMLXExecutor.logName))
            #expect(mine.count > 5 && wire.map(\.sha256) == mine.map(\.sha256))
            sent.append(mine)
            reports.append(report.split(separator: "\n").filter { $0.hasPrefix("PASS ") || $0.hasPrefix("FAIL ") }.map { String($0.prefix { !$0.isNumber }) })

            let file = out.appending(path: KeptWords.name)
            guard keeping else {
                #expect(!FileManager.default.fileExists(atPath: file.path))
                continue
            }
            let lines = try KeptWords.read(file)
            #expect(lines.map(\.sha256) == wire.map(\.sha256) && lines.map(\.status) == wire.map(\.status) && lines.allSatisfy { $0.log == OMLXExecutor.logName })
            #expect(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int == 0o600)
            // Each request comes back whole from the file and the run's own frames.
            let folder = out.appending(path: "frames")
            let frames = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).map { try Data(contentsOf: $0) }
            let pictures = Dictionary(frames.map { ($0.sha256, $0) }) { first, _ in first }
            #expect(lines.map { KeptWords.body(of: $0, frames: pictures) } == mine)
            #expect(lines.contains { $0.calls != nil } && lines[1].other == String(decoding: LocalExecutorRunTests.invalidCall, as: UTF8.self))
        }
        #expect(sent[0] == sent[1], "the requests differ with the words kept")
        #expect(reports[0] == reports[1])
    }

    @Test("Orchestrator: the layer's wire and the planner's are told too, from their first request")
    func orchestratorTellsEveryWire() async throws {
        // The layer's, with nothing listening on the discard port: its first request is told, with no answer.
        let told = Mutex<[LocalWire.Exchange]>([])
        let folder = FileManager.default.temporaryDirectory.appending(path: "threshold-words-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var models = OMLXModels()
        models.endpoint = URL(string: "http://127.0.0.1:9/v1")!
        var options = try Self.practice { $0.words = { exchange in told.withLock { $0.append(exchange) } } }
        options.out = folder
        options.local = .omlx(key: "test-key", models: models)
        let record = try await Orchestrator.run(options, authorizer: StubAuthorizer())
        #expect(!record.passed && record.steps == 0)
        let logged = try JSONLines<LocalWire.Record>.read(folder.appending(path: "local.jsonl"))
        let layer = told.withLock { $0 }
        #expect(!layer.isEmpty && layer.map(\.body.sha256) == logged.map(\.sha256) && layer.allSatisfy { $0.log == "local.jsonl" && $0.answer == nil })

        // The planner's.
        told.withLock { $0 = [] }
        let (_, _, out) = try await AgentRunTests.run("L·I·S") { options in
            options.words = { exchange in told.withLock { $0.append(exchange) } }
            options.planners = { request in
                let wire = try LocalWire(endpoint: OMLXModels.run.endpoint, log: request.folder.appending(path: OMLXPlanner.logName), transport: LocalExecutorRunTests.planning())
                return OMLXPlanner(model: Engine.inkling, register: .general, endpoint: OMLXModels.run.endpoint, key: "k", wire: wire)
            }
        }
        defer { try? FileManager.default.removeItem(at: out) }
        let planner = try JSONLines<LocalWire.Record>.read(out.appending(path: OMLXPlanner.logName))
        #expect(!planner.isEmpty && told.withLock { $0 }.map(\.body.sha256) == planner.map(\.sha256))
    }

    @Test("Words are kept on stand-ins alone: a person who approves, a phone's household, one that doesn't say, none, a phone's calendar, a person's pick and a process that serves the phone are each refused; the same run without the words isn't")
    func refusals() throws {
        final class Silent: ContextSource {
            func compartment() async throws -> Compartment { try await ScriptedContext(household: .synthetic, answers: []).compartment() }
            func ask(_ question: DrawQuestion) async throws -> DrawAnswer { throw CancellationError() }
            func show(_ line: DrawLine) async {}
        }
        let stub = StubAuthorizer(), run = Self.phone
        let scenario = try RunSetupTests.scenario("linden-clinic-a1")
        // The controls: a practice run, one with the stand-ins' calendar and pick, and a scenario's as a pass makes it.
        try Self.practice().check(approvedBy: stub)
        try Self.practice { $0.grants = ScriptedGrants { _ in .notFound }; $0.chooser = ScriptedPhoneChooser(pick: nil, now: Date()) }.check(approvedBy: stub)
        var bench = try RunSetupTests.bench(scenario)
        #expect(bench.words == nil)
        bench.words = { _ in }
        try bench.check(approvedBy: stub)

        let refused: [(String, any Authorizer, (inout Orchestrator.Options) -> Void)] = [
            ("a person approves", PhoneAuthorizer(run: run, releaseKey: Data([4])), { _ in }),
            ("household is invented", stub, { $0.context = PhoneContext(run: run) }),
            ("household is invented", stub, { $0.context = Silent() }),
            ("household is invented", stub, { $0.context = nil }),
            ("Calendar or Health", stub, { $0.grants = PhoneGrants(run: run) }),
            ("a person picks", stub, { $0.chooser = LinkChooser(run: run) }),
            ("serves an iPhone", stub, { $0.servesTheLink = true }),
        ]
        for (why, authorizer, change) in refused {
            let options = try Self.practice(change)
            let error = #expect(throws: Refusal.self) { try options.check(approvedBy: authorizer) }
            #expect(error?.description.contains("invented people alone") == true && error?.description.contains(why) == true, "\(why): \(error?.description ?? "none")")
            // What's refused is keeping the words, not the run.
            var silent = options
            silent.words = nil
            #expect(throws: Never.self) { try silent.check(approvedBy: authorizer) }
        }
        // The app's own run, as the phone's tasks have it, keeps none; and it's refused if it's ever asked to.
        var app = try RunSetupTests.app(scenario)
        #expect(app.words == nil)
        app.words = { _ in }
        #expect(throws: Refusal.self) { try app.check(approvedBy: PhoneAuthorizer(run: run, releaseKey: Data([4]))) }
        #expect(throws: Refusal.self) { try app.check(approvedBy: stub) }
    }

    @Test("Orchestrator: a run given kept answers asks for one before each of its layer's requests, and what it's given never reaches a model")
    func orchestratorIsGivenAnswers() async throws {
        for given in [false, true] {
            let asked = Mutex<[Data]>([])
            let folder = FileManager.default.temporaryDirectory.appending(path: "threshold-words-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: folder) }
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            // Nothing listens on the discard port: a request that goes out fails.
            var models = OMLXModels()
            models.endpoint = URL(string: "http://127.0.0.1:9/v1")!
            var options = try Self.practice {
                $0.words = nil
                $0.notesSwitches = true
                $0.keptAnswers = { body in
                    asked.withLock { $0.append(body) }
                    return given ? LocalWire.Kept(answer: Data("{}".utf8), type: "application/json") : nil
                }
            }
            options.out = folder
            options.local = .omlx(key: "test-key", models: models)
            _ = try await Orchestrator.run(options, authorizer: StubAuthorizer())
            let logged = try JSONLines<LocalWire.Record>.read(folder.appending(path: "local.jsonl"))
            #expect(!logged.isEmpty && asked.withLock { $0 }.map(\.sha256) == logged.map(\.sha256))
            #expect(logged.allSatisfy { given ? $0.kept == true && $0.outcome == .sent : $0.kept == nil && $0.outcome == .failed })
            // No switch had a chance, so none wrote.
            #expect(!FileManager.default.fileExists(atPath: folder.appending(path: SwitchLog.name).path))
        }
        // As its words are kept, on stand-ins alone.
        var real = try Self.practice { $0.words = nil; $0.keptAnswers = { _ in nil } }
        #expect(throws: Never.self) { try real.check(approvedBy: StubAuthorizer()) }
        real.context = PhoneContext(run: Self.phone)
        let refusal = #expect(throws: Refusal.self) { try real.check(approvedBy: StubAuthorizer()) }
        #expect(refusal?.description.hasPrefix("another run's answers are given again in practice runs on invented people alone: ") == true, "\(refusal?.description ?? "none")")
    }

    @Test("Orchestrator: a refused run stops before anything of it starts: no folder of its own, no file, no request")
    func orchestratorRefusesBeforeItStarts() async throws {
        let told = Mutex(0)
        var options = try Self.practice { $0.words = { _ in told.withLock { $0 += 1 } } }
        options.out = FileManager.default.temporaryDirectory.appending(path: "threshold-words-\(UUID().uuidString)")
        options.context = PhoneContext(run: Self.phone)
        await #expect(throws: Refusal.self) { _ = try await Orchestrator.run(options, authorizer: StubAuthorizer()) }
        #expect(!FileManager.default.fileExists(atPath: options.out.path) && told.withLock { $0 } == 0)
    }
}
