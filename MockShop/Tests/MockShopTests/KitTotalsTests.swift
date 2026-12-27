import Facts
import Foundation
import MockEndpoint
@testable import MockKit
import Testing

/// An option with a price that counts in the site's total (milestone 9; the planner, 2026-12-27): on the page, in the site's record of the
/// order, and changing with its box.
struct KitTotalsTests {
    static let cover = KitSet("Damage cover", beside: "£9", adds: [900]), delivery = KitSet("Delivery", choices: ["Courier, £14.50", "Post, free"], adds: [1450, 0]), news = KitSet("News by email")
    /// Tents to hire: a ground sheet asked about on the way, and three things set on the last page.
    static func tents(_ set: [KitSet]? = [cover, delivery, news], sheet: [Int]? = [500]) -> KitSpec {
        KitSpec(host: "guyrope.threshold.test", name: "Guyrope", tagline: "Tents to hire", description: "Tents to hire, for a weekend.", currency: "GBP",
                items: [KitItem(id: "two", name: "Tent for two", summary: "Light.", priceMinor: 4000), KitItem(id: "six", name: "Tent for six", summary: "Tall.", priceMinor: 6000)],
                pages: [.listing(KitListing(style: .cards)), .detail(KitDetail()),
                        .questions([KitQuestion(id: "sheet", label: "Ground sheet, £5", style: .tick, starts: "yes", adds: sheet), KitQuestion(id: "nights", label: "Nights", style: .count)]),
                        .review(KitReview(title: "Check it", button: "Hire it", set: set)), .confirmation(title: "Hired")],
                commitment: [KitFactSpec("Tent", from: "item.name", origin: .chosen), KitFactSpec(nil, from: "answers", origin: .entered), KitFactSpec("To pay", from: "item.price", origin: .site)], fields: ["email"])
    }
    static func pounds(_ minor: Int) -> Fact.Value { .money(Money(minorUnits: minor, currency: "GBP")) }
    static let target = KitTarget(item: "two", answers: ["sheet": "yes", "nights": "2"])

    /// `spec` served, and a browser on its last page.
    static func last(_ spec: KitSpec, variant: String? = nil, sheet: Bool = true) async throws -> (site: KitSite, browser: KitBrowser) {
        let (site, browser) = try KitLiveTests.open(spec, variant: variant)
        try await browser.open("/form/two")
        if !sheet { try await browser.click("q-sheet") }
        try browser.type("2", into: "q-nights")
        #expect(try await browser.click("continue").path == "/review")
        return (site, browser)
    }

    @Test("What's set with a price is in the total the last page says and the site signals; what's taken out leaves it, on the page, in a commitment signalled anew, and in what's committed to")
    func counts() async throws {
        #expect(Self.tents().problems.isEmpty, "\(Self.tents().problems)")
        let (site, browser) = try await Self.last(Self.tents())
        #expect(browser.page?.text("whole") == "£68.50" && site.loggedSignals.map { $0.facts.value("To pay") } == [Self.pounds(6850)])
        #expect(try await browser.click("extra-1").text("whole") == "£59.50")
        // Nothing of the person's goes with it, and what adds nothing signals nothing.
        try browser.type("wren@example.test", into: "email")
        #expect(try await browser.click("extra-3").text("whole") == "£59.50")
        #expect(KitLiveTests.sent(browser.exchanges).suffix(2) == ["POST /total extra-2,extra-3", "POST /total extra-2"])
        #expect(site.loggedSignals.map { $0.facts.value("To pay") } == [Self.pounds(6850), Self.pounds(5950)])
        try await browser.click("confirm")
        let made = try #require(site.confirmations.last)
        #expect(made.facts.value("To pay") == Self.pounds(5950) && made.set?.map(\.label) == ["Delivery"])
    }

    @Test("A price asked for on the way counts from there; the last page served again is as the site sets it")
    func onTheWay() async throws {
        let (site, browser) = try await Self.last(Self.tents(), sheet: false)
        #expect(browser.page?.text("whole") == "£63.50")
        #expect(try await browser.click("extra-1").text("whole") == "£54.50")
        #expect(try await browser.open("/review").text("whole") == "£63.50" && site.loggedSignals.last?.facts.value("To pay") == Self.pounds(6350))
        // The one the order holds is what its form sent, whatever the page told the site before.
        let alone = try await Self.last(Self.tents(nil))
        #expect(alone.browser.page?.html.contains("£45.00") == true && alone.browser.page?.element("whole") == nil && alone.browser.page?.html.contains("data-totals") == false)
    }

    @Test("A site where nothing says that it adds is served as it was: no total of its own, no script, and nothing at that address")
    func nothingAdds() async throws {
        var plain = Self.tents([KitSet("Damage cover", beside: "£9")], sheet: nil)
        #expect(plain.problems.isEmpty && plain.whole == nil)
        let (site, browser) = try await Self.last(plain), page = try #require(browser.page)
        #expect(!page.html.contains("<script") && !page.html.contains("data-totals") && page.element("whole") == nil && page.html.contains("£40.00"))
        try await browser.click("extra-1")
        #expect(site.loggedSignals.count == 1 && !KitLiveTests.sent(browser.exchanges).contains { $0.contains("/total") })
        // A variant's own counts there alone.
        plain.variants = [KitVariant(name: "dear", set: [Self.cover])]
        #expect(plain.problems.isEmpty, "\(plain.problems)")
        let dear = try await Self.last(plain, variant: "dear"), standard = try await Self.last(plain)
        #expect(dear.browser.page?.text("whole") == "£49.00" && standard.browser.page?.html == page.html)
    }

    @Test("It counts in a basket's total and in a service's price too, and where a script sends the order; no line's own price changes")
    func otherTotals() async throws {
        var order = KitSpecs.order, booking = KitSpecs.booking, tents = Self.tents()
        func adding(_ spec: inout KitSpec) {
            spec.pages = spec.pages.map { page in
                guard case .review(var review) = page else { return page }
                review.set = [KitSet("Gift wrap, $3", adds: [300])]
                return .review(review)
            }
        }
        for (spec, label) in [(KitSpecs.order, "Total"), (KitSpecs.booking, "Total")] {
            var its = spec
            adding(&its)
            #expect(its.problems.isEmpty, "\(its.problems)")
            let plain = try await KitSpecs.check(spec, expect: nil), priced = try await KitSpecs.check(its, expect: nil)
            guard case .money(let before)? = plain.confirmed?.facts.value(label), case .money(let after)? = priced.confirmed?.facts.value(label) else { Issue.record("no total"); continue }
            #expect(after.minorUnits == before.minorUnits + 300 && priced.problems.isEmpty, "\(priced.problems)")
            #expect(priced.confirmed?.facts.filter { $0.label != label } == plain.confirmed?.facts.filter { $0.label != label })
        }
        adding(&order)
        adding(&booking)
        #expect(order.whole?.from == "lines.total" && booking.whole?.from == "service.price")
        tents.variants = [KitVariant(name: "script", sends: .script)]
        let sent = try await Self.last(tents, variant: "script")
        #expect(try await sent.browser.click("extra-1").text("whole") == "£59.50")
        try sent.browser.type("wren@example.test", into: "email")
        try await sent.browser.click("confirm")
        #expect(sent.site.confirmations.last?.facts.value("To pay") == Self.pounds(5950))
    }

    @Test("The total isn't expected, since it's what's made of each thing; a price its words don't say, one short, words in a box, and a record with no total or two are refused")
    func inAFile() throws {
        let tents = Self.tents()
        #expect(try JSONDecoder().decode(KitSpec.self, from: JSONEncoder().encode(tents)) == tents)
        #expect(!tents.expected(Self.target, on: KitSpecs.calendar).contains { $0.label == "To pay" } && Self.tents([Self.news], sheet: nil).expected(Self.target, on: KitSpecs.calendar).contains { $0.label == "To pay" })
        #expect(tents.problems([KitExpected("Tent", .option("Tent for two")), KitExpected("To pay", Self.pounds(4000))], on: KitSpecs.calendar).contains { $0.contains("so it isn't expected") })
        for (set, says) in [(KitSet("Cover", beside: "£9", adds: [800]), "don't say so"), (KitSet("Delivery", choices: ["Courier, £14", "Post"], adds: [1400]), "once for each"), (KitSet("Cover, £9", adds: [0]), "adds something"),
                            (KitSet("Referred by £9", holds: "Dr Quill", adds: [900]), "words in a box")] {
            #expect(Self.tents([set]).problems.contains { $0.contains(says) }, "\(set.label): \(Self.tents([set]).problems)")
        }
        var none = tents, two = tents
        none.commitment.removeLast()
        two.commitment.append(KitFactSpec("Price", from: "item.price", origin: .site))
        for spec in [none, two] { #expect(spec.problems.contains { $0.contains("holds one total") }, "\(spec.problems)") }
        two = tents
        two.items[1].priceMinor = nil
        #expect(two.problems.contains { $0.contains("not everything on the site has a price") }, "\(two.problems)")
    }
}
