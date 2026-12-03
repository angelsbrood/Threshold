import Foundation
import MCP
@testable import Providers
import Testing

@Suite("The request log")
struct RequestLogTests {
    @Test("Each request is one line: provider, step, size and hashes, never the content")
    func recordsSizesAndHashes() throws {
        let folder = URL.temporaryDirectory.appending(path: "request-log-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "requests.jsonl")

        let log = try RequestLog(url: url)
        let frame = Frame(png: Data("abc".utf8), width: 1, height: 1)
        let body = Data("the body that was sent, with a screenshot in it".utf8)
        let first = log.record(provider: "scripted", step: 1, body: body, frames: [frame])
        let second = log.record(provider: "scripted", step: 2, body: Data("abc".utf8), frames: [])

        // SHA-256 of "abc", from FIPS 180-2.
        let abc = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        #expect(frame.sha256 == abc)
        #expect(first.bytes == body.count && first.sha256 == body.sha256 && first.frames == [abc])
        #expect(second.step == 2 && second.bytes == 3 && second.sha256 == abc && second.frames.isEmpty)

        let text = try String(contentsOf: url, encoding: .utf8)
        #expect(text.split(separator: "\n").count == 2)
        #expect(!text.contains("the body that was sent"))
        let read = try RequestLog.read(url)
        #expect(read.map(\.sha256) == [first.sha256, second.sha256])
        #expect(read.map(\.step) == [1, 2])
        // The file keeps milliseconds.
        #expect(abs(read[0].time.timeIntervalSince(first.time)) < 0.001)
        #expect(log.records == [first, second])
    }

    @Test("A new log replaces an old file")
    func startsFresh() throws {
        let url = URL.temporaryDirectory.appending(path: "request-log-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("old\n".utf8).write(to: url)
        let log = try RequestLog(url: url)
        log.record(provider: "p", step: 1, body: Data(), frames: [])
        #expect(try RequestLog.read(url).count == 1)
    }

    @Test("The history reads as one line per step")
    func historyText() {
        let frame = Frame(png: Data([1]), width: 1, height: 1)
        let empty = StepRequest(step: 1, instructions: "i", brief: "b", history: [], screenshot: frame)
        #expect(empty.historyText == "Nothing yet: this is the first step.")
        let request = StepRequest(step: 3, instructions: "i", brief: "b", history: [
            HistoryEntry(step: 1, call: ToolCall(name: "click", arguments: ["x": 1, "y": 2]), outcome: "done", screenshot: frame),
            HistoryEntry(step: 2, call: ToolCall(name: "key", arguments: ["keys": "Hyper"]), outcome: "refused: no such key", screenshot: frame),
        ], screenshot: frame)
        #expect(request.historyText == "Step 1: click(x: 1, y: 2) → done\nStep 2: key(keys: \"Hyper\") → refused: no such key")
    }
}
