import Bench
import Fields
import Foundation
import Local
import MockKit
import Outlined
import Testing
@testable import Orchestrator

/// Which item an ask settles on before its run starts (milestone 9, the question before the run):
/// each way it settles, what each costs, and when nothing does. Only its answers are asked about.
@MainActor
@Suite("The item an ask settles on")
struct SettledItemTests {
    typealias Fixed = SourcedPickTests.Fixed

    static let files = ScenarioRoomTests.files

    static func file(_ name: String) throws -> ScenarioFile { try #require(files.first { $0.site.host.hasPrefix(name) }) }

    /// The labels of a site's choices an item or a service answers, not its form's.
    static func open(_ spec: KitSpec) -> [String] {
        var bare = spec
        bare.items = []
        let form = Set(bare.choices.map(\.label))
        return spec.choices.map(\.label).filter { !form.contains($0) }
    }

    static func answers(_ item: KitItem, _ spec: KitSpec, _ open: [String]) -> [[String]?] {
        var alone = spec
        alone.items = [item]
        return open.map { label in alone.choices.first { $0.label == label }?.options }
    }

    static func read(_ file: ScenarioFile, _ decided: [DecidedFact], open: [String]? = nil, chooser: Fixed) async throws -> SettledItem {
        try await SettledItem.settled(ask: "An ask", decided: decided, open: open ?? Self.open(file.site), spec: file.site, calendar: file.calendar, pairer: ScriptedPairer(), chooser: chooser)
    }

    static func item(_ name: String, _ relation: DecidedFact.Relation = .equal, label: String = "Item") -> DecidedFact {
        DecidedFact(label, relation, [.text(name)], source: .ask)
    }

    /// Names no source, so it picks nothing.
    static func silent() -> Fixed { Fixed(SourcedPickTests.second(source: nil, of: 1)) }

    /// Three events: the first and third sell the same tickets, the second another.
    static let tickets = "riverside-tickets"

    @Test("Over the development sites: one item settles with no request; several whose own one service differs don't, as the item decides it")
    func withoutARequest() async throws {
        var only = 0, own = 0
        for file in Self.files {
            let open = Self.open(file.site), items = file.site.items
            guard !open.isEmpty else { continue }
            let chooser = Self.silent()
            if items.count == 1 {
                let read = try await Self.read(file, [], chooser: chooser)
                #expect(read == SettledItem(items: items, how: .only) && chooser.requests.isEmpty, "\(file.site.host)")
                only += 1
            } else if items.allSatisfy({ Self.answers($0, file.site, open).contains(nil) }) {
                let read = try await Self.read(file, [], chooser: chooser)
                #expect(read.items.isEmpty && read.how == nil && chooser.requests.count == 1, "\(file.site.host)")
                own += 1
            }
        }
        #expect(only > 10 && own > 3, "\(only) of one item, \(own) with a service of each item's own")
    }

    @Test("Items that all have the same answers settle with no request; one more with other answers, and they don't")
    func alike() async throws {
        var file = try Self.file(Self.tickets)
        let items = file.site.items, chooser = Self.silent()
        file.site.items = [items[0], items[2]]
        #expect(try await Self.read(file, [], chooser: chooser) == SettledItem(items: file.site.items, how: .alike) && chooser.requests.isEmpty)
        file.site.items = [items[0], items[1]]
        #expect(try await Self.read(file, [], chooser: chooser).items.isEmpty && chooser.requests.count == 1)
    }

    @Test("Code settles on the item the ask names, and the pick is asked nothing")
    func byCode() async throws {
        let file = try Self.file(Self.tickets), chooser = Self.silent()
        for item in file.site.items {
            let read = try await Self.read(file, [Self.item(item.name)], chooser: chooser)
            #expect(read.items == [item] && read.how == .code && read.requests > 0)
        }
        #expect(chooser.requests.isEmpty)
    }

    @Test("Items code leaves settle when their answers are the same, and only then")
    func narrowed() async throws {
        let file = try Self.file(Self.tickets), items = file.site.items, chooser = Self.silent()
        #expect(Self.answers(items[0], file.site, Self.open(file.site)) == Self.answers(items[2], file.site, Self.open(file.site)))
        let same = try await Self.read(file, [Self.item(items[1].name, .noneOf)], chooser: chooser)
        #expect(same.items == [items[0], items[2]] && same.how == .narrowed && chooser.requests.isEmpty)
        // The control: the two left sell different tickets, so it goes on to the pick, which names no source.
        let differ = try await Self.read(file, [Self.item(items[0].name, .noneOf)], chooser: chooser)
        #expect(differ.items.isEmpty && differ.how == nil && chooser.requests.count == 1)
    }

    @Test("With nothing decided the sourced pick settles it; a pick that names no source settles nothing, and its request still counts")
    func sourced() async throws {
        let file = try Self.file(Self.tickets)
        let picks = Fixed(SourcedPickTests.second(source: 0, of: 1))
        let read = try await Self.read(file, [], chooser: picks)
        #expect(read.items == [file.site.items[1]] && read.how == .sourced && read.requests == 1)
        #expect(picks.requests.map(\.options) == [file.site.items.map(\.name)])
        #expect(try await Self.read(file, [], chooser: Self.silent()) == SettledItem(requests: 1))
    }

    @Test("An ask that names two items settles on none and asks nothing; either of two is no such ask")
    func twoItems() async throws {
        let file = try Self.file(Self.tickets), items = file.site.items
        let chooser = Fixed(SourcedPickTests.second(source: 0, of: 1))
        let both = try await Self.read(file, [Self.item(items[0].name), Self.item(items[1].name, label: "Also")], chooser: chooser)
        #expect(both == SettledItem() && chooser.requests.isEmpty)
        let either = try await Self.read(file, [DecidedFact("Item", .oneOf, [.text(items[0].name), .text(items[2].name)], source: .ask)], chooser: chooser)
        #expect(either.items == [items[0], items[2]] && either.how == .narrowed)
        // Two that sell the same are still two: one answer couldn't be for both.
        #expect(try await Self.read(file, [Self.item(items[0].name), Self.item(items[2].name, label: "Also")], chooser: chooser) == SettledItem())
    }

    @Test("Where no item holds what was decided, nothing settles and the pick is asked nothing")
    func noneHolds() async throws {
        let file = try Self.file(Self.tickets), chooser = Fixed(SourcedPickTests.second(source: 0, of: 1))
        let none = try await Self.read(file, file.site.items.map { Self.item($0.name, .noneOf) }, chooser: chooser)
        #expect(none.items.isEmpty && none.how == nil && none.requests > 0 && chooser.requests.isEmpty)
    }

    @Test("What's open decides what counts as the same: with nothing open, any items are")
    func byWhatIsOpen() async throws {
        let file = try Self.file(Self.tickets), items = file.site.items
        #expect(!SettledItem.alike(items, open: Self.open(file.site), spec: file.site))
        #expect(!SettledItem.alike(items, open: ["No such choice"], spec: file.site))
        #expect(SettledItem.alike(items, open: [], spec: file.site))
    }
}
