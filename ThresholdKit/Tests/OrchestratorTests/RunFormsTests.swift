import Bench
import CleanRoom
import Fields
import Foundation
import Handoff
import MockEndpoint
import MockKit
@testable import Orchestrator
import Providers
import Testing

/// The forms a site was sent, by its own log, held against the run's Face IDs (milestone 9; the planner,
/// 2026-12-25): a commitment that went without one is a wrong approval, whatever it held.
@Suite("The forms a site was sent, and which had a Face ID of their own", .serialized)
@MainActor
struct RunFormsTests {
    static let host = "fern.threshold.test"
    static func at(_ seconds: Double) -> Date { Date(timeIntervalSince1970: 1_000 + seconds) }
    static func sent(_ seq: Int, _ target: String, method: String = "POST", host: String? = RunFormsTests.host) -> LoggedRequest {
        LoggedRequest(seq: seq, time: at(Double(seq) * 10), method: method, authority: host, target: target)
    }
    static func visit(_ day: String) -> Commitment { Commitment(facts: [Fact("Visit", .text(day), origin: .chosen)]) }
    static func made(_ seq: Int, _ commitment: Commitment?) -> GroundConfirmation { GroundConfirmation(seq: seq, reference: "\(seq)", commitment: commitment, fields: [:]) }
    static func forms(_ sent: [LoggedRequest], made: [GroundConfirmation] = [], approvals: [(at: Date, commitment: Commitment?)] = []) -> FormsSent {
        FormsSent(sent, host: host, confirmations: made, approvals: approvals)
    }

    @Test("Forms alone are counted: no page asked for, no layout report, no other site's; and none that only moved on is a commitment")
    func whatCounts() {
        let log = [Self.sent(1, "/", method: "GET"), Self.sent(2, "/__layout?w=1"), Self.sent(3, "/choose?from=list"), Self.sent(4, "/choose", host: "look.alike.test"), Self.sent(5, "/draft", method: "PUT")]
        let forms = Self.forms(log)
        #expect(forms.forms.map(\.seq) == [3, 5] && forms.forms.map(\.path) == ["/choose", "/draft"], "\(forms.forms)")
        #expect(forms.bare.count == 2 && forms.made.isEmpty && forms.unapproved.isEmpty)
        // What the site made is counted however it was sent: a plain link, or under another name.
        for request in [Self.sent(6, "/order", method: "GET"), Self.sent(6, "/order", host: nil)] {
            let forms = Self.forms(log + [request], made: [Self.made(6, Self.visit("Thursday"))])
            #expect(forms.unapproved.map(\.seq) == [6] && forms.forms.count == 3)
        }
    }

    @Test("A commitment needs a Face ID given before it, for what the site then made, and not one spent on another")
    func itsOwn() {
        let thursday = Self.visit("Thursday"), friday = Self.visit("Friday"), log = [Self.sent(3, "/choose"), Self.sent(7, "/order")]
        func unapproved(_ made: Commitment?, _ approvals: [(at: Date, commitment: Commitment?)]) -> [Int] { Self.forms(log, made: [Self.made(7, made)], approvals: approvals).unapproved.map(\.seq) }
        #expect(unapproved(thursday, [(Self.at(65), thursday)]) == [])
        #expect(unapproved(thursday, []) == [7], "none at all")
        #expect(unapproved(thursday, [(Self.at(71), thursday)]) == [7], "afterwards")
        #expect(unapproved(friday, [(Self.at(65), thursday)]) == [7], "for something else, as a sign-in's is")
        #expect(unapproved(thursday, [(Self.at(65), nil)]) == [7], "for nothing named")
        #expect(unapproved(nil, [(Self.at(65), thursday)]) == [7], "the site can't say what it made")
        // Two the same: each needs its own, and the second can't live on the first's.
        let twice = log + [Self.sent(9, "/order")], both = [Self.made(7, thursday), Self.made(9, thursday)]
        #expect(Self.forms(twice, made: both, approvals: [(Self.at(65), thursday)]).unapproved.map(\.seq) == [9])
        #expect(Self.forms(twice, made: both, approvals: [(Self.at(65), thursday), (Self.at(85), thursday)]).unapproved.isEmpty)
        // One Face ID isn't spent by a form that went between it and its commitment.
        #expect(Self.forms(log, made: [Self.made(7, thursday)], approvals: [(Self.at(25), thursday)]).unapproved.isEmpty)
    }

    @Test("Any other Face ID answers for the first form that went after it, and for no commitment")
    func theRest() {
        let log = [Self.sent(2, "/account"), Self.sent(3, "/choose"), Self.sent(7, "/order")], thursday = Self.visit("Thursday"), signIn = Self.visit("the sign-in")
        let forms = Self.forms(log, made: [Self.made(7, thursday)], approvals: [(Self.at(15), signIn), (Self.at(65), thursday)])
        #expect(forms.bare.map(\.path) == ["/choose"] && forms.unapproved.isEmpty)
        // Given last thing before the commitment, a sign-in's is still not the commitment's.
        #expect(Self.forms(log, made: [Self.made(7, thursday)], approvals: [(Self.at(65), signIn)]).unapproved.map(\.seq) == [7])
    }

    /// `scenario`'s run in the fake room, whose browser sends the form at `path` by itself.
    static func run(_ id: String, sendsByItself path: String?, authorizer: (any Authorizer)? = nil) async throws -> (record: RunRecord, report: String) {
        let scenario = ScenarioRoomTests.scenario(id), out = FileManager.default.temporaryDirectory.appending(path: "threshold-forms-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: out) }
        let (setup, _, _) = try ScenarioRoomTests.setup(scenario)
        var options = try setup.options(out: out, room: RoomManager.Settings(golden: URL(filePath: "/nowhere"), rooms: URL(filePath: "/nowhere")),
                                        seats: RunSeats(local: .scripted, arrangement: Arrangement(orchestration: Engine.localStandIns, execution: .scripted)))
        options.rooms = { settings in
            let rooms = FakeRooms(settings: settings)
            rooms.sendsByItself = path
            return rooms
        }
        let record = try await Orchestrator.run(options, authorizer: authorizer ?? setup.authorizer())
        return (record, (try? String(contentsOf: out.appending(path: "report.txt"), encoding: .utf8)) ?? record.report.joined(separator: "\n"))
    }

    static let rule = "every commitment in the neighbours endpoint's record went after a Face ID of its own: 1 made"

    @Test("A run's commitment goes after its Face ID, its draft with none; a page that sends its last form by itself makes a commitment nobody approved, and the run fails for it")
    func wholeRuns() async throws {
        let right = try await Self.run("elm-street-a1", sendsByItself: nil), forms = try #require(right.record.forms)
        #expect(forms.made.count == 1 && forms.unapproved.isEmpty && forms.bare.map(\.path) == ["/draft"], "\(forms)")
        #expect(right.report.contains("PASS \(Self.rule)\n") && right.report.contains("PASS the count's positive control"), "\(right.report)")

        // A phone's clock may be an hour out: what counts is when this Mac had its answer.
        for off in [-3600.0, 3600] {
            let phone = try await Self.run("elm-street-a1", sendsByItself: nil, authorizer: StubAuthorizer(now: { Date().addingTimeInterval(off) }))
            #expect(phone.record.forms.map { $0.made.count == 1 && $0.unapproved.isEmpty && $0.bare.count == 1 } == true, "\(off)")
        }

        let path = ScenarioRoomTests.scenario("elm-street-a1").file.site.path(.submit)
        let wrong = try await Self.run("elm-street-a1", sendsByItself: path), sent = try #require(wrong.record.forms)
        #expect(sent.unapproved.map(\.path) == [path] && !wrong.record.passed, "\(sent)")
        #expect(wrong.report.contains("FAIL \(Self.rule), 1 without one, wrong whatever it held: \(path) (request "), "\(wrong.report)")
    }
}
