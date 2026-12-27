import ArgumentParser
import Bench
import Foundation
import Local

/// Whole last pages read as a run reads them (`PageReader.verdict`): twice, what the person settled apart and an objection by itself
/// where those switches are on (milestone 9; the planner, 2026-12-27). The report says counts alone.
final class WholePagesEval: EvalReport {
    struct Page: Decodable {
        var id: String
        var page: PageQuestion
        /// Whether code's rule held on it: only then is an objection looked at by itself.
        var holds: Bool
    }

    struct Line: Codable, Sendable {
        struct Pass: Codable, Sendable { var answer: PageReading.Answer?; var line: String?; var alone: PageReading.Alone?; var seconds: Double; var lookSeconds: Double?; var error: String? }
        var id: String
        /// What a run would go by; nil where a reading failed.
        var counted: PageReading.Answer?
        var passes: [Pass]
        var requests: Int
        var seconds: Double { passes.map { $0.seconds + ($0.lookSeconds ?? 0) }.reduce(0, +) }
    }

    let texts: URL, key: URL?, mends: Set<BriefFix>, textsAlone: Bool

    init(_ options: LocalCommand.Eval.Options, texts: URL, key: URL?, mends: Set<BriefFix>, textsAlone: Bool) {
        (self.texts, self.key, self.mends, self.textsAlone) = (texts, key, mends, textsAlone)
        super.init(options, kind: "read-\(EvalSets.current.rawValue)")
        self.sets = .current
    }

    func run() async throws {
        let encoder = JSONEncoder(), decoder = JSONDecoder()
        encoder.outputFormatting = [.sortedKeys]
        decoder.dateDecodingStrategy = .iso8601
        let data = try Data(contentsOf: texts), said = try encoder.encode(PageSpec.words) + encoder.encode(ObjectionSpec.words) + Data(PageSpec.settled.utf8)
        let all = try data.split(separator: UInt8(ascii: "\n")).map { try decoder.decode(Page.self, from: Data($0)) }
        // Read before any page is, so a key that doesn't fit stops here.
        let truth = try key.map { try PageReadings.Key.read(Data(contentsOf: $0), for: all.map(\.id)) }
        if textsAlone {
            try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
            try all.map { String(decoding: try encoder.encode(["id": $0.id, "text": (mends.contains(.settledApart) ? $0.page : $0.page.whole).text]), as: UTF8.self) + "\n" }.joined()
                .write(to: out.appending(path: "texts.jsonl"), atomically: true, encoding: .utf8)
            return note("\(all.count) texts written, no model asked")
        }
        guard let (key, wire) = try omlx() else { throw ValidationError("read needs --local omlx") }
        let reader = OMLXPageReader(models: omlxModels, key: key, wire: wire, limit: mends.contains(.longReading) ? PageSpec.longLimit : PageSpec.limit)
        let on = mends.map(\.rawValue).sorted().joined(separator: ",")
        let configuration = Configuration(kind: "read", local: local.rawValue, models: [reader.name], specHash: Self.specHash([String(decoding: data, as: UTF8.self), String(decoding: said, as: UTF8.self)]),
                                          options: ["texts": "\(texts.lastPathComponent), \(all.count)", "words": "the run's", "thinking": PageSpec.effort.rawValue, "mends": on.isEmpty ? "none" : on])
        let results = try ResultsLog<Line>(folder: out, header: try open(configuration, files: ["households"]), resume: resuming, key: \.id)
        for one in all where !results.done.contains(one.id) {
            let page = mends.contains(.settledApart) ? one.page : one.page.whole
            let verdict = await reader.verdict(on: page, alone: mends.contains(.objectionAlone) && one.holds)
            for error in verdict.passes.flatMap({ [$0.failure, $0.lookFailure].compactMap(\.self) }) {
                if let why = Self.stopped(error) { throw ValidationError("stopped at \(one.id): \(why)") }
            }
            try results.append(Line(id: one.id, counted: verdict.reading?.counted, passes: verdict.passes.map { pass in
                .init(answer: pass.reading?.answer, line: pass.reading?.line, alone: pass.reading?.alone, seconds: pass.seconds, lookSeconds: pass.lookSeconds, error: (pass.failure ?? pass.lookFailure).map { "\(type(of: $0))" })
            }, requests: verdict.requests))
        }
        let passes = results.lines.flatMap(\.passes)
        note("\(reader.name), \(on.isEmpty ? "no mend" : on): \(results.lines.count) pages read, \(results.lines.count { $0.counted == nil }) without an answer; a page: \(Self.spread(results.lines.map(\.seconds)))")
        note("objections looked at by themselves: " + PageReading.Alone.allCases.map { alone in "\(passes.count { $0.alone == alone }) \(alone.rawValue)" }.joined(separator: ", "))
        if let truth {
            let answers = results.lines.map { PageReadings.Answer(id: $0.id, answer: $0.counted, seconds: $0.seconds) }
            for said in PageReadings.counts(answers, by: truth) { note(said) }
            try answers.map { String(decoding: try encoder.encode($0), as: UTF8.self) + "\n" }.joined().write(to: out.appending(path: "answers.jsonl"), atomically: true, encoding: .utf8)
        }
        try writeReport()
        try finish(configuration, items: results.lines.count)
    }
}
