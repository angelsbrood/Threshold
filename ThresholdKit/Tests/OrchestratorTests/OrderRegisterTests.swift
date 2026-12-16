import Fields
import Foundation
@testable import Orchestrator
import Testing

/// Milestone 8, B4: an order's words by its site. On the demo shop the phone's sheet says what it
/// has said since milestone 6, byte for byte ("The shop holds this order"), and its sizes under
/// their label ("Size: M", the person's call); on another site, the kit cinema's tickets, it names
/// the site by its address and shows a line's detail under the site's own label ("Ticket: Adult"),
/// or as it is when the site names none, with no shop word.
struct OrderRegisterTests {
    static let order = CommitmentKinds.order
    static let line = order.slot(Commitment.Role.line)!
    static let cinema = "ostlemere.threshold.test"

    /// The demo shop's order as its signal names it (`Commitment.Line(cart:)`) and the moments'
    /// fixture asks it: two lines, each with its size under the shop's label.
    static let shopOrder = Commitment.order([Commitment.Line(what: "Plain white t-shirt", detail: "M", quantity: 1, unitMinor: 1800, detailLabel: DemoShop.sizeLabel),
                                             Commitment.Line(what: "Plain black t-shirt", detail: "L", quantity: 2, unitMinor: 1800, detailLabel: DemoShop.sizeLabel)],
                                            total: Commitment.Total(minorUnits: 5400, currency: "USD"))
    /// The kit cinema's tickets, as its checkout names the line (`KitCinemaTests`), with the
    /// ticket type under its label.
    static let tickets = Commitment.order([Commitment.Line(what: "Saltmarsh Summer, 7:15 PM at Ostlemere Millpond Lane", detail: "Adult", quantity: 2,
                                                           unitMinor: 1450, detailLabel: "Ticket")],
                                          total: Commitment.Total(minorUnits: 2900, currency: "USD"))

    /// Each line the phone shows for `commitment` on `host`, as the sheet fills its templates:
    /// the title, the hold, the three endings, and each line's detail.
    static func shown(_ kind: CommitmentKind, _ commitment: Commitment, on host: String) -> [String] {
        let sheet = kind.sheet(on: host)
        let values = ["host": host, "countdown": "4:59"]
        return [sheet.title, sheet.header, sheet.held, sheet.nothingSent, sheet.notSent, sheet.expired].map { Template.filled($0, values) }
            + commitment.lines.compactMap { line in
                line.detail.map { Template.filled(kind.detail(Self.line, of: line, on: host) ?? "{detail}", ["detail": $0, "label": line.detailLabel ?? ""]) }
            }
    }

    /// Milestone 6's words on the shop, as they were before the register, and its sizes under
    /// their label (the person's call): the bar the shop's sheet must keep.
    static let shopBefore = [
        "Send your details to shop.threshold.test?", "Order", "The shop holds this order for 4:59.", "Nothing was sent to the shop.",
        "Not sent. The shop got nothing.", "The shop stopped holding this order.", "Size: M", "Size: L",
    ]

    @Test("On the demo shop an order's words are milestone 6's, its sizes under their label, and the check catches a change")
    func theShopKeepsItsWords() {
        #expect(CommitmentKinds.shopHost == DemoShop.host, "the register's host is the demo shop's")
        #expect(Self.shown(Self.order, Self.shopOrder, on: DemoShop.host) == Self.shopBefore)
        #expect(Self.order.sheet(on: DemoShop.host).completed == "Ordered {summary}, to {label}.")
        #expect(Self.order.sheet(on: DemoShop.host).block == "The order: {summary}.")
        // The control: without its register the shop's words change, and the comparison sees it.
        var bare = Self.order
        bare.register = nil
        #expect(Self.shown(bare, Self.shopOrder, on: DemoShop.host) != Self.shopBefore, "the control: the comparison catches a change")
        #expect(Self.shown(bare, Self.shopOrder, on: DemoShop.host).last == "Size: L", "a line's detail under the shop's own label, with or without its register")
    }

    @Test("On another site an order names the site and shows a line's detail under its label, with no shop word")
    func anotherSiteHasNoShopWord() {
        let shown = Self.shown(Self.order, Self.tickets, on: Self.cinema)
        #expect(shown == [
            "Send your details to ostlemere.threshold.test?", "Order", "ostlemere.threshold.test holds this order for 4:59.",
            "Nothing was sent to ostlemere.threshold.test.", "Not sent. ostlemere.threshold.test got nothing.",
            "ostlemere.threshold.test stopped holding this order.", "Ticket: Adult",
        ])
        // A site that names no label: the detail as it is.
        var unlabelled = Self.tickets
        unlabelled.parts = unlabelled.parts.map { part in
            guard case .line(var line) = part.value else { return part }
            line.detailLabel = nil
            return Commitment.Part(part.role, .line(line))
        }
        #expect(Self.shown(Self.order, unlabelled, on: Self.cinema).last == "Adult")
        let shopWords = #"(?i)\b(shop|shops|shop's|size|cart|buy|bought|checkout|delivery)\b"#
        #expect(shown.allSatisfy { $0.range(of: shopWords, options: .regularExpression) == nil }, "\(shown)")
        // The control: the shop's own words on the cinema would be caught.
        #expect(Self.shown(Self.order, Self.tickets, on: DemoShop.host).contains { $0.range(of: shopWords, options: .regularExpression) != nil })
        // A host that only starts like the shop's isn't it.
        #expect(Self.order.sheet(on: "shop.threshold.test.example") == Self.order.sheet)
    }

    @Test("The register survives JSON whole, and a kind without one reads its own sheet everywhere")
    func theRegisterRoundTrips() throws {
        let decoded = try JSONDecoder().decode(CommitmentKind.self, from: JSONEncoder().encode(Self.order))
        #expect(decoded == Self.order)
        #expect(decoded.register?.details == [:])
        let booking = CommitmentKinds.booking
        #expect(booking.register == nil)
        #expect(booking.sheet(on: DemoShop.host) == booking.sheet)
    }
}
