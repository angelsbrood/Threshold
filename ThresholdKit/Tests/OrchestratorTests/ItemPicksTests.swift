import Bench
import Fields
import Foundation
import Local
import MockKit
import Testing
@testable import Orchestrator

/// The item-links measurement's own code (milestone 9): what it reads as right, and that it puts
/// a site's items through the check and then the sourced pick, as an outlined page's choices go.
@MainActor
@Suite("A listing's items as one choice")
struct ItemPicksTests {
    typealias Fixed = SourcedPickTests.Fixed

    /// The development asks the measurement reads, and one whose expected fact names its item.
    static let asks = ScenarioRoomTests.files.flatMap(\.scenarios).filter(\.choosesAnItem)

    static func named() throws -> Scenario {
        try #require(asks.first { $0.namesItsItem && $0.rightItems.count == 1 && $0.file.site.items.count >= 3
            && $0.file.site.commitment.contains { $0.from == "item.name" && $0.held == .party } })
    }

    static func read(_ scenario: Scenario, _ decided: [DecidedFact], _ chooser: any OptionChooser = Fixed(SourcedPickTests.second(source: nil, of: 1))) async throws -> ItemPicks.Read {
        try await ItemPicks.read(ask: scenario.ask.ask, decided: decided, spec: scenario.file.site, calendar: scenario.file.calendar, pairer: ScriptedPairer(), chooser: chooser)
    }

    @Test("An ask's right items are those whose record holds what it expects; the walk's own item is always one")
    func rightItems() throws {
        #expect(Self.asks.count > 100)
        for scenario in Self.asks {
            let right = scenario.rightItems, target = try #require(scenario.target), items = scenario.file.site.items
            #expect(!right.isEmpty, "\(scenario.id)")
            for id in [target.item].compactMap(\.self) + (target.lines ?? []).map(\.item) {
                #expect(right.contains { items[$0].id == id }, "\(scenario.id)")
            }
        }
        // Where a fact names the item, an item of another name isn't right.
        for scenario in Self.asks where scenario.namesItsItem && (scenario.target?.lines?.count ?? 0) < 2 {
            #expect(Set(scenario.rightItems.map { scenario.file.site.items[$0].name }).count == 1, "\(scenario.id)")
        }
    }

    @Test("Code proves the one item the decided fact names, and asks the pick nothing")
    func byCode() async throws {
        let scenario = try Self.named(), site = scenario.file.site
        let label = try #require(site.commitment.first { $0.from == "item.name" && $0.held == .party }?.label)
        let place = try #require(scenario.rightItems.first)
        let chooser = Fixed(SourcedPickTests.second(source: 0, of: 1))
        let read = try await Self.read(scenario, [DecidedFact(label, .equal, [.party(site.items[place].name)], source: .ask)], chooser)
        #expect(read.settled == .code && read.item == place && read.fromAsk == nil && read.verdict == "one" && read.left == 1 && read.recorded)
        #expect(chooser.requests.isEmpty)
    }

    @Test("With nothing decided the sourced pick reads every item by its name; with no source the person is asked")
    func byThePick() async throws {
        let scenario = try Self.named(), names = scenario.file.site.items.map(\.name)
        let chooser = Fixed(SourcedPickTests.second(source: 0, of: 1))
        let read = try await Self.read(scenario, [], chooser)
        #expect(read.settled == .sourced && read.item == 1 && read.fromAsk == true && read.verdict == "unchecked" && read.left == names.count)
        #expect(chooser.requests.first?.options == names && chooser.requests.first?.ask == scenario.ask.ask)
        let none = try await Self.read(scenario, [])
        #expect(none.settled == .person && none.item == nil && none.fromAsk == nil && none.requests == 1)
    }
}
