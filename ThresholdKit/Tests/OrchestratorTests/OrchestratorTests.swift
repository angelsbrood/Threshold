import CleanRoom
import Fields
import Foundation
@testable import Handoff
import Loop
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
    }

    // MARK: - The summary of consecutive runs

    @Test func theSummaryOfRunsThatAllPassed() {
        let records = (1...3).map { index in
            var record = RunRecord(folder: URL(filePath: "/nowhere/run-\(index)"))
            record.passed = true
            record.endState = .completed(order: "1000")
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
            "  run 1: passed, completed (order 1000) after 7 steps; time-to-ready 3.40 s; run time 11.00 s",
        ])
        #expect(lines.contains("  steps per run: 7, 7, 7"))
        #expect(lines.contains("  run time: min 11.00 s, median 11.00 s, max 11.00 s"))
        #expect(!lines.contains { $0.contains("debug runs") })
    }

    @Test func theSummaryNamesTheFirstFailure() {
        var passed = RunRecord(folder: URL(filePath: "/nowhere/run-1"))
        passed.passed = true
        passed.endState = .completed(order: "1000")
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
        #expect(RunEnd.completed(order: "1000").description == "completed (order 1000)")
        #expect(RunEnd.handoffRefused("no form").description == "handoffRefused (no form)")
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
