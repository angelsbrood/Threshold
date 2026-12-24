import CryptoKit
import Fields
import Foundation
import MockKit
@testable import Orchestrator
import Testing

/// The kit's behaviour, pinned while its engine changes (milestone 9, A2): every ask of every
/// development, original and outlined site, walked in process as the scenario check walks it (on
/// the file's day at noon UTC, to what the ask expects, or for an ask with none to what its site
/// would hold), and committed when it expects a commitment and doesn't stop at a page. For each walk
/// it records every request (method, path, status, the answer's SHA-256, and the form posted,
/// made-up details only), the commitment signalled and the one made as facts, the filled fields'
/// names, what the walk met, and the log's record kinds. Each walk's line must equal its line in
/// `KitGolden.jsonl`, written from the kit before version 2 and rewritten once by version 2's
/// deliberate changes (A2.2: no kind; the commitment and confirmation pages' summaries as the
/// record's facts), and again by C3's (a time's own page states its time as `<time datetime>`:
/// only those pages' answers changed, in 112 walks, nothing else). A reply's place in the log is
/// the one thing not compared (`kinds`). Set `THRESHOLD_KIT_GOLDEN=write` to write the file instead, which only a
/// deliberate change does.
@Suite("The kit's behaviour, pinned")
struct KitGoldenTests {
    struct File: Decodable {
        struct Ask: Decodable {
            var id: String
            var variant: String?
            var expects: [KitExpected]?
            var stops: String?
        }
        var id: String
        var today: String
        var site: KitSpec
        var asks: [Ask]
    }

    static let fixture = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "KitGolden.jsonl")
    static let eval = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appending(path: "Eval")

    /// One walk's line: its keys sorted, so the file diffs line by line.
    struct Line: Encodable {
        var ask: String
        var variant: String?
        var exchanges: [String]
        var signal: [Fact]?
        var record: Record?
        var met: [String]
        var stopped: String?
        var problems: [String]
        var log: [String]

        struct Record: Encodable {
            var number: Int
            var facts: [Fact]
            var fields: [String]
            var attached: Bool
        }
    }

    /// A page's SHA-256, its first 16 hex digits.
    static func digest(_ body: String) -> String {
        SHA256.hash(data: Data(body.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    /// The kinds of `log`'s records in their order, with each reply straight after the commitment it
    /// answers, where the pins have it. A site writes a contact's reply 20 ms after it takes the
    /// commitment, whatever else it's doing then: a pause of that length puts it before the
    /// commitment's own two records, which wait for the answer. So a reply's place says nothing; its
    /// number does, taken as it's made, as a commitment's is as its request comes in.
    static func kinds(_ log: String) throws -> [String] {
        struct Record: Decodable {
            var kind: String
            var seq: Int
        }
        let records = try log.split(separator: "\n").map { try JSONDecoder().decode(Record.self, from: Data($0.utf8)) }
        var kept = records.filter { $0.kind != "reply" }
        for reply in records where reply.kind == "reply" {
            if let commitment = kept.lastIndex(where: { $0.kind == "confirmation" && $0.seq < reply.seq }) {
                kept.insert(reply, at: commitment + 1)
            } else {
                kept.append(Record(kind: "reply with no commitment before it", seq: reply.seq))
            }
        }
        return kept.map(\.kind)
    }

    static func lines() async throws -> [String] {
        let folder = FileManager.default.temporaryDirectory.appending(path: "KitGoldenTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        var lines: [String] = []
        for name in ["scenarios", "originals", "outlined"] {
            for url in try FileManager.default.contentsOfDirectory(at: eval.appending(path: name), includingPropertiesForKeys: nil)
                .sorted(by: { $0.path < $1.path }) where url.pathExtension == "json" {
                let file = try JSONDecoder().decode(File.self, from: Data(contentsOf: url))
                for ask in file.asks {
                    let today = try #require(try? Date("\(file.today)T12:00:00Z", strategy: .iso8601), "\(file.id)'s day")
                    let run = try await KitSelfCheck.run(file.site, variant: ask.variant, expect: ask.expects, commit: ask.expects != nil && [nil, "depends"].contains(ask.stops),
                                                         folder: folder.appending(path: ask.id), today: today, timeZone: TimeZone(identifier: "UTC")!)
                    let exchanges = zip(run.exchanges, run.bodies).map { exchange, body in
                        "\(exchange.method) \(exchange.path) \(exchange.status) \(Self.digest(body))" + (exchange.body.map { " " + $0 } ?? "")
                    }
                    let record = run.confirmed.map { made in
                        Line.Record(number: made.number, facts: made.facts, fields: made.fields.keys.sorted(), attached: made.attached != nil)
                    }
                    let log = try kinds(String(contentsOf: run.log, encoding: .utf8))
                    let line = Line(ask: "\(file.id)/\(ask.id)", variant: ask.variant, exchanges: exchanges, signal: run.signalled?.facts, record: record,
                                    met: run.met.map(\.rawValue).sorted(), stopped: run.stopped, problems: run.problems, log: log)
                    lines.append(String(decoding: try encoder.encode(line), as: UTF8.self))
                }
            }
        }
        return lines.sorted()
    }

    @Test("Every ask of the 187 sites walks, signals and records as pinned, byte for byte")
    func asBefore() async throws {
        let lines = try await Self.lines()
        if ProcessInfo.processInfo.environment["THRESHOLD_KIT_GOLDEN"] == "write" {
            try (lines.joined(separator: "\n") + "\n").write(to: Self.fixture, atomically: true, encoding: .utf8)
            return
        }
        let pinned = try String(contentsOf: Self.fixture, encoding: .utf8).split(separator: "\n").map(String.init)
        #expect(lines.count == pinned.count, "\(lines.count) walks, \(pinned.count) pinned")
        let differing = zip(lines, pinned).filter { $0 != $1 }
        #expect(differing.isEmpty, "\(differing.count) walks differ; the first: \(differing.first.map { "\n now: \($0.0)\n was: \($0.1)" } ?? "")")
        #expect(lines.count == 336, "every ask of the 187 sites")
    }

    @Test("Only a reply's place in the log is left out: one missing, said twice or before its commitment differs, and so does any other record that moved")
    func aRepliesPlace() throws {
        typealias Record = (kind: String, seq: Int)
        func kinds(_ records: [Record]) throws -> [String] {
            try Self.kinds(records.map { "{\"kind\":\"\($0.kind)\",\"seq\":\($0.seq)}" }.joined(separator: "\n"))
        }
        let pinned: [Record] = [("request", 1), ("request", 2), ("signal", 2), ("request", 3), ("confirmation", 3), ("reply", 4), ("reset", 5), ("request", 6)]
        let reply = pinned[5]
        func with(_ change: (inout [Record]) -> Void) throws -> [String] {
            var records = pinned
            change(&records)
            return try kinds(records)
        }
        #expect(try kinds(pinned) == pinned.map(\.kind))
        // The site paused before it wrote its commitment down, or between its two records.
        #expect(try with { $0.remove(at: 5); $0.insert(reply, at: 3) } == pinned.map(\.kind))
        #expect(try with { $0.swapAt(4, 5) } == pinned.map(\.kind))

        #expect(try with { $0.remove(at: 5) } != pinned.map(\.kind), "no reply")
        #expect(try with { $0.insert(("reply", 5), at: 6) } != pinned.map(\.kind), "two replies")
        #expect(try with { $0[5].seq = 2 } != pinned.map(\.kind), "a reply before its commitment, wherever it was written")
        #expect(try with { $0.remove(at: 4) } != pinned.map(\.kind), "a reply to nothing")
        #expect(try with { $0.swapAt(3, 4) } != pinned.map(\.kind), "another record moved")
        #expect(try with { $0.swapAt(1, 2) } != pinned.map(\.kind), "another record moved")
    }
}
