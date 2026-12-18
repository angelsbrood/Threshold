import CleanRoom
import CryptoKit
import Fields
import Foundation
@testable import Handoff
import Household
@testable import Orchestrator
import Testing

/// Milestone 9 (the planner, after track C's first every-site task-sim): the handoff expects, for
/// each field asked, what the release carried, not the default profile's values. The phone's own
/// check proves a release is the chosen profile's split; the Mac checks the page holds what was
/// released, so a run released from a household profile passes with that profile's values.
@Suite("The handoff expects what the release carried", .serialized)
@MainActor
struct ReleasedValuesTests {
    /// Approves as the stub does, and releases a household profile's split: the chosen profile's
    /// value for each field it holds, the default's for the rest, as the phone splits them.
    final class SplitRelease: Authorizer {
        let stub = StubAuthorizer()
        let chosen: [AutofillField: ProfileValue]
        init(_ chosen: [AutofillField: ProfileValue]) { self.chosen = chosen }
        var answerable: Set<AutofillField> { stub.answerable }
        var asked: [Authorization.Asked] { stub.asked }
        var releaseKey: Data? { stub.releaseKey }
        func choose(_ choice: ReleaseChoice) throws { try stub.choose(choice) }
        func authorize(_ request: AuthorizationRequest) async throws -> Release {
            let approved = try await stub.authorize(request)
            let values = Dictionary(uniqueKeysWithValues: request.fields.compactMap { field in
                (chosen[field] ?? SyntheticProfile.values[field]).map { (field, $0) }
            })
            return Release(authorization: approved.authorization, values: values)
        }
    }

    static func run(_ authorizer: any Authorizer) async throws -> (RunRecord, report: String) {
        let out = FileManager.default.temporaryDirectory.appending(path: "threshold-released-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: out) }
        var options = Orchestrator.Options(task: "Place a hold on The Salt Road Almanac at Northgate Library.", provider: .scripted, out: out,
                                           room: RoomManager.Settings(golden: URL(filePath: "/nowhere"), rooms: URL(filePath: "/nowhere")))
        options.ground = Ground.standard.adding(.hold)
        options.family = GroundFamily.hold.name
        options.rooms = { FakeRooms(settings: $0) }
        let record = try await Orchestrator.run(options, authorizer: authorizer)
        return (record, (try? String(contentsOf: out.appending(path: "report.txt"), encoding: .utf8)) ?? "")
    }

    @Test("A hold released from Gran's profile passes with Gran's name: the confirmation holds what the release carried")
    func aHouseholdReleasePasses() async throws {
        // Gran's name isn't the default's, and the hold asks for it: the default's expectation fails here.
        #expect(SyntheticHousehold.gransValues[.name] != SyntheticProfile.values[.name] && GroundFamily.hold.asked.contains(.name))
        let (record, report) = try await Self.run(SplitRelease(SyntheticHousehold.gransValues))
        #expect(record.endState == .completed(reference: "4001", kind: .order), "\(report)")
        #expect(report.contains("PASS the hold endpoint's confirmation holds exactly the released values for the 2 fields the form asked for"), "\(report)")
        // Field names in the report, never a value.
        #expect(!report.contains("Wilhelmina"))
    }

    /// A key and its digest, as the witness keeps them.
    static let key = SymmetricKey(size: .bits256)
    static func digest(_ value: String) -> Data { Data(HMAC<SHA256>.authenticationCode(for: Data(value.utf8), using: key)) }
    static func digests(_ values: [AutofillField: ProfileValue], _ fields: [AutofillField]) -> [AutofillField: Data] {
        Dictionary(uniqueKeysWithValues: fields.compactMap { field in values[field].map { (field, digest($0.filled)) } })
    }
    static func taken(_ values: [AutofillField: ProfileValue], _ fields: [AutofillField]) -> [String: String] {
        Dictionary(uniqueKeysWithValues: fields.compactMap { field in values[field].map { (field.rawValue, $0.filled) } })
    }

    @Test("The check, by keyed digest: what was released holds; the default's values on the page, after a release from Gran's, don't; the default's values as the expectation fail Gran's release")
    func theCheckFollowsTheRelease() {
        let fields: [AutofillField] = [.name, .tel]
        let grans = SyntheticHousehold.gransValues
        #expect(RunHandoff.wrong(taken: Self.taken(grans, fields), released: Self.digests(grans, fields), digest: Self.digest).isEmpty)
        // The same release, with the default's values on the page: both fields differ.
        #expect(RunHandoff.wrong(taken: Self.taken(SyntheticProfile.values, fields), released: Self.digests(grans, fields), digest: Self.digest) == ["name", "tel"])
        // The mutation, the default profile's values as the expectation: Gran's page fails.
        #expect(RunHandoff.wrong(taken: Self.taken(grans, fields), released: Self.digests(SyntheticProfile.values, fields), digest: Self.digest) == ["name", "tel"])
        // A field taken that wasn't released, and one released that wasn't taken.
        #expect(RunHandoff.wrong(taken: Self.taken(grans, [.name]), released: Self.digests(grans, fields), digest: Self.digest) == ["tel"])
        #expect(RunHandoff.wrong(taken: Self.taken(grans, fields), released: Self.digests(grans, [.name]), digest: Self.digest) == ["tel"])
        #expect(RunHandoff.wrong(taken: [:], released: [:], digest: Self.digest).isEmpty)
    }
}
