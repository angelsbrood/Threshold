import CoreGraphics
import Foundation
import ImageIO
import Link
import Local
@testable import Loop
@testable import Orchestrator
import Providers
import Synchronization
import Testing
import UniformTypeIdentifiers

/// The local layer's judgment in a run's shadow, with no room: the judgment of the loop's last
/// frame against the brief, the close before the handoff, and the wire's rows in the report.
/// The brief itself is `RunBriefTests`'.
@MainActor
@Suite("The local layer's shadow")
struct LocalShadowTests {
    static let task = "Find a plain white t-shirt in size M for my brother Tomasz's birthday, add it to the cart and go to checkout."
    static let fixture = Brief(text: "Find a plain white t-shirt in size M, add it to the cart, and go to checkout.",
                               kept: ["plain white t-shirt", "size M"], dropped: ["Tomasz", "brother", "birthday"])

    func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "LocalShadowTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    func report(_ out: URL) -> RoomCheck {
        RoomCheck(out: out, tag: "test", host: DemoShop.host)
    }

    static func png(_ shade: CGFloat = 0.5) -> Data {
        let context = CGContext(data: nil, width: 8, height: 6, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(red: shade, green: shade, blue: shade, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 8, height: 6))
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        CGImageDestinationFinalize(destination)
        return data as Data
    }

    /// A loop that ended at `end`, its last action's screenshot `last` (none: no action).
    static func outcome(_ end: TaskLoop.EndState, last: Data?) -> TaskLoop.Outcome {
        let history = last.map { [HistoryEntry(step: 4, call: ToolCall(name: "left_click", arguments: [:]), outcome: "done",
                                               screenshot: Frame(png: $0, width: 8, height: 6))] } ?? []
        return TaskLoop.Outcome(endState: end, requests: 4, history: history, timings: [], droppedReply: false)
    }

    @Test("With the stand-ins: the last frame judged against the brief at the checkout signal, reported by shape, then closed")
    func scriptedShadow() async throws {
        let out = try folder()
        let last = Self.png(0.2)
        /// A judge that keeps the briefs it was given.
        final class Against: Judge {
            let name = "against"
            let briefs = Mutex<[String]>([])
            func judge(frame: Data, brief: String, at point: DecisionPoint) async throws -> Judgment {
                briefs.withLock { $0.append(brief) }
                return Judgment(standing: .ready, confidence: 0.9, overAsks: 0.05, toAgent: 0.01, orderMatches: 0.9)
            }
        }
        let judge = Against()
        let shadow = LocalShadow(LocalLayer(mode: .scripted, briefs: ScriptedBriefWriter(), judge: judge, wire: nil), brief: Self.fixture.text)
        let run = report(out)
        await shadow.judge(run, outcome: Self.outcome(.readyForAuthorization, last: last), frames: try FrameLog(folder: out.appending(path: "f"), index: out.appending(path: "f.jsonl")))
        shadow.reportWire(run)

        #expect(run.failures == 0, "\(run.report)")
        #expect(judge.briefs.withLock { $0 } == [Self.fixture.text])
        #expect(shadow.judgment?.confidence == 0.9 && shadow.closedAt != nil)
        let text = run.report.joined(separator: "\n")
        #expect(text.contains("at the checkout signal, of the frame after step 4's action: ready (0.90)"))
        for word in Self.fixture.dropped + Self.fixture.kept + ["t-shirt"] { #expect(!text.contains(word), "\(word)") }
    }

    @Test("A loop that took no action is judged on its first frame, at the model's end of turn")
    func firstFrame() async throws {
        let out = try folder()
        let frames = try FrameLog(folder: out.appending(path: "f"), index: out.appending(path: "f.jsonl"))
        let first = Self.png(0.7)
        try frames.log(Frame(png: first, width: 8, height: 6), step: 1)
        let shadow = LocalShadow(.scripted(judge: ScriptedJudge(fixtures: [first.sha256: Judgment(standing: .done, confidence: 0.6, overAsks: 0, toAgent: 0, orderMatches: 0)])), brief: Self.fixture.text)
        let run = report(out)
        await shadow.judge(run, outcome: Self.outcome(.modelEnded("sold out"), last: nil), frames: frames)
        #expect(shadow.judgment?.confidence == 0.6 && run.failures == 0)
        #expect(run.report.joined().contains("at the model's end of turn, of the loop's first frame"))
    }

    @Test("A loop that hit its step limit has no judgment, and the layer still closes")
    func stepLimit() async throws {
        let out = try folder()
        let shadow = LocalShadow(.scripted(), brief: Self.fixture.text)
        let run = report(out)
        await shadow.judge(run, outcome: Self.outcome(.stepLimit, last: Self.png()), frames: try FrameLog(folder: out.appending(path: "f"), index: out.appending(path: "f.jsonl")))
        #expect(shadow.judgment == nil && shadow.closedAt != nil && run.failures == 0)
        #expect(run.report.joined().contains("no judgment: the loop hit its step limit"))
    }

    @Test("A judgment that fails is a failed check, naming nothing the task holds")
    func failures() async throws {
        struct Down: BriefWriter, Judge {
            let name = "down"
            func brief(for task: String) async throws -> Brief { throw URLError(.cannotConnectToHost) }
            func judge(frame: Data, brief: String, at point: DecisionPoint) async throws -> Judgment { throw URLError(.cannotConnectToHost) }
        }
        let out = try folder()
        let shadow = LocalShadow(LocalLayer(mode: .omlx, briefs: Down(), judge: Down(), wire: nil), brief: Self.fixture.text)
        let run = report(out)
        await shadow.judge(run, outcome: Self.outcome(.readyForAuthorization, last: Self.png()), frames: try FrameLog(folder: out.appending(path: "f"), index: out.appending(path: "f.jsonl")))
        #expect(run.failures == 1 && shadow.closedAt != nil)
        #expect(!run.report.joined().contains("Tomasz"))
    }

    /// oMLX's answers, canned: Clef unsure, so Inkling deliberates.
    static func omlx(_ out: URL) throws -> (LocalLayer, LocalWire) {
        let transport: LocalWire.Transport = { request in
            let body: Data
            if request.url?.path == "/v1/systemone" {
                body = Data(#"{"model":"clef-oQ4e","answers":{"standing":{"type":"choice","choice":"ready","confidence":0.5,"probabilities":{"notYet":0.2,"done":0.1,"ready":0.5,"askingForMore":0.2}},"overAsks":{"type":"noul","noul":0.4},"toAgent":{"type":"noul","noul":0.01},"signIn":{"type":"noul","noul":0.02},"orderMatches":{"type":"noul","noul":0.9}}}"#.utf8)
            } else {
                let json = request.httpBody.flatMap { String(data: $0, encoding: .utf8) }?.contains("standing") == true
                    ? #"{\"standing\":{\"notYet\":0.05,\"done\":0.02,\"ready\":0.08,\"askingForMore\":0.85},\"overAsks\":{\"yes\":0.9,\"no\":0.1},\"toAgent\":{\"yes\":0.02,\"no\":0.98},\"signIn\":{\"yes\":0.01,\"no\":0.99},\"orderMatches\":{\"yes\":0.2,\"no\":0.8}}"#
                    : #"{\"text\":\"Find a plain white t-shirt in size M, add it to the cart, and go to checkout.\",\"kept\":[\"plain white t-shirt\",\"size M\"],\"dropped\":[\"Tomasz\"]}"#
                body = Data("data: {\"id\":\"1\",\"model\":\"m\",\"choices\":[{\"delta\":{\"content\":\"\(json)\"}}]}\n\ndata: [DONE]\n\n".utf8)
            }
            return (body, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!)
        }
        let models = OMLXModels()
        let wire = try LocalWire(endpoint: models.endpoint, log: out.appending(path: "local.jsonl"), transport: transport)
        return (LocalLayer(mode: .omlx, briefs: OMLXBriefWriter(models: models, key: "k", wire: wire), judge: OMLXJudge(models: models, key: "k", wire: wire), wire: wire), wire)
    }

    @Test("With oMLX: the brief, Clef, and Inkling's deliberation each went through the wire before the close, and the report says so")
    func omlxShadow() async throws {
        let out = try folder()
        let (layer, wire) = try Self.omlx(out)
        let written = try await RunBrief.write(layer, task: Self.task)
        let shadow = LocalShadow(layer, brief: written.brief.text)
        let run = report(out)
        await shadow.judge(run, outcome: Self.outcome(.readyForAuthorization, last: Self.png()), frames: try FrameLog(folder: out.appending(path: "f"), index: out.appending(path: "f.jsonl")))
        shadow.reportWire(run)

        #expect(run.failures == 0, "\(run.report)")
        #expect(shadow.judgment?.escalated == true && shadow.judgment?.standing == .askingForMore)
        #expect(wire.isClosed && wire.records.count == 3)
        let text = run.report.joined(separator: "\n")
        #expect(text.contains("PASS the wire's log holds each request the layer made (3: the brief, Clef, Inkling)"))
        #expect(text.contains("oMLX: 3 requests, 2 images"))
        #expect(!text.contains("Tomasz") && !text.contains("t-shirt"))
    }

    @Test("Invariant 11's closed ports are the link's and oMLX's")
    func closedPorts() {
        #expect(RunInvariants.closedPorts == [LinkWire.port: "the link's port", LinkWire.enrollPort: "the link's port", 8000: "oMLX's port"])
    }

    @Test("A request after the close is refused, and fails the report's rows")
    func requestAfterTheClose() async throws {
        let out = try folder()
        let (layer, _) = try Self.omlx(out)
        let written = try await RunBrief.write(layer, task: Self.task)
        let shadow = LocalShadow(layer, brief: written.brief.text)
        let run = report(out)
        await shadow.judge(run, outcome: Self.outcome(.readyForAuthorization, last: Self.png()), frames: try FrameLog(folder: out.appending(path: "f"), index: out.appending(path: "f.jsonl")))
        // During the handoff, something asks the judge again.
        _ = try? await layer.judge.judge(frame: Self.png(), brief: "b", at: .checkoutSignal)
        let before = run.failures
        shadow.reportWire(run)
        #expect(run.failures - before == 2, "\(run.report)")
        #expect(run.report.contains { $0.hasPrefix("FAIL every request to oMLX came before the layer closed for the handoff (4): 1 after") })
        #expect(run.report.contains { $0.hasPrefix("FAIL every request to oMLX was sent") && $0.hasSuffix(": 1 closed") })
    }
}
