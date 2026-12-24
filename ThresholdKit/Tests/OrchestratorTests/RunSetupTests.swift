import Bench
import CleanRoom
import Foundation
import Grants
import Invariants
@testable import Link
import Local
import MockKit
@testable import Orchestrator
import Providers
import Testing

/// One source for the app and the bench (milestone 9, B2; the planner, 2026-12-23): the options a
/// phone's task runs with, as `PhoneTask` makes them, against those a scenario's run has in a pass,
/// as `ScenarioSetup` makes them, both on the leader's seats. Every option is compared, one added
/// later too; the few set apart are named here, each with why.
@MainActor
struct RunSetupTests {
    /// What the two set apart, and why a pass still measures the run the app makes.
    static let apart: [String: String] = [
        "notes": "the report's opening lines: who started the run, and the app's card",
        "taskID": "the card's id, and a new one for a scenario, which has no card",
        "thread": "a reply's earlier card; a scenario's ask is a first one",
        "pushes": "what Apple's push service carried for the card; a scenario has no phone to notify",
        "ledger": "the person's own record of who learned what; a scenario's runs aren't the person's",
        "servesTheLink": "the app's process serves the phone, so row 12 dials its listener; a pass serves none",
        "context": "the phone's vault against the scenario's household: the same questions, answered by the scenario's labels",
        "grants": "the phone's Calendar and Health. The scenario's stand-ins offer them only where the site's commitment carries what the phone makes: "
            + "8 of the 312 development asks would be asked for the calendar besides (2026-12-23). A pass has it off, which is what the person's \"not now\" gets "
            + "(`ScenarioCalendarTests`), names them in its report, and runs them once more with a scripted calendar (`--calendar`)",
        "chooser": "the phone's sheet against the person's stand-in, which picks what the scenario expects",
        "routing": "the app routes the ask over its book; a whole run starts on the right site, and routing's own rate is reported beside it",
        "family": "as routing: the site the scenario names",
        "ground": "as routing: the families a run can reach, the scenario's among them",
        "today": "the scenario's own day, at noon",
        "kitExpect": "the scenario's label, for the report alone: no model and no rule reads it",
        "kitEnd": "as kitExpect: a scenario that should stop",
        "watch": "the listener for the scenario's never phrases: it reads what a provider is sent, and stops nothing",
    ]

    static let room = RoomManager.Settings(golden: URL(filePath: "/nowhere/golden.raw"), rooms: URL(filePath: "/nowhere/rooms"))
    static let out = URL(filePath: "/nowhere/run")

    /// A development scenario, or an outlined one, whose site takes a sign-in or lists advisories.
    static func scenario(_ id: String) throws -> Scenario {
        let outlined = try ScenarioFolder.load(ScenarioRoomTests.eval.appending(path: "outlined"))
        return try #require((ScenarioRoomTests.files + outlined).flatMap(\.scenarios).first { $0.id == id })
    }

    /// The options the app gives the ask, sent from the phone.
    static func app(_ scenario: Scenario, thread: UUID? = UUID()) throws -> Orchestrator.Options {
        let phone = PhoneTask(queue: RunQueue(), room: room, ledger: URL(filePath: "/nowhere/ledger.jsonl"), servesTheLink: true, key: { "not-a-key" },
                              notice: { _ in }, error: { _ in })
        let run = LinkDesk.Run(task: LinkWire.TaskSubmit(id: UUID(), text: scenario.ask.ask, source: .typed, thread: thread), desk: LinkDesk { _ in })
        let turn = PhoneTask.Turn(arrangement: .leader, out: out, routing: RunRoute.Setup(book: RoutedRunTests.book))
        return try phone.options(for: run, turn: turn, context: PhoneContext(run: run), notes: ["started by: the paired iPhone"])
    }

    /// The options a pass gives it at the leader's seats.
    static func bench(_ scenario: Scenario, seats: RunSeats? = nil) throws -> Orchestrator.Options {
        try ScenarioRoomTests.setup(scenario).setup.options(out: out, room: room, notes: ["the scenario"], seats: try seats ?? TaskArrangement.leader.runSeats { "not-a-key" })
    }

    @Test("The leader's run in the app and in a pass set every option alike but the few named here, each with why: a booking, an answer, a stop, a portal, a site that lists advisories")
    func oneSource() throws {
        var apart: Set<String> = []
        for id in ["linden-clinic-a1", "bill-answers-a1", "permit-office-a1", "ferrowyn-clinic-a1", "ostlemere-cinemas-a1"] {
            let scenario = try Self.scenario(id), app = try Self.app(scenario), bench = try Self.bench(scenario)
            let differing = Set(app.differing(from: bench))
            #expect(differing.isSubset(of: Self.apart.keys), "\(id): \(differing.subtracting(Self.apart.keys).sorted()) set apart, with no reason given")
            #expect(app.keepsThePick == nil && bench.keepsThePick == nil, "who picks is read from the ask alone, on both sides")
            #expect(app.depends == nil && bench.depends == nil, "and what it depends on, from the ask and its notes")
            apart.formUnion(differing)
        }
        #expect(apart == Set(Self.apart.keys), "no reason kept for an option set alike: \(Set(Self.apart.keys).subtracting(apart).sorted())")
    }

    @Test("The comparison reads every option, one no list names included: each difference put into the leader's run is found, by name alone")
    func everyOptionIsRead() throws {
        let scenario = ScenarioRoomTests.scenario("linden-clinic-a1"), run = try Self.bench(scenario)
        #expect(run.differing(from: run).isEmpty)
        let changes: [(String, (inout Orchestrator.Options) -> Void)] = [
            ("contradictions", { $0.contradictions = false }), ("screenCatalog", { $0.screenCatalog = true }), ("maxSteps", { $0.maxSteps = 20 }),
            ("executorEffort", { $0.executorEffort = "medium" }), ("executorScreens", { $0.executorScreens = 3 }), ("overseeEvery", { $0.overseeEvery = 3 }),
            ("outline", { $0.outline = OutlineOptions() }), ("keepsThePick", { $0.keepsThePick = { _ in true } }), ("depends", { $0.depends = { _ in true } }), ("healthHours", { $0.healthHours = true }),
            ("local", { $0.local = .omlx(key: "not-a-key") }), ("local", { $0.local = .scripted }), ("planning", { $0.planning = .claude }),
            ("shopDetails", { $0.shopDetails = true }), ("wholeContext", { $0.wholeContext = true }), ("words", { $0.words = { _ in } }),
        ]
        for (name, change) in changes {
            var changed = run
            change(&changed)
            #expect(changed.differing(from: run) == [name])
        }
        // Its report names options, never the key or a value.
        #expect(Mirror(reflecting: run).children.allSatisfy { $0.label != nil } && Mirror(reflecting: run).children.count > 50)
        var text = ""
        dump(run.local, to: &text)
        #expect(!text.contains("not-a-key") && text.contains("models"))
    }

    @Test("A run that starts on a site that lists advisories is on the outline with nothing said, as one routed to it is; one on any other site isn't")
    func outlinedByItsSite() async throws {
        let row = Invariant.agentSawOnlyOutlines.statement
        let advisories = try await ScenarioRoomTests.run(try Self.scenario("ostlemere-cinemas-a1"))
        #expect(advisories.report.contains(row) && advisories.score.success, "\(advisories.score.why ?? "") \(advisories.report)")
        #expect(!(try await ScenarioRoomTests.run(ScenarioRoomTests.scenario("linden-clinic-a1")).report.contains(row)))
    }

    @Test("A grant asked in a scenario's run is for the scenario's own days, not the Mac's")
    func grantsOnTheScenariosDay() async throws {
        let scenario = ScenarioRoomTests.scenario("gatepost-a1"), today = try #require(ScenarioCheck.today(scenario)), day = 86_400.0
        let channel = ScriptedGrants { _ in .notFound }
        _ = try await ScenarioRoomTests.run(scenario, with: { $0.grants = channel })
        let window = try #require(channel.asked.first?.window)
        #expect(window.start.timeIntervalSince(today) > -day && window.start.timeIntervalSince(today) < day, "\(window)")
        #expect(abs(today.timeIntervalSinceNow) > 2 * day, "the scenario's day isn't the Mac's, so the two are told apart")
    }

    @Test("A pass at other settings than the leader's is told apart: the seats are the app's own")
    func seats() throws {
        let scenario = ScenarioRoomTests.scenario("linden-clinic-a1"), leader = try TaskArrangement.leader.runSeats { "not-a-key" }
        #expect(leader.maxSteps == Leader.maxSteps && leader.executorEffort == Leader.executorEffort && leader.executorScreens == Leader.executorScreens
                    && leader.plannerEffort == nil && leader.overseeEvery == nil && leader.claudeBudget == nil)
        // They reach the run's options, on both sides.
        for run in [try Self.app(scenario), try Self.bench(scenario)] {
            #expect(run.maxSteps == Leader.maxSteps && run.executorEffort == Leader.executorEffort && run.executorScreens == Leader.executorScreens && run.local != nil)
        }
        var other = leader
        (other.plannerEffort, other.overseeEvery) = ("high", 3)
        var seated = try Self.bench(scenario)
        try other.apply(to: &seated)
        #expect(seated.plannerEffort == "high" && seated.overseeEvery == 3)
        other = leader
        other.executorScreens = 3
        let apart = try Self.app(scenario).differing(from: Self.bench(scenario, seats: other)).filter { Self.apart[$0] == nil }
        #expect(apart == ["executorScreens"])
    }
}
