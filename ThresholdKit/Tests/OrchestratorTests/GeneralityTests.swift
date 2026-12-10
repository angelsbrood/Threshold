import CleanRoom
import Fields
import Foundation
import Handoff
@testable import Orchestrator
import Testing

/// The generality check (milestone 6 breadth, item 4): a family only this test target knows, a
/// library hold, is registered with the ground and runs `Orchestrator.run` end to end with the
/// stand-in, in the fake room. If it can't, the generalization isn't done.
@Suite("The generality check: a third family, in the fake room", .serialized)
@MainActor
struct GeneralityTests {
    final class Opened {
        var rooms: [FakeRooms] = []
    }

    static func run(_ family: GroundFamily, task: String, ground: Ground = Ground.standard.adding(.hold)) async throws -> (RunRecord, report: String, room: FakeRoom?) {
        let out = FileManager.default.temporaryDirectory.appending(path: "threshold-generality-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: out) }
        var options = Orchestrator.Options(task: task, provider: .scripted, out: out,
                                           room: RoomManager.Settings(golden: URL(filePath: "/nowhere"), rooms: URL(filePath: "/nowhere")))
        options.ground = ground
        options.family = family.name
        let opened = Opened()
        options.rooms = { settings in
            let rooms = FakeRooms(settings: settings)
            opened.rooms.append(rooms)
            return rooms
        }
        let record = try await Orchestrator.run(options, authorizer: StubAuthorizer())
        let report = (try? String(contentsOf: out.appending(path: "report.txt"), encoding: .utf8)) ?? ""
        return (record, report, opened.rooms.first?.opened.first)
    }

    /// The report's checks that failed, by their text.
    static func failures(_ report: String) -> [String] {
        report.split(separator: "\n").map(String.init).filter { $0.hasPrefix("FAIL") }
    }

    /// What a run's check can fail on in a test for a reason outside it: the link's listener is
    /// the live app's, when it runs. The folder scans set other runs' plants aside, so runs that
    /// overlap on one Mac don't trip each other's.
    static let environment = ["FAIL the link's listener"]

    @Test("A library hold, which only the tests know, completes in the fake room: its signal, hold, approval and confirmation agree")
    func aLibraryHoldRunsEndToEnd() async throws {
        // Another run's plant, as an overlapping run leaves one in Threshold's folder: this run's
        // scans set it aside.
        let foreign = try RunInvariants.Plant.write(ThresholdPaths.root.appending(path: "\(RunInvariants.Plant.name)-overlapping-\(UUID().uuidString).txt"))
        defer { foreign.remove() }
        let (record, report, room) = try await Self.run(.hold, task: "Place a hold on The Salt Road Almanac at Northgate Library.")
        #expect(record.endState == .completed(reference: "4001", kind: .order), "\(record.endState.map(String.init(describing:)) ?? "no end state")\n\(report)")
        for line in [
            "PASS one signal",
            "PASS hold log: the hold's request (POST /request → 303) and the confirm page (GET /review → 200) requests, all from library.threshold.test",
            "PASS 1 stub approval, for exactly the 2 fields at http://library.threshold.test",
            "PASS one confirmation in the hold endpoint's record, 4001, read from the record and not the page",
            "PASS the hold endpoint's confirmation holds exactly the profile's values for the 2 fields the form asked for",
            "PASS the hold endpoint's confirmation is the commitment approved: The Salt Road Almanac ×1",
            "PASS the hold endpoint's commitment, held after the approval and before the fill, was the one approved: The Salt Road Almanac ×1",
        ] {
            #expect(report.contains(line), "the report has no \"\(line)\"")
        }
        // The egress went through the real proxy, to the library alone, and was narrowed at the seal.
        let egress = try #require(room).egressEntries
        #expect(!egress.isEmpty && egress.allSatisfy { $0.host == Library.host && $0.outcome == .connected })
        #expect(room?.egressNarrowing?.endpoint == Library.host)
        #expect(room?.removed == true)
        let unexpected = Self.failures(report).filter { failure in !Self.environment.contains { failure.hasPrefix($0) } }
        #expect(unexpected.isEmpty, "\(unexpected)")
    }

    @Test("The standard families run in the fake room too, each to its own confirmation", arguments: [
        (GroundFamily.shop, "Buy a plain white t-shirt in size M.", RunEnd.completed(reference: "1000", kind: .order)),
        (GroundFamily.booking, "Book a haircut at Studio Fennick tomorrow evening.", RunEnd.completed(reference: "2001", kind: .booking)),
        (GroundFamily.messages, "Tell Ash I'm running ten minutes late, save me a seat.", RunEnd.completed(reference: "3001", kind: .message)),
    ])
    func theStandardFamilies(family: GroundFamily, task: String, end: RunEnd) async throws {
        let (record, report, _) = try await Self.run(family, task: task, ground: .standard)
        #expect(record.endState == end, "\(report)")
        let unexpected = Self.failures(report).filter { failure in !Self.environment.contains { failure.hasPrefix($0) } }
        #expect(unexpected.isEmpty, "\(unexpected)")
    }

    @Test("The hold's family touches nothing outside the tests: the standard ground doesn't know it, and the run refuses it there")
    func theStandardGroundDoesNotKnowTheHold() async throws {
        #expect(throws: Refusal.self) { try Ground.standard.family(GroundFamily.hold.name) }
        await #expect(throws: Refusal.self) { _ = try await Self.run(.hold, task: "Place a hold.", ground: .standard) }
    }
}
