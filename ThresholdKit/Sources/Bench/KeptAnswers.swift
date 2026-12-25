import Foundation
import Local
import Providers
import Synchronization

/// What the local layer's models answered in a practice run, in `answers.jsonl` in the run's own
/// folder, so another run of the same ask can be given the same answers (milestone 9). A model
/// answers the same question differently from draw to draw: without this, a run with one switch off
/// differs from the run with it on by its draws too, and the switch gets the blame or the credit.
///
/// It keeps Clef's answers and Inkling's alike, but only the layer's: an agent's steps are always
/// asked anew. As `KeptWords`, it's for invented people's runs only, the file is its owner's alone
/// to read, and only threshold-dev links this module.
public final class KeptAnswers: Sendable {
    public struct Line: Codable, Sendable, Equatable {
        /// `question(_:)` of what was sent.
        public var question: String
        public var model: String?
        /// The answer's media type, as oMLX gave it: the writer's comes in a stream.
        public var type: String?
        public var answer: Data
    }

    public static let name = "answers.jsonl"
    /// The local layer's log: what's asked by any other is somebody else's.
    static let log = "local.jsonl"

    private let lines: JSONLines<Line>
    public var url: URL { lines.url }

    /// A new file in the run's `folder`, which is made if it isn't there.
    public init(in folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        lines = try JSONLines(url: folder.appending(path: Self.name))
    }

    /// Keeps `exchange` when it's the layer's and was answered. A refusal isn't an answer to use again.
    public func keep(_ exchange: LocalWire.Exchange) {
        guard exchange.log == Self.log, exchange.status == 200, let answer = exchange.answer else { return }
        lines.append(Line(question: Self.question(exchange.body), model: exchange.model, type: exchange.type, answer: answer))
    }

    /// What makes two requests the same question: the body with its keys in order. The library that
    /// writes Inkling's puts them in another order each time, so the bytes sent differ between two
    /// runs that ask the same thing.
    ///
    /// Nothing but that order is evened out. Reading the body as JSON would also take 1.0 for 1, an
    /// escaped letter for the letter, and one space for two; so how often each byte comes counts too,
    /// which the keys' order alone leaves as it is.
    static func question(_ body: Data) -> String {
        guard let object = try? JSONSerialization.jsonObject(with: body), let sorted = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { return body.sha256 }
        var counts = [Int](repeating: 0, count: 256)
        body.withUnsafeBytes { for byte in $0 { counts[Int(byte)] += 1 } }
        return (sorted + Data("\(counts)".utf8)).sha256
    }

    /// Another run's answers, to give again: the first time a question is asked its first answer, the
    /// second time its second, and once they're used up none, so the model is asked.
    public final class Again: Sendable {
        private let left: Mutex<[String: [Line]]>

        /// The answers the run in `folder` kept. Throws when it kept none, so a run never goes on
        /// believing it has them.
        public init(_ folder: URL) throws {
            left = Mutex(Dictionary(grouping: try JSONLines<Line>.read(folder.appending(path: KeptAnswers.name)), by: \.question))
        }

        public func answer(to body: Data) -> LocalWire.Kept? {
            let question = KeptAnswers.question(body)
            return left.withLock { left in
                guard var lines = left[question], !lines.isEmpty else { return nil }
                let line = lines.removeFirst()
                left[question] = lines
                return LocalWire.Kept(answer: line.answer, type: line.type)
            }
        }
    }
}
