import Foundation
import Mask
import Synchronization

/// How long each question to a local model took, in the record's `home.jsonl`: which model, for whom, the question's kind and how many things.
/// Never what was asked. Where there was no answer, why.
struct Timed: Picking {
    struct Line: Codable { var whom, model, kind: String, things: Int, start, seconds: Double, why: String? }

    let whom: String, model: String, picker: any Picking, log: Log

    func picks(_ question: Question, from things: [String]) async throws -> Set<Int> {
        let start = ContinuousClock.now
        func note(_ why: String? = nil) { log.write(Line(whom: whom, model: model, kind: "\(question.kind)", things: things.count, start: log.started.duration(to: start) / .seconds(1), seconds: start.duration(to: .now) / .seconds(1), why: why)) }
        do { let picks = try await picker.picks(question, from: things); note(); return picks } catch { note("\(error)"); throw error }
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
