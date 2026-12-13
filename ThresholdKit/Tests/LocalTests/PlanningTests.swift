import Foundation
import Handoff
@testable import Local
import Providers
import Synchronization
import Testing

/// The planning seat's local engine and its prompt (milestone 7, A4). Nothing here reaches oMLX.
@MainActor
struct PlanningTests {
    static let brief = "Find a plain white t-shirt in size M, add it to the cart, and go to checkout."
    static let reply = Data(#"{"id":"chatcmpl-5","object":"chat.completion","model":"Inkling-2-Mini-oQ4e-mtp","choices":[{"index":0,"message":{"role":"assistant","reasoning_content":"Short plan.","content":"Here is the plan:\n1. Search for a plain white t-shirt.\n2. Open it and choose size M.\n3. Add it to the cart.\n4. Go to checkout.\n5. Stop at the checkout, and type nothing into it.\n6. An extra step.\nGood luck!"},"finish_reason":"stop"}]}"#.utf8)

    @Test("The prompt says each kind's act and its last page, and nothing pinned")
    func instructions() {
        let shop = PlanSpec.instructions(.shop), booking = PlanSpec.instructions(.booking), message = PlanSpec.instructions(.message)
        #expect(shop.hasPrefix("You plan a task for a shopping agent") && shop.contains("The last step is to stop at the checkout, and type nothing into it."))
        #expect(booking.hasPrefix("You plan a task for a booking agent") && booking.contains("stop at the review page"))
        #expect(message.hasPrefix("You plan a task for a messaging agent") && message.contains("stop at the review page"))
        for text in [shop, booking, message] {
            #expect(text.contains("You read only the agent's brief.") && text.contains("at most 5 numbered steps") && !text.contains("\\("))
        }
        #expect(PlanSpec.prompt(brief: Self.brief) == "The agent's brief:\n\n" + Self.brief)
    }

    @Test("A plan keeps its numbered lines alone, at most five, cut at its length; none, and there's no plan")
    func cleaning() {
        #expect(PlanSpec.plan(from: "Here:\n1. Find it.\n 2) Choose M. \nThanks") == "1. Find it.\n2) Choose M.")
        #expect(PlanSpec.plan(from: (1...8).map { "\($0). Step \($0)." }.joined(separator: "\n"))?.split(separator: "\n").count == 5)
        #expect(PlanSpec.plan(from: "No steps here.\nNone at all.") == nil && PlanSpec.plan(from: "") == nil)
        #expect(PlanSpec.plan(from: "1.5 kg is heavy") == nil, "a number that isn't a step's")
        let long = PlanSpec.plan(from: "1. " + String(repeating: "a", count: 2000))
        #expect(long?.count == PlanSpec.maxCharacters)
    }

    /// oMLX, answering with `answers` in order and keeping each body.
    final class FakeOMLX: Sendable {
        let answers: [(Data, Int)]
        let bodies = Mutex<[Data]>([])
        init(_ answers: [(Data, Int)]) { self.answers = answers }
        var transport: LocalWire.Transport {
            { request in
                let index = self.bodies.withLock { bodies in bodies.append(request.httpBody ?? Data()); return bodies.count - 1 }
                let (body, status) = index < self.answers.count ? self.answers[index] : (Data(), 599)
                return (body, HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!)
            }
        }
    }

    static func planner(_ fake: FakeOMLX, effort: String? = nil) throws -> (OMLXPlanner, RequestLog) {
        try planner(transport: fake.transport, effort: effort)
    }

    static func planner(transport: @escaping LocalWire.Transport, effort: String? = nil) throws -> (OMLXPlanner, RequestLog) {
        let endpoint = OMLXModels.run.endpoint
        let wire = try LocalWire(endpoint: endpoint, log: try temporaryLog("planner-omlx.jsonl"), transport: transport, unloadPause: .milliseconds(10))
        let log = try RequestLog(url: try temporaryLog("requests-planner.jsonl"), tripwire: ["CANARY-7f3a"], screen: ["Tobin"], brief: brief)
        return (OMLXPlanner(model: "Inkling-2-Mini-oQ4e-mtp", register: .shop, effort: effort, endpoint: endpoint, key: "k", wire: wire), log)
    }

    @Test("The local planner: one request with the planner's instructions and the brief, no tools and no image, through its own wire; the plan is its numbered lines")
    func thePlan() async throws {
        let fake = FakeOMLX([(Self.reply, 200)])
        let (planner, log) = try Self.planner(fake, effort: "low")
        let plan = try await planner.plan(PlanRequest(brief: Self.brief), log: log)
        #expect(plan == "1. Search for a plain white t-shirt.\n2. Open it and choose size M.\n3. Add it to the cart.\n4. Go to checkout.\n5. Stop at the checkout, and type nothing into it.")
        let body = try #require(try JSONSerialization.jsonObject(with: fake.bodies.withLock { $0[0] }) as? [String: Any])
        let messages = try #require(body["messages"] as? [[String: Any]])
        #expect(messages.map { $0["role"] as? String } == ["system", "user"] && body["tools"] == nil)
        #expect(messages[0]["content"] as? String == PlanSpec.instructions(.shop) && messages[1]["content"] as? String == PlanSpec.prompt(brief: Self.brief))
        #expect(body["enable_thinking"] as? Bool == true && body["reasoning_effort"] as? String == "low")
        #expect(log.records.count == 1 && log.records[0].step == 1 && log.records[0].frames.isEmpty && log.records[0].carriesBrief == true)
        #expect(planner.wire.records.map(\.outcome) == [.sent] && planner.wire.records[0].images == 0 && planner.answered?.status == 200)
    }

    @Test("The local planner fails on the memory guard after its wire's one retry, another status or an answer with no steps; the screen and the tripwire stop it before anything is sent")
    func failures() async throws {
        let guardReply = Data(#"{"error":{"message":"oMLX prefill memory guard rejected this prompt.","code":"prefill_memory_exceeded"}}"#.utf8)
        let guarded = ResidentOMLX(loaded: ["clef-oQ4e", "Inkling-2-Mini-oQ4e-mtp"], answers: [(guardReply, 400), (guardReply, 400)])
        let (twice, twiceLog) = try Self.planner(transport: guarded.transport)
        await #expect(throws: OMLXPlanner.Failure.memoryGuard) { try await twice.plan(PlanRequest(brief: Self.brief), log: twiceLog) }
        #expect(guarded.bodies.withLock(\.count) == 2 && guarded.admin.withLock { $0 }.contains("unload clef-oQ4e"))
        for (answer, failure) in [((Data(), 500), OMLXPlanner.Failure.status(500)), ((ExecutorTests.done, 200), .noPlan)] {
            let (planner, log) = try Self.planner(FakeOMLX([answer]))
            await #expect(throws: failure) { try await planner.plan(PlanRequest(brief: Self.brief), log: log) }
        }
        let fake = FakeOMLX([(Self.reply, 200)])
        let (planner, log) = try Self.planner(fake)
        await #expect(throws: RequestLog.Tripped.self) { try await planner.plan(PlanRequest(brief: "Wrap it for Tobin."), log: log) }
        await #expect(throws: RequestLog.Tripped.self) { try await planner.plan(PlanRequest(brief: "Use CANARY-7f3a."), log: log) }
        #expect(fake.bodies.withLock(\.count) == 0 && planner.wire.records.isEmpty)
    }

    @Test("A run's planner is made with its effort (A4), and with none it sends the model's default")
    func madeWithEffort() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let made = try OMLXPlanner.make(model: Engine.inkling, register: .shop, effort: "minimal", layer: .omlx(key: "k"), log: folder.appending(path: "a.jsonl"))
        #expect(made.effort == "minimal")
        let body = try #require(try JSONSerialization.jsonObject(with: OMLXPlanner.body(model: made.model, register: .shop, brief: Self.brief, effort: made.effort)) as? [String: Any])
        #expect(body["enable_thinking"] as? Bool == true && body["reasoning_effort"] as? String == "minimal")
        let plain = try OMLXPlanner.make(model: Engine.inkling, register: .shop, layer: .omlx(key: "k"), log: folder.appending(path: "b.jsonl"))
        #expect(plain.effort == nil)
        made.close(); plain.close()
    }

    @Test("The planner's gate closes its wire when it seals: a plan asked after is refused, and nothing reaches the wire")
    func theSeal() async throws {
        let fake = FakeOMLX([(Self.reply, 200)])
        let (planner, log) = try Self.planner(fake)
        let gate = PlanGate(planner)
        gate.seal()
        #expect(planner.wire.isClosed && planner.closedAt != nil)
        await #expect(throws: ProviderGate.Sealed.self) { try await gate.plan(PlanRequest(brief: Self.brief), log: log) }
        #expect(fake.bodies.withLock(\.count) == 0 && planner.wire.records.isEmpty && planner.wire.control() == .closed)
    }
    /// oMLX's answer saying `content`.
    static func says(_ content: String) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["id": "chatcmpl-9", "object": "chat.completion", "model": "Inkling-2-Mini-oQ4e-mtp",
                                                    "choices": [["index": 0, "message": ["role": "assistant", "content": content], "finish_reason": "stop"]]])
    }

    static let frame = Frame(png: Data("screen after step 5".utf8), width: 1280, height: 800)

    static func oversight(_ point: OversightPoint = .checkpoint, report: String = "1. click(440, 444)") -> OversightRequest {
        OversightRequest(point: point, step: 5, brief: brief, given: "A plan for the task:\n1. Find it.", report: report, frame: frame)
    }

    @Test("The overseer's prompt: each kind's act and last page, the three answers, and where it is asked")
    func overseeSpec() {
        for (register, act) in [(Register.shop, "shopping"), (.booking, "booking"), (.message, "messaging")] {
            let text = OverseeSpec.instructions(register)
            #expect(text.hasPrefix("You oversee a \(act) agent") && !text.contains("\\("))
            #expect(text.contains("\nGO ON,") && text.contains("\nSTEP IN: and one short sentence") && text.contains("\nSTOP,"))
            #expect(text.contains("never tell it to type personal information"))
        }
        let prompt = OverseeSpec.prompt(Self.oversight())
        #expect(prompt.hasPrefix("The agent's brief:\n\n" + Self.brief + "\n\nWhat else it was given:\nA plan for the task:\n1. Find it.\n\nIts steps so far:\n1. click(440, 444)"))
        #expect(prompt.hasSuffix("It has just taken step 5; the screenshot shows the screen now."))
        #expect(OverseeSpec.prompt(Self.oversight(.modelEnded, report: "")).hasSuffix("Its steps so far:\nnone yet\n\nIt has ended its turn; the screenshot shows the screen now."))
    }

    @Test("The local overseer: one request with its instructions, its message and the screen, through the planner's wire, recorded first; its answer read")
    func theOverseer() async throws {
        let fake = FakeOMLX([(try Self.says("The agent chose the wrong size.\nSTEP IN: Choose size M."), 200), (try Self.says("It looks fine."), 200)])
        let (planner, log) = try Self.planner(fake, effort: "off")
        #expect(try await planner.oversee(Self.oversight(), log: log, step: 2) == .stepIn("Choose size M."))
        let body = try #require(try JSONSerialization.jsonObject(with: fake.bodies.withLock { $0[0] }) as? [String: Any])
        let messages = try #require(body["messages"] as? [[String: Any]])
        #expect(messages.map { $0["role"] as? String } == ["system", "user"] && body["tools"] == nil && body["enable_thinking"] as? Bool == false)
        #expect(messages[0]["content"] as? String == OverseeSpec.instructions(.shop))
        let content = try #require(messages[1]["content"] as? [[String: Any]])
        #expect(content.map { $0["type"] as? String } == ["text", "image_url"] && content[0]["text"] as? String == OverseeSpec.prompt(Self.oversight()))
        #expect(log.records.map(\.step) == [2] && log.records[0].frames == [Self.frame.sha256] && log.records[0].carriesBrief == true)
        #expect(planner.wire.records.count == 1 && planner.wire.records[0].images == 1)

        // An answer with none of the words goes on, counted.
        #expect(try await planner.oversee(Self.oversight(), log: log, step: 3) == .goOn)
        #expect(planner.unreadable == 1)
    }

    @Test("The local overseer fails on the memory guard; the screen stops a report holding a left-out detail before anything is sent")
    func overseerFailures() async throws {
        let guardReply = Data(#"{"error":{"message":"oMLX prefill memory guard rejected this prompt.","code":"prefill_memory_exceeded"}}"#.utf8)
        let resident = ResidentOMLX(loaded: ["clef-oQ4e", "Inkling-2-Mini-oQ4e-mtp"], answers: [(guardReply, 400), (guardReply, 400)])
        let (guarded, guardedLog) = try Self.planner(transport: resident.transport)
        await #expect(throws: OMLXPlanner.Failure.memoryGuard) { try await guarded.oversee(Self.oversight(), log: guardedLog, step: 2) }

        let fake = FakeOMLX([(try Self.says("GO ON"), 200)])
        let (planner, log) = try Self.planner(fake)
        await #expect(throws: RequestLog.Tripped.self) { try await planner.oversee(Self.oversight(report: "1. type(\"Tobin\")"), log: log, step: 2) }
        #expect(fake.bodies.withLock(\.count) == 0 && log.records.isEmpty)
    }

    @Test("Decision 3's planner reads the draw's notes after the brief; every other planner reads the brief alone")
    func theDrawsNotes() async throws {
        #expect(PlanSpec.prompt(brief: "Buy socks.", notes: []) == "The agent's brief:\n\nBuy socks.")
        #expect(PlanSpec.prompt(brief: "Buy socks.", notes: ["[size] M", "[colour] white"])
            == "The agent's brief:\n\nBuy socks.\n\nWhat the person's notes say, which the brief left out; use them only where the task needs them:\n- [size] M\n- [colour] white")
        let fake = FakeOMLX([(Self.reply, 200)])
        let (planner, log) = try Self.planner(fake)
        _ = try await planner.plan(PlanRequest(brief: Self.brief, notes: ["[size] M"]), log: log)
        let body = try #require(try JSONSerialization.jsonObject(with: fake.bodies.withLock { $0[0] }) as? [String: Any])
        let messages = try #require(body["messages"] as? [[String: Any]])
        #expect(messages[1]["content"] as? String == PlanSpec.prompt(brief: Self.brief, notes: ["[size] M"]))
        #expect(log.records[0].carriesBrief == true)
    }

    @Test("The stand-in judge answers not yet mid-task, so a scripted run's Clef goes on at each checkpoint; the model's end and the signal answer as before")
    func theStandInsCheckpoint() async throws {
        let judge = ScriptedJudge()
        #expect(try await judge.judge(frame: Data("f".utf8), brief: Self.brief, at: .checkpoint).verdict == .notYet)
        #expect(try await judge.judge(frame: Data("f".utf8), brief: Self.brief, at: .modelEnded).verdict == .done)
        #expect(try await judge.judge(frame: Data("f".utf8), brief: Self.brief, at: .checkoutSignal).verdict == .ready)
    }
}
