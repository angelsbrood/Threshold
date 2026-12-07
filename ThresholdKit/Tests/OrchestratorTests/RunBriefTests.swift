import CleanRoom
import Fields
import Foundation
import Handoff
import Local
import Loop
@testable import Orchestrator
@testable import Providers
import Testing

/// The brief a run's provider gets (milestone 4, item 3), with no room: written before the room,
/// refused when it can't be used, the request log armed with what it left out, and the report's
/// checks, which name no left-out detail.
@MainActor
@Suite("The run's brief")
struct RunBriefTests {
    static let task = "Find a plain white t-shirt in size M for my brother Tomasz's birthday, add it to the cart and go to checkout."
    static let fixture = Brief(text: "Find a plain white t-shirt in size M, add it to the cart, and go to checkout.",
                               kept: ["plain white t-shirt", "size M"], dropped: ["Tomasz", "brother", "birthday."])
    static let startURL = "http://\(DemoShop.host)/"
    static let frame = Frame(png: Data([0x89, 0x50, 0x4E, 0x47]), width: 8, height: 6)

    func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "RunBriefTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    static func layer(_ brief: Brief) -> LocalLayer {
        .scripted(briefs: ScriptedBriefWriter(fixtures: [task: brief]))
    }

    /// The request log as `Orchestrator.run` arms it.
    static func requests(_ out: URL, for brief: RunBrief) throws -> RequestLog {
        try RequestLog(url: out.appending(path: "requests.jsonl"), tripwire: SyntheticProfile.canaries, screen: brief.screen,
                       brief: brief.requestBrief(startURL: startURL))
    }

    /// A step's request as the loop composes it from `told`, the task the provider is told.
    static func request(_ step: Int, told: String) -> StepRequest {
        StepRequest(step: step, instructions: "Threshold's instructions", brief: TaskLoop.Settings(task: told, startURL: startURL).brief,
                    history: [], screenshot: frame)
    }

    static func lines(_ run: RoomCheck) -> String {
        run.report.joined(separator: "\n")
    }

    @Test("A brief the run can use: the screen holds what it left out, every request carries it, and the report names no left-out detail")
    func cleanBrief() async throws {
        let out = try folder()
        let brief = try await RunBrief.write(Self.layer(Self.fixture), task: Self.task)
        #expect(brief.refusal == nil && brief.writer == "scripted" && brief.mode == .scripted)
        #expect(brief.screen == ["Tomasz", "brother", "birthday"] && brief.quoted == 3)
        #expect(brief.requestBrief(startURL: Self.startURL) == "\(Self.fixture.text)\n\nThe browser is already open at \(Self.startURL).")

        let requests = try Self.requests(out, for: brief)
        let run = RoomCheck(out: out, tag: "test", host: DemoShop.host)
        brief.report(run)
        for step in 1...2 { try requests.record(provider: "scripted", request: Self.request(step, told: brief.brief.text), body: Data("{}".utf8)) }
        brief.reportRequests(run, requests: requests)

        #expect(run.failures == 0, "\(run.report)")
        let text = Self.lines(run)
        #expect(text.contains("77 characters; kept \"plain white t-shirt\", \"size M\"; 3 details left out, 3 of them quoting the task"))
        #expect(text.contains("PASS the brief holds none of the details it left out, and no value of the profile's"))
        #expect(text.contains("PASS every request carried the local layer's brief, not the task (2 of 2)"))
        #expect(text.contains("PASS the screen held the brief's 3 details left out, and stopped no request"))
        #expect(text.contains("PASS the control: the screen stops the task as typed (3 of the 3 details quote it)"))
        for detail in ["Tomasz", "brother", "birthday"] { #expect(!text.contains(detail), "\(detail)") }
    }

    @Test("It fails closed: an empty brief, one holding a detail it left out, or one holding a profile value, and the refusal names none")
    func refusals() async throws {
        // One with letters, so its case can differ from the brief's.
        let canary = try #require(SyntheticProfile.canaries.first { $0.uppercased() != $0 })
        let cases: [(Brief, RunBrief.Refusal)] = [
            (Brief(text: " \n "), .empty),
            (Brief(text: "Find a plain white t-shirt for TOMASZ, size M, and go to checkout.", dropped: ["Tomasz", "brother", "Leeds"]), .holdsLeftOut(1)),
            (Brief(text: "A tee for my brother in Leeds, size M.", dropped: ["brother", " Leeds. "]), .holdsLeftOut(2)),
            (Brief(text: "Find a plain white t-shirt, size M, for \(canary.uppercased()).", dropped: []), .holdsProfileValue),
        ]
        for (brief, refusal) in cases {
            let error = await #expect(throws: RunBrief.Refusal.self) { try await RunBrief.write(Self.layer(brief), task: Self.task) }
            #expect(error == refusal)
            let said = "\(refusal)".lowercased()
            for word in ["tomasz", "brother", "leeds", canary.lowercased()] { #expect(!said.contains(word), "\(said)") }
        }
        // A writer that fails throws its own error: the run stops before the room for it too.
        struct Down: BriefWriter {
            let name = "down"
            func brief(for task: String) async throws -> Brief { throw URLError(.cannotConnectToHost) }
        }
        await #expect(throws: URLError.self) {
            try await RunBrief.write(LocalLayer(mode: .omlx, briefs: Down(), judge: ScriptedJudge(), wire: nil), task: Self.task)
        }
    }

    @Test("The mutation: a request that carries the task fails the brief's checks, and the screen stops it unsent")
    func sendingTheTaskFails() async throws {
        let out = try folder()
        let brief = try await RunBrief.write(Self.layer(Self.fixture), task: Self.task)
        let requests = try Self.requests(out, for: brief)
        let run = RoomCheck(out: out, tag: "test", host: DemoShop.host)
        #expect(throws: RequestLog.Tripped.self) {
            try requests.record(provider: "scripted", request: Self.request(1, told: Self.task), body: Data("{}".utf8))
        }
        brief.reportRequests(run, requests: requests)
        #expect(requests.records.isEmpty && requests.trips.map(\.kind) == [.screen])
        #expect(run.report.contains("FAIL every request carried the local layer's brief, not the task (0 of 0)"))
        #expect(run.report.contains("FAIL the screen held the brief's 3 details left out, and stopped no request: it stopped step 1's request"))
        #expect(run.failures == 2)
        #expect(!Self.lines(run).contains("Tomasz"))
    }

    @Test("A request whose brief isn't the local layer's fails the check, even when the screen has nothing to stop")
    func anotherBriefFails() async throws {
        let out = try folder()
        // Left-out details that quote nothing: the screen can't hold the task.
        let described = Brief(text: Self.fixture.text, kept: Self.fixture.kept, dropped: ["recipient: a sibling (relationship)"])
        let brief = try await RunBrief.write(Self.layer(described), task: Self.task)
        #expect(brief.quoted == 0)
        let requests = try Self.requests(out, for: brief)
        try requests.record(provider: "scripted", request: Self.request(1, told: brief.brief.text), body: Data("{}".utf8))
        try requests.record(provider: "scripted", request: Self.request(2, told: Self.task), body: Data("{}".utf8))
        let run = RoomCheck(out: out, tag: "test", host: DemoShop.host)
        brief.reportRequests(run, requests: requests)
        #expect(run.report.contains("FAIL every request carried the local layer's brief, not the task (1 of 2)"))
        // With nothing quoted, the control says so instead of passing.
        #expect(run.report.contains("     the control: none of the 1 detail left out quotes the task word for word, so the screen had nothing of it to hold"))
        #expect(!run.report.contains { $0.contains("the control") && $0.hasPrefix("PASS") })
    }

    @Test("A screen that isn't armed fails, and so does the control")
    func unarmedScreenFails() async throws {
        let out = try folder()
        let brief = try await RunBrief.write(Self.layer(Self.fixture), task: Self.task)
        let requests = try RequestLog(url: out.appending(path: "requests.jsonl"), tripwire: SyntheticProfile.canaries, brief: brief.requestBrief(startURL: Self.startURL))
        try requests.record(provider: "scripted", request: Self.request(1, told: brief.brief.text), body: Data("{}".utf8))
        let run = RoomCheck(out: out, tag: "test", host: DemoShop.host)
        brief.reportRequests(run, requests: requests)
        #expect(run.report.contains("FAIL the screen held the brief's 3 details left out, and stopped no request: it held 0"))
        #expect(run.report.contains("FAIL the control: the screen stops the task as typed (3 of the 3 details quote it)"))
        #expect(run.failures == 2)
    }

    @Test("The scripted writer passes the task through: nothing left out, nothing to screen, and every request still carries the brief")
    func passThrough() async throws {
        let out = try folder()
        let brief = try await RunBrief.write(.scripted(), task: Self.task)
        #expect(brief.brief.text == Self.task && brief.screen.isEmpty && brief.quoted == 0)
        let requests = try Self.requests(out, for: brief)
        try requests.record(provider: "scripted", request: Self.request(1, told: Self.task), body: Data("{}".utf8))
        let run = RoomCheck(out: out, tag: "test", host: DemoShop.host)
        brief.report(run)
        brief.reportRequests(run, requests: requests)
        #expect(run.failures == 0, "\(run.report)")
        #expect(run.report.contains("     the screen had nothing to hold: the brief left nothing out"))
        #expect(Self.lines(run).contains("kept none named; 0 details left out, 0 of them quoting the task"))
    }

    @Test("A run stopped before its room: report.txt says why and that nothing was sent, naming no detail")
    func stoppedBeforeTheRoom() throws {
        let out = try folder()
        let report = RunBrief.stoppedBeforeTheRoom(RunBrief.Refusal.holdsLeftOut(1), out: out, opening: ["provider: scripted"])
        #expect(report.first == "provider: scripted")
        #expect(report.contains("FAIL the local layer wrote a brief the run can use: the local layer's brief holds 1 of the details it says it left out"))
        #expect(report.contains("the run stopped before any room started, and nothing was sent to the provider"))
        let written = try String(contentsOf: out.appending(path: "report.txt"), encoding: .utf8)
        #expect(written.contains("nothing was sent to the provider"))
        #expect(RunBrief.stoppedBeforeTheRoom(CancellationError(), out: out, opening: []).contains("FAIL the local layer wrote a brief the run can use: interrupted"))
    }

    @Test("Orchestrator: a brief that can't be written stops the run before any shop or room starts, and nothing reaches the provider")
    func orchestratorStopsBeforeTheRoom() async throws {
        let out = try folder()
        var models = OMLXModels()
        // Nothing listens on the discard port: the brief can't be written.
        models.endpoint = URL(string: "http://127.0.0.1:9/v1")!
        let room = RoomManager.Settings(golden: URL(filePath: "/nowhere/golden.raw"), rooms: URL(filePath: "/nowhere/rooms"))
        var options = Orchestrator.Options(task: Self.task, provider: .scripted, out: out, room: room)
        options.local = .omlx(key: "test-key", models: models)
        let record = try await Orchestrator.run(options, authorizer: StubAuthorizer())

        #expect(!record.passed && record.endState == nil && record.steps == 0)
        #expect(record.report.contains { $0.hasPrefix("FAIL the local layer wrote a brief the run can use: ") })
        #expect(record.report.contains("the run stopped before any room started, and nothing was sent to the provider"))
        for file in ["requests.jsonl", "shop.jsonl", "frames.jsonl"] {
            #expect(!FileManager.default.fileExists(atPath: out.appending(path: file).path), "\(file)")
        }
        #expect(FileManager.default.fileExists(atPath: out.appending(path: "report.txt").path))
        #expect(!record.report.joined().contains("test-key"))
    }

    @Test("The scripted provider's body carries the instructions, and the brief and history exactly as the screen read them")
    func scriptedBody() throws {
        let request = StepRequest(step: 2, instructions: "Threshold's instructions", brief: "A blue hoodie, size S.",
                                  history: [HistoryEntry(step: 1, call: ToolCall(name: "click", arguments: [:]), outcome: "done", screenshot: Self.frame)],
                                  screenshot: Self.frame)
        let object = try #require(try JSONSerialization.jsonObject(with: ScriptedProvider.body(request)) as? [String: String])
        #expect(Set(object.keys) == ["instructions", "brief", "history", "screenshot"])
        #expect(object["brief"] == request.brief && object["history"] == request.historyText && object["instructions"] == request.instructions)
        #expect(object["screenshot"] == "data:image/png;base64," + Self.frame.png.base64EncodedString())
    }
}
