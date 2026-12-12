import Foundation
@testable import Orchestrator
import Testing

/// A sent message's reply, read from the endpoint's own log (milestone 7, A7): that it came and
/// when, never its words. On a temporary file: nothing here writes into Threshold's folder.
@Suite("A reply in the endpoint's log")
struct RepliesTests {
    static func line(_ kind: String, _ seq: Int, _ time: String, text: String? = nil) -> String {
        #"{"kind":"\#(kind)","seq":\#(seq),"time":"\#(time)""# + (text.map { #","text":"\#($0)""# } ?? "") + "}"
    }

    static func log(_ lines: [String]) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "threshold-replies-\(UUID().uuidString).jsonl")
        try (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    @Test("The first reply after the send is its time; a reply before the send, another kind or a line that doesn't decode isn't")
    func theFirstReply() throws {
        let url = try Self.log([
            Self.line("reply", 2, "2026-12-12T09:00:00.000Z", text: "an earlier reply"),
            Self.line("request", 3, "2026-12-12T09:00:01.000Z"),
            "not a line",
            Self.line("confirmation", 3, "2026-12-12T09:00:01.100Z"),
            Self.line("request", 4, "2026-12-12T09:00:01.300Z"),
            Self.line("reply", 5, "2026-12-12T09:00:01.600Z", text: "Thanks"),
            Self.line("reply", 6, "2026-12-12T09:00:09.000Z"),
        ])
        defer { try? FileManager.default.removeItem(at: url) }
        let reply = try #require(Replies.first(in: url, after: 3))
        #expect(abs(reply.timeIntervalSince1970 - 1_797_066_001.6) < 0.001, "\(reply.timeIntervalSince1970)")
        #expect(Replies.first(in: url, after: 6) == nil)
        #expect(Replies.first(in: URL(filePath: "/nowhere/log.jsonl"), after: 0) == nil)
    }

    @Test("Waiting: a reply logged during the window is found; with none, the wait ends at the window")
    func waiting() async throws {
        let url = try Self.log([Self.line("request", 3, "2026-12-12T09:00:01.000Z")])
        defer { try? FileManager.default.removeItem(at: url) }
        let started = ContinuousClock.now
        #expect(await Replies.wait(in: url, after: 3, window: .milliseconds(300), every: .milliseconds(20)) == nil)
        #expect(started.duration(to: .now) >= .milliseconds(300))
        let writer = Task {
            try await Task.sleep(for: .milliseconds(100))
            let handle = try FileHandle(forWritingTo: url)
            try handle.seekToEnd()
            try handle.write(contentsOf: Data((Self.line("reply", 4, "2026-12-12T09:00:01.500Z") + "\n").utf8))
            try handle.close()
        }
        #expect(await Replies.wait(in: url, after: 3, window: .seconds(5), every: .milliseconds(20)) != nil)
        try await writer.value
    }
}
