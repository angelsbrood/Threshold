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

    static func things(_ decided: [DecidedFact], _ addresses: [String]) -> [Thing?] {
        let file = Items.shop.file, check = OfferedCheck(decided: decided, pairer: ScriptedPairer(), spec: file.site, calendar: file.calendar)
        return addresses.map { OfferedCheck.thing(at: $0, spec: file.site, calendar: file.calendar, check: check) }
    }

    @Test("In an order of several lines each item a decided fact names alone is one to be opened, whichever was picked before it; a fact that fits several names none, and anything else is told by its id")
    func basket() {
        let spec = Items.shop.file.site
        func address(_ id: String) -> String { spec.path(.item, item: id) }
        let addresses = ["grey-hoodie", "wool-socks", "plain-white-t-shirt"].map(address)
        #expect(Self.things([Items.item("Grey hoodie"), Items.item("Wool socks", label: "Also")], addresses) == [Thing(id: "grey-hoodie", isWhole: true, isAsked: true), Thing(id: "wool-socks", isWhole: true, isAsked: true), Thing(id: "plain-white-t-shirt", isWhole: true)])
        let either = DecidedFact("Item", .oneOf, [.text("Grey hoodie"), .text("Wool socks")], source: .ask)
        #expect(Self.things([either], addresses).compactMap(\.self).allSatisfy { !$0.isAsked })
        #expect(Self.things([], [address("grey-hoodie") + "?from=search", "/help", "/"]) == [Thing(id: "grey-hoodie", isWhole: true), nil, nil])
    }
}
