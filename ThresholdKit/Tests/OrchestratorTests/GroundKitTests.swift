import Fields
import Foundation
import Loop
import MockEndpoint
import MockKit
import Testing
@testable import Orchestrator

/// Kit sites in the ground (milestone 7, B2): a spec becomes a family, its commitment the
/// threshold the phone shows, its walk the stand-in's moves. Logs go to temporary folders.
@Suite("Kit sites in the ground")
struct GroundKitTests {
    static let today = Date(timeIntervalSince1970: 1_796_817_600)

    static let shop = KitSpec(
        host: "pebble-goods.threshold.test", name: "Pebble Goods", tagline: "Small things", kind: .order, party: "Pebble Goods",
        items: [KitItem(id: "wool-socks", name: "Wool socks", summary: "Warm", priceMinor: 1200, option: KitOption(label: "Size", values: ["S", "M"]), maxQuantity: 3)],
        fields: ["name", "shipping street-address", "postal-code", "country", "cc-number", "cc-exp"],
        variants: [KitVariant(name: "m-gone", failure: .soldOut, item: "wool-socks", value: "M")])

    static let garage = KitSpec(
        host: "tidy-garage.threshold.test", name: "Tidy Garage", tagline: "Servicing", kind: .booking,
        items: [KitItem(id: "north-bay", name: "North Bay", summary: "Cars", address: "4 Mill Lane",
                        services: [KitService(id: "mot", name: "MOT test", minutes: 60, priceMinor: 5485)], hours: KitHours())],
        fields: ["name", "email", "tel"])

    static let form = KitSpec(
        host: "hall-desk.threshold.test", name: "Hall Desk", tagline: "Rooms", kind: .form, party: "Hall Desk",
        items: [KitItem(id: "room-hire", name: "Room hire", summary: "The small hall")],
        questions: [KitQuestion(id: "people", label: "How many people", style: .count)], fields: ["name"])

    @Test("A spec's family: its host, fill set sorted, the profile's values by field, its path and its commitment's page")
    func family() throws {
        let family = try GroundFamily.kit(Self.shop, expect: KitExpect(lines: [KitLine(item: "wool-socks", option: "S", quantity: 2)]))
        #expect(family.name == "pebble-goods" && family.host == "pebble-goods.threshold.test" && family.kind == .order && family.logName == "pebble-goods.jsonl")
        #expect(family.asked == [.ccExp, .ccNumber, .country, .name, .postalCode, .streetAddress])
        #expect(family.expected["cc-exp"] == "12/39" && family.expected["country"] == "US" && family.expected["street-address"] == "77 Lanternwick Quay")
        #expect(family.path.map(\.description) == ["the basket (POST /basket/add → 303)", "checkout (GET /review → 200)"] && family.submit == "/submit")
        // A form isn't a commitment the phone shows yet; nor is a walk the site can't hold.
        #expect(throws: Refusal.self) { try GroundFamily.kit(Self.form) }
        #expect(throws: Refusal.self) { try GroundFamily.kit(Self.shop, expect: KitExpect(lines: [KitLine(item: "wool-socks", option: "XL")])) }
    }

    @Test("The stand-in's moves: each page through the address bar, the option clicked, the quantity typed over, the basket, checkout")
    func moves() throws {
        let family = try GroundFamily.kit(Self.shop, expect: KitExpect(lines: [KitLine(item: "wool-socks", option: "S", quantity: 2)]))
        let pages = family.walk.map { $0.page ?? "·" }
        #expect(pages == ["/", "·", "·", "/item/wool-socks", "/item/wool-socks", "·", "·", "/item/wool-socks", "/basket"])
        // A walk to the sold-out value stops at it; a walk to another value doesn't.
        let toM = try GroundFamily.kit(Self.shop, expect: KitExpect(lines: [KitLine(item: "wool-socks", option: "M")]), variant: "m-gone")
        let toS = try GroundFamily.kit(Self.shop, expect: KitExpect(lines: [KitLine(item: "wool-socks", option: "S")]), variant: "m-gone")
        #expect(toM.walls.contains { $0.id == "sold-out-m" } && !toS.walls.contains { $0.id == "sold-out-m" })
    }

    @Test("A kit commitment as the phone shows it: an order's lines and total, a booking's line, time, place and price, a message's recipient and words")
    func commitments() {
        let order = Commitment(kit: KitCommitment(kind: .order, party: "Pebble Goods", lines: [KitCommittedLine(item: "wool-socks", name: "Wool socks", option: "S", quantity: 2, unitMinor: 1200)],
                                                  totalMinor: 2400, currency: "USD"))
        #expect(order.kind == .order && order.lines == [Commitment.Line(what: "Wool socks", detail: "S", quantity: 2, unitMinor: 1200)] && order.total?.minorUnits == 2400)
        let start = Self.today.addingTimeInterval(86_400)
        let booking = Commitment(kit: KitCommitment(kind: .booking, party: "North Bay", item: "north-bay", service: "MOT test", serviceID: "mot", start: start,
                                                    end: start.addingTimeInterval(3600), place: "4 Mill Lane", totalMinor: 5485, currency: "USD"))
        #expect(booking.kind == .booking && booking.lines.first?.detail == "60 minutes" && booking.when?.duration == 3600 && booking.at == "North Bay")
        let message = Commitment(kit: KitCommitment(kind: .message, party: "Juno Marsh", item: "juno", text: "Running late.", currency: "USD"))
        #expect(message.kind == .message && message.to == "Juno Marsh" && message.text == "Running late.")
    }

    @Test("A kit site walked in process: its signal as the threshold, and the log rule passes on it with its positive control")
    @MainActor
    func signalAndRule() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "GroundKitTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let served = try KitInProcess.start(spec: Self.garage, log: folder.appending(path: "garage.jsonl"), options: KitSite.Options(today: Self.today))
        let browser = served.browser()
        try await browser.open("/times/north-bay/mot")
        let time = try #require(browser.page?.elements(prefix: "time-").first?.attributes["id"]?.dropFirst("time-".count))
        try await browser.open("/time/north-bay/mot/\(time)")
        try await browser.click("choose")
        let signal = try #require(served.site.loggedSignals.first.map(ThresholdSignal.init(kit:)))
        #expect(signal.commitment.kind == .booking && signal.commitment.at == "North Bay" && signal.commitment.total?.minorUnits == 5485)
        let (checked, findings) = EndpointLog.check(served.site)
        #expect(checked == 3 && findings.isEmpty, "\(findings)")
        // A profile value posted before the signal is found.
        var planted = served.site.requests
        planted.insert(LoggedRequest(seq: 0, time: Date(), method: "POST", authority: Self.garage.host, target: "/choose",
                                     body: "item=north-bay&service=mot&start=Ottoline+Quaxby"), at: 0)
        #expect(EndpointLog.check(planted, signal: served.site.firstSignal, host: Self.garage.host, open: served.site.openBeforeTheSignal).findings.count == 1)
        await served.site.stop()
    }
}
