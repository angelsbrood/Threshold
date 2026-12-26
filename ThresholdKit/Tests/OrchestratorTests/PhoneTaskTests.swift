import CleanRoom
import Fields
import Foundation
@testable import Handoff
import Household
import Link
import Local
@testable import Orchestrator
import Providers
import Testing

/// The phone's tasks on any arrangement (milestone 8, B1): the leader's settings in one place,
/// the Mac's switches read into seats that keep the boundary, and the run's options set from them.
struct PhoneTaskTests {
    private static let room = RoomManager.Settings(golden: URL(filePath: "/nowhere/golden.raw"), rooms: URL(filePath: "/nowhere/rooms"))

    private static func options(_ out: String = "2026-12-15T12-00-00Z-phone-test") -> Orchestrator.Options {
        Orchestrator.Options(task: "a task", execution: .scripted, out: ThresholdPaths.runs.appending(path: out), room: room)
    }

    /// The leader's local layer is the scenarios pass's from the suite's options, and a run's own
    /// models stay pass D's.
    @Test func theLeadersModelsAreTheSuitesAndARunsStayPassDs() throws {
        let models = Leader.models, run = OMLXModels.run
        // The set G1 freezes, as logged (milestone 9): "chosen", facts included.
        let named = try LocalFixes("over-asks,ids,wishes,deadline,unshown,effort-low,owner,facts,home-notes")
        #expect(Leader.fixes == named)
        #expect(models.fixes == Leader.fixes && models.deliberationEffort == .minimal)
        #expect(models.escalationCap == run.escalationCap && models.deliberationTokens == run.deliberationTokens
                    && models.decisionRatio == run.decisionRatio && models.unsureBelow == run.unsureBelow)
        #expect(models.engine == run.engine, "the same orchestration seat: Clef and Inkling")
        #expect(run.fixes == .chosen && run.deliberationEffort == nil, "OMLXModels.run is pass D's, untouched")
        #expect(Leader.arrangement == "L·–·I" && Leader.executorEffort == "minimal" && Leader.executorScreens == 5 && Leader.maxSteps == 30)
    }

    /// Every default is "chosen", with facts (milestone 9, the planner, 2026-12-17): the suite's
    /// set (by name, as `threshold-dev suite` passes it), the Mac app's (the leader's switch
    /// applied to a run's options), a plain run's (`OMLXModels.run`, the oMLX setup's default)
    /// and "chosen" are one set, so every run on the defaults has the decided facts and the rule
    /// at the signal. Of its brief fixes, those with no effect with facts are named, so nobody
    /// reads them as tuned.
    @Test func everyDefaultIsChosenWithFacts() throws {
        let logged = try LocalFixes("over-asks,ids,wishes,deadline,unshown,effort-low,owner,facts,home-notes")
        #expect(LocalFixes.chosen == logged && LocalFixes.chosen.brief.contains(.facts) && LocalFixes.chosen.brief.contains(.homeNotes))
        #expect(try LocalFixes(Leader.fixes.name) == .chosen, "the suite's")
        var options = Self.options()
        try TaskArrangement.leader.apply(to: &options, key: { "not-a-key" })
        guard case .omlx(_, let app)? = options.local else { Issue.record("the leader's layer isn't oMLX's"); return }
        #expect(app.fixes == .chosen, "the Mac app's")
        guard case .omlx(_, let plain) = LocalLayer.Setup.omlx(key: "not-a-key") else { Issue.record("not oMLX"); return }
        #expect(plain.fixes == .chosen && OMLXModels.run.fixes == .chosen, "a plain run's")
        #expect(LocalFixes.chosen.brief.filter(\.inertWithFacts) == Set<BriefFix>([.wishes, .deadline, .effortLow]))
    }

    /// Unset switches give the leader; the Claude switch and the local layer's switch change one
    /// seat each.
    @Test func theSwitchesReadIntoSeats() throws {
        let leader = try TaskArrangement.switches(arrangement: nil, provider: nil, local: nil)
        #expect(leader == TaskArrangement.leader)
        #expect(leader.seats.description == "L·–·I" && leader.layer == .omlx)
        #expect(leader.seats.orchestration == Leader.models.engine && leader.seats.execution == .local(Engine.inkling) && leader.seats.planning == nil)
        #expect(try TaskArrangement.switches(arrangement: nil, provider: "claude", local: nil).seats.description == "L·–·C")
        #expect(try TaskArrangement.switches(arrangement: nil, provider: "scripted", local: nil).seats.description == "L·–·S")
        let standIns = try TaskArrangement.switches(arrangement: nil, provider: nil, local: "scripted")
        #expect(standIns.seats.orchestration == Engine.localStandIns && standIns.layer == .scripted)
        #expect(try TaskArrangement.switches(arrangement: "L·K·I", provider: nil, local: "omlx").seats.planning == .local(Engine.clef))
        let none = try TaskArrangement.switches(arrangement: "–·–·S", provider: nil, local: nil)
        #expect(none.seats.orchestration == nil && none.seats.execution == .scripted)
        // The development switch: the stand-in executing, on the stand-ins' layer unless oMLX's
        // is named, so it's never without one.
        #expect(try TaskArrangement.development(local: nil) == TaskArrangement("L·–·S", layer: .scripted))
        #expect(try TaskArrangement.development(local: "scripted") == TaskArrangement.development(local: nil))
        #expect(try TaskArrangement.development(local: "omlx").seats.description == "L·–·S")
    }

    /// Seats that would let the person's context out never start, and a switch's value it doesn't
    /// take is refused rather than read as unset. Each case breaks one rule alone.
    @Test func switchesThatBreakARuleAreRefused() {
        #expect(throws: Boundary.Refused.self) { try TaskArrangement.switches(arrangement: "C·–·I", provider: nil, local: nil) }
        #expect(throws: Boundary.Refused.self) { try TaskArrangement.switches(arrangement: "L·I+draw·C", provider: nil, local: nil) }
        // The Claude switch can't put Claude where it would see a draw reader's frames.
        #expect(throws: Boundary.Refused.self) { try TaskArrangement.switches(arrangement: "L·I+draw·I", provider: "claude", local: nil) }
        #expect(throws: Refusal.self) { try TaskArrangement.switches(arrangement: nil, provider: "someone", local: nil) }
        #expect(throws: Refusal.self) { try TaskArrangement.switches(arrangement: nil, provider: nil, local: "elsewhere") }
        #expect(throws: Refusal.self) { try TaskArrangement.development(local: "elsewhere") }
        #expect(throws: ArrangementError.self) { try TaskArrangement.switches(arrangement: "L·I", provider: nil, local: nil) }
    }

    /// The run's options from the seats: the local layer with the leader's models, the seats by
    /// `arrange`, a local executor's and planner's settings, and the key read only for oMLX.
    @Test func applyingSetsTheLayerTheSeatsAndTheLeadersSettings() throws {
        var reads = 0
        let key = { () throws -> String in reads += 1; return "not-a-key" }
        var options = Self.options()
        try TaskArrangement.leader.apply(to: &options, key: key)
        guard case .omlx(_, let models)? = options.local else { Issue.record("the layer isn't oMLX's"); return }
        #expect(models == Leader.models && reads == 1)
        #expect(options.arrangement.description == "L·–·I" && options.execution == .local(Engine.inkling))
        #expect(options.executorEffort == Leader.executorEffort && options.executorScreens == Leader.executorScreens && options.plannerEffort == nil)
        #expect(options.maxSteps == Leader.maxSteps && options.stepLimit == 30)
        try options.check()
        #expect(try options.milestoneBudget() == nil, "no Claude seat, no budget")

        var none = Self.options()
        try TaskArrangement.switches(arrangement: "–·–·S", provider: nil, local: nil).apply(to: &none, key: key)
        #expect(none.local == nil && none.executorEffort == nil && none.executorScreens == nil && reads == 1, "no layer, no key read")
        try none.check()

        var standIns = Self.options()
        try TaskArrangement.switches(arrangement: nil, provider: nil, local: "scripted").apply(to: &standIns, key: key)
        #expect(standIns.local?.mode == .scripted && reads == 1 && standIns.execution == .local(Engine.inkling))

        var planned = Self.options()
        try TaskArrangement("L·I·I").apply(to: &planned, key: key)
        #expect(planned.plannerEffort == Leader.plannerEffort)
        var overseen = Self.options()
        try TaskArrangement("L·K·I").apply(to: &overseen, key: key)
        #expect(overseen.plannerEffort == nil, "Clef oversees through the judgment, and writes no plan")
    }

    /// The iPhone's approval, as a run gets it: an ask fails the test, since every run here is
    /// refused before one.
    @MainActor
    private static func iPhone() -> PhoneAuthorizer {
        PhoneAuthorizer(releaseKey: Data([4]), ask: { _, _, _, _, _, _, _, _, _, _ in
            Issue.record("the iPhone was asked")
            throw CancellationError()
        }, cleared: { _, _ in })
    }

    /// Nothing asks the iPhone with nothing checked (milestone 9, DoD 3): whatever the options,
    /// with no local layer the iPhone's approval refuses them and the stub's doesn't, so a new
    /// way to leave the layer out is refused too. The same options with the stand-ins' layer pass.
    @Test @MainActor func noRunWithoutALocalLayerIsTheIPhones() throws {
        let ways: [(String, (inout Orchestrator.Options) throws -> Void)] = [
            ("a plain run", { _ in }),
            ("the cart changed after the approval", { $0.changeCart = .afterApproval }),
            ("the cart changed at the submit", { $0.changeCart = .atSubmit }),
            ("a stop at the checkout", { $0.stopAtCheckout = true }),
            ("the adversary", { $0.adversary = true }),
            ("another site", { $0.family = GroundFamily.booking.name }),
            ("a planner that writes", { $0.planning = .scripted }),
            ("a local executor", { $0.execution = .local(Engine.inkling) }),
            ("a split task's researcher", { $0.part = .researcher }),
            ("the person's context whole", { $0.context = try Answering(); $0.wholeContext = true }),
            ("a booking's calendar", { $0.contradictions = true; $0.notes = ["a note"] }),
        ]
        for (name, change) in ways {
            var options = Self.options()
            try change(&options)
            #expect(options.local == nil)
            #expect(throws: Never.self, "\(name), the stub's") { try options.check(approvedBy: StubAuthorizer()) }
            #expect(throws: Refusal.self, "\(name), the iPhone's") { try options.check(approvedBy: Self.iPhone()) }
            // The whole-context arm takes no layer at all, so the iPhone never approves it.
            guard !options.wholeContext else { continue }
            options.local = .scripted
            #expect(throws: Never.self, "\(name), the iPhone's with the stand-ins' layer") { try options.check(approvedBy: Self.iPhone()) }
        }
    }

    /// The two ways found (2026-12-22): an arrangement switch with no L is refused before the run
    /// has a folder, let alone a room, and says which switch; the Mac's development run, which had
    /// no layer when `TaskLocal` was unset, now has the stand-ins' and isn't.
    @Test @MainActor func aTaskWithNoLocalLayerNeverStarts() async throws {
        let out = FileManager.default.temporaryDirectory.appending(path: "phone-task-unchecked-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: out) }
        let task = PhoneTask(queue: RunQueue(), room: Self.room, ledger: nil, servesTheLink: true, key: { "not-a-key" }, notice: { _ in }, error: { _ in })
        for text in ["–·–·S", "–·–·I"] {
            var options = task.options(task: "a task", out: out, notes: [])
            try PhoneTask.Turn(arrangement: try .switches(arrangement: text, provider: nil, local: nil), out: out).apply(to: &options, key: { "not-a-key" })
            options.rooms = { _ in Issue.record("a room was made"); return FakeRooms(settings: Self.room) }
            let outcome = await task.run(options, authorizer: Self.iPhone())
            #expect(!outcome.ending.passed && outcome.state == .failed && outcome.reason == .couldntStart)
            #expect(outcome.ending.end.hasPrefix("not started") && outcome.ending.end.contains("TaskArrangement"), "\(outcome.ending.end)")
            #expect(!FileManager.default.fileExists(atPath: out.path), "nothing of the run was made")
        }
        var development = task.options(task: "a task", out: out, notes: [])
        try TaskArrangement.development(local: nil).apply(to: &development, key: { "not-a-key" })
        try development.check(approvedBy: Self.iPhone())
        development.changeCart = .afterApproval
        try development.check(approvedBy: Self.iPhone())
    }

    /// An ask that depends on something open ends Refused with its own reason, before a room is
    /// made: a decision, never a failure (the planner, 2026-12-23).
    @Test @MainActor func anAskThatDependsOnSomethingOpenIsRefusedNotFailed() async throws {
        let out = FileManager.default.temporaryDirectory.appending(path: "phone-task-depends-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: out) }
        let task = PhoneTask(queue: RunQueue(), room: Self.room, ledger: nil, servesTheLink: true, key: { "not-a-key" }, notice: { _ in }, error: { _ in })
        var options = Self.options()
        options.out = out
        options.local = .scripted
        options.depends = { _ in true }
        options.rooms = { _ in Issue.record("a room was made"); return FakeRooms(settings: Self.room) }
        let outcome = await task.run(options, authorizer: Self.iPhone())
        #expect(outcome.ending.passed && outcome.state == .refused && outcome.reason == .depends, "\(outcome.ending.end) \(outcome.ending.firstFailure ?? "")")
    }

    /// Whoever asked got no answer to go on: every question fails with `error`.
    private struct Unanswered: ContextSource {
        let error: any Error
        func compartment() async throws -> Compartment { throw error }
        func ask(_ question: DrawQuestion) async throws -> DrawAnswer { throw error }
        func show(_ line: DrawLine) async {}
    }

    /// The person's own no, no answer in time and a choice closed without a pick are decisions,
    /// so the card is Refused, titled "Stopped"; a task that ended under its open question and
    /// notes that couldn't be read failed (the planner, 2026-12-23). The run's own record says
    /// the same as its card.
    @Test(arguments: [(ContextError.declined("not now"), LinkWire.CardState.refused, StopReason.declined), (ContextError.expired, .refused, .noAnswer), (NoAnswer(), .refused, .noPick),
                      (ContextError.withdrawn, .failed, .withdrawn), (ContextError.unavailable(.vaultUnreadable), .failed, .contextUnavailable)]
              as [(any Error, LinkWire.CardState, StopReason)])
    @MainActor func thePersonsOwnNoIsRefusedNotFailed(_ error: any Error, _ state: LinkWire.CardState, _ reason: StopReason) async throws {
        let out = FileManager.default.temporaryDirectory.appending(path: "phone-task-unanswered-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: out) }
        let task = PhoneTask(queue: RunQueue(), room: Self.room, ledger: nil, servesTheLink: true, key: { "not-a-key" }, notice: { _ in }, error: { _ in })
        var options = Self.options()
        (options.out, options.local, options.context) = (out, .scripted, Unanswered(error: error))
        options.rooms = { _ in Issue.record("a room was made"); return FakeRooms(settings: Self.room) }
        let outcome = await task.run(options, authorizer: Self.iPhone())
        #expect(outcome.state == state && outcome.reason == reason, "\(outcome.state) \(String(describing: outcome.reason))")
        let ending = try #require(RunEnding.read(out))
        #expect(ending.state == state && ending.stop == reason, "the run's record says what its card does")
    }

    /// With the Claude switch on, the task starts only with the current milestone's budget, as every
    /// Claude seat does.
    @Test func theClaudeSwitchNeedsTheMilestonesBudget() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "phone-task-budget-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        var options = Self.options("2026-12-15T12-00-00Z-phone-L.-.C")
        try TaskArrangement.switches(arrangement: nil, provider: "claude", local: nil).apply(to: &options, key: { "not-a-key" })
        #expect(options.execution == .claude && options.executorEffort == nil)
        #expect(throws: Refusal.self) { try options.check() }
        let budget = try #require(try options.milestoneBudget(ledger: folder.appending(path: "claude-use.jsonl")))
        #expect(budget.milestone == ClaudeBudget.current.milestone && budget.milestoneCap == ClaudeBudget.current.cap && budget.pass == "2026-12-15T12-00-00Z-phone-L.-.C")
        options.claudeBudget = budget
        try options.check()
    }

    /// The step-limit switch (milestone 8, C7): a turn's limit replaces the leader's, and with
    /// Claude executing the task's Claude budget is that limit, so two tasks at 7 ask 14 at most.
    /// Unset, the leader's 30; a value outside 1–30, a fraction, a string or a flag is refused.
    @Test func aTurnsStepLimitIsItsClaudeBudget() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "phone-task-steps-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let claude = try TaskArrangement.switches(arrangement: nil, provider: "claude", local: nil)
        var limited = Self.options("2026-12-16T15-00-00Z-phone-L.-.C")
        try PhoneTask.Turn(arrangement: claude, out: limited.out, maxSteps: 7).apply(to: &limited, key: { "not-a-key" })
        #expect(limited.maxSteps == 7 && limited.stepLimit == 7 && limited.execution == .claude)
        #expect(try limited.milestoneBudget(ledger: folder.appending(path: "claude-use.jsonl"))?.cap == 7)
        var leaders = Self.options("2026-12-16T15-00-00Z-phone-L.-.C")
        try PhoneTask.Turn(arrangement: claude, out: leaders.out).apply(to: &leaders, key: { "not-a-key" })
        #expect(leaders.maxSteps == Leader.maxSteps)
        #expect(try leaders.milestoneBudget(ledger: folder.appending(path: "claude-use.jsonl"))?.cap == Leader.maxSteps)

        #expect(try PhoneTask.Turn.steps(nil) == nil)
        #expect(try PhoneTask.Turn.steps(NSNumber(value: 7)) == 7)
        #expect(try PhoneTask.Turn.steps(NSNumber(value: 1)) == 1 && PhoneTask.Turn.steps(NSNumber(value: Leader.maxSteps)) == Leader.maxSteps)
        for refused: Any in [NSNumber(value: 0), NSNumber(value: Leader.maxSteps + 1), NSNumber(value: -3), NSNumber(value: 7.5), "7", NSNumber(value: true)] {
            #expect(throws: Refusal.self) { try PhoneTask.Turn.steps(refused) }
        }
    }

    /// A phone task's options: row 12 reads the link log of the host that serves the phone
    /// (Threshold for macOS's unless a test host's), and a booking's disagreeing notes go to the
    /// person.
    @MainActor @Test func aPhoneTasksOptionsReadTheServingHostsLinkLog() {
        #expect(Self.options().linkLog == LinkLog.standardURL)
        let log = URL(filePath: "/nowhere/test-host/link.jsonl")
        let task = PhoneTask(queue: RunQueue(), room: Self.room, ledger: nil, servesTheLink: false, linkLog: log, key: { "not-a-key" },
                             notice: { _ in }, error: { _ in })
        let options = task.options(task: "a task", out: URL(filePath: "/nowhere/run"), notes: ["a note"])
        #expect(options.linkLog == log && !options.servesTheLink && options.contradictions && options.notes == ["a note"])
        let mac = PhoneTask(queue: RunQueue(), room: Self.room, ledger: nil, servesTheLink: true, key: { "not-a-key" }, notice: { _ in }, error: { _ in })
        #expect(mac.options(task: "a task", out: URL(filePath: "/nowhere/run"), notes: []).linkLog == LinkLog.standardURL)
    }

    /// A run's folder names its seats in ASCII, and reads back as the same seats.
    @Test func theFolderNameReadsBackAsTheSeats() throws {
        for text in ["L·–·I", "L·–·C", "–·–·S", "L·K·I", "L·I+draw·I"] {
            let arrangement = try TaskArrangement(text)
            let name = arrangement.folderName
            let ascii = name.unicodeScalars.allSatisfy { $0.isASCII }
            #expect(ascii, "\(name)")
            #expect(try Arrangement.parse(name, layer: TaskArrangement.engine(.omlx)) == arrangement.seats, "\(text) as \(name)")
        }
        #expect(TaskArrangement.leader.folderName == "L.-.I")
    }
}
