import CleanRoom
import Fields
import Foundation
import Household
@testable import Handoff
import Loop
import MockShop
import Providers
@testable import Orchestrator
import Testing

/// The parts of a run that need no room: how it reads approvals, its options, its summary,
/// and the shop's expectations. A whole run is `threshold-dev run`'s, against a golden image.
@MainActor
struct OrchestratorTests {
    // MARK: - Approvals come from the witness, whatever the authorizer

    @Test func theWitnessRecordsEachApprovalAndLetsGoOfTheRelease() async throws {
        let witness = Witness(StubAuthorizer())
        let request = AuthorizationRequest(endpoint: DemoShop.endpoint, fields: DemoShop.asked)
        try await witness.withRelease(request) { release in
            #expect(witness.release === release)
            #expect(!release.isCleared)
        }
        #expect(witness.release == nil)
        #expect(witness.approvals.count == 1)
        let approval = try #require(witness.approvals.first)
        #expect(approval.fields == DemoShop.asked && approval.endpoint == DemoShop.endpoint && approval.method == .stub)
    }

    @Test func theWitnessRecordsNothingForARefusal() async {
        let witness = Witness(StubAuthorizer())
        await #expect(throws: AuthorizationError.emptyRequest) {
            try await witness.authorize(AuthorizationRequest(endpoint: DemoShop.endpoint, fields: []))
        }
        #expect(witness.approvals.isEmpty && witness.release == nil)
    }

    /// The approval's method is the authorizer's own: the witness passes it through.
    @Test func theWitnessKeepsTheAuthorizersMethod() async throws {
        let witness = Witness(FaceIDStandIn())
        try await witness.withRelease(AuthorizationRequest(endpoint: DemoShop.endpoint, fields: [.name])) { _ in }
        #expect(witness.approvals.map(\.method) == [.faceID])
    }

    // MARK: - Options

    @Test func theStepLimit() {
        let room = RoomManager.Settings(golden: URL(filePath: "/nowhere/golden.raw"), rooms: URL(filePath: "/nowhere/rooms"))
        var options = Orchestrator.Options(task: "a task", provider: .scripted, out: URL(filePath: "/nowhere/run"), room: room)
        #expect(options.stepLimit == TaskLoop.Settings.defaultMaxSteps)
        options.adversary = true
        #expect(options.stepLimit == Orchestrator.adversarySteps)
        options.maxSteps = 3
        #expect(options.stepLimit == 3)
    }

    @Test func providersThatCantRunAreRefused() async throws {
        try await Orchestrator.Provider.scripted.check()
        await #expect(throws: Refusal.self) { try await Orchestrator.Provider.openai.check() }
        try await Engine.scripted.check()
        await #expect(throws: Refusal.self) { try await Engine.pcc.check() }
        await #expect(throws: Refusal.self) { try await Engine.openai.check() }
    }

    // MARK: - Seats (milestone 7, A1)

    @Test func theArrangementIsTodaysByDefault() {
        let room = RoomManager.Settings(golden: URL(filePath: "/nowhere/golden.raw"), rooms: URL(filePath: "/nowhere/rooms"))
        var options = Orchestrator.Options(task: "a task", provider: .scripted, out: URL(filePath: "/nowhere/run"), room: room)
        #expect(options.arrangement.description == "–·–·S" && options.execution == .scripted)
        options.local = .scripted
        #expect(options.arrangement.description == "L·–·S" && options.arrangement.orchestration == Engine.localStandIns)
        options.local = .omlx(key: "k")
        #expect(options.arrangement.orchestration == .local("clef-oQ4e+Inkling-2-Mini-oQ4e-mtp"))
        #expect(Orchestrator.Options(task: "a task", provider: .claude, out: URL(filePath: "/nowhere/run"), room: room).arrangement.description == "–·–·C")
    }

    @Test func theOptionsCheckTheBoundaryAndWhatIsntBuiltYet() throws {
        let room = RoomManager.Settings(golden: URL(filePath: "/nowhere/golden.raw"), rooms: URL(filePath: "/nowhere/rooms"))
        var options = Orchestrator.Options(task: "a task", provider: .scripted, out: URL(filePath: "/nowhere/run"), room: room)
        options.local = .scripted
        try options.check()
        // An inside planner reading the draw, for an outside executor: the boundary refuses it
        // before anything else.
        options.planning = .local(Engine.inkling)
        options.plannerReadsDraw = true
        #expect(throws: Boundary.Refused.self) { try options.check() }
        // Inside to inside keeps the boundary: decision 3's one extra arrangement (A4), a local
        // planner that writes, reading the local layer's draw. Clef writes nothing, and the draw
        // needs the layer.
        options.execution = .local(Engine.qwen4)
        try options.check()
        options.planning = .local(Engine.clef)
        #expect(throws: Refusal.self) { try options.check() }
        options.planning = .local(Engine.inkling)
        options.local = nil
        #expect(throws: Refusal.self) { try options.check() }
        options.local = .scripted
        // The planning seat (A4): the stand-in, a local model that writes, Claude, or Clef through
        // the local layer's judgment; the local stand-ins don't plan, and PCC waits.
        options.execution = .scripted
        options.plannerReadsDraw = false
        // (Claude plans with a ledger budget: everyClaudeSeatTakesMilestone7sLedger.)
        for engine in [Engine.scripted, .local(Engine.inkling), .local(Engine.qwen4), .local(Engine.clef)] {
            options.planning = engine
            try options.check()
        }
        for engine in [Engine.localStandIns, .pcc, .openai] {
            options.planning = engine
            #expect(throws: Refusal.self) { try options.check() }
        }
        options.planning = .local(Engine.clef)
        options.local = nil
        #expect(throws: Refusal.self, "Clef oversees through the local layer's judgment") { try options.check() }
        options.planners = { _ in ScriptedPlanner() }
        try options.check()
        options.planners = nil
        options.local = .scripted
        // Oversight every 0 steps makes no run.
        options.planning = .scripted
        options.overseeEvery = 0
        #expect(throws: Refusal.self) { try options.check() }
        options.overseeEvery = 5
        options.planning = nil
        options.plannerReadsDraw = false
        // A local executor (A3), with its effort; not Clef or the stand-ins, which don't call tools.
        options.execution = .local(Engine.qwen4)
        options.executorEffort = "medium"
        try options.check()
        options.execution = .local(Engine.inkling)
        try options.check()
        for engine in [Engine.local(Engine.clef), Engine.localStandIns] {
            options.execution = engine
            #expect(throws: Refusal.self) { try options.check() }
        }
        // An effort is a local executor's only; PCC waits on Apple.
        options.execution = .scripted
        #expect(throws: Refusal.self) { try options.check() }
        options.executorEffort = nil
        // So are its screens (B7: decision 2 gives Inkling 5), and a request carries the screen now.
        options.executorScreens = 5
        #expect(throws: Refusal.self) { try options.check() }
        options.execution = .local(Engine.inkling)
        try options.check()
        options.executorScreens = 0
        #expect(throws: Refusal.self) { try options.check() }
        options.executorScreens = nil
        // A planner's effort (A4) is a local planner's that writes: not Clef's, which oversees
        // through the judgment, nor Claude's, nor a run with no planner.
        options.plannerEffort = "minimal"
        #expect(throws: Refusal.self) { try options.check() }
        options.planning = .local(Engine.inkling)
        try options.check()
        for engine in [Engine.local(Engine.clef), .claude] {
            options.planning = engine
            #expect(throws: Refusal.self) { try options.check() }
        }
        options.planning = nil
        options.plannerEffort = nil
        options.execution = .scripted
        options.execution = .pcc
        #expect(throws: Refusal.self) { try options.check() }
    }

    @Test("Every Claude seat takes the current milestone's ledger, milestone 9's 400, as run's and the Mac app's tasks do (A9, B1)")
    func everyClaudeSeatTakesTheCurrentMilestonesLedger() throws {
        let room = RoomManager.Settings(golden: URL(filePath: "/nowhere/golden.raw"), rooms: URL(filePath: "/nowhere/rooms"))
        let folder = FileManager.default.temporaryDirectory.appending(path: "claude-budget-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let ledger = folder.appending(path: "claude-use.jsonl")
        // Claude executing, as a phone task with the Mac's TaskProvider claude: refused without a
        // budget; the budget is the current milestone's, with room for the step limit, the run's folder its pass.
        var options = Orchestrator.Options(task: "a task", provider: .claude, out: ThresholdPaths.runs.appending(path: "2026-12-13T10-00-00Z-phone-claude"), room: room)
        #expect(throws: Refusal.self) { try options.check() }
        let budget = try #require(try options.milestoneBudget(ledger: ledger))
        #expect(ClaudeBudget.current == ClaudeBudget.milestone9 && ClaudeBudget.milestone9 == (milestone: 9, cap: 400))
        #expect(budget.milestone == 9 && budget.milestoneCap == 400 && budget.cap == options.stepLimit)
        #expect(budget.pass == "2026-12-13T10-00-00Z-phone-claude")
        options.claudeBudget = budget
        try options.check()
        // A ledger without room for the step limit refuses the run before anything is sent.
        #expect(throws: ClaudeBudgetError.self) { try options.milestoneBudget(ledger: ledger, milestoneCap: options.stepLimit - 1) }
        // An agent a caller makes in Claude's place (a test's) isn't Claude's.
        options.claudeBudget = nil
        options.executors = { _ in throw Refusal(description: "never made by a check") }
        try options.check()
        // Claude planning and overseeing a local executor: the same.
        options = Orchestrator.Options(task: "a task", provider: .scripted, out: URL(filePath: "/nowhere/run"), room: room)
        options.local = .scripted
        try options.arrange(try Arrangement.parse("L·C·I", layer: Engine.localStandIns))
        #expect(throws: Refusal.self) { try options.check() }
        options.claudeBudget = try #require(try options.milestoneBudget(ledger: ledger))
        #expect(options.claudeBudget?.pass == "run" && options.claudeBudget?.milestone == 9)
        try options.check()
        options.claudeBudget = nil
        options.planners = { _ in ScriptedPlanner() }
        try options.check()
        // The control: with no Claude seat there's no budget, and the run starts without one.
        options.planners = nil
        for arrangement in ["L·–·S", "L·K·I", "L·I·I", "L·–·I"] {
            try options.arrange(try Arrangement.parse(arrangement, layer: Engine.localStandIns))
            #expect(try options.milestoneBudget(ledger: ledger) == nil, "\(arrangement)")
            try options.check()
        }
    }

    @Test func anArrangementSetsTheSeatsAndMustAgreeWithTheLocalLayer() throws {
        let room = RoomManager.Settings(golden: URL(filePath: "/nowhere/golden.raw"), rooms: URL(filePath: "/nowhere/rooms"))
        var options = Orchestrator.Options(task: "a task", provider: .scripted, out: URL(filePath: "/nowhere/run"), room: room)
        options.local = .scripted
        try options.arrange(try Arrangement.parse("L·–·C", layer: Engine.localStandIns))
        #expect(options.execution == .claude && options.planning == nil)
        // L stands for the layer --local makes; another orchestration is refused.
        #expect(throws: Refusal.self) { try options.arrange(Arrangement(orchestration: nil, execution: .scripted)) }
        #expect(throws: Refusal.self) { try options.arrange(Arrangement(orchestration: .local("clef-oQ4e+Inkling-2-Mini-oQ4e-mtp"), execution: .scripted)) }
    }

    // MARK: - The summary of consecutive runs

    @Test func theSummaryOfRunsThatAllPassed() {
        let records = (1...3).map { index in
            var record = RunRecord(folder: URL(filePath: "/nowhere/run-\(index)"))
            record.passed = true
            record.endState = .completed(reference: "1000")
            record.steps = 7
            record.timeToReady = .milliseconds(3_400)
            record.total = .seconds(11)
            return record
        }
        let lines = Orchestrator.summary(provider: .scripted, task: "a task", planned: 3, handsOff: true, records: records)
        #expect(Array(lines.prefix(4)) == [
            "provider: scripted",
            "task: a task",
            "3 of 3 consecutive runs completed with every check passing",
            "  run 1: passed, completed (1000) after 7 steps; time-to-ready 3.40 s; run time 11.00 s",
        ])
        #expect(lines.contains("  steps per run: 7, 7, 7"))
        #expect(lines.contains("  run time: min 11.00 s, median 11.00 s, max 11.00 s"))
        #expect(!lines.contains { $0.contains("debug runs") })
    }

    @Test func theSummaryNamesTheFirstFailure() {
        var passed = RunRecord(folder: URL(filePath: "/nowhere/run-1"))
        passed.passed = true
        passed.endState = .completed(reference: "1000")
        var failed = RunRecord(folder: URL(filePath: "/nowhere/run-2"))
        failed.endState = .handoffFailed("the endpoint's page shows no order number")
        failed.report = ["room ready", "PASS one checkout signal", "FAIL end state: handoffFailed", "FAIL something later"]
        #expect(failed.firstFailure == "end state: handoffFailed")

        let lines = Orchestrator.summary(provider: .scripted, task: "a task", planned: 5, handsOff: true, records: [passed, failed])
        #expect(lines[2] == "stopped at run 2 of 5, after 1 passed: end state: handoffFailed")
        #expect(lines[4] == "  run 2: FAILED, handoffFailed (the endpoint's page shows no order number) after 0 steps; time-to-ready none; run time 0 ms")
    }

    @Test func theSummaryMarksDebugRuns() {
        var record = RunRecord(folder: URL(filePath: "/nowhere/run-1"))
        record.passed = true
        record.debug = true
        let lines = Orchestrator.summary(provider: .scripted, task: "a task", planned: 1, handsOff: true, records: [record])
        #expect(lines.contains { $0.hasPrefix("they were debug runs") })
    }

    @Test func endStates() {
        #expect(RunEnd.loop(.readyForAuthorization).description == "readyForAuthorization")
        #expect(RunEnd.completed(reference: "1000").description == "completed (1000)")
        #expect(RunEnd.handoffRefused("no form").description == "handoffRefused (no form)")
    }

    /// Each end's reason in the person's terms (milestone 6): the filler's refusal keeps its own,
    /// and the release's reason comes through it.
    @Test func endStatesSayWhyTheyStopped() {
        #expect(RunEnd.completed(reference: "1000").stop == nil)
        #expect(RunEnd.loop(.modelEnded("done")).stop == .providerStopped && RunEnd.loop(.stepLimit).stop == .stepLimit)
        #expect(RunEnd.loop(.readyForAuthorization).stop == .stoppedAtTheSignal)
        #expect(RunEnd.handoffFailed("the endpoint answered 500").stop == .handoffFailed)
        #expect(RunEnd.handoff(.noForm).stop == .formRefused && RunEnd.handoff(.commitmentChanged(.order([]))).stop == .commitmentChanged)
        #expect(RunEnd.handoff(.notAuthorized("x", stop: AuthorizationError.expired.stop)).stop == .noFaceID)
        #expect(RunEnd.handoff(.noForm) == .handoffRefused(Filler.Refusal.noForm.description))
        #expect(AuthorizationError.declined("no").stop == .declined && AuthorizationError.unverified("x").stop == .releaseCheckFailed)
        #expect(AuthorizationError.withdrawn.stop == .withdrawn)
    }

    /// Why a run stopped before its room, from the error: the person's cancel is none.
    @Test func aStopBeforeTheRoomSaysWhy() {
        #expect(StopReason.beforeTheRoom(ContextError.expired, otherwise: .drawFailed) == .noAnswer)
        #expect(StopReason.beforeTheRoom(ContextError.withdrawn, otherwise: .drawFailed) == .withdrawn)
        #expect(StopReason.beforeTheRoom(ContextError.unavailable(.vaultUnreadable), otherwise: .drawFailed) == .contextUnavailable)
        #expect(StopReason.beforeTheRoom(ContextError.cancelled, otherwise: .drawFailed) == nil)
        #expect(StopReason.beforeTheRoom(CancellationError(), otherwise: .drawFailed) == nil)
        #expect(StopReason.beforeTheRoom(RunDraw.Breach(reason: "x"), otherwise: .contextUnavailable) == .drawFailed)
        #expect(StopReason.beforeTheRoom(AuthorizationError.profileRefused, otherwise: .drawFailed) == .handoffFailed)
        #expect(StopReason.beforeTheRoom(URLError(.timedOut), otherwise: .briefRefused) == .briefRefused)
    }

    // MARK: - The report

    @Test func aReportCountsItsFailuresWritesItselfAndThrows() throws {
        let out = try scratchFolder()
        defer { try? FileManager.default.removeItem(at: out) }
        var echoed: [String] = []
        let echo = RoomCheck.echo
        RoomCheck.echo = { echoed.append($0) }
        defer { RoomCheck.echo = echo }

        let report = RoomCheck(out: out, tag: "test", host: DemoShop.host)
        report.note("a note")
        report.check(true, "one passes")
        report.check(false, "one fails")
        report.fail("another fails")
        #expect(report.failures == 2)

        let failed = try #require(throws: RoomCheck.ChecksFailed.self) { try report.finish() }
        let lines = ["a note", "PASS one passes", "FAIL one fails", "FAIL another fails"]
        #expect(failed.failures == 2 && failed.report == lines)
        #expect(try String(contentsOf: out.appending(path: "report.txt"), encoding: .utf8) == lines.joined(separator: "\n") + "\n")
        #expect(Array(echoed.prefix(4)) == lines.map { "[test] \($0)" })
        #expect(echoed.last?.hasPrefix("[test] 2 checks failed;") == true)
    }

    @Test func aReportWithNoFailuresDoesntThrow() throws {
        let out = try scratchFolder()
        defer { try? FileManager.default.removeItem(at: out) }
        let echo = RoomCheck.echo
        RoomCheck.echo = { _ in }
        defer { RoomCheck.echo = echo }

        let report = RoomCheck(out: out, tag: "test", host: DemoShop.host)
        report.check(true, "it passes")
        try report.finish()
        #expect(try String(contentsOf: out.appending(path: "report.txt"), encoding: .utf8) == "PASS it passes\n")
    }

    private func scratchFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "OrchestratorTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    // MARK: - The shop

    @Test func aValuesEncodings() {
        let encodings = Set(DemoShop.encodings("77 Lanternwick Quay"))
        #expect(encodings == ["77 Lanternwick Quay", "77+Lanternwick+Quay", "77%20Lanternwick%20Quay"])
    }

    @Test func theFieldsTheShopExpectsAreTheOnesAsked() {
        #expect(Set(DemoShop.expected.keys) == Set(DemoShop.asked.map(\.rawValue)))
        #expect(DemoShop.asked == AuthorizationRequest(endpoint: DemoShop.endpoint, fields: DemoShop.asked).fields)
        for field in DemoShop.asked {
            guard case .text(let value)? = SyntheticProfile.values[field] else { continue }
            #expect(DemoShop.expected[field.rawValue] == value, "\(field)")
        }
    }

    @Test func aPagesLayout() throws {
        let layout = try #require(PageLayout(QueryString.parse("page=%2Fcart&ox=0&oy=80&checkout=600%2C300%2C120%2C40&title=Cart")))
        let checkout = try layout.target("checkout")
        #expect((checkout.midX, checkout.midY, checkout.width, checkout.height) == (600, 300, 120, 40))
        #expect(layout.targets["title"] == nil)
        #expect(throws: Refusal.self) { try layout.target("search") }
        #expect(PageLayout(["page": "/cart"]) == nil)
    }

    // MARK: - The order at the signal (2026-12-08)

    static func lines(_ lines: [(name: String, size: String, quantity: Int, cents: Int)]) throws -> [CartLine] {
        let json = lines.map { #"{"product":"p","name":"\#($0.name)","size":"\#($0.size)","quantity":\#($0.quantity),"unitPriceCents":\#($0.cents)}"# }
        return try JSONDecoder().decode([CartLine].self, from: Data("[\(json.joined(separator: ","))]".utf8))
    }

    static func signal(_ lines: [CartLine], totalCents: Int) throws -> CheckoutSignal {
        let lines = String(decoding: try JSONEncoder().encode(lines), as: UTF8.self)
        let line = #"{"kind":"checkout-signal","seq":9,"time":"2026-12-08T10:00:00.000Z","signal":{"sequence":9,"time":"2026-12-08T10:00:00.000Z","session":"s","lines":\#(lines),"totalCents":\#(totalCents)}}"#
        return try #require(try ShopRecord.decode(line: line).signal)
    }

    static let cart = [(name: "Plain white t-shirt", size: "M", quantity: 1, cents: 1800), (name: "Plain black t-shirt", size: "L", quantity: 2, cents: 1800)]

    /// The shop's checkout signal is the threshold: its sequence, time and session, and its
    /// cart as an order (milestone 6 breadth), with the same values as the order before it.
    @Test func theOrderAtTheSignalIsTheShops() throws {
        let shop = try Self.signal(try Self.lines(Self.cart), totalCents: 5400)
        let signal = ThresholdSignal(shop: shop)
        #expect(signal.sequence == shop.sequence && signal.time == shop.time && signal.session == shop.session)
        let order = signal.commitment
        // Each size under the shop's label for it, its product page's legend (milestone 8, B4),
        // which the order's words don't read.
        #expect(order == Commitment.order([.init(what: "Plain white t-shirt", detail: "M", quantity: 1, unitMinor: 1800, detailLabel: "Size"),
                                           .init(what: "Plain black t-shirt", detail: "L", quantity: 2, unitMinor: 1800, detailLabel: "Size")],
                                          total: .init(minorUnits: 5400, currency: "USD")))
        #expect(order.isShowable && order.count == 3 && order.description == "Plain white t-shirt M ×1, Plain black t-shirt L ×2, total $54.00")
        // A line with no size has no detail, as the order had no size, and no label.
        let plain = Commitment(cart: try Self.lines([(name: "Canvas tote bag", size: "", quantity: 1, cents: 1800)])).lines[0]
        #expect(plain.detail == nil && plain.detailLabel == nil)
        // The booking's and the message's facts are the ones their kinds' parts made (milestone 9, A5).
        let start = Date(timeIntervalSince1970: 1_796_904_000)
        let booked = Commitment(service: "Haircut", minutes: 30, start: start, end: start.addingTimeInterval(1800), provider: "Studio Fennick",
                                priceCents: 4500, zone: "America/New_York")
        #expect(booked == Commitment(kind: .booking, lines: [.init(what: "Haircut", detail: "30 minutes")], when: DateInterval(start: start, duration: 1800),
                                     at: "Studio Fennick", total: .init(minorUnits: 4500, currency: "USD"), zone: "America/New_York"))
        #expect(Commitment(to: "Ash", saying: "Running late.") == Commitment(kind: .message, to: "Ash", text: "Running late."))
        // A signal with nothing in it gives an order the phone can't show, so the run doesn't ask.
        #expect(!ThresholdSignal(shop: try Self.signal([], totalCents: 0)).commitment.admitted, "an order's descriptor wants a line")
    }

    /// The report's check that the shop took the order approved: each part of a line, the
    /// lines' order and count, and the total each fail it alone.
    @Test func theShopsOrderIsTheOneApprovedOnlyIfEveryPartMatches() throws {
        let approved = ThresholdSignal(shop: try Self.signal(try Self.lines(Self.cart), totalCents: 5400)).commitment
        #expect(approved.mismatch(taken: try Self.lines(Self.cart)) == nil)
        var otherSize = Self.cart
        otherSize[1].size = "XL"
        #expect(approved.mismatch(taken: try Self.lines(otherSize)) == "the shop's was Plain white t-shirt M ×1, Plain black t-shirt XL ×2")
        var otherName = Self.cart
        otherName[0].name = "Plain grey t-shirt"
        #expect(approved.mismatch(taken: try Self.lines(otherName)) == "the shop's was Plain grey t-shirt M ×1, Plain black t-shirt L ×2")
        var otherQuantity = Self.cart
        otherQuantity[1].quantity = 3
        #expect(approved.mismatch(taken: try Self.lines(otherQuantity)) == "the shop's was Plain white t-shirt M ×1, Plain black t-shirt L ×3")
        #expect(approved.mismatch(taken: try Self.lines(Self.cart.reversed())) == "the shop's was Plain black t-shirt L ×2, Plain white t-shirt M ×1")
        #expect(approved.mismatch(taken: try Self.lines(Array(Self.cart.prefix(1)))) == "the shop's was Plain white t-shirt M ×1")
        // The same lines at another price (milestone 6: the unit price is signed, so it's named).
        var otherPrice = Self.cart
        otherPrice[0].cents = 2200
        #expect(approved.mismatch(taken: try Self.lines(otherPrice)) == "the shop's price for Plain white t-shirt was $22.00")
        #expect(approved.mismatch(taken: nil) == "the shop's order names no lines")
    }
}

/// An authorizer whose approvals are recorded as Face ID's, for the witness's pass-through.
@MainActor
private final class FaceIDStandIn: Authorizer {
    var answerable: Set<AutofillField> { [.name] }

    func authorize(_ request: AuthorizationRequest) async throws -> Release {
        Release(authorization: Authorization(endpoint: request.endpoint, fields: request.fields, profile: SyntheticProfile.id, approvedAt: Date(), method: .faceID),
                values: [:])
    }
}
