import Foundation
import Local
import MockKit
@testable import Orchestrator
import Outlined
import Testing

/// What the site's records tell of an address, for an agent that's held to what was picked (`PickedEntries`; milestone 9; the planner, 2026-12-27).
@MainActor
struct PickedAskedTests {
    typealias Items = ItemPicksTests
    typealias Thing = PickedEntries.Thing

    static func things(_ decided: [DecidedFact], _ addresses: [String], spec: KitSpec = Items.shop.file.site) -> [Thing?] {
        let calendar = Items.shop.file.calendar
        var deciders = OutlineHandlers.Deciders(pick: { _ in nil })
        deciders.knows(spec, calendar, check: OfferedCheck(decided: decided, pairer: ScriptedPairer(), spec: spec, calendar: calendar))
        return addresses.map { address in
            let thing = deciders.thing?(address) ?? nil
            #expect(deciders.names?(String(address.prefix { $0 != "?" })) == (thing != nil), "\(address)")
            return thing
        }
    }

    @Test("On a site whose record has one thing, not a line for each, none is to be opened besides the one picked")
    func one() {
        let site = HandOverTests.invoices, addresses = ["copperlane-books", "wickersby-dental"].map { site.path(.item, item: $0) }
        #expect(Self.things([Items.item("Copperlane Books", label: "Client")], addresses, spec: site) == [Thing(id: "copperlane-books", isWhole: true), Thing(id: "wickersby-dental", isWhole: true)])
    }

    @Test("In an order of several lines each item a decided fact names alone is one to be opened, whichever was picked before it; a fact that fits several names none, and anything else is told by its id")
    func basket() {
        let spec = Items.shop.file.site
        func address(_ id: String) -> String { spec.path(.item, item: id) }
        let addresses = ["grey-hoodie", "wool-socks", "plain-white-t-shirt"].map(address)
        #expect(Self.things([Items.item("Grey hoodie"), Items.item("Wool socks", label: "Also")], addresses) == [Thing(id: "grey-hoodie", isWhole: true, isAsked: true), Thing(id: "wool-socks", isWhole: true, isAsked: true), Thing(id: "plain-white-t-shirt", isWhole: true)])
        let either = DecidedFact("Item", .oneOf, [.text("Grey hoodie"), .text("Wool socks")], source: .ask)
        #expect(Self.things([either], addresses).compactMap(\.self).allSatisfy { !$0.isAsked })
        // Two of one name: a fact that fits both is about neither alone.
        var alike = Items.shop.file.site
        for place in alike.items.indices where alike.items[place].id == "wool-socks" { alike.items[place].name = "Grey hoodie" }
        #expect(Self.things([Items.item("Grey hoodie")], addresses, spec: alike).compactMap(\.self).count { $0.isAsked } == 0)
        #expect(Self.things([], [address("grey-hoodie") + "?from=search", "/help", "/"]) == [Thing(id: "grey-hoodie", isWhole: true), nil, nil])
    }
}
