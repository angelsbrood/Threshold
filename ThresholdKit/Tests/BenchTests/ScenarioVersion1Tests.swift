import Foundation
import MockKit
import Testing
@testable import Bench

/// The converter on a version 1 cinema (milestone 9): a showing becomes facts any item can state,
/// and its line expects each. Milestone 8's own families are read this way as they're loaded.
struct ScenarioVersion1Tests {
    static func file(_ showing: String = #""site":"Tarn Hill","startsAt":"19:15","format":"2D","genre":"Drama","advisories":["very-loud"]"#) -> Data {
        Data("""
            {"version":1,"id":"tarn-films","today":"2026-12-09","asks":[{"id":"tarn-films-a1","expects":{"lines":[{"item":"slow-tide","option":"Adult","quantity":2}]}}],
             "site":{"host":"tarn.threshold.test","name":"Tarn Films","tagline":"Two screens","kind":"order","currency":"USD","fields":["name"],"variants":[],
                     "items":[{"id":"slow-tide","name":"Slow Tide","summary":"A drama.","priceMinor":900,"maxQuantity":6,"option":{"label":"Ticket","values":["Adult"]},
                               "showing":{\(showing)}}]}}
            """.utf8)
    }

    struct Read: Decodable {
        struct Ask: Decodable { var expects: [KitExpected] }
        var site: KitSpec
        var asks: [Ask]
    }

    @Test("A showing is its film, start, cinema, format and genre as facts, with its advisories typed; the site says it lists them, and the ask's line is found on its day")
    func aShowingAsFacts() throws {
        let read = try JSONDecoder().decode(Read.self, from: ScenarioVersion1.converted(Self.file()))
        #expect(read.site.problems.isEmpty, "\(read.site.problems)")
        let item = try #require(read.site.items.first)
        #expect(read.site.listsAdvisories && item.advisories == [.veryLoud] && item.group == "Tarn Hill" && read.site.pickedCount(item) == 6)
        #expect(item.facts?.map(\.label) == ["Cinema", "Starts", "Format", "Genre"] && item.fact("starts")?.value == .calendar(day: 0, time: "19:15"))
        let day = KitCalendar(today: Date(timeIntervalSince1970: 1_796_817_600), timeZone: TimeZone(identifier: "UTC")!)
        #expect(try read.site.target(read.asks[0].expects, on: day).lines == [KitLine(item: "slow-tide", option: "Adult", quantity: 2)])
        // On another day the same line isn't tonight's.
        let later = KitCalendar(today: Date(timeIntervalSince1970: 1_796_817_600 + 86_400), timeZone: TimeZone(identifier: "UTC")!)
        #expect(throws: (any Error).self) { try read.site.target(read.asks[0].expects, on: later) }
    }

    @Test("An answer two items state is the one version 1 named, whichever is listed first")
    func aNamedAnswer() throws {
        for order in [["monthly", "annual"], ["annual", "monthly"]] {
            let items = order.map { #"{"id":"\#($0)","name":"\#($0) pass","summary":"A pass.","facts":[{"key":"joining","label":"Joining fee","value":"None"}]}"# }
            let read = try JSONDecoder().decode(Read.self, from: ScenarioVersion1.converted(Data("""
                {"version":1,"id":"tarn-gym","today":"2026-12-09","asks":[{"id":"tarn-gym-a1","expects":{"item":"monthly","fact":"joining"}}],
                 "site":{"host":"tarn-gym.threshold.test","name":"Tarn Gym","tagline":"A gym","kind":"answer","currency":"USD","fields":[],"variants":[],"items":[\(items.joined(separator: ","))]}}
                """.utf8)))
            #expect(read.asks[0].expects.map(\.item) == ["monthly"])
            #expect(try read.site.target(read.asks[0].expects, on: .epoch).item == "monthly")
        }
    }

    @Test("A showing with a key version 1 hadn't, or without its time, is refused")
    func refused() {
        for broken in [#""site":"Tarn Hill","startsAt":"19:15","format":"2D","genre":"Drama","rating":"12""#, #""site":"Tarn Hill","format":"2D","genre":"Drama""#] {
            #expect(throws: ScenarioVersion1.Refusal.self) { try ScenarioVersion1.converted(Self.file(broken)) }
        }
    }
}
