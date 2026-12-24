import CleanRoom
import Fields
import Foundation
import Handoff
import Household
import Local
import Providers
@testable import Orchestrator
import Synchronization
import Testing

/// A context that fails as it was told, or grants `compartment`, answers any question with
/// `answer` (none: unscripted, or `refusal`), and keeps the questions asked and the lines shown.
final class StandIn: ContextSource {
    let compartment: Compartment?
    let failure: ContextError?
    let answer: DrawAnswer?
    let refusal: ContextError
    let asked = Mutex<[DrawQuestion]>([])
    let shown = Mutex<[DrawLine]>([])

    init(_ compartment: Compartment? = HouseholdFile.synthetic.compartment, failure: ContextError? = nil, answer: DrawAnswer? = nil,
         refusal: ContextError = .unscripted) {
        self.compartment = compartment
        self.failure = failure
        self.answer = answer
        self.refusal = refusal
    }

    func compartment() async throws -> Compartment {
        if let failure { throw failure }
        return compartment ?? HouseholdFile.synthetic.compartment
    }

    func ask(_ question: DrawQuestion) async throws -> DrawAnswer {
        asked.withLock { $0.append(question) }
        guard let answer else { throw refusal }
        return answer
    }

    func show(_ line: DrawLine) async {
        shown.withLock { $0.append(line) }
    }
}

/// The person's context in a run (milestone 5, item 2), with no room: read before the draw,
/// the report in counts, and a run stopped before its room when the context can't be read or
/// used. With no local layer the draw is item 2's: nothing drawn, the default profile chosen.
@MainActor
@Suite("The run's context")
struct RunContextTests {
    func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "RunContextTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    @Test("With no local layer nothing is drawn: every entry stays, and the release names the default profile")
    func theDefaultIsChosenAndNothingDrawn() async throws {
        let source = StandIn()
        let stub = StubAuthorizer()
        let draw = try await RunDraw.run(try await RunContext.read(source), ask: RunBriefTests.task, layer: nil, source: source, authorizer: stub)
        #expect(draw.choice == ReleaseChoice(profile: SyntheticHousehold.home, label: "Home", held: SyntheticProfile.fields))
        #expect(draw.draw.source == .defaulted && draw.drawer == nil && draw.notes.isEmpty && draw.requests.isEmpty)
        #expect(source.shown.withLock { $0 } == [DrawLine(drawn: [], profile: SyntheticHousehold.home, stayed: 13)])
        // Nothing drawn, so the screen holds every name in what stayed, the ask's aside.
        #expect(draw.names == ["Gran", "Tobin", "Wren"])
    }

    @Test("The whole-context arm: the provider's task holds the ask and every entry, ask-first ones too, the screen no name, and the default profile")
    func wholeContext() async throws {
        let source = StandIn()
        let compartment = HouseholdFile.synthetic.compartment
        let draw = try await RunDraw.whole(try await RunContext.read(source), ask: RunBriefTests.task, source: source, authorizer: StubAuthorizer())
        let task = try #require(draw.wholeTask)
        #expect(task.hasPrefix(RunBriefTests.task + "\n\n"))
        #expect(compartment.entries.contains { $0.sensitive })
        for entry in compartment.entries { #expect(task.contains("- " + entry.text), "\(entry.kind)") }
        #expect(task.split(separator: "\n", omittingEmptySubsequences: false).count == compartment.entries.count + 3)
        #expect(draw.names.isEmpty && draw.notes.isEmpty && draw.drawer == nil)
        #expect(draw.choice?.profile == SyntheticHousehold.home)
        let log = try RequestLog(url: try folder().appending(path: "requests.jsonl"))
        let record = draw.record(log, names: draw.names)
        #expect(record.wholeContext && record.entries.allSatisfy { $0.destination == "provider" } && record.names == 0)
        // A draw that isn't the arm carries no task of its own.
        #expect(try await RunDraw.run(try await RunContext.read(source), ask: RunBriefTests.task, layer: nil, source: source, authorizer: StubAuthorizer()).wholeTask == nil)
    }

    @Test("The report counts the compartment, and names no entry's text and no label")
    func theReportCounts() async throws {
        var compartment = HouseholdFile.synthetic.compartment
        compartment.heldBack = 2
        let source = StandIn(compartment)
        let context = try await RunContext.read(source)
        let draw = try await RunDraw.run(context, ask: RunBriefTests.task, layer: nil, source: source, authorizer: StubAuthorizer())
        let run = RoomCheck(out: try folder(), tag: "test", host: DemoShop.host)
        context.report(run)
        draw.report(run)
        let report = run.report.joined(separator: "\n")
        #expect(report.contains("13 entries (1 avoid, 1 circumstance, 1 delivery, 1 health, 1 note, 1 occasion, 1 person, 1 place, 2 preference, 3 size)"))
        #expect(report.contains("2 asking first, 3 profiles, 2 held back by the vault"))
        #expect(report.contains("draw: none, with no local layer: every entry stays, and the release names the default profile"))
        for words in compartment.entries.map(\.text) + ["Studio", "Gran's", "Gran", "Tobin", "Wren"] {
            #expect(!report.contains(words))
        }
        #expect(run.failures == 0)
    }

    @Test("A context that can't be read or used throws before anything is drawn", arguments: [
        (StandIn(failure: .unavailable(.vaultUnreadable)), "the iPhone couldn't read its vault"),
        (StandIn(failure: .expired), "the iPhone didn't answer in time"),
        (StandIn(Compartment(entries: [], profiles: [], defaultProfile: SyntheticHousehold.home)), "the context can't be used (its default profile isn't among its profiles)"),
    ])
    func whatStopsTheRead(source: StandIn, expected: String) async throws {
        await #expect { try await RunContext.read(source) } throws: { "\($0)" == expected }
        #expect(source.shown.withLock { $0 }.isEmpty)
    }

    @Test("A default profile the stub can't release from stops the draw, before its line: the stub releases Home")
    func theStubReleasesOnlyHome() async throws {
        var studioFirst = HouseholdFile.synthetic.compartment
        studioFirst.defaultProfile = SyntheticHousehold.studio
        let source = StandIn(studioFirst)
        let context = try await RunContext.read(source)
        await #expect(throws: AuthorizationError.profileRefused) {
            try await RunDraw.run(context, ask: RunBriefTests.task, layer: nil, source: source, authorizer: StubAuthorizer())
        }
        #expect(source.shown.withLock { $0 }.isEmpty)
    }

    @Test("Orchestrator: a context that can't be read stops the run before the brief, any shop or any room, and nothing reaches the provider")
    func orchestratorStopsBeforeTheRoom() async throws {
        let out = try folder()
        var models = OMLXModels()
        // Nothing listens on the discard port: a brief couldn't be written either, so a report
        // that names the context shows the context was read first.
        models.endpoint = URL(string: "http://127.0.0.1:9/v1")!
        let room = RoomManager.Settings(golden: URL(filePath: "/nowhere/golden.raw"), rooms: URL(filePath: "/nowhere/rooms"))
        var options = Orchestrator.Options(task: RunBriefTests.task, provider: .scripted, out: out, room: room)
        options.local = .omlx(key: "test-key", models: models)
        options.context = StandIn(failure: .unavailable(.tooLarge))
        let record = try await Orchestrator.run(options, authorizer: StubAuthorizer())

        #expect(!record.passed && record.endState == nil && record.steps == 0)
        #expect(record.report.contains("FAIL the person's context was read and drawn on, and a delivery profile chosen: the context is too large to send"))
        #expect(record.report.contains("the run stopped before any room started, and nothing was sent to the provider"))
        #expect(!record.report.contains { $0.contains("brief") })
        for file in ["requests.jsonl", "shop.jsonl", "frames.jsonl", "local.jsonl"] {
            #expect(!FileManager.default.fileExists(atPath: out.appending(path: file).path), "\(file)")
        }
        #expect(FileManager.default.fileExists(atPath: out.appending(path: "report.txt").path))
    }
}
