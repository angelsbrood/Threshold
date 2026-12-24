import Fields
import Foundation
@testable import Local
import Providers
import Synchronization
import Testing

/// What a listening wire tells, and that listening changes nothing (milestone 9): the bytes that
/// reach oMLX, the answer its caller gets and the wire's own records are the same with it and without.
@Suite("A wire that tells its exchanges (milestone 9)")
struct WireListenerTests {
    struct Heard {
        var bodies: [Data] = []
        var headers: [[String: String]] = []
        var answers: [Data?] = []
        var told: [LocalWire.Exchange] = []
        var records: [LocalWire.Record] = []
    }

    /// Three requests by one wire: answered, refused by oMLX, and never answered.
    static func exchanged(listening: Bool, shut: Bool = false, bodies: [String] = ["one", "two", "three"].map { #"{"model":"Inkling-2-Mini-oQ4e-mtp","messages":["\#($0)"]}"# }) async throws -> Heard {
        let folder = FileManager.default.temporaryDirectory.appending(path: "threshold-listener-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let sent = Mutex<[(Data, [String: String])]>([]), told = Mutex<[LocalWire.Exchange]>([])
        let wire = try LocalWire(endpoint: OMLXModels().endpoint, log: folder.appending(path: "local.jsonl")) { request in
            let count = sent.withLock { $0.append((request.httpBody ?? Data(), request.allHTTPHeaderFields ?? [:])); return $0.count }
            if count == 3 { throw URLError(.timedOut) }
            return (Data("answer \(count)".utf8), HTTPURLResponse(url: request.url!, statusCode: count == 2 ? 500 : 200, httpVersion: "HTTP/1.1", headerFields: nil)!)
        }
        if listening { wire.tell { exchange in told.withLock { $0.append(exchange) } } }
        if shut { wire.close() }
        var heard = Heard()
        for body in bodies {
            var request = URLRequest(url: wire.endpoint.appending(path: "chat/completions"))
            for (field, value) in wire.headers { request.setValue(value, forHTTPHeaderField: field) }
            heard.answers.append(try? await wire.handle(request, body: Data(body.utf8)).0)
        }
        (heard.bodies, heard.headers) = sent.withLock { ($0.map(\.0), $0.map(\.1)) }
        heard.told = told.withLock { $0 }
        heard.records = wire.records
        return heard
    }

    @Test func listeningChangesNothing() async throws {
        let on = try await Self.exchanged(listening: true), off = try await Self.exchanged(listening: false)
        #expect(on.bodies == off.bodies && on.bodies.count == 3 && on.headers == off.headers && on.answers == off.answers)
        func shape(_ records: [LocalWire.Record]) -> [LocalWire.Record] { records.map { var record = $0; record.time = .distantPast; record.seconds = 0; return record } }
        #expect(shape(on.records) == shape(off.records) && off.told.isEmpty)
    }

    @Test("Each exchange is told once it's over, as it was sent and as it came: an answer, oMLX's refusal, and nothing when nothing came")
    func eachExchange() async throws {
        let heard = try await Self.exchanged(listening: true)
        #expect(heard.told.map(\.body) == heard.bodies && heard.told.map(\.answer) == [Data("answer 1".utf8), Data("answer 2".utf8), nil])
        #expect(heard.told.map(\.status) == [200, 500, nil] && heard.told.map(\.time) == heard.records.map(\.time))
        #expect(heard.told.allSatisfy { $0.model == "Inkling-2-Mini-oQ4e-mtp" && $0.log == "local.jsonl" })
        #expect(heard.told.map(\.body.sha256) == heard.records.map(\.sha256))
    }

    @Test("A request that went nowhere is never told: after the close, or holding a value the vault could release")
    func refusedIsNeverTold() async throws {
        let shut = try await Self.exchanged(listening: true, shut: true)
        #expect(shut.records.map(\.outcome) == [.closed, .closed, .closed] && shut.told.isEmpty && shut.bodies.isEmpty)
        let canary = try #require(SyntheticProfile.canaries.first)
        let tripped = try await Self.exchanged(listening: true, bodies: [#"{"messages":["ship to \#(canary)"]}"#])
        #expect(tripped.records.map(\.outcome) == [.tripped] && tripped.told.isEmpty)
    }
}
