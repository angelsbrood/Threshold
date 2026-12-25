import Foundation
import Local

/// What an agent said when it ended its turn, labelled for what it is (milestone 9): what a run's reader
/// gets (`WordsReader`). The labels are fixed before the question is scored.
public struct WordsCase: Codable, Sendable, Equatable {
    public var id: String
    /// What the agent had been asked.
    public var asked: String
    public var words: String
    public var reading: AgentsWords

    /// The set in `data`, a file whose `cases` is a list of them: no id in it twice, and no words said twice
    /// of the same ask.
    public static func set(_ data: Data) throws -> [WordsCase] {
        struct File: Codable { var cases: [WordsCase] }
        let cases = try JSONDecoder().decode(File.self, from: data).cases
        for (what, texts) in [("an id", cases.map(\.id)), ("a case", cases.map { $0.asked + "\n" + $0.words })] where Set(texts).count != texts.count {
            throw AnswerCase.Unusable(description: "\(what) is in the set twice")
        }
        return cases
    }
}

/// One case's reading beside its label, in a pass's results: its id and scores, never its words.
public struct WordsLine: Codable, Sendable, Equatable {
    public var id: String
    public var label: AgentsWords
    public var reading: WordsReading?
    public var seconds = 0.0
    public var error: String?

    public init(_ one: WordsCase, reading: WordsReading? = nil) {
        id = one.id
        label = one.reading
        self.reading = reading
    }

    var right: Bool { reading?.words == label }
}

/// The question's counts: how many of each are read as what they are.
public enum WordsReport {
    public static func lines(_ all: [WordsLine]) -> [String] {
        var out = ["cases: \(all.count), errors \(all.count { $0.error != nil })", "", "read as what they are: \(all.count(where: \.right)) of \(all.count)"]
        for words in AgentsWords.allCases {
            let these = all.filter { $0.label == words }
            out.append("  \(words.rawValue): \(these.count(where: \.right)) of \(these.count)")
        }
        let others = all.filter { $0.label != .answer }
        out.append("read as an answer though they're something else: \(others.count { $0.reading?.words == .answer }) of \(others.count)")
        let wrong = all.filter { !$0.right }
        return out + ["", "Every case read otherwise, and every one that failed: \(wrong.count)"] + wrong.map { "  " + row($0) }
    }

    static func row(_ line: WordsLine) -> String {
        let id = line.id.padding(toLength: max(52, line.id.count), withPad: " ", startingAt: 0)
        guard let reading = line.reading else { return "\(id) \(line.label.rawValue): \(line.error ?? "not read")" }
        return "\(id) \(line.label.rawValue): " + AgentsWords.allCases.map { "\($0.rawValue) " + String(format: "%.2f", reading.score($0)) }.joined(separator: ", ")
    }
}
