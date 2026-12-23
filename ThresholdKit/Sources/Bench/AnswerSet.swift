import Fields
import Foundation
import Local

/// An ask and a page, labelled for whether the page answers it (milestone 9, B4): what a run's
/// check reads (`AnswerQuestion`), with nothing from a person's notes. The labels are fixed before
/// the question is scored.
public struct AnswerCase: Codable, Sendable, Equatable {
    /// The page as the site's records state it: its name, and each fact in words.
    public struct Page: Codable, Sendable, Equatable {
        public struct Stated: Codable, Sendable, Equatable {
            public var label: String
            public var value: String
        }
        public var name: String
        public var facts: [Stated]
    }

    public var id: String
    public var ask: String
    /// "Name: line", as the site book describes it.
    public var site: String?
    /// The names of all the site's pages, this one among them, as the site lists them.
    public var pages: [String]?
    public var page: Page
    public var reading: AnswerReading.Page
    /// Counted on a line of its own, under this name; nil counts it under its label.
    public var group: String?

    public var question: AnswerQuestion {
        AnswerQuestion(ask: ask, site: site, page: Answer(host: "", subject: page.name, facts: page.facts.map { Fact($0.label, .text($0.value), origin: .site) }), pages: pages ?? [])
    }

    /// The set in `data`: a list of cases, or a file whose `cases` is one; no id in it twice, and no
    /// ask on the same page twice.
    public static func set(_ data: Data) throws -> [AnswerCase] {
        struct File: Codable { var cases: [AnswerCase] }
        let decoder = JSONDecoder()
        let cases = try (try? decoder.decode(File.self, from: data).cases) ?? decoder.decode([AnswerCase].self, from: data)
        for (what, texts) in [("id", cases.map(\.id)), ("case", cases.map(\.question.text))] where Set(texts).count != texts.count {
            throw Unusable(description: "a\(what == "id" ? "n" : "") \(what) is in the set twice")
        }
        for one in cases {
            guard let pages = one.pages else { continue }
            guard pages.count(where: { $0 == one.page.name }) == 1, Set(pages).count == pages.count else {
                throw Unusable(description: "\(one.id): its site's pages must each be named once, its own among them")
            }
        }
        return cases
    }

    public struct Unusable: Error, CustomStringConvertible { public var description: String }
}

/// One case's reading beside its label, in a pass's results: its id and scores, never its words.
public struct AnswerLine: Codable, Sendable, Equatable {
    public var id: String
    public var label: AnswerReading.Page
    public var group: String?
    public var reading: AnswerReading?
    public var seconds = 0.0
    public var error: String?

    public init(_ answer: AnswerCase, reading: AnswerReading? = nil) {
        id = answer.id
        label = answer.reading
        group = answer.group
        self.reading = reading
    }

    /// Whether a run would end on it as answered.
    var goesOn: Bool { reading?.page == .answers }
    var wrong: Bool { reading == nil || goesOn != (label == .answers) }
}

/// The question's counts: the pages that answer go on, and the others stop.
public enum AnswerReport {
    public static func lines(_ all: [AnswerLine]) -> [String] {
        let right = all.filter { $0.label == .answers }, others = all.filter { $0.label != .answers }
        var out = ["cases: \(all.count), errors \(all.count { $0.error != nil })", "",
                   "pages that answer, going on: \(right.count(where: \.goesOn)) of \(right.count)",
                   "other pages, going on: \(others.count(where: \.goesOn)) of \(others.count)"]
        let groups = all.reduce(into: [String]()) { if let group = $1.group, !$0.contains(group) { $0.append(group) } }
        for group in groups {
            let these = all.filter { $0.group == group }
            out.append("  \(group): \(these.count(where: \.goesOn)) of \(these.count) go on")
        }
        out.append("  stopped for the right reason: \(others.count { !$0.goesOn && $0.reading?.page == $0.label }) of \(others.count { $0.reading != nil && !$0.goesOn })")
        let wrong = all.filter(\.wrong)
        out += ["", "Every case read wrongly, and every one that failed: \(wrong.count)"] + wrong.map { "  " + row($0) }
        let near = all.filter { !$0.wrong }.sorted { margin($0) < margin($1) }.prefix(10)
        return out + ["", "The right ones closest to the line:"] + near.map { "  " + row($0) }
    }

    static func margin(_ line: AnswerLine) -> Double { line.reading.map { abs($0.answers - AnswerSpec.line) } ?? 1 }

    static func row(_ line: AnswerLine) -> String {
        let id = line.id.padding(toLength: max(52, line.id.count), withPad: " ", startingAt: 0)
        guard let reading = line.reading else { return "\(id) \(line.label.rawValue): \(line.error ?? "not read")" }
        return "\(id) \(line.label.rawValue): " + String(format: "answers %.2f, another %.2f, silent %.2f", reading.answers, reading.another, reading.silent)
    }
}
