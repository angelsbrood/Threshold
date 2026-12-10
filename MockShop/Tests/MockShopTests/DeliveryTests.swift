import Foundation
import Testing
@testable import MockShop

/// The checkout's estimated delivery (milestone 6 grants): shown only when the shop is told a
/// date, so the checkout milestone 5 measured is the same page without one.
@Suite struct DeliveryTests {
    /// Friday 11 December 2026, noon in this Mac's time zone.
    static let friday = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 12))!

    @Test func wordsTheDateAsTheSummaryShowsIt() {
        #expect(Pages.delivery(Self.friday) == "Friday 11 December")
        #expect(Shop.deliveryWords(Self.friday) == "Friday 11 December")
    }

    @Test func theSummaryShowsTheDateOnlyWhenGivenOne() {
        let line = CartLine(product: "plain-white-t-shirt", name: "Plain white t-shirt", size: "M", quantity: 1, unitPriceCents: 1800)
        let plain = Pages.summary([line])
        #expect(!plain.contains("delivery"))
        #expect(Pages.summary([line], delivery: nil) == plain)
        let dated = Pages.summary([line], delivery: "Friday 11 December")
        #expect(dated.contains("<p id=\"delivery\" class=\"delivery\">Estimated delivery: <strong>Friday 11 December</strong></p>"))
        // Between the item and the total, and nothing else changed.
        #expect(dated.replacingOccurrences(of: "<p id=\"delivery\" class=\"delivery\">Estimated delivery: <strong>Friday 11 December</strong></p>", with: "") == plain)
    }

    @Test(arguments: [ShopVariant.standard, .dateOfBirth, .signIn, .socialLogin])
    func theCheckoutShowsItInEveryLayout(variant: ShopVariant) async throws {
        let without = try Bench(variant: variant)
        let with = try Bench(variant: variant, delivery: Self.friday)
        let pages = try await [without, with].asyncMap { bench in
            try await bench.storefront { client in
                let session = try await client.addWhiteTee()
                return String(buffer: try await client.get("/checkout", session: session).body)
            }
        }
        #expect(!pages[0].contains("Estimated delivery"))
        #expect(pages[1].contains("Estimated delivery: <strong>Friday 11 December</strong>"))
        #expect(pages[1].replacingOccurrences(of: "<p id=\"delivery\" class=\"delivery\">Estimated delivery: <strong>Friday 11 December</strong></p>", with: "") == pages[0])
    }

    @Test func theCartAndProductPagesDontShowIt() async throws {
        let bench = try Bench(delivery: Self.friday)
        let pages = try await bench.storefront { client in
            let session = try await client.addWhiteTee()
            return [try await client.get("/cart", session: session), try await client.get("/product/plain-white-t-shirt", session: session)]
                .map { String(buffer: $0.body) }
        }
        for page in pages { #expect(!page.contains("Estimated delivery")) }
    }
}

extension Array {
    fileprivate func asyncMap<T>(_ transform: (Element) async throws -> T) async rethrows -> [T] {
        var out: [T] = []
        for element in self { out.append(try await transform(element)) }
        return out
    }
}
