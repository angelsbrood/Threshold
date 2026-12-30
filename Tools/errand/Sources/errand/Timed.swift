import ArgumentParser
import Errands
import Foundation
import Mask
import Synchronization

/// How long each question to a local model took, in the record's `home.jsonl`: which model, for whom, the question's kind and how many things.
/// Never what was asked. Where there was no answer, why.
struct Timed: Picking {
    struct Line: Codable { var whom, model, kind: String, things: Int, start, seconds: Double, why: String? }

    let whom: String, model: String, picker: any Picking, log: Log
    /// Where its questions go whole, with what it answered. Only ever with somebody made up.
    var kept: Kept?

    func picks(_ question: Question, from things: [String]) async throws -> Set<Int> {
        let start = ContinuousClock.now
        func note(_ why: String? = nil) { log.write(Line(whom: whom, model: model, kind: "\(question.kind)", things: things.count, start: log.started.duration(to: start) / .seconds(1), seconds: start.duration(to: .now) / .seconds(1), why: why)) }
        do {
            let picks = try await picker.picks(question, from: things)
            note()
            kept?.write(.init(whom: whom, model: model, question, things, picks))
            return picks
        } catch {
            note("\(error)")
            kept?.write(.init(whom: whom, model: model, question, things, nil))
            throw error
        }
    }

    final class Log: Sendable {
        let started = ContinuousClock.now
        private let lines = Mutex<[Line]>([])
        private let file: URL
        init(_ file: URL) { self.file = file }

        func write(_ line: Line) {
            lines.withLock { lines in
                lines.append(line)
                let coder = JSONEncoder()
                coder.outputFormatting = .sortedKeys
                try? Data(lines.compactMap { try? coder.encode($0) }.joined(separator: Data("\n".utf8)) + Data("\n".utf8)).write(to: file)
            }
        }
    }
}

/// The questions a local model got in an errand, whole, in the record's `questions-home.jsonl`: what it read first, what it was asked of each
/// thing, the things, and those it picked. Nil where it gave no answer.
final class Kept: Sendable {
    struct Line: Codable {
        var whom, model, kind, context, each: String, least: Double, things: [String], picks: [Int]?
        init(whom: String, model: String, _ question: Question, _ things: [String], _ picks: Set<Int>?) {
            (self.whom, self.model, kind, context, each, least, self.things, self.picks) = (whom, model, "\(question.kind)", question.context, question.each, question.least, things, picks?.sorted())
        }
    }
    static func file(of record: URL) -> URL { record.appending(path: "questions-home.jsonl") }

    private let lines = Mutex<Data>(Data()), file: URL
    init(of record: URL) { file = Self.file(of: record) }

    func write(_ line: Line) {
        lines.withLock { lines in
            guard let its = try? JSONEncoder().encode(line) else { return }
            lines += its + Data("\n".utf8)
            try? lines.write(to: file)
        }
    }
}

/// The questions kept of another model, put to the quick one afterwards, with both answers beside each other. It asks no Claude.
struct Beside: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Asks Clef the questions Inkling got in kept errands, and writes both answers beside each other. Go through model.py.")
    @Argument(help: "The records.") var records: [String]
    @Option(help: "Where they go, one question a line; what's there already isn't asked again.") var out: String

    struct Both: Codable {
        var record: String, number: Int, whom, kind, context, each: String, things: [String]
        /// What the other one picked, nil where it gave no answer; how likely the quick one holds each thing, nil where it couldn't say; and what it would have picked by the bar it has where it's alone.
        var inkling: [Int]?, likely: [Double]?, least: Double, clef: [Int]?
        var isSame: Bool { inkling != nil && inkling == clef }
    }

    func run() async throws {
        let file = URL(filePath: out), clef = Clef(key: Local.key), coder = JSONEncoder()
        coder.outputFormatting = .sortedKeys
        func lines<T: Decodable>(_ file: URL, _ type: T.Type) throws -> [T] { try String(contentsOf: file, encoding: .utf8).split(separator: "\n").map { try JSONDecoder().decode(type, from: Data($0.utf8)) } }
        var all = FileManager.default.fileExists(atPath: file.path) ? try lines(file, Both.self) : []
        for record in records.map({ URL(filePath: $0) }) {
            let name = record.lastPathComponent, kept = Kept.file(of: record)
            guard FileManager.default.fileExists(atPath: kept.path) else { print("\(name): no kept questions"); continue }
            for (index, its) in try lines(kept, Kept.Line.self).enumerated() where its.model == "inkling" && !all.contains(where: { $0.record == name && $0.number == index + 1 }) {
                guard let asked = HomeJudge.alone(its.kind, context: its.context, each: its.each) else { print("\(name) \(index + 1): a kind nobody knows, \(its.kind)"); continue }
                let likely = try? await clef.likely(asked, of: its.things)
                all.append(Both(record: name, number: index + 1, whom: its.whom, kind: its.kind, context: its.context, each: its.each, things: its.things, inkling: its.picks, likely: likely, least: asked.least,
                                clef: likely.map { $0.indices.filter { index in likely![index] >= asked.least } }))
                try all.map { try coder.encode($0) + Data("\n".utf8) }.reduce(Data(), +).write(to: file)
            }
        }
        for (kind, its) in Dictionary(grouping: all, by: \.kind).sorted(by: { $0.key < $1.key }) {
            print("\(kind): \(its.count) questions, the same in \(its.count(where: \.isSame)); without an answer Inkling \(its.count { $0.inkling == nil }), Clef \(its.count { $0.clef == nil })")
        }
    }
}
