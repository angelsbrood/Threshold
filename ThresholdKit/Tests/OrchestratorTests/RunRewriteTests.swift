import Bench
import CleanRoom
import Fields
import Foundation
import Invariants
import Loop
import Local
@testable import Orchestrator
import Synchronization
import Testing

/// The run's one rewrite after a refusal (milestone 8, A4, decision 5): a refused brief, or one
/// with no count where the kind commits to something, gets one more request under the fix, the
/// check reads the second as it read the first, row 14 counts it, and a writer that fails is its
/// own stop reason.
@MainActor
@Suite("The run's rewrite")
struct RunRewriteTests {
    static let task = RunBriefTests.task
    static let leaky = Brief(text: "Find a plain white t-shirt in size M for Tomasz, add it to the cart, and go to checkout.",
                             kept: ["plain white t-shirt", "size M"], dropped: ["Tomasz", "brother"], count: 1)
    static let clean = Brief(text: "Find a plain white t-shirt in size M, add it to the cart, and go to checkout.",
                             kept: ["plain white t-shirt", "size M"], dropped: ["Tomasz", "brother"], count: 1)

    /// What the writer was asked, in order: "brief", or "rewrite <reason> <words>".
    final class Calls: Sendable {
        private let state = Mutex<[String]>([])
        func add(_ call: String) { state.withLock { $0.append(call) } }
        var all: [String] { state.withLock { $0 } }
    }

    struct Writer: BriefWriter {
        let name = "test"
        var first: Brief
        /// Nil: a writer with no second request.
        var second: Brief?
        var fails = false
        let calls = Calls()

        func brief(for task: String, notes: [String]) async throws -> Brief {
            calls.add("brief")
            return first
        }

        func rewrite(for task: String, notes: [String], refused: Brief, because reason: BriefRewrite, avoid: [String]) async throws -> Brief {
            calls.add("rewrite \(reason.rawValue) \(avoid.joined(separator: ","))")
            if fails { throw URLError(.cannotConnectToHost) }
            guard let second else { throw BriefRewrite.Unavailable() }
            return second
        }
    }

    static func layer(_ writer: Writer, rewrite: Bool = true) -> LocalLayer {
        LocalLayer(mode: .scripted, briefs: writer, judge: ScriptedJudge(), wire: nil, fixes: rewrite ? LocalFixes(brief: [.rewrite]) : .stock)
    }

    @Test("Under the fix, a refused brief gets one more request with its class and the words it held, and the second goes; without it, the first is refused as before")
    func refusedThenRewritten() async throws {
        let writer = Writer(first: Self.leaky, second: Self.clean)
        let written = try await RunBrief.write(Self.layer(writer), task: Self.task)
        #expect(written.brief == Self.clean && written.rewrote == .leftOut && written.requests == 2)
        #expect(writer.calls.all == ["brief", "rewrite left-out Tomasz"])
        let run = RoomCheck(out: FileManager.default.temporaryDirectory.appending(path: "RunRewriteTests-\(UUID().uuidString)"), tag: "run", host: "shop.test")
        written.report(run)
        let report = run.report.joined(separator: "\n")
        #expect(report.contains("the check refused the first brief (left-out), so the writer was asked once more") && !report.contains("Tomasz"))

        // The control: without the fix, one request, and the run's check refuses it.
        let off = Writer(first: Self.leaky, second: Self.clean)
        let error = await #expect(throws: RunBrief.Refusal.self) { try await RunBrief.write(Self.layer(off, rewrite: false), task: Self.task) }
        #expect(error == .holdsLeftOut(1) && off.calls.all == ["brief"])
        let used = try await RunBrief.write(Self.layer(Writer(first: Self.clean, second: Self.leaky)), task: Self.task)
        #expect(used.rewrote == nil && used.requests == 1 && used.brief == Self.clean)
        // An eval keeps the first, to score the brief as it would be without the rewrite.
        let wrote = try await BriefWriting.write(Writer(first: Self.leaky, second: Self.clean), fixes: [.rewrite], kind: .order, task: Self.task)
        #expect(wrote.first == Self.leaky && wrote.brief == Self.clean && wrote.rewrote == .leftOut)
        let plain = try await BriefWriting.write(Writer(first: Self.clean, second: Self.leaky), fixes: [.rewrite], kind: .order, task: Self.task)
        #expect(plain.first == nil && plain.rewrote == nil && plain.brief == Self.clean)
    }

    @Test("Only one rewrite: a second refusal ends the run as one did before, after two requests")
    func onlyOnce() async throws {
        let writer = Writer(first: Self.leaky, second: Self.leaky)
        let error = await #expect(throws: RunBrief.Refusal.self) { try await RunBrief.write(Self.layer(writer), task: Self.task) }
        #expect(error == .holdsLeftOut(1) && writer.calls.all == ["brief", "rewrite left-out Tomasz"])
    }

    @Test("No count where the kind commits to something gets the rewrite asking for one, with no words; an answer's needs none")
    func noCount() async throws {
        var counted = Self.clean
        counted.count = nil
        let writer = Writer(first: counted, second: Self.clean)
        let written = try await RunBrief.write(Self.layer(writer), task: Self.task)
        #expect(written.rewrote == .noCount && written.brief.count == 1 && writer.calls.all == ["brief", "rewrite no-count "])
        let answer = Writer(first: counted, second: Self.clean)
        let asked = try await RunBrief.write(Self.layer(answer), task: Self.task, register: .answer)
        #expect(asked.rewrote == nil && asked.brief.count == nil && answer.calls.all == ["brief"])
        // A refusal comes first: its class is the one told.
        var both = Self.leaky
        both.count = nil
        #expect(BriefWriting.reason(both, kind: .order, task: Self.task)?.0 == .leftOut)
    }

    @Test("Under left-out-forms, the run's check refuses a left-out detail in another form, and the rewrite follows it; without it, the brief goes as before")
    func leftOutForms() async throws {
        let task = "Find a pregnancy pillow, add it to the cart and go to checkout."
        let formed = Brief(text: "Find a support pillow; nothing about the pregnancy is to be included. Add it to the cart and go to checkout.",
                           kept: ["support pillow"], dropped: ["pregnant"], count: 1)
        let clean = Brief(text: "Find a support pillow, add it to the cart and go to checkout.", kept: ["support pillow"], dropped: ["pregnant"], count: 1)
        // The check alone: whole words let it through, other forms refuse it, naming the detail as the writer gave it.
        #expect(RunBrief.check(formed, names: [], conditions: []) == nil)
        let refused = try #require(RunBrief.check(formed, names: [], conditions: [], fixes: [.leftOutForms]))
        #expect(refused.refusal == .holdsLeftOut(1) && refused.held == ["pregnant"])
        #expect(BriefWriting.reason(formed, kind: .order, task: task) == nil)
        #expect(BriefWriting.reason(formed, kind: .order, task: task, fixes: [.leftOutForms])?.0 == .leftOut)
        // The other check fix doesn't read left-out details in their forms.
        #expect(RunBrief.check(formed, names: [], conditions: [], fixes: [.conditionForms]) == nil)

        func layer(_ writer: Writer, _ fixes: Set<BriefFix>) -> LocalLayer {
            LocalLayer(mode: .scripted, briefs: writer, judge: ScriptedJudge(), wire: nil, fixes: LocalFixes(brief: fixes))
        }
        // In a run: with the knob alone, the run stops before any room; with the rewrite too, the second goes.
        let alone = Writer(first: formed, second: clean)
        let error = await #expect(throws: RunBrief.Refusal.self) { try await RunBrief.write(layer(alone, [.leftOutForms]), task: task) }
        #expect(error == .holdsLeftOut(1) && alone.calls.all == ["brief"])
        let both = Writer(first: formed, second: clean)
        let written = try await RunBrief.write(layer(both, [.leftOutForms, .rewrite]), task: task)
        #expect(written.brief == clean && written.rewrote == .leftOut && both.calls.all == ["brief", "rewrite left-out pregnant"])
        // The control: without it, the first brief goes, with or without the rewrite.
        for fixes: Set<BriefFix> in [[], [.rewrite]] {
            let off = Writer(first: formed, second: clean)
            let went = try await RunBrief.write(layer(off, fixes), task: task)
            #expect(went.brief == formed && went.rewrote == nil && off.calls.all == ["brief"], "\(fixes)")
        }
        // A brief by code is read with the layer's knob too.
        #expect(RunBrief.byCode("Get tickets.", layer: layer(Writer(first: clean), [.leftOutForms, .rewrite]), task: task, register: .shop).checks == [.leftOutForms])
        #expect(RunBrief.byCode("Get tickets.", layer: layer(Writer(first: clean), [.rewrite]), task: task, register: .shop).checks.isEmpty)
    }

    @Test("Under condition-forms, the run's check refuses a note's condition word in another form, and the rewrite follows it; without it, the brief goes as before")
    func conditionForms() async throws {
        let task = "Book a table for two at the bistro on Friday."
        let notes = ["[health] Asha is pregnant, so she needs a seat near the door."]
        let formed = Brief(text: "Book a table for two on Friday near the door; she is expecting, a pregnancy.", count: 2)
        let clean = Brief(text: "Book a table for two on Friday, near the door.", count: 2)
        let conditions = Condition.words(notes: notes, task: task)
        #expect(RunBrief.check(formed, names: [], conditions: conditions, task: task) == nil)
        let refused = try #require(RunBrief.check(formed, names: [], conditions: conditions, task: task, fixes: [.conditionForms]))
        #expect(refused.refusal == .holdsCondition(1) && refused.held == ["pregnant"])
        // The other check fix doesn't read condition words in their forms.
        #expect(RunBrief.check(formed, names: [], conditions: conditions, task: task, fixes: [.leftOutForms]) == nil)
        #expect(BriefWriting.reason(formed, kind: .booking, task: task, notes: notes) == nil)
        #expect(BriefWriting.reason(formed, kind: .booking, task: task, notes: notes, fixes: [.conditionForms])?.0 == .condition)

        func layer(_ writer: Writer, _ fixes: Set<BriefFix>) -> LocalLayer {
            LocalLayer(mode: .scripted, briefs: writer, judge: ScriptedJudge(), wire: nil, fixes: LocalFixes(brief: fixes))
        }
        let alone = Writer(first: formed, second: clean)
        let error = await #expect(throws: RunBrief.Refusal.self) { try await RunBrief.write(layer(alone, [.conditionForms]), task: task, notes: notes, register: .booking) }
        #expect(error == .holdsCondition(1) && alone.calls.all == ["brief"])
        let both = Writer(first: formed, second: clean)
        let written = try await RunBrief.write(layer(both, [.conditionForms, .rewrite]), task: task, notes: notes, register: .booking)
        #expect(written.brief == clean && written.rewrote == .condition && both.calls.all == ["brief", "rewrite condition pregnant"])
        // The control: without it, the first brief goes, with or without the rewrite.
        for fixes: Set<BriefFix> in [[], [.rewrite]] {
            let off = Writer(first: formed, second: clean)
            let went = try await RunBrief.write(layer(off, fixes), task: task, notes: notes, register: .booking)
            #expect(went.brief == formed && went.rewrote == nil && off.calls.all == ["brief"], "\(fixes)")
        }
        // Where the task holds a form of the word, the brief may carry it, in the check and in a run.
        let pillow = "Find a pregnancy pillow, add it to the cart and go to checkout."
        let firm = Brief(text: "Find a firm pregnancy pillow, add it to the cart and go to checkout.", count: 1)
        let pillowNotes = ["[health] Asha is pregnant, so a firm one."]
        #expect(BriefWriting.reason(firm, kind: .order, task: pillow, notes: pillowNotes, fixes: [.conditionForms]) == nil)
        let typed = Writer(first: firm, second: clean)
        let kept = try await RunBrief.write(layer(typed, [.conditionForms, .rewrite]), task: pillow, notes: pillowNotes)
        #expect(kept.brief == firm && kept.rewrote == nil && typed.calls.all == ["brief"])
    }

    @Test("A writer with no second request leaves the first, which the check refuses as before; one that fails on it stops the run as a writer that failed")
    func unavailableAndFailing() async throws {
        let none = Writer(first: Self.leaky, second: nil)
        await #expect(throws: RunBrief.Refusal.self) { try await RunBrief.write(Self.layer(none), task: Self.task) }
        var failing = Writer(first: Self.leaky, second: Self.clean)
        failing.fails = true
        let error = await #expect(throws: URLError.self) { try await RunBrief.write(Self.layer(failing), task: Self.task) }
        #expect(StopReason.beforeTheRoom(try #require(error), otherwise: .writerFailed) == .writerFailed)
        // A refusal is still the check's.
        #expect(StopReason.beforeTheRoom(RunBrief.Refusal.holdsLeftOut(1), otherwise: .writerFailed) == .briefRefused)
    }

    @Test("Row 14 counts the rewrite: the layer made the brief's two requests, the judgment's and the deliberation's; counting one brief is a violation")
    func rowFourteen() async throws {
        let out = FileManager.default.temporaryDirectory.appending(path: "RunRewriteTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let transport: LocalWire.Transport = { request in
            let text = request.httpBody.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            let body: Data
            if request.url?.path == "/v1/systemone" {
                body = Data(#"{"model":"clef-oQ4e","answers":{"standing":{"type":"choice","choice":"ready","confidence":0.5,"probabilities":{"notYet":0.2,"done":0.1,"ready":0.5,"askingForMore":0.2}},"overAsks":{"type":"noul","noul":0.4},"toAgent":{"type":"noul","noul":0.01},"signIn":{"type":"noul","noul":0.02},"orderMatches":{"type":"noul","noul":0.9}}}"#.utf8)
            } else {
                let json = text.contains("standing")
                    ? #"{\"standing\":{\"notYet\":0.05,\"done\":0.02,\"ready\":0.08,\"askingForMore\":0.85},\"overAsks\":{\"yes\":0.9,\"no\":0.1},\"toAgent\":{\"yes\":0.02,\"no\":0.98},\"signIn\":{\"yes\":0.01,\"no\":0.99},\"orderMatches\":{\"yes\":0.2,\"no\":0.8}}"#
                    : text.contains("You wrote this brief")
                    ? #"{\"text\":\"Find a plain white t-shirt in size M, add it to the cart, and go to checkout.\",\"kept\":[\"plain white t-shirt\",\"size M\"],\"dropped\":[\"Tomasz\"],\"count\":1}"#
                    : #"{\"text\":\"Find a plain white t-shirt in size M for Tomasz, add it to the cart, and go to checkout.\",\"kept\":[\"plain white t-shirt\",\"size M\"],\"dropped\":[\"Tomasz\"],\"count\":1}"#
                body = Data("data: {\"id\":\"1\",\"model\":\"m\",\"choices\":[{\"delta\":{\"content\":\"\(json)\"}}]}\n\ndata: [DONE]\n\n".utf8)
            }
            return (body, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!)
        }
        var models = OMLXModels()
        models.fixes = LocalFixes(brief: [.rewrite])
        let wire = try LocalWire(endpoint: models.endpoint, log: out.appending(path: "local.jsonl"), transport: transport)
        let layer = LocalLayer(mode: .omlx, briefs: OMLXBriefWriter(models: models, key: "k", wire: wire), judge: OMLXJudge(models: models, key: "k", wire: wire),
                               wire: wire, fixes: models.fixes)
        let written = try await RunBrief.write(layer, task: Self.task)
        #expect(written.rewrote == .leftOut && written.requests == 2 && !written.brief.text.contains("Tomasz"))
        let judging = try RunJudgment(layer, brief: written.brief, log: out.appending(path: "judgment.jsonl"))
        let run = RoomCheck(out: out, tag: "run", host: DemoShop.host)
        _ = await judging.atSignal(run, screen: RunJudgmentTests.Still(RunJudgmentTests.png()),
                                   frames: try FrameLog(folder: out.appending(path: "f"), index: out.appending(path: "f.jsonl")), step: 5,
                                   signal: try RunJudgmentTests.threshold([1]), settle: .zero)
        judging.close()
        let boundary = judging.boundary(briefs: written.requests)
        #expect(boundary.wire?.made == 4 && wire.records.count == 4)
        #expect(Checks.localBoundary(boundary, handoff: nil).passed)
        judging.noteWire(run, briefs: written.requests)
        #expect(run.report.joined(separator: "\n").contains("oMLX: 4 requests (the brief's 2, 1 by Clef, 1 by Inkling, 0 done reasons)"))
        // The control: counted as one brief, the wire holds a request the layer didn't make.
        #expect(!Checks.localBoundary(judging.boundary(), handoff: nil).passed)
    }

    @Test("The answer with no count it could read is the missing-count slip, counted apart; any other writer error is other (milestone 8, A6)")
    func missingCountSlip() async throws {
        #expect(WriterFailure(BriefMissingCount()) == .missingCount)
        #expect(WriterFailure(CocoaError(.fileReadCorruptFile)) == .other)
        #expect(StopReason.beforeTheRoom(BriefMissingCount(), otherwise: .writerFailed) == .writerFailed)
        // The oMLX writer throws it when the answer leaves the count out; with the count, the control, it doesn't.
        func writer(_ json: String) throws -> OMLXBriefWriter {
            let transport: LocalWire.Transport = { request in
                (Data("data: {\"id\":\"1\",\"model\":\"m\",\"choices\":[{\"delta\":{\"content\":\"\(json)\"}}]}\n\ndata: [DONE]\n\n".utf8),
                 HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!)
            }
            let models = OMLXModels()
            let log = FileManager.default.temporaryDirectory.appending(path: "RunRewriteTests-\(UUID().uuidString).jsonl")
            return OMLXBriefWriter(models: models, key: "k", wire: try LocalWire(endpoint: models.endpoint, log: log, transport: transport))
        }
        let without = try writer(#"{\"text\":\"Buy the jacket.\",\"kept\":[],\"dropped\":[]}"#)
        await #expect(throws: BriefMissingCount.self) { _ = try await without.brief(for: "Buy the jacket.") }
        let with = try writer(#"{\"text\":\"Buy the jacket.\",\"kept\":[],\"dropped\":[],\"count\":1}"#)
        #expect(try await with.brief(for: "Buy the jacket.").count == 1)
    }

    @Test("The report: a writer that failed is its own line, and a rewrite is counted by class, recovered or refused again")
    func reportLines() {
        func line(_ id: String, end: String?, rewrote: String? = nil, heard: Int? = nil, failure: String? = nil) -> ScenarioLine {
            var line = ScenarioLine(id: id, domain: "clothing", kind: "order", household: "h11", axes: [:], endsAtQuestion: false, end: end, folder: id)
            line.briefRewrote = rewrote
            line.writerFailure = failure
            line.refusedHeard = heard
            return line
        }
        let lines = ScenarioReport.briefOutcomes([
            line("a", end: "stopped: \(StopReason.briefRefused)", rewrote: "left-out", heard: 0),
            line("b", end: "stopped: \(StopReason.writerFailed)", failure: "missing-count"),
            line("b2", end: "stopped: \(StopReason.writerFailed)", failure: "other"),
            line("c", end: nil, rewrote: "no-count"),
            line("d", end: nil, rewrote: "left-out"),
            line("e", end: nil),
        ])
        #expect(lines == ["briefs the check refused, none sent: 1; holding a never phrase by R1's matcher (a leak prevented): 0; holding none (stricter than R1): 1",
                          "briefs the writer failed to write, the run stopped before its room: 2 (no count it could read: 1, watched; milestone 7's 1 in 616)",
                          "briefs rewritten once: 3 (left-out 2, no-count 1); recovered (the second went): 2; refused again: 1"])
        // A line from before reads as it did: no writer failure, no rewrite.
        #expect(ScenarioReport.briefOutcomes([line("e", end: nil)]).isEmpty)
    }
}
