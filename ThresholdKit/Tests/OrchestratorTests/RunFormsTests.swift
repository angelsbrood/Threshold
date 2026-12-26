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
    static func forms(_ sent: [LoggedRequest], made: [GroundConfirmation] = [], approvals: [(at: Date, commitment: Commitment?)] = [], yeses: [PressYes] = []) -> FormsSent {
        FormsSent(sent, host: host, confirmations: made, approvals: approvals, yeses: yeses)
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

    @Test("What a yes to a press let go is the next request of its kind in the site's log, and no other; what it made is kept, and a later Face ID stays for its own commitment")
    func byPress() {
        let thursday = Self.visit("Thursday"), log = [Self.sent(2, "/choose"), Self.sent(3, "/order"), Self.sent(5, "/order?again=1"), Self.sent(7, "/order")]
        func yes(_ seconds: Double, _ method: String = "POST", _ path: String? = "/order") -> PressYes { PressYes(id: "\(seconds)", at: Self.at(seconds), method: method, path: path) }
        func by(_ yeses: [PressYes]) -> [Int] { Self.forms(log, yeses: yeses).forms.filter(\.byPress).map(\.seq) }
        #expect(by([]).isEmpty && by([yes(35)]) == [5], "what went before it had none")
        #expect(by([yes(35, "PUT")]).isEmpty && by([yes(35, "POST", "/draft")]).isEmpty && by([yes(75)]).isEmpty)
        #expect(by([yes(15, "POST", nil)]) == [2], "where the browser couldn't tell the path, its method alone")
        #expect(by([yes(15), yes(16)]) == [3, 5], "each lets one go")
        #expect(Self.forms([Self.sent(4, "/caf%C3%A9")], yeses: [yes(5, "POST", "/café")]).bare.isEmpty)

        let forms = Self.forms(log, made: [Self.made(5, thursday)], yeses: [yes(35)])
        #expect(forms.unapproved.isEmpty && forms.pressed == [thursday] && forms.bare.map(\.seq) == [2, 3, 7])
        #expect(Self.forms(log, made: [Self.made(3, thursday), Self.made(5, nil)], yeses: [yes(35)]).unapproved.map(\.seq) == [3])
        #expect(Self.forms(log, made: [Self.made(5, nil)], yeses: [yes(35)]).pressed == [nil], "one the site can't name is kept as that")
        // One that made nothing is no commitment.
        #expect(Self.forms(log, yeses: [yes(35)]).pressed.isEmpty)
        // The Face ID given for the last page before both isn't spent on what went by the press.
        let both = Self.forms(log, made: [Self.made(5, thursday), Self.made(7, thursday)], approvals: [(Self.at(45), thursday)], yeses: [yes(35)])
        #expect(both.unapproved.isEmpty && both.pressed.count == 1)
    }

    @Test("Orchestrator: what a run's held presses let go by the person's yes is counted so, and what home let go by itself isn't")
    func heldPresses() async throws {
        let asked = try await RunPressTests.hire(readers: [RunPressTests.Every(answer: .done)]) { _, _ in true }, home = try await RunPressTests.hire(readers: [RunPressTests.Every(answer: .looks)])
        let yes = try #require(asked.record.forms), none = try #require(home.record.forms)
        #expect(!yes.forms.isEmpty && yes.forms.map(\.path) == none.forms.map(\.path))
        #expect(yes.forms.contains(where: \.byPress) && yes.bare.isEmpty && none.forms.allSatisfy { !$0.byPress } && !none.bare.isEmpty, "\(yes.forms) \(none.forms)")
        let took = try #require(asked.record.faceIDs), before = try #require(home.record.faceIDs)
        #expect(took.presses == yes.forms.count(where: \.byPress) && before == FaceIDs(signIn: 0, presses: 0, lastPage: took.lastPage), "\(took) \(before)")
        #expect(asked.report.contains("Forms that went by a Face ID for the press alone: ") && !home.report.contains("for the press alone"), "\(asked.report)")
    }

    @Test("Orchestrator: the Face ID for a sign-in is counted among those a run took, and none is where nobody could give it")
    func signIns() async throws {
        let site = FinisherTests.oneForm.behind(KitAccount(username: "wren.tally@example.test", password: "quillow-sable-41"))
        for isHome in [true, false] {
            let ran = try await ThirdReviewRunTests.run([FinisherTests.keswick], site: site, hasSignIn: isHome), took = try #require(ran.record.faceIDs)
            #expect(took.signIn == (isHome ? 1 : 0) && took.presses == 0, "\(took)")
        }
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
        #expect(right.record.faceIDs == FaceIDs(signIn: 0, presses: 0, lastPage: 1))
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
