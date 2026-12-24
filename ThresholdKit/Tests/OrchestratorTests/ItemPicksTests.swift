import Bench
import Fields
import Foundation
import Local
import MockKit
import Outlined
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
        #expect(read.settled == .code && read.item == place && read.fromAsk == nil && read.verdict == "one" && read.left == 1 && read.recorded && read.namePaired)
        #expect(chooser.requests.isEmpty)
    }

    @Test("With nothing decided the sourced pick reads every item by its name; with no source the person is asked")
    func byThePick() async throws {
        let scenario = try Self.named(), names = scenario.file.site.items.map(\.name)
        let chooser = Fixed(SourcedPickTests.second(source: 0, of: 1))
        let read = try await Self.read(scenario, [], chooser)
        #expect(read.settled == .sourced && read.item == 1 && read.fromAsk == true && read.verdict == "unchecked" && read.left == names.count && !read.namePaired)
        #expect(chooser.requests.first?.options == names && chooser.requests.first?.ask == scenario.ask.ask)
        let none = try await Self.read(scenario, [])
        #expect(none.settled == .person && none.item == nil && none.fromAsk == nil && none.requests == 1)
    }

    // MARK: A basket's items (the planner's four cases, 2026-12-22)

    /// The shop, whose record holds an item as a line, and its ask for two.
    static let shop = try! ScenarioFolder.load(ScenarioRoomTests.eval.appending(path: "originals")).flatMap(\.scenarios).first { $0.id == "shop-a6" }!

    static func item(_ name: String, label: String = "Item") -> DecidedFact { DecidedFact(label, .equal, [.text(name)], source: .ask) }
    static func most(_ label: String, _ minor: Int) -> DecidedFact { DecidedFact(label, .atMost, [.money(Money(minorUnits: minor, currency: "USD"))], source: .ask) }

    /// The check alone on the shop's items, or on those named.
    static func check(_ decided: [DecidedFact], among ids: [String]? = nil, pairer: any Pairer = ScriptedPairer()) async throws -> (verdict: OutlineHandlers.Offered, ids: [String]) {
        var spec = shop.file.site
        if let ids { spec.items.removeAll { !ids.contains($0.id) } }
        let choice = ItemPicks.choice(spec)
        return (try await OfferedCheck(decided: decided, pairer: pairer, spec: shop.file.site, calendar: shop.file.calendar).check(choice), spec.items.map(\.id))
    }

    @Test("The item the ask names is proven; one of a near name or the same price isn't, and a name no item has proves none")
    func basketNamed() async throws {
        let (named, ids) = try await Self.check([Self.item("plain white t-shirt")])
        #expect(named == .one(try #require(ids.firstIndex(of: "plain-white-t-shirt"))))
        // Controls: a near name ("White graphic"), the same price in black, each alone as a lone link is.
        for other in ["white-graphic-t-shirt", "plain-black-t-shirt"] {
            #expect(try await Self.check([Self.item("Plain white t-shirt")], among: [other]).verdict == .narrowed([0]), "\(other)")
        }
        #expect(try await Self.check([Self.item("White t-shirt")]).verdict == .narrowed(Array(ids.indices)))
    }

    @Test("Two items that both hold aren't proven: they go on to the pick, and a price alone never says which item")
    func basketSeveral() async throws {
        let same = DecidedFact("Price each", .equal, [.money(Money(minorUnits: 1800, currency: "USD"))], source: .ask)
        let (verdict, ids) = try await Self.check([same])
        #expect(verdict == .several(["plain-white-t-shirt", "plain-black-t-shirt"].compactMap(ids.firstIndex)))
        // One item left under the ceiling: the others are ruled out, and the pick still decides.
        let socks = try #require(ids.firstIndex(of: "wool-socks"))
        #expect(try await Self.check([Self.most("Price each", 1500)]).verdict == .narrowed([socks], fits: [socks]))
    }

    @Test("An ask for two lines: code marks neither item as the whole answer, whether both facts pair with the item or one does")
    func basketTwoLines() async throws {
        let expected = (Self.shop.ask.expects ?? []).compactMap(\.decided)
        #expect(Self.shop.rightItems.count == 2 && expected.count == 6)
        for decided in [expected, [Self.item("Grey hoodie"), Self.item("Wool socks", label: "Also")]] {
            let (verdict, ids) = try await Self.check(decided)
            guard case .narrowed(let open, _) = verdict else { Issue.record("\(verdict)"); return }
            #expect(Set(open).isSuperset(of: Self.shop.rightItems))
            for lone in ["grey-hoodie", "wool-socks"] { #expect(try await Self.check(decided, among: [lone]).verdict != .one(0), "\(lone) of \(ids.count)") }
        }
        #expect(try await Self.check([Self.item("Grey hoodie")]).verdict == .one(4), "the control: one line, one item")
    }

    /// Pairs a fact by its label, and "Budget" by the weights given for the held labels it's shown,
    /// shared out among them as a scored choice's are: with the total out of view, the price has it all.
    struct Weighs: Pairer {
        let name = "weighs"
        let weights: [String: Double]
        func pair(_ decided: [DecidedFact], held: [Fact]) async throws -> [[Double]] {
            decided.map { fact in
                let shown = held.map { fact.label == "Budget" ? weights[$0.label] ?? 0 : fact.label == $0.label ? 1 : 0 }
                let sum = shown.reduce(0, +)
                return sum > 0 ? shown.map { $0 / sum } + [0] : shown + [1]
            }
        }
        func same(_ pairs: [(decided: DecidedFact, held: Fact)]) async throws -> [Double] { pairs.map { _ in 0 } }
    }

    @Test("A ceiling on the total is never read against one item's price, nor one that can't say which it means; one on the price is")
    func basketTotal() async throws {
        // A $20 budget and the $52 hoodie the ask names: the total's is the rule's at the signal.
        let decided = [Self.item("Grey hoodie"), Self.most("Budget", 2000)]
        #expect(try await Self.check(decided, pairer: Weighs(weights: ["Total": 0.9, "Price each": 0.1])).verdict == .one(4))
        #expect(try await Self.check(decided, pairer: Weighs(weights: ["Total": 0.5, "Price each": 0.5])).verdict == .one(4))
        // Alone, neither proves nor rules out anything.
        #expect(try await Self.check([Self.most("Budget", 2000)], pairer: Weighs(weights: ["Total": 0.9, "Price each": 0.1])).verdict == .unchecked)
        #expect(try await Self.check([Self.most("Budget", 2000)], pairer: Weighs(weights: ["Total": 0.5, "Price each": 0.5])).verdict == .unchecked)
        // Control: a ceiling on each item's price rules the hoodie out.
        let (verdict, _) = try await Self.check(decided, pairer: Weighs(weights: ["Total": 0.1, "Price each": 0.9]))
        guard case .narrowed(let open, _) = verdict else { Issue.record("\(verdict)"); return }
        #expect(!open.contains(4) && !open.isEmpty)
    }
}
