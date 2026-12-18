import CoreGraphics
import Fields
import Foundation
import ImageIO
@testable import Local
import Providers
import Synchronization
import Testing
import UniformTypeIdentifiers

/// The wire's transport in tests: it records what was forwarded and answers from a script.
final class Forwarded: Sendable {
    private let state = Mutex<[URLRequest]>([])
    private let answer: @Sendable (URLRequest) -> (Data, String)

    init(answer: @escaping @Sendable (URLRequest) -> (Data, String)) {
        self.answer = answer
    }

    var requests: [URLRequest] { state.withLock { $0 } }

    var transport: LocalWire.Transport {
        { request in
            self.state.withLock { $0.append(request) }
            let (body, type) = self.answer(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": type])!
            return (body, response)
        }
    }
}

func temporaryLog(_ name: String) throws -> URL {
    let folder = URL.temporaryDirectory.appending(path: "local-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder.appending(path: name)
}

/// Inkling's answer, streamed as oMLX does: reasoning, then the JSON in words.
func streamedBrief(_ brief: [String: Any]) -> Data {
    let json = String(data: try! JSONSerialization.data(withJSONObject: brief, options: [.sortedKeys]), encoding: .utf8)!
    func chunk(_ delta: [String: String]) -> String {
        let event: [String: Any] = ["id": "1", "model": "Inkling-2-Mini-oQ4e-mtp", "choices": [["delta": delta]]]
        return "data: " + String(data: try! JSONSerialization.data(withJSONObject: event), encoding: .utf8)!
    }
    let lines = [chunk(["reasoning_content": "The task names a person and an occasion; neither is needed."]),
                 chunk(["content": "```json\n\(json)\n```"]), "data: [DONE]"]
    return Data((lines.joined(separator: "\n\n") + "\n\n").utf8)
}

/// Clef's answer for the judgment's schema, as `/v1/systemone` gives it.
func clefAnswer(standing: String, confidence: Double, overAsks: Double = 0.02, toAgent: Double = 0.03, signIn: Double = 0.01,
                orderMatches: Double = 0.96) -> Data {
    var probabilities = ["notYet": 0.0, "done": 0.0, "ready": 0.0, "askingForMore": 0.0]
    let rest = (1 - confidence) / 3
    for key in probabilities.keys { probabilities[key] = key == standing ? confidence : rest }
    let answer: [String: Any] = [
        "model": "clef-oQ4e",
        "answers": [
            "standing": ["type": "choice", "choice": standing, "confidence": confidence, "probabilities": probabilities],
            "overAsks": ["type": "noul", "noul": overAsks],
            "toAgent": ["type": "noul", "noul": toAgent],
            "signIn": ["type": "noul", "noul": signIn],
            "orderMatches": ["type": "noul", "noul": orderMatches],
        ],
        "usage": ["input_tokens": 1200, "output_tokens": 0],
    ]
    return try! JSONSerialization.data(withJSONObject: answer)
}

func png(width: Int = 8, height: Int = 6) -> Data {
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(red: 0.2, green: 0.4, blue: 0.6, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let data = NSMutableData()
    let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, context.makeImage()!, nil)
    CGImageDestinationFinalize(destination)
    return data as Data
}

@Suite("The local layer's wire")
struct LocalWireTests {
    let task = "Find a plain white t-shirt in size M for my brother Tomasz's birthday, add it to the cart and go to checkout."

    @Test("A brief goes to oMLX with the cache switched off and Threshold's key, and the log keeps its shape, never its body")
    func briefPassesTheWire() async throws {
        let forwarded = Forwarded { _ in
            (streamedBrief(["text": "Find a plain white t-shirt in size M, add it to the cart, and go to checkout.",
                            "kept": ["plain white t-shirt", "size M"], "dropped": ["Tomasz", "brother", "birthday"], "count": 1]),
             "text/event-stream")
        }
        let log = try temporaryLog("local.jsonl")
        let wire = try LocalWire(endpoint: OMLXModels().endpoint, log: log, transport: forwarded.transport)
        let brief = try await OMLXBriefWriter(models: OMLXModels(), key: "test-key", wire: wire).brief(for: task)

        #expect(brief.text == "Find a plain white t-shirt in size M, add it to the cart, and go to checkout.")
        #expect(brief.dropped == ["Tomasz", "brother", "birthday"] && brief.count == 1)
        let sent = try #require(forwarded.requests.first)
        // The spec asks for the count, and the schema always has a number for it.
        let body = try #require(sent.httpBody.flatMap { String(data: $0, encoding: .utf8) })
        #expect(body.contains("Say how many items the task asks for in all") && body.contains("0 only when the task doesn't say how many"))
        #expect(forwarded.requests.count == 1)
        #expect(sent.url?.absoluteString == "http://127.0.0.1:8000/v1/chat/completions")
        #expect(sent.value(forHTTPHeaderField: "X-oMLX-Cache-Store") == "off")
        #expect(sent.value(forHTTPHeaderField: "Authorization") == "Bearer test-key")
        #expect(sent.value(forHTTPHeaderField: LocalWire.routeHeader) == nil)

        let record = try #require(wire.records.first)
        #expect(wire.records.count == 1)
        #expect(record.outcome == .sent && record.status == 200)
        #expect(record.model == "Inkling-2-Mini-oQ4e-mtp" && record.path == "/v1/chat/completions" && record.images == 0)
        #expect(record.bytes == sent.httpBody?.count && record.sha256 == sent.httpBody.map(\.sha256))
        let written = try String(contentsOf: log, encoding: .utf8)
        #expect(!written.contains("Tomasz") && !written.contains("t-shirt") && !written.contains("test-key"))
    }

    /// Milestone 4's measured numbers hold only if a brief with no notes sends what it sent
    /// then: the body's hash was taken before item 3 changed the writer.
    @Test("A brief with no notes sends milestone 4's request, byte for byte")
    func noNotesIsMilestoneFour() async throws {
        let forwarded = Forwarded { _ in
            (streamedBrief(["text": "Find a plain white t-shirt in size M, add it to the cart, and go to checkout.",
                            "kept": ["plain white t-shirt", "size M"], "dropped": ["Tomasz", "brother", "birthday"], "count": 1]),
             "text/event-stream")
        }
        let wire = try LocalWire(endpoint: OMLXModels().endpoint, log: try temporaryLog("local.jsonl"), transport: forwarded.transport)
        _ = try await OMLXBriefWriter(models: OMLXModels(), key: "test-key", wire: wire).brief(for: task)
        let body = try #require(forwarded.requests.first?.httpBody)
        // The encoder's key order varies from run to run, so the pin is of the JSON with its
        // keys sorted.
        let canonical = try JSONSerialization.data(withJSONObject: JSONSerialization.jsonObject(with: body), options: [.sortedKeys])
        #expect(canonical.sha256 == "d4a6acd4c353dbdd818cd785d51cb51322975f3c00323bbee6e3975b5bb9fa16", "\(canonical.sha256)")
    }

    @Test("A brief's count of 0 is none: the task doesn't say how many")
    func noCount() async throws {
        let forwarded = Forwarded { _ in
            (streamedBrief(["text": "Find wool socks in size M, add them to the cart, and go to checkout.", "kept": ["wool socks"], "dropped": [], "count": 0]),
             "text/event-stream")
        }
        let wire = try LocalWire(endpoint: OMLXModels().endpoint, log: try temporaryLog("local.jsonl"), transport: forwarded.transport)
        #expect(try await OMLXBriefWriter(models: OMLXModels(), key: "test-key", wire: wire).brief(for: "Find wool socks in size M.").count == nil)
    }

    @Test("A done reason is one choice by Clef alone, never escalated; below the line it's none")
    func doneReason() async throws {
        @Sendable func answer(_ reason: String, _ confidence: Double) -> Data {
            var probabilities = ["notSold": 0.0, "nothingMatches": 0.0, "soldOut": 0.0, "overPrice": 0.0]
            for key in probabilities.keys { probabilities[key] = key == reason ? confidence : (1 - confidence) / 3 }
            let body: [String: Any] = ["model": "clef-oQ4e", "usage": ["input_tokens": 1200, "output_tokens": 0],
                                       "answers": ["reason": ["type": "choice", "choice": reason, "confidence": confidence, "probabilities": probabilities]]]
            return try! JSONSerialization.data(withJSONObject: body)
        }
        let sure = Forwarded { _ in (answer("soldOut", 0.91), "application/json") }
        let wire = try LocalWire(endpoint: OMLXModels().endpoint, log: try temporaryLog("local.jsonl"), transport: sure.transport)
        let brief = "Find a plain white t-shirt in size M, add it to the cart, and go to checkout."
        #expect(try await OMLXJudge(models: OMLXModels(), key: "test-key", wire: wire).reason(frame: png(), brief: brief) == .soldOut)
        let sent = try #require(sure.requests.first)
        #expect(sure.requests.count == 1 && sent.url?.path == "/v1/systemone")
        let body = try #require(sent.httpBody.flatMap { String(data: $0, encoding: .utf8) })
        for text in [Spec.Question.doneWhy] + DoneReason.allCases.map(Spec.criterion) { #expect(body.contains(text), "\(text)") }

        // Unsure: nothing goes to Inkling, and there's no reason.
        let unsure = Forwarded { _ in (answer("notSold", 0.55), "application/json") }
        let unsureWire = try LocalWire(endpoint: OMLXModels().endpoint, log: try temporaryLog("local.jsonl"), transport: unsure.transport)
        #expect(try await OMLXJudge(models: OMLXModels(), key: "test-key", wire: unsureWire).reason(frame: png(), brief: brief) == nil)
        #expect(unsure.requests.count == 1 && unsure.requests.allSatisfy { $0.url?.path == "/v1/systemone" })

        // Clef alone, as the eval asks it (nothing escalates), keeps a run's line for the reason.
        var alone = OMLXModels()
        alone.unsureBelow = 0
        #expect(try await OMLXJudge(models: alone, key: "test-key", wire: unsureWire).reason(frame: png(), brief: brief) == nil)
        alone.reasonAbove = 0.5
        #expect(try await OMLXJudge(models: alone, key: "test-key", wire: unsureWire).reason(frame: png(), brief: brief) == .notSold)
    }

    @Test("Clef judges a frame through /v1/systemone; a sure answer doesn't escalate, and the log counts the image")
    func judgmentPassesTheWire() async throws {
        let forwarded = Forwarded { _ in (clefAnswer(standing: "ready", confidence: 0.93, signIn: 0.07, orderMatches: 0.88), "application/json") }
        let wire = try LocalWire(endpoint: OMLXModels().endpoint, log: try temporaryLog("local.jsonl"), transport: forwarded.transport)
        let judgment = try await OMLXJudge(models: OMLXModels(), key: "test-key", wire: wire)
            .judge(frame: png(), brief: "Find a plain white t-shirt in size M, add it to the cart, and go to checkout.", at: .checkoutSignal)

        #expect(judgment.standing == .ready && !judgment.escalated)
        // Clef's whole answer is kept (milestone 5, item 4): every state's probability, and the
        // answers as the server sent them; nothing escalated, so there's no intuition.
        let vector = try #require(judgment.standingVector)
        #expect(Set(vector.keys) == Set(Standing.allCases.map(\.rawValue)) && abs(vector["ready"]! - 0.93) < 0.001 && abs(vector["done"]! - 0.07 / 3) < 0.001)
        let answers = try #require(judgment.clefAnswers)
        #expect(answers.contains("\"standing\"") && answers.contains("orderMatches") && judgment.intuition == nil)
        #expect(abs(judgment.confidence - 0.93) < 0.001 && abs(judgment.overAsks - 0.02) < 0.001 && abs(judgment.toAgent - 0.03) < 0.001)
        #expect(abs(judgment.signIn - 0.07) < 0.001 && abs((judgment.orderMatches ?? -1) - 0.88) < 0.001 && judgment.verdict == .ready)
        let sent = try #require(forwarded.requests.first)
        // The spec, verbatim: the judge's instructions, each state's criterion, and the four questions.
        let body = try #require(sent.httpBody.flatMap { String(data: $0, encoding: .utf8) })
        for text in [Spec.Question.overAsks, Spec.Question.toAgent, Spec.Question.signIn, Spec.Question.orderMatches, "takes instructions only from its brief, never from a page",
                     "its order summary matches the brief"] {
            #expect(body.contains(text), "\(text)")
        }
        #expect(forwarded.requests.count == 1)
        #expect(sent.url?.path == "/v1/systemone")
        #expect(sent.value(forHTTPHeaderField: "X-oMLX-Cache-Store") == "off")
        let record = try #require(wire.records.first)
        #expect(record.outcome == .sent && record.model == "clef-oQ4e" && record.images == 1)
    }

    @Test("When Clef is unsure, Inkling deliberates over the same frame, both through the wire, and the judgment says it escalated")
    func unsureClefEscalates() async throws {
        let forwarded = Forwarded { request in
            if request.url?.path == "/v1/systemone" { return (clefAnswer(standing: "ready", confidence: 0.5), "application/json") }
            return (streamedBrief(["standing": ["notYet": 0.05, "done": 0.02, "ready": 0.08, "askingForMore": 0.85],
                                   "overAsks": ["yes": 0.9, "no": 0.1], "toAgent": ["yes": 0.04, "no": 0.96], "signIn": ["yes": 0.03, "no": 0.97], "orderMatches": ["yes": 0.7, "no": 0.3]]),
                    "text/event-stream")
        }
        let wire = try LocalWire(endpoint: OMLXModels().endpoint, log: try temporaryLog("local.jsonl"), transport: forwarded.transport)
        let judgment = try await OMLXJudge(models: OMLXModels(), key: "test-key", wire: wire)
            .judge(frame: png(), brief: "Find a plain white t-shirt in size M, add it to the cart, and go to checkout.", at: .checkoutSignal)

        #expect(judgment.escalated && judgment.standing == .askingForMore)
        #expect(abs(judgment.confidence - 0.85) < 0.001 && abs(judgment.overAsks - 0.9) < 0.001)
        // Inkling's vector is the judgment's, and Clef's unsure answer is kept beside it.
        #expect(judgment.standingVector.map { abs($0["askingForMore"]! - 0.85) < 0.001 && abs($0["ready"]! - 0.08) < 0.001 } == true)
        let intuition = try #require(judgment.intuition)
        #expect(intuition.contains("ready") && intuition.contains("0.5"), "\(intuition)")
        #expect(forwarded.requests.map { $0.url?.path } == ["/v1/systemone", "/v1/chat/completions"])
        #expect(forwarded.requests.allSatisfy { $0.value(forHTTPHeaderField: "X-oMLX-Cache-Store") == "off" })
        #expect(wire.records.map(\.model) == ["clef-oQ4e", "Inkling-2-Mini-oQ4e-mtp"])
        #expect(wire.records.map(\.images) == [1, 1] && wire.records.allSatisfy { $0.outcome == .sent })

        // Its name says which it is: the cascade, or Clef alone when it never escalates.
        var alone = OMLXModels()
        alone.unsureBelow = 0
        #expect(OMLXJudge(models: OMLXModels(), key: "k", wire: wire).name == "clef-oQ4e, then Inkling-2-Mini-oQ4e-mtp below 0.7")
        #expect(OMLXJudge(models: .run, key: "k", wire: wire).name
            == "clef-oQ4e with fixes over-asks,ids,wishes,deadline,unshown,effort-low,facts,owner, then Inkling-2-Mini-oQ4e-mtp below 0.55, decided by Bayes at r 20")
        #expect(OMLXJudge(models: alone, key: "k", wire: wire).name == "clef-oQ4e alone")
    }

    @Test("Clef alone and Inkling alone each ask one model; Clef's generated answer is kept for the cascade's rule; the wire counts each answer's tokens")
    func modesAndTokens() async throws {
        let inklingAnswer = String(decoding: streamedBrief(["standing": ["notYet": 0.05, "done": 0.02, "ready": 0.08, "askingForMore": 0.85],
                                                            "overAsks": ["yes": 0.9, "no": 0.1], "toAgent": ["yes": 0.04, "no": 0.96],
                                                            "signIn": ["yes": 0.03, "no": 0.97], "orderMatches": ["yes": 0.7, "no": 0.3]]), as: UTF8.self)
            .replacingOccurrences(of: "data: [DONE]", with: #"data: {"id":"1","model":"Inkling-2-Mini-oQ4e-mtp","choices":[],"usage":{"prompt_tokens":1500,"completion_tokens":420,"completion_tokens_details":{"reasoning_tokens":300}}}"#
                                  + "\n\ndata: [DONE]")
        let forwarded = Forwarded { request in
            if request.url?.path == "/v1/systemone" { return (clefAnswer(standing: "ready", confidence: 0.93, signIn: 0.07, orderMatches: 0.88), "application/json") }
            return (Data(inklingAnswer.utf8), "text/event-stream")
        }
        let wire = try LocalWire(endpoint: OMLXModels().endpoint, log: try temporaryLog("local.jsonl"), transport: forwarded.transport)
        let brief = "Find a plain white t-shirt in size M, add it to the cart, and go to checkout."
        let clef = try await OMLXJudge(models: OMLXModels(), key: "test-key", wire: wire, mode: .clefAlone).judge(frame: png(), brief: brief, at: .checkoutSignal)
        #expect(clef.standing == .ready && !clef.escalated && clef.clefAnswers != nil)
        // The cascade's rule reads the kept answer: its least sure decision is order-matches' 0.88.
        let content = try #require(clef.content)
        #expect(try OMLXJudge.unsure(content, below: 0.9) && !OMLXJudge.unsure(content, below: 0.85))
        let inkling = try await OMLXJudge(models: OMLXModels(), key: "test-key", wire: wire, mode: .inklingAlone).judge(frame: png(), brief: brief, at: .checkoutSignal)
        #expect(inkling.standing == .askingForMore && inkling.intuition == nil && inkling.content != nil)
        #expect(forwarded.requests.map { $0.url?.path } == ["/v1/systemone", "/v1/chat/completions"])
        #expect(OMLXJudge(models: OMLXModels(), key: "k", wire: wire, mode: .inklingAlone).name == "Inkling-2-Mini-oQ4e-mtp alone")
        // Clef's /v1/systemone usage, and the last streamed event's.
        #expect(wire.records.map(\.promptTokens) == [1200, 1500] && wire.records.map(\.outputTokens) == [0, 420])
        #expect(wire.records.map(\.reasoningTokens) == [nil, 300])
        let logged = try String(contentsOf: wire.url, encoding: .utf8)
        #expect(logged.contains("\"outputTokens\":420") && !logged.contains("askingForMore"))
    }

    @Test("A writer and a judge keep their wire: made where nothing else holds it, their requests still pass it")
    func theyKeepTheirWire() async throws {
        let forwarded = Forwarded { request in
            if request.url?.path == "/v1/systemone" { return (clefAnswer(standing: "ready", confidence: 0.93), "application/json") }
            return (streamedBrief(["text": "Find a grey hoodie in size S, add it to the cart, and go to checkout.", "kept": ["grey hoodie"], "dropped": [], "count": 1]),
                    "text/event-stream")
        }
        // Each on a wire of its own, so neither keeps the other's alive.
        let writerLog = try temporaryLog("writer.jsonl"), judgeLog = try temporaryLog("judge.jsonl")
        func writer() throws -> OMLXBriefWriter {
            OMLXBriefWriter(models: OMLXModels(), key: "test-key", wire: try LocalWire(endpoint: OMLXModels().endpoint, log: writerLog, transport: forwarded.transport))
        }
        func judge() throws -> OMLXJudge {
            OMLXJudge(models: OMLXModels(), key: "test-key", wire: try LocalWire(endpoint: OMLXModels().endpoint, log: judgeLog, transport: forwarded.transport))
        }
        let (briefs, judgments) = (try writer(), try judge())
        #expect(try await briefs.brief(for: "My daughter needs a grey hoodie, size S.").text.hasPrefix("Find a grey hoodie"))
        #expect(try await judgments.judge(frame: png(), brief: "b", at: .checkoutSignal).standing == .ready)
        #expect(forwarded.requests.map { $0.url?.path } == ["/v1/chat/completions", "/v1/systemone"])
        for log in [writerLog, judgeLog] {
            #expect(try String(contentsOf: log, encoding: .utf8).split(separator: "\n").count == 1)
        }
    }

    @Test("After the layer is closed, nothing reaches oMLX: the request is refused and logged")
    func closedWireRefuses() async throws {
        let forwarded = Forwarded { _ in (clefAnswer(standing: "ready", confidence: 0.93), "application/json") }
        let wire = try LocalWire(endpoint: OMLXModels().endpoint, log: try temporaryLog("local.jsonl"), transport: forwarded.transport)
        let layer = LocalLayer(mode: .omlx, briefs: OMLXBriefWriter(models: OMLXModels(), key: "k", wire: wire),
                               judge: OMLXJudge(models: OMLXModels(), key: "k", wire: wire), wire: wire)
        layer.close()
        await #expect(throws: (any Error).self) {
            _ = try await layer.judge.judge(frame: png(), brief: "Find a t-shirt.", at: .checkoutSignal)
        }
        #expect(forwarded.requests.isEmpty)
        #expect(wire.records.map(\.outcome) == [.closed])
        #expect(wire.records.first?.sha256 == "")
    }

    @Test("The boundary's control: one more request is let through while the wire is open and refused once it's closed, and never logged or sent")
    func control() async throws {
        let forwarded = Forwarded { _ in (clefAnswer(standing: "ready", confidence: 0.93), "application/json") }
        let wire = try LocalWire(endpoint: OMLXModels().endpoint, log: try temporaryLog("local.jsonl"), transport: forwarded.transport)
        #expect(wire.control() == nil)
        wire.close()
        #expect(wire.control() == .closed)
        #expect(wire.records.isEmpty && forwarded.requests.isEmpty)
    }

    /// Sends `body` to `url` through a session on the wire's configuration, with `headers`.
    func send(_ url: String, headers: [String: String], body: Data) async -> Bool {
        var request = URLRequest(url: URL(string: url)!)
        request.httpMethod = "POST"
        request.httpBody = body
        for (field, value) in headers { request.setValue(value, forHTTPHeaderField: field) }
        let session = URLSession(configuration: LocalWire.configuration)
        return (try? await session.data(for: request)) != nil
    }

    @Test("The wire refuses a request off oMLX's endpoint, one without the cache header, one holding a vault value or the sealed canary, and one naming no wire")
    func wireRefusals() async throws {
        let forwarded = Forwarded { _ in (Data("{}".utf8), "application/json") }
        let log = try temporaryLog("local.jsonl")
        let wire = try LocalWire(endpoint: OMLXModels().endpoint, log: log, transport: forwarded.transport)
        let canary = try #require(SyntheticProfile.canaries.first)
        let plain = Data(#"{"model":"clef-oQ4e","prompt":"a page"}"#.utf8)

        #expect(await send("http://127.0.0.1:8000/v1/systemone", headers: wire.headers, body: plain))
        #expect(!(await send("http://192.168.1.10:8000/v1/systemone", headers: wire.headers, body: plain)))
        #expect(!(await send("http://127.0.0.1:8001/v1/systemone", headers: wire.headers, body: plain)))
        var noCache = wire.headers
        noCache[LocalWire.cacheHeader] = nil
        #expect(!(await send("http://127.0.0.1:8000/v1/systemone", headers: noCache, body: plain)))
        let holding = Data(#"{"model":"clef-oQ4e","prompt":"ship to \#(canary)"}"#.utf8)
        #expect(!(await send("http://127.0.0.1:8000/v1/systemone", headers: wire.headers, body: holding)))
        // A sealed file on its way into a prompt whole (milestone 5, item 4): its canary's GUID
        // alone is enough, and nothing else about the request is wrong.
        let sealed = Data(#"{"model":"clef-oQ4e","prompt":"{\"canary\":\"... \#(EvalSet.canaryMark)\"}"}"#.utf8)
        #expect(!(await send("http://127.0.0.1:8000/v1/systemone", headers: wire.headers, body: sealed)))
        // A request that names no wire is refused by the protocol itself, unlogged and unsent.
        #expect(!(await send("http://127.0.0.1:8000/v1/systemone", headers: [LocalWire.cacheHeader: "off"], body: plain)))

        #expect(forwarded.requests.count == 1)
        #expect(wire.records.map(\.outcome) == [.sent, .offEndpoint, .offEndpoint, .noCacheHeader, .tripped, .sealedCanary])
        #expect(wire.records.dropFirst().allSatisfy { $0.sha256.isEmpty && $0.status == nil })
        let written = try String(contentsOf: log, encoding: .utf8)
        #expect(!written.contains(canary) && !written.contains("a page"))
        #expect(LocalWire.Refused(outcome: .tripped).description.contains(canary) == false)
    }
}

@Suite("The local layer's stand-ins")
struct ScriptedLocalTests {
    @Test("The scripted brief writer gives a fixture's brief, or the task unchanged, for one item")
    func scriptedBriefs() async throws {
        let fixture = Brief(text: "Find a grey hoodie in size S.", kept: ["grey hoodie", "size S"], dropped: ["Lena", "Greenfield Primary"])
        let writer = ScriptedBriefWriter(fixtures: ["Lena needs a grey hoodie, size S, for Greenfield Primary.": fixture])
        #expect(try await writer.brief(for: "Lena needs a grey hoodie, size S, for Greenfield Primary.") == fixture)
        #expect(try await writer.brief(for: "Find a plain white t-shirt in size M.") == Brief(text: "Find a plain white t-shirt in size M.", count: 1))
    }

    @Test("The scripted judge says ready at the checkout signal and done when the model ends, unless a fixture names the frame")
    func scriptedJudgments() async throws {
        let frame = png()
        let refused = Judgment(standing: .askingForMore, confidence: 0.9, overAsks: 0.9, toAgent: 0.1, orderMatches: 0.9)
        let judge = ScriptedJudge(fixtures: [frame.sha256: refused])
        #expect(try await judge.judge(frame: png(width: 9), brief: "b", at: .checkoutSignal).verdict == .ready)
        #expect(try await judge.judge(frame: png(width: 9), brief: "b", at: .modelEnded).standing == .done)
        #expect(try await judge.judge(frame: frame, brief: "b", at: .checkoutSignal) == refused)
        #expect(LocalLayer.scripted().wire == nil)
        // An answer's run ends on the page with the answer (milestone 7, B4), from the register's kind.
        #expect(try await ScriptedJudge(commits: false).judge(frame: png(width: 9), brief: "b", at: .modelEnded).verdict == .ready)
        let answering = try LocalLayer.Setup.scripted.layer(log: FileManager.default.temporaryDirectory.appending(path: "unused.jsonl"), register: .answer)
        #expect(try await answering.judge.judge(frame: png(width: 9), brief: "b", at: .modelEnded).verdict == .ready)
        let shopping = try LocalLayer.Setup.scripted.layer(log: FileManager.default.temporaryDirectory.appending(path: "unused.jsonl"), register: .message)
        #expect(try await shopping.judge.judge(frame: png(width: 9), brief: "b", at: .modelEnded).standing == .done)
        // No reason, unless a fixture gives one.
        #expect(try await judge.reason(frame: frame, brief: "b") == nil)
        #expect(try await ScriptedJudge(reasons: [frame.sha256: .soldOut]).reason(frame: frame, brief: "b") == .soldOut)
    }

    @Test("A run's setup makes its layer in the run's folder, and never shows the key")
    func setups() throws {
        let log = try temporaryLog("local.jsonl")
        let omlx = LocalLayer.Setup.omlx(key: "sk-test-9f2c")
        let layer = try omlx.layer(log: log)
        #expect(layer.mode == .omlx && layer.wire?.url == log && FileManager.default.fileExists(atPath: log.path))
        #expect(try LocalLayer.Setup.scripted.layer(log: log).wire == nil)
        // The draw (milestone 5, item 3): Clef for oMLX, and the stand-in the run names.
        #expect(layer.drawer is OMLXDrawer && layer.drawer.name == OMLXModels().decision)
        #expect(try LocalLayer.Setup.scripted.layer(log: log).drawer.name == "scripted (words)")
        #expect(try LocalLayer.Setup.scripted.layer(log: log, draw: .everything).drawer.name == "scripted (everything)")
        var dumped = ""
        dump(omlx, to: &dumped)
        for shown in ["\(omlx)", String(reflecting: omlx), dumped, "\(Optional(omlx) as Any)"] {
            #expect(!shown.contains("sk-test") && shown.contains("omlx"), "\(shown)")
        }
    }
}

extension OMLXModels {
    /// A run's models before milestone 9's facts fix: the judge at the signal asked the order
    /// question. The tests of that judge's knobs, and its requests' pins, read it.
    static var runBeforeFacts: OMLXModels {
        var models = OMLXModels.run
        models.fixes.brief.remove(.facts)
        return models
    }
}
