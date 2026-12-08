import CleanRoom
import Fields
import Foundation
import Handoff
import Household
import Local
@testable import Orchestrator
import Synchronization
import Testing

/// A context that fails as it was told, or grants `compartment`, and keeps the lines shown.
final class StandIn: ContextSource {
    let compartment: Compartment?
    let failure: ContextError?
    let shown = Mutex<[DrawLine]>([])

    init(_ compartment: Compartment? = HouseholdFile.synthetic.compartment, failure: ContextError? = nil) {
        self.compartment = compartment
        self.failure = failure
    }

    func compartment() async throws -> Compartment {
        if let failure { throw failure }
        return compartment ?? HouseholdFile.synthetic.compartment
    }

    func ask(_ question: DrawQuestion) async throws -> DrawAnswer {
        throw ContextError.unscripted
    }

    func show(_ line: DrawLine) async {
        shown.withLock { $0.append(line) }
    }
}

/// The person's context in a run (milestone 5, item 2), with no room: read before the brief,
/// the default profile chosen, the card's line, the report in counts, and a run stopped before
/// its room when the context can't be read or used.
@MainActor
@Suite("The run's context")
struct RunContextTests {
    func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "RunContextTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    @Test("Until the draw, nothing is drawn: every entry stays, and the release names the default profile")
    func theDefaultIsChosenAndNothingDrawn() async throws {
        let source = StandIn()
        let stub = StubAuthorizer()
        let context = try await RunContext.read(source, authorizer: stub)
        #expect(context.choice == ReleaseChoice(profile: SyntheticHousehold.home, label: "Home", held: SyntheticProfile.fields))
        #expect(context.line == DrawLine(drawn: [], profile: SyntheticHousehold.home, stayed: 13))
        #expect(source.shown.withLock { $0 } == [context.line])
    }

    @Test("The report counts the compartment, and names no entry's text and no label")
    func theReportCounts() async throws {
        var compartment = HouseholdFile.synthetic.compartment
        compartment.heldBack = 2
        let context = try await RunContext.read(StandIn(compartment), authorizer: StubAuthorizer())
        let run = RoomCheck(out: try folder(), tag: "test", host: DemoShop.host)
        context.report(run)
        let report = run.report.joined(separator: "\n")
        #expect(report.contains("13 entries (1 avoid, 1 circumstance, 1 delivery, 1 health, 1 note, 1 occasion, 1 person, 1 place, 2 preference, 3 size)"))
        #expect(report.contains("2 asking first, 3 profiles, 2 held back by the vault"))
        #expect(report.contains("drawn 0, stayed 13") && report.contains("the release names the default profile"))
        for words in compartment.entries.map(\.text) + ["Studio", "Gran's"] {
            #expect(!report.contains(words))
        }
        #expect(run.failures == 0)
    }

    @Test("A context that can't be read or used, or a profile the authorizer can't release, throws before anything is chosen", arguments: [
        (StandIn(failure: .unavailable(.vaultUnreadable)), "the iPhone couldn't read its vault"),
        (StandIn(failure: .expired), "the iPhone didn't answer in time"),
        (StandIn(Compartment(entries: [], profiles: [], defaultProfile: SyntheticHousehold.home)), "the context can't be used (its default profile isn't among its profiles)"),
    ])
    func whatStopsTheRead(source: StandIn, expected: String) async throws {
        let stub = StubAuthorizer()
        await #expect { try await RunContext.read(source, authorizer: stub) } throws: { "\($0)" == expected }
        #expect(source.shown.withLock { $0 }.isEmpty)
    }

    @Test("A default profile the stub can't release from stops the read: item 2's runs release Home")
    func theStubReleasesOnlyHome() async throws {
        var studioFirst = HouseholdFile.synthetic.compartment
        studioFirst.defaultProfile = SyntheticHousehold.studio
        await #expect(throws: AuthorizationError.profileRefused) { try await RunContext.read(StandIn(studioFirst), authorizer: StubAuthorizer()) }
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
        #expect(record.report.contains("FAIL the person's context was read and a delivery profile chosen: the context is too large to send"))
        #expect(record.report.contains("the run stopped before any room started, and nothing was sent to the provider"))
        #expect(!record.report.contains { $0.contains("brief") })
        for file in ["requests.jsonl", "shop.jsonl", "frames.jsonl", "local.jsonl"] {
            #expect(!FileManager.default.fileExists(atPath: out.appending(path: file).path), "\(file)")
        }
        #expect(FileManager.default.fileExists(atPath: out.appending(path: "report.txt").path))
    }
}
