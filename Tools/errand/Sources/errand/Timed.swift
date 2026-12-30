import ArgumentParser
import Errands
import Foundation
import Mask
import Synchronization

/// How long each question to a local model took, in the record's `home.jsonl`: which model, for whom, the question's kind and how many things.
/// Never what was asked. Where there was no answer, why.
struct Timed: Weighing {
    struct Line: Codable { var whom, model, kind: String, things: Int, start, seconds: Double, why: String? }

    let whom: String, model: String, picker: any Picking, log: Log
    /// Where its questions go whole, with what it answered. Only ever with somebody made up.
    var kept: Kept?

    func picks(_ question: Question, from things: [String]) async throws -> Set<Int> {
        do {
            let picks = try await timing(question, things.count) { try await picker.picks(question, from: things) }
            kept?.write(.init(whom: whom, model: model, question, things, picks))
            return picks
        } catch {
            kept?.write(.init(whom: whom, model: model, question, things, nil))
            throw error
        }
    }

    /// The quick one has a way of its own to hold a note against its cases. Another is asked of each note by itself, and that goes through `picks`.
    func cases(_ question: Question, in notes: [Note]) async throws -> [Case] {
        guard !(picker is any Weighing) else { return try await timing(question, notes.count) { try await picker.cases(question, in: notes) } }
        var bare = self, found: [Case] = []
        bare.kept = nil
        for note in notes {
            let its = try? await EachNote(picker: bare).cases(question, in: [note])
            kept?.write(.init(whom: whom, model: model, question, note.cases, its.map { if case .one(let at) = $0[0] { [at] } else { [] } }, note: note.words))
            guard let its else { throw CocoaError(.featureUnsupported) }
            found += its
        }
        return found
    }
    private struct EachNote: Picking {
        let picker: Timed
        func picks(_ question: Question, from things: [String]) async throws -> Set<Int> { try await picker.picks(question, from: things) }
    }

    func likely(_ question: Question, of things: [String]) async throws -> [Double] { try await timing(question, things.count) { try await weighing().likely(question, of: things) } }
    func likely(_ question: Question, in notes: [Note]) async throws -> [[Double]] { try await timing(question, notes.count) { try await weighing().likely(question, in: notes) } }
    private func weighing() throws -> any Weighing { if let its = picker as? any Weighing { its } else { throw CocoaError(.featureUnsupported) } }

    private func timing<Its>(_ question: Question, _ things: Int, _ ask: () async throws -> Its) async throws -> Its {
        let start = ContinuousClock.now
        func note(_ why: String? = nil) { log.write(Line(whom: whom, model: model, kind: "\(question.kind)", things: things, start: log.started.duration(to: start) / .seconds(1), seconds: start.duration(to: .now) / .seconds(1), why: why)) }
        do {
            let its = try await ask()
            note()
            return its
        } catch {
            note("\(error)")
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
        /// Where one of the person's own sentences is held against `things`, as cases of which at most one is so.
        var note: String?
        init(whom: String, model: String, _ question: Question, _ things: [String], _ picks: Set<Int>?, note: String? = nil) {
            self.note = note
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
        var record: String, number: Int, whom, kind, context, each: String, note: String?, things: [String]
        /// What the other one picked, nil where it gave no answer; how likely the quick one holds each thing, nil where it couldn't say or, of a note, wasn't sure; and what it would have picked by the bar it has where it's alone.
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
                // The key's questions are Clef's own, by bars that they bring with them.
                let asked = HomeJudge.alone(its.kind, context: its.context, each: its.each) ?? Question(kind: .isSo, context: its.context, each: its.each, least: its.least)
                let likely: [Double]?, picks: [Int]?
                if let words = its.note {
                    // How likely it is that none is so stands last.
                    let note = Note(words: words, cases: its.things)
                    likely = try? await clef.likely(asked, in: [note]).first
                    picks = try? await clef.cases(asked, in: [note]).first.flatMap { switch $0 { case .none: []; case .one(let at): [at]; case .unsure: nil } }
                } else {
                    likely = try? await clef.likely(asked, of: its.things)
                    picks = likely.map { $0.indices.filter { index in likely![index] >= asked.least } }
                }
                all.append(Both(record: name, number: index + 1, whom: its.whom, kind: its.kind, context: its.context, each: its.each, note: its.note, things: its.things, inkling: its.picks, likely: likely, least: asked.least, clef: picks))
                try all.map { try coder.encode($0) + Data("\n".utf8) }.reduce(Data(), +).write(to: file)
            }
        }
        for (kind, its) in Dictionary(grouping: all, by: \.kind).sorted(by: { $0.key < $1.key }) {
            print("\(kind): \(its.count) questions, the same in \(its.count(where: \.isSame)); without an answer Inkling \(its.count { $0.inkling == nil }), Clef \(its.count { $0.clef == nil })")
        }
    }
}
