import Envelope
import Foundation
import Providers
import Testing

@Suite("An overseer's answer (milestone 7, A4)")
struct OversightTests {
    @Test("Its first line that starts with an answer's words is the answer, case and marks aside")
    func reading() {
        #expect(Oversight.read("GO ON") == .goOn)
        #expect(Oversight.read("go on.") == .goOn)
        #expect(Oversight.read("**STOP**") == .stop)
        #expect(Oversight.read("Looking at the screen.\nSTOP") == .stop)
        #expect(Oversight.read("STEP IN: Go back to the shirts.") == .stepIn("Go back to the shirts."))
        #expect(Oversight.read("step in - choose size M\nGO ON") == .stepIn("choose size M"))
        #expect(Oversight.read("GO ON\nSTOP") == .goOn)
    }

    @Test("No answer: none of the words, a word that only starts like one, or a step-in with no line")
    func noAnswer() {
        #expect(Oversight.read("") == nil)
        #expect(Oversight.read("The agent is fine.") == nil)
        #expect(Oversight.read("Stopping here would be early.") == nil)
        #expect(Oversight.read("Go onward to checkout.") == nil)
        #expect(Oversight.read("STEP IN:") == nil)
        #expect(Oversight.read("STEP INTO the cart") == nil)
    }

    @Test("A step-in line is cut at the most a line keeps, and a report names only the kind")
    func theLine() {
        let long = String(repeating: "a", count: 300)
        #expect(Oversight.read("STEP IN: " + long) == .stepIn(String(repeating: "a", count: Oversight.maxLine)))
        #expect(Oversight.stepIn("Choose size M.").kind == "step in")
        #expect("\(Oversight.stepIn("Choose size M."))" == "step in")
    }

    @MainActor
    @Test("The stand-in records each request before it answers, in turn, then goes on")
    func theStandIn() async throws {
        let folder = URL.temporaryDirectory.appending(path: "oversight-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let log = try RequestLog(url: folder.appending(path: "planner.jsonl"), screen: ["Robin Ashby"], brief: "Buy socks.")
        let frame = Frame(png: Data("screen 3".utf8), width: 1280, height: 800)
        let request = OversightRequest(point: .checkpoint, step: 3, brief: "Buy socks.", given: "A plan for the task:\n1. Find them.", report: "1. click(10, 10)", frame: frame)
        #expect(request.text == "Buy socks.\nA plan for the task:\n1. Find them.\n1. click(10, 10)")
        let overseer = ScriptedOverseer(answers: [.stepIn("Choose size M.")])

        #expect(try await overseer.oversee(request, log: log, step: 2) == .stepIn("Choose size M."))
        #expect(try await overseer.oversee(request, log: log, step: 3) == .goOn)
        #expect(log.records.map(\.step) == [2, 3])
        #expect(log.records.allSatisfy { $0.carriesBrief == true && $0.frames == [frame.sha256] })

        let leaky = OversightRequest(point: .modelEnded, step: 4, brief: "Buy socks.", given: "", report: "1. type(\"Robin Ashby\")", frame: frame)
        await #expect(throws: RequestLog.Tripped.self) { try await overseer.oversee(leaky, log: log, step: 4) }
        #expect(log.records.count == 2)
        // The overseer reads the executor's steps whole; a screen, only the executor's own words in them.
        let typed = HistoryEntry(step: 1, call: ToolCall(name: "type", arguments: ["text": "hello"]), outcome: "done", screenshot: frame)
        let own = OversightRequest(point: .checkpoint, step: 5, brief: "b", given: "", history: [typed], frame: frame)
        #expect(own.report == "Step 1: type(text: \"hello\") → done" && own.screenedReport == "\"hello\" → done" && own.text == "b\n\"hello\" → done")
    }

    @MainActor
    @Test("Decision 3's log keeps its screen armed but stops nothing, counting what it would have stopped; the tripwire still stops")
    func aScreenThatStopsNothing() throws {
        let folder = URL.temporaryDirectory.appending(path: "oversight-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let log = try RequestLog(url: folder.appending(path: "executor.jsonl"), tripwire: ["4111 1111"], screen: ["Robin Ashby"], screenStops: false)
        try log.record(provider: "p", step: 1, brief: "b", text: "type Robin Ashby", frames: [], body: Data("x".utf8))
        #expect(log.screenPassed == 1)
        #expect(log.screenSize == 1)
        #expect(log.wouldStop("Robin Ashby"))
        #expect(log.records.count == 1)
        #expect(throws: RequestLog.Tripped.self) { try log.record(provider: "p", step: 2, brief: "b", text: "t", frames: [], body: Data("4111 1111".utf8)) }
    }
}
