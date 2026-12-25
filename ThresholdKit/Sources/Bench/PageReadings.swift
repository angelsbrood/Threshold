import Foundation
import Local

/// What a file of pages read as, against what each should (milestone 9, the switch `understand`): counts alone, so whoever keeps the pages can say how many without showing one.
public enum PageReadings {
    public struct Key: Codable, Sendable, Equatable {
        public var id: String
        /// What the page should read as.
        public var answer: PageReading.Answer
        /// A name the counts are told apart by.
        public var kind: String?

        public init(id: String, answer: PageReading.Answer, kind: String? = nil) {
            self.id = id
            self.answer = answer
            self.kind = kind
        }

        public struct Unfit: Error, CustomStringConvertible, Equatable {
            public var description: String
        }

        /// A file's keys, one a line, exactly one for each of `ids`.
        public static func read(_ data: Data, for ids: [String]) throws -> [Key] {
            let keys = try data.split(separator: UInt8(ascii: "\n")).map { try JSONDecoder().decode(Key.self, from: Data($0)) }
            guard Set(ids).count == ids.count else { throw Unfit(description: "two pages have one id") }
            guard keys.map(\.id).sorted() == ids.sorted() else {
                throw Unfit(description: "the key has \(keys.count) lines for \(ids.count) pages, \(Set(keys.map(\.id)).intersection(ids).count) of them the same")
            }
            return keys
        }
    }

    public struct Answer: Codable, Sendable, Equatable {
        public var id: String
        /// Nil where the reading gave none, or none in time: a run stops there.
        public var answer: PageReading.Answer?
        public var seconds: Double

        public init(id: String, answer: PageReading.Answer?, seconds: Double) {
            self.id = id
            self.answer = answer
            self.seconds = seconds
        }
    }

    /// A line for the pages of each answer there is in the key, then the same for each kind.
    public static func counts(_ answers: [Answer], by keys: [Key]) -> [String] {
        let said = Dictionary(answers.map { ($0.id, $0) }) { first, _ in first }
        func line(_ name: String, _ keys: [Key]) -> String? {
            guard !keys.isEmpty else { return nil }
            func count(_ answer: PageReading.Answer?) -> Int { keys.count { said[$0.id].map { $0.answer == answer } ?? (answer == nil) } }
            return "\(name), \(keys.count) pages: \(count(.asked)) called asked, \(count(.different)) called different, \(count(.person)) left to the person, \(count(nil)) with no answer"
        }
        func lines(_ keys: [Key], _ named: (String) -> String) -> [String] {
            PageReading.Answer.allCases.compactMap { answer in line(named(answer.rawValue), keys.filter { $0.answer == answer }) }
        }
        return lines(keys) { "should be \($0)" } + Set(keys.compactMap(\.kind)).sorted().flatMap { kind in lines(keys.filter { $0.kind == kind }) { "  \(kind), should be \($0)" } }
    }
}
