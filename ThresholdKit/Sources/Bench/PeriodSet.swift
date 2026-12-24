import Fields
import Foundation
import Local

/// A period as it was written beside the ask it's from (milestone 9, D), labelled before the question is
/// scored: whether the person wants the whole of it, or some time in it.
public struct PeriodCase: Codable, Sendable, Equatable {
    public var id: String
    public var ask: String
    public var notes: [String]
    /// Its value in its type's form, written as within.
    public var fact: WrittenFact
    public var whole: Bool

    /// The set in `data`, and noon of the day it's read on in `calendar`'s zone: no id twice, and each
    /// period one a run would ask about, both its ends found in the words and no week or month by its name.
    public static func set(_ data: Data, calendar: Calendar) throws -> (today: Date, cases: [PeriodCase]) {
        struct File: Codable { var today: String; var cases: [PeriodCase] }
        let file = try JSONDecoder().decode(File.self, from: data)
        if Set(file.cases.map(\.id)).count != file.cases.count { throw Unusable(description: "an id is in the set twice") }
        let day = file.today.split(separator: "-").compactMap { Int($0) }
        guard day.count == 3, let today = calendar.date(from: DateComponents(year: day[0], month: day[1], day: day[2], hour: 12)) else { throw Unusable(description: "\(file.today) isn't a day") }
        for one in file.cases {
            guard one.fact.type == .window, one.fact.relation == .within, one.kept(today: today, calendar: calendar).count == 1 else {
                throw Unusable(description: "\(one.id): code doesn't find it in the words as a period")
            }
        }
        return (today, file.cases)
    }

    /// The period as grounding keeps it.
    public func kept(today: Date, calendar: Calendar) -> [Grounding.Kept] {
        Grounding.ground([fact], ask: ask, notes: notes, today: today, calendar: calendar).kept
    }

    public struct Unusable: Error, CustomStringConvertible { public var description: String }
}

/// One reading of it, in a pass's results.
public struct PeriodLine: Codable, Sendable, Equatable {
    public var id: String
    public var whole: Bool
    public var score: Double?
    public var seconds = 0.0
    public var error: String?

    public init(_ one: PeriodCase) { (id, whole) = (one.id, one.whole) }
}

public enum PeriodReport {
    public static func lines(_ all: [PeriodLine], line: Double) -> [String] {
        let done = all.filter { $0.score != nil }, whole = done.filter(\.whole), any = done.filter { !$0.whole }
        func over(_ of: [PeriodLine], _ at: Double) -> Int { of.count { $0.score! > at } }
        var out = ["periods: \(all.count), errors \(all.count { $0.error != nil })",
                   "wanted whole, and split: \(over(whole, line)) of \(whole.count)",
                   "any time in it, and split all the same: \(over(any, line)) of \(any.count)", "", "by line:"]
        out += stride(from: 0.1, through: 0.95, by: 0.05).map { String(format: "  %.2f  whole %d of %d, any time %d of %d", $0, over(whole, $0), whole.count, over(any, $0), any.count) }
        let wrong = done.filter { ($0.score! > line) != $0.whole }.sorted { $0.id < $1.id }
        return out + ["", "on the wrong side: \(wrong.count)"] + wrong.map { String(format: "  %@: %@, %.3f", $0.id, $0.whole ? "whole" : "any time", $0.score!) }
    }
}
