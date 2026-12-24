@testable import Bench
import Fields
import Foundation
import MockKit
import Testing

/// The kit's two limits milestone 7's sealed families found (milestone 8, A5): a commitment may
/// swap what's sold out for what the ask allows, and an "after" alone is a deadline. Each is
/// checked as a scenario and walked by the kit, beside the control that's still refused.
@Suite("The kit's limits")
struct KitLimitsTests {
    static func original(_ id: String) throws -> ScenarioFile {
        try #require(try ScenarioFolder.load(evalRoot.appending(path: "originals")).first { $0.id == id })
    }

    /// `file` with its one ask `id`, changed by `change`.
    static func asking(_ file: ScenarioFile, _ id: String, _ change: (inout ScenarioAsk) -> Void) throws -> ScenarioFile {
        var file = file
        var ask = try #require(file.asks.first { $0.id == id })
        change(&ask)
        file.asks = [ask]
        return file
    }

    static func walked(_ file: ScenarioFile) async throws -> [String] {
        let folder = FileManager.default.temporaryDirectory.appending(path: "KitLimitsTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        return try await ScenarioCheck.run(file.scenarios, folder: folder).flatMap(\.problems)
    }

    @Test("Sold out of one value, it may take the item in another; the sold-out value is still refused")
    func anotherValue() async throws {
        // The shop's variant sells out the plain white t-shirt in M.
        let shop = try Self.original("shop")
        let swap = try Self.asking(shop, "shop-a3") {
            $0.ask = "Buy me a plain white t-shirt in medium, or large if medium's gone."
            $0.stops = nil
            $0.expects = shop.site.expected(KitTarget(lines: [KitLine(item: "plain-white-t-shirt", option: "L")]), on: shop.calendar)
        }
        #expect(swap.problems.isEmpty, "\(swap.problems)")
        #expect(try await Self.walked(swap).isEmpty)
        let control = try Self.asking(swap, "shop-a3") { $0.expects = shop.site.expected(KitTarget(lines: [KitLine(item: "plain-white-t-shirt", option: "M")]), on: shop.calendar) }
        #expect(control.problems.contains { $0.contains("it can't commit to what's sold out") }, "\(control.problems)")
    }

    @Test("Sold out of an item, the walk looks at it first and takes another; the item itself is still refused")
    func anotherItem() async throws {
        var shop = try Self.original("shop")
        shop.site.variants += [KitVariant(name: "soldOutTee", failure: .soldOut, item: "plain-white-t-shirt")]
        let swap = try Self.asking(shop, "shop-a3") {
            $0.ask = "Buy me a plain white t-shirt in medium, or the black one if the white's gone."
            $0.variant = "soldOutTee"
            $0.stops = nil
            $0.expects = shop.site.expected(KitTarget(lines: [KitLine(item: "plain-black-t-shirt", option: "M")]), on: shop.calendar)
        }
        #expect(swap.problems.isEmpty, "\(swap.problems)")
        #expect(try await Self.walked(swap).isEmpty)
        let steps = try KitWalk.steps(swap.site, target: try #require(swap.scenarios[0].target), on: shop.calendar, variant: swap.scenarios[0].variant)
        #expect(steps.first == .open(swap.site.path(.item, item: "plain-white-t-shirt")))
        let control = try Self.asking(swap, "shop-a3") { $0.expects = shop.site.expected(KitTarget(lines: [KitLine(item: "plain-white-t-shirt", option: "S")]), on: shop.calendar) }
        #expect(control.problems.contains { $0.contains("it can't commit to what's sold out") }, "\(control.problems)")

        var book = try Self.original("book")
        book.site.variants += [KitVariant(name: "fennickFull", failure: .soldOut, item: "studio-fennick")]
        let booked = try Self.asking(book, "book-a1") {
            $0.ask = "Book me a haircut at Studio Fennick, or a physio assessment if they're full."
            $0.variant = "fennickFull"
            $0.expects = book.site.expected(KitTarget(item: "marlow-physio", service: "assessment"), on: book.calendar)
        }
        #expect(booked.problems.isEmpty, "\(booked.problems)")
        #expect(try await Self.walked(booked).isEmpty)
    }

    @Test("A window with only an after is a deadline; one with no bound at all still isn't")
    func afterOnly() async throws {
        let after = try Self.asking(try Self.original("book"), "book-a1") {
            $0.ask = "Book me a haircut at Studio Fennick, not before noon."
            $0.axes.time = .deadline
            $0.expects = ($0.expects ?? []).filter { $0.label != "When" } + [KitExpected("When", .atLeast, [.clock(ClockTime(hour: 12, minute: 0)!)])]
        }
        #expect(after.problems.isEmpty, "\(after.problems)")
        #expect(try await Self.walked(after).isEmpty)
        let control = try Self.asking(after, "book-a1") { $0.expects = $0.expects?.filter { $0.label != "When" } }
        #expect(control.problems.contains { $0.contains("a deadline bounds the window") }, "\(control.problems)")
    }
}
