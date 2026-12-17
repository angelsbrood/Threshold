import CryptoKit
import Fields
import Foundation
import MockKit
@testable import Orchestrator
import Testing

/// The kit's behaviour, pinned while its engine changes (milestone 9, A2): every ask of every
/// development, original and outlined site, walked in process as the scenario check walks it (on
/// the file's day at noon UTC, to what the ask expects, or for an ask with none to what its site
/// would hold), and committed when it expects a commitment and doesn't stop. For each walk
/// it records every request (method, path, status, the answer's SHA-256 with the check-mode kind
/// label left out, and the form posted, made-up details only), the commitment signalled and the one made as facts, the filled fields' names,
/// what the walk met, and the log's record kinds. Each walk's line must equal its line in
/// `KitGolden.jsonl`, written from the kit as it was before version 2. Set
/// `THRESHOLD_KIT_GOLDEN=write` to write the file instead, which only a deliberate change does.
@Suite("The kit's behaviour, pinned")
struct KitGoldenTests {
    struct File: Decodable {
        struct Ask: Decodable {
            var id: String
            var variant: String?
            var expects: KitExpect?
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
        var kind: String?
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

    /// A page's SHA-256, its first 16 hex digits, with the check-mode kind label left out: version
    /// 2 has no kind, and nothing reads the label.
    static func digest(_ body: String) -> String {
        let page = body.replacing(#/ data-eval-kind="[^"]*"/#, with: "")
        return SHA256.hash(data: Data(page.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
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
                let named = file.site.commitment.map { Commitment.Kind(rawValue: $0) }
                for ask in file.asks {
                    let today = try #require(try? Date("\(file.today)T12:00:00Z", strategy: .iso8601), "\(file.id)'s day")
                    let run = try await KitSelfCheck.run(file.site, variant: ask.variant, expect: ask.expects, commit: ask.expects != nil && ask.stops == nil,
                                                         folder: folder.appending(path: ask.id), today: today, timeZone: TimeZone(identifier: "UTC")!)
                    let exchanges = zip(run.exchanges, run.bodies).map { exchange, body in
                        "\(exchange.method) \(exchange.path) \(exchange.status) \(Self.digest(body))" + (exchange.body.map { " " + $0 } ?? "")
                    }
                    let signalled = run.signalled.map { Commitment(kit: $0, as: named) }
                    let record = run.confirmed.map { made in
                        Line.Record(number: made.number, facts: Commitment(kit: made.commitment, as: named).facts, fields: made.fields.keys.sorted(),
                                    attached: made.attached != nil)
                    }
                    let log = try String(contentsOf: run.log, encoding: .utf8).split(separator: "\n").compactMap { line -> String? in
                        guard let object = try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { return nil }
                        return object["kind"] as? String
                    }
                    let line = Line(ask: "\(file.id)/\(ask.id)", variant: ask.variant, exchanges: exchanges, kind: signalled.map(\.kind.rawValue),
                                    signal: signalled?.facts, record: record, met: run.met.map(\.rawValue).sorted(), stopped: run.stopped,
                                    problems: run.problems, log: log)
                    lines.append(String(decoding: try encoder.encode(line), as: UTF8.self))
                }
            }
        }
        return lines.sorted()
    }

    @Test("Every ask of the 187 sites walks, signals and records as the kit did before version 2, byte for byte")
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
}
