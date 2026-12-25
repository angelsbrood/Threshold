@testable import Bench
import Foundation
import Testing

/// A development site's world served whole weeks later than its file says (milestone 9).
@Suite("A scenario moved by whole weeks")
struct ScenarioMovedTests {
    @Test("Every way a day is written moves by the same weeks, and what isn't a day stays", arguments: [
        ("2026-12-16", "2027-01-13"),
        ("2026-12-16T09:30:00Z", "2027-01-13T09:30:00Z"),
        ("Friday 12 March 2027", "Friday 9 April 2027"),
        ("Friday 15 January, a quarter more", "Friday 12 February, a quarter more"),
        ("Spring, 8 to 27 March", "Spring, 5 to 24 April"),
        ("Spring, 1 to 27 March", "Spring, 29 March to 24 April"),
        ("Thursday 24 December, or later", "Thursday 21 January, or later"),
        ("Friday 18 December 2026", "Friday 15 January 2027"),
        ("Gran's 95 on the 19th. Happy 95th Nell", "Gran's 95 on the 16th. Happy 95th Nell"),
        ("the 12 December's draw, not the 20 December 2026's", "the 9 January's draw, not the 17 January 2027's"),
        ("a map from the 19th century", "a map from the 19th century"),
        ("on the 2nd floor", "on the 2nd floor"),
        ("OM/P7/3/13, 1891 census, 2025 accounts, 31 February", "OM/P7/3/13, 1891 census, 2025 accounts, 31 February"),
        ("the January general meeting", "the January general meeting"),
        ("my Thursday close", "my Thursday close"),
    ])
    func days(_ before: String, _ after: String) {
        #expect(MovedDays(weeks: 4, today: "2026-12-16").moved(before) == after)
    }

    @Test("A month named with no day of it is counted, as the move leaves it", arguments: [
        ("the December water bill, or November's", 2), ("from May to September", 2), ("Spring, 8 to 27 March", 0), ("Friday 12 March 2027, not February", 1), ("Marchmont, 14 days", 0),
    ])
    func monthsAlone(_ text: String, _ count: Int) {
        #expect(MovedDays.monthsAlone(in: text) == count)
    }

    @Test("Every development scenario moved by four weeks still checks, moved back it's the same, and its months with no day stay", .timeLimit(.minutes(2)))
    func development() throws {
        let files = try ScenarioFolder.load(URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../Eval/scenarios").standardizedFileURL)
        let moved = try files.map { try $0.moved(weeks: 4) }
        #expect(!files.isEmpty && ScenarioFolder.problems(moved).isEmpty, "\(ScenarioFolder.problems(moved).prefix(5))")
        #expect(zip(files, moved).allSatisfy { $0.today != $1.today && $0.id == $1.id && $0.asks.map(\.id) == $1.asks.map(\.id) })
        // The days a file writes in words move as its dates do: what its pages say, and what a label listens for.
        func words(_ file: ScenarioFile) -> [String] { file.site.items.map(\.summary) + file.asks.flatMap(\.never) }
        let days = zip(files, moved).flatMap { file, later in zip(words(file), words(later)).map { (today: file.today, before: $0, after: $1) } }
        #expect(days.allSatisfy { MovedDays(weeks: 4, today: $0.today).moved($0.before) == $0.after } && days.contains { $0.before != $0.after && !$0.before.contains("-") })
        // A span that went over a month's end comes back with both its months, so spans are compared written out.
        func written(_ file: ScenarioFile) throws -> String {
            try String(decoding: EvalFolder.encoder.encode(file), as: UTF8.self)
                .replacing(/\b(\d{1,2}) (to|and|or|–) (\d{1,2}) ([A-Z][a-z]+)/) { "\($0.1) \($0.4) \($0.2) \($0.3) \($0.4)" }
        }
        #expect(try zip(files, moved).filter { try written($1.moved(weeks: -4)) != written($0) }.map(\.0.id) == [])
        let months = try files.map { try $0.monthsAlone() }
        #expect(try months == moved.map { try $0.monthsAlone() } && months.contains { $0 > 0 })
    }
}
