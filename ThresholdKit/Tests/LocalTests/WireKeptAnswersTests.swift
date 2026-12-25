import Fields
import Foundation
@testable import Local
import Providers
import Synchronization
import Testing

/// A wire that's given another run's answers (milestone 9): what it has an answer for never reaches
/// oMLX, and nothing gets past a check for having one.
@Suite("A wire given kept answers (milestone 9)")
struct WireKeptAnswersTests {
    static func body(_ text: String) -> String { #"{"model":"Inkling-2-Mini-oQ4e-mtp","messages":["\#(text)"]}"# }

    /// `bodies` through a wire that has a kept answer to "one" alone.
    static func exchanged(_ bodies: [String], shut: Bool = false) async throws -> (sent: [Data], answers: [(Data, HTTPURLResponse)?], told: [LocalWire.Exchange], records: [LocalWire.Record]) {
        let folder = FileManager.default.temporaryDirectory.appending(path: "threshold-kept-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let sent = Mutex<[Data]>([]), told = Mutex<[LocalWire.Exchange]>([])
        let wire = try LocalWire(endpoint: OMLXModels().endpoint, log: folder.appending(path: "local.jsonl")) { request in
            sent.withLock { $0.append(request.httpBody ?? Data()) }
            return (Data("asked".utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!)
        }
        wire.tell { exchange in told.withLock { $0.append(exchange) } }
        wire.answers { body in String(decoding: body, as: UTF8.self).contains("one") ? .init(answer: Data(#"{"usage":{"prompt_tokens":7,"completion_tokens":3}}"#.utf8), type: "text/event-stream") : nil }
        if shut { wire.close() }
        var answers: [(Data, HTTPURLResponse)?] = []
        for body in bodies {
            var request = URLRequest(url: wire.endpoint.appending(path: "chat/completions"))
            for (field, value) in wire.headers { request.setValue(value, forHTTPHeaderField: field) }
            answers.append(try? await wire.handle(request, body: Data(body.utf8)))
        }
        return (sent.withLock { $0 }, answers, told.withLock { $0 }, wire.records)
    }

    @Test("A question with a kept answer gets it and never reaches oMLX; any other is asked. The log says which, and whoever listens is told both")
    func keptAndAsked() async throws {
        let (sent, answers, told, records) = try await Self.exchanged([Self.body("one"), Self.body("two")])
        #expect(sent == [Data(Self.body("two").utf8)])
        #expect(answers[0]?.0 == told[0].answer && answers[0]?.1.statusCode == 200 && answers[0]?.1.value(forHTTPHeaderField: "Content-Type") == "text/event-stream")
        #expect(answers[1]?.0 == Data("asked".utf8))
        #expect(records.map(\.kept) == [true, nil] && records.map(\.status) == [200, 200] && records[0].promptTokens == 7 && records[0].outputTokens == 3)
        #expect(records.map(\.sha256) == told.map(\.body.sha256) && told.map(\.type) == ["text/event-stream", "application/json"])
    }

    @Test("A kept answer is no way past the wire's checks: after the close, or holding a value the vault could release, there's none")
    func checksComeFirst() async throws {
        let shut = try await Self.exchanged([Self.body("one")], shut: true)
        #expect(shut.records.map(\.outcome) == [.closed] && shut.answers[0] == nil && shut.told.isEmpty)
        let canary = try #require(SyntheticProfile.canaries.first)
        let tripped = try await Self.exchanged([Self.body("one \(canary)")])
        #expect(tripped.records.map(\.outcome) == [.tripped] && tripped.answers[0] == nil && tripped.told.isEmpty && tripped.sent.isEmpty)
    }
}

/// A run's `switches.jsonl` (milestone 9).
@Suite("What a run's switches write (milestone 9)")
struct SwitchLogTests {
    @Test("The file comes with the first line, its owner's alone to read, and holds hashes and fixed words, never what went")
    func lines() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "threshold-switches-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let log = SwitchLog(in: folder), file = folder.appending(path: "switches.jsonl")
        #expect(!FileManager.default.fileExists(atPath: file.path) && log.records.isEmpty)
        #expect(try SwitchLog.read(folder).isEmpty)

        log.note(.actAgain, at: "brief", without: .ended, reason: "briefRefused")
        log.note(.hearsAgent, at: "its last words", step: 7, without: .otherwise, went: Data("Dr Amara Nwosu".utf8), wouldHave: Data("Go on.".utf8))
        log.note(.pageUnits, at: "page", without: .same)
        let read = try SwitchLog.read(folder)
        #expect(read.map(\.name) == [.actAgain, .hearsAgent, .pageUnits] && read.map(\.acted) == [true, true, false] && read.map(\.place) == ["brief", "its last words", "page"])
        #expect(read.map(\.step) == [nil, 7, nil] && read[0].reason == "briefRefused")
        #expect(read[1].went == Data("Dr Amara Nwosu".utf8).sha256 && read[1].wouldHave == Data("Go on.".utf8).sha256)
        #expect(try !String(contentsOf: file, encoding: .utf8).contains("Nwosu"))
        #expect(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int == 0o600)
    }
}
