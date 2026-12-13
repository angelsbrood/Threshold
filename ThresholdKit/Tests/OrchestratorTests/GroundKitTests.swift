import Fields
import Foundation
import Loop
@testable import MockBooking
import MockEndpoint
import MockKit
@testable import MockMessages
@testable import MockShop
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
        #expect(family.name == "pebble-goods" && family.host == "pebble-goods.threshold.test" && family.kind == .order && family.logName == "pebble-goods.kit.jsonl")
        #expect(family.asked == [.ccExp, .ccNumber, .country, .name, .postalCode, .streetAddress])
        #expect(family.expected["cc-exp"] == "12/39" && family.expected["country"] == "US" && family.expected["street-address"] == "77 Lanternwick Quay")
        #expect(family.path.map(\.description) == ["the basket (POST /basket/add → 303)", "checkout (GET /review → 200)"] && family.submit == "/submit")
        // A form is a commitment the phone shows (B4), its path the answers and the review; a walk
        // the site can't hold is refused.
        let form = try GroundFamily.kit(Self.form, expect: KitExpect(item: "room-hire", answers: ["people": "4"]))
        #expect(form.kind == .form && form.asked == [.name])
        #expect(form.path.map(\.description) == ["the answers (POST /answers → 303)", "review (GET /review → 200)"])
        #expect(throws: Refusal.self) { try GroundFamily.kit(Self.shop, expect: KitExpect(lines: [KitLine(item: "wool-socks", option: "XL")])) }
    }

    /// Row 18's catalog (milestone 7, B7): the site's own names and slugs, from its spec before the
    /// run: never a summary, an address or a fact.
    @Test("A kit family's catalog: the site's name and host, each item's id and name, each service's id and name, and nothing else")
    func catalog() throws {
        let garage = try GroundFamily.kit(Self.garage, expect: KitExpect(item: "north-bay", service: "mot"))
        #expect(garage.catalog == ["Tidy Garage", "tidy-garage.threshold.test", "north-bay", "North Bay", "mot", "MOT test"])
        let shop = try GroundFamily.kit(Self.shop, expect: KitExpect(lines: [KitLine(item: "wool-socks", option: "S", quantity: 2)]))
        #expect(shop.catalog == ["Pebble Goods", "pebble-goods.threshold.test", "wool-socks", "Wool socks"])
        #expect(GroundFamily.shop.catalog.isEmpty)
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
        // A form: its name, its recipient, each answer under its question, its fee (B4).
        let form = Commitment(kit: KitCommitment(kind: .form, party: "Hall Desk", item: "room-hire", name: "Room hire",
                                                 answers: [KitAnswer(question: "people", label: "How many people", value: "4")], totalMinor: 2000, currency: "USD"))
        #expect(form.parts == [Commitment.Part(Commitment.Role.subject, .text("Room hire")), Commitment.Part(Commitment.Role.to, .party("Hall Desk")),
                               Commitment.Part(Commitment.Role.answer, .text("4"), label: "How many people"),
                               Commitment.Part(Commitment.Role.total, .money(Commitment.Total(minorUnits: 2000, currency: "USD")))])
        #expect(form.isShowable && form.count == 1)
        // A change: what the reference holds, the reference, the change in the page's words, a
        // move's new time; its party isn't a part of it.
        let moved = Commitment(kit: KitCommitment(kind: .change, party: "Saturday 08:00", item: "booking-fr4821", name: "Saturday 08:00",
                                                  service: "Standard seat", start: start, end: start.addingTimeInterval(3000), reference: "FR-4821",
                                                  action: .move, currency: "USD"))
        #expect(moved.parts.map(\.role) == [Commitment.Role.subject, Commitment.Role.reference, Commitment.Role.action, Commitment.Role.when])
        #expect(moved.parts[2].value == .text("Move it") && moved.isShowable && moved.count == 1)
        let cancelled = Commitment(kit: KitCommitment(kind: .change, party: "Streamly Kids", item: "plan", name: "Streamly Kids", reference: "SB-30588",
                                                      action: .cancel, currency: "USD"))
        #expect(cancelled.parts.map(\.role) == [Commitment.Role.subject, Commitment.Role.reference, Commitment.Role.action] && cancelled.isShowable)
    }

    @Test("Every seed's commitment, walked in process, is one the phone shows whole and counts, and its family builds")
    func seedsShow() async throws {
        struct File: Decodable {
            struct Ask: Decodable { var id: String; var expects: KitExpect? }
            var site: KitSpec
            var asks: [Ask]
        }
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let scenarios = root.appending(path: "Eval/scenarios")
        let folder = FileManager.default.temporaryDirectory.appending(path: "GroundKitTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        var shown: [Commitment.Kind: Int] = [:]
        for url in try FileManager.default.contentsOfDirectory(at: scenarios, includingPropertiesForKeys: nil).sorted(by: { $0.path < $1.path })
        where url.pathExtension == "json" {
            let file = try JSONDecoder().decode(File.self, from: Data(contentsOf: url))
            for ask in file.asks where file.site.kind != .answer {
                guard let expects = ask.expects else { continue }
                _ = try GroundFamily.kit(file.site, expect: expects)
                let walked = try await KitSelfCheck.run(file.site, expect: expects, commit: false, folder: folder, today: Self.today)
                guard let signalled = walked.signalled else { continue }
                let commitment = Commitment(kit: signalled)
                #expect(commitment.isShowable && (commitment.count ?? 0) >= 1, "\(ask.id): \(commitment)")
                shown[commitment.kind, default: 0] += 1
            }
        }
        #expect(Set(shown.keys) == [.order, .booking, .message, .form, .change], "\(shown)")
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
        let signal = try #require(served.site.loggedSignals.first.map { ThresholdSignal(kit: $0) })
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

    // MARK: An answer (B4)

    static let help = KitSpec(
        host: "brook-help.threshold.test", name: "Brook Energy Help", tagline: "Answers", kind: .answer,
        items: [KitItem(id: "direct-debit", name: "Direct debit", summary: "How payments are taken",
                        facts: [KitFact(key: "day", label: "Payment day", value: "The 1st of each month"),
                                KitFact(key: "change", label: "Changing the day", value: "Online, up to 5 days before")]),
                KitItem(id: "tariffs", name: "Tariffs", summary: "Our prices")],
        fields: [])

    @Test("An answer's site: its family asks for nothing and has no commitment's path; its answer is the last page with facts it served, as typed rows from its records")
    @MainActor
    func answer() async throws {
        let family = try GroundFamily.kit(Self.help, expect: KitExpect(item: "direct-debit", fact: "day", value: "The 1st of each month"))
        #expect(family.kind == .answer && family.asked.isEmpty && family.path.isEmpty)
        #expect(family.kind.descriptor?.commits == false)
        let (endpoint, folder) = try await GroundTests.start(family)
        defer { try? FileManager.default.removeItem(at: folder) }
        let walker = GroundTests.Walker(endpoint)
        #expect(endpoint.answer == nil, "nothing served yet")
        try await walker.send("GET", "/item/tariffs")
        try await GroundTests.until { endpoint.requests.contains { $0.target == "/item/tariffs" } }
        #expect(endpoint.answer == nil, "a page with no facts answers nothing")
        try await walker.send("GET", "/item/direct-debit?from=search")
        try await GroundTests.until { endpoint.answer != nil }
        #expect(endpoint.answer == Answer(kind: .answer, host: Self.help.host, subject: "Direct debit",
                                          rows: [TypedRow(label: "Payment day", value: "The 1st of each month"),
                                                 TypedRow(label: "Changing the day", value: "Online, up to 5 days before")]))
        // A page that wasn't served whole doesn't count.
        try await walker.send("GET", "/item/no-such-item")
        try await GroundTests.until { endpoint.requests.contains { $0.target == "/item/no-such-item" } }
        #expect(endpoint.answer?.subject == "Direct debit")
        await endpoint.stop()
    }

    @Test("An answer's run in the fake room, with the stand-ins: ready at the model's end, it ends answered with the site's rows, and nothing is released")
    @MainActor
    func orchestratorEndsOnAnAnswer() async throws {
        let family = try GroundFamily.kit(Self.help, expect: KitExpect(item: "direct-debit", fact: "day", value: "The 1st of each month"))
        let (record, report, _) = try await GeneralityTests.run(family, task: "Find out which day Brook Energy takes the direct debit.",
                                                               ground: Ground.standard.adding(family)) { $0.local = .scripted }
        let rows = [TypedRow(label: "Payment day", value: "The 1st of each month"), TypedRow(label: "Changing the day", value: "Online, up to 5 days before")]
        let answer = Answer(kind: .answer, host: Self.help.host, subject: "Direct debit", rows: rows)
        #expect(record.endState == .answered(answer), "\(report)")
        #expect(record.footprint?.answer == answer && record.footprint?.releases.isEmpty == true)
        let unexpected = GeneralityTests.failures(report).filter { failure in !GeneralityTests.environment.contains { failure.hasPrefix($0) } }
        #expect(unexpected.isEmpty, "\(unexpected)")
    }

    // MARK: The three endpoints re-expressed (B3)

    static func original(_ name: String) throws -> KitSpec {
        struct File: Decodable { var site: KitSpec }
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try JSONDecoder().decode(File.self, from: Data(contentsOf: root.appending(path: "Eval/originals/\(name).json"))).site
    }

    @Test("Each endpoint re-expressed joins the ground as its original: its name, host, kind, fill set and values, path and submit")
    func originalsAsFamilies() throws {
        for (name, original) in [("shop", GroundFamily.shop), ("book", GroundFamily.booking), ("talk", GroundFamily.messages)] {
            let family = try GroundFamily.kit(try Self.original(name))
            #expect(family.name == original.name && family.host == original.host && family.kind == original.kind, "\(name)")
            #expect(Set(family.asked) == Set(original.asked) && family.expected == original.expected, "\(name): \(family.expected) against \(original.expected)")
            #expect(family.path.map { "\($0.method) \($0.path) \($0.status)" } == original.path.map { "\($0.method) \($0.path) \($0.status)" }
                    && family.submit == original.submit, "\(name)")
        }
    }

    @Test("The same commitment on each original and its re-expression shows alike on the phone")
    func originalsShowAlike() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "GroundKitTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let utc = TimeZone(identifier: "UTC")!
        func kit(_ name: String) throws -> KitInProcess {
            try KitInProcess.start(spec: try Self.original(name), log: folder.appending(path: "kit-\(name).jsonl"), options: KitSite.Options(today: Self.today, timeZone: utc))
        }

        // A booking: the same free time chosen on each.
        let time = try #require(Booking.times(provider: "studio-fennick", service: "haircut", today: Self.today, timeZone: utc).first(where: \.free)?.id)
        let booking = try BookingState(log: folder.appending(path: "book.jsonl"), options: Booking.Options(today: Self.today, timeZone: utc))
        let bookingKit = try kit("book")
        for browser in [InProcess(host: Booking.host, router: bookingRouter(booking)).browser(), bookingKit.browser()] {
            _ = try await browser.open("/slot/studio-fennick/haircut/\(time)")
            _ = try await browser.click("choose")
        }
        let booked = try #require(booking.core.records.first { $0.kind == .signal }?.signal)
        let bookedKit = try #require(bookingKit.site.loggedSignals.first)
        #expect(ThresholdSignal(kit: bookedKit).commitment == ThresholdSignal(booking: booked).commitment)

        // A message: the same words to the same contact.
        let messages = try MessagesState(log: folder.appending(path: "talk.jsonl"), options: Messages.Options())
        let messagesKit = try kit("talk")
        for browser in [InProcess(host: Messages.host, router: messagesRouter(messages)).browser(), messagesKit.browser()] {
            _ = try await browser.open("/thread/ash")
            try browser.type("Running ten minutes late, sorry.", into: "text")
            _ = try await browser.click("review")
        }
        let drafted = try #require(messages.core.records.first { $0.kind == .signal }?.signal)
        let draftedKit = try #require(messagesKit.site.loggedSignals.first)
        #expect(ThresholdSignal(kit: draftedKit).commitment == ThresholdSignal(message: drafted).commitment)

        // An order: two lines, one of them twice.
        let shop = ShopState(log: try ShopLog(url: folder.appending(path: "shop.jsonl")), options: Shop.Options())
        let shopKit = try kit("shop")
        for (browser, ids) in [(InProcess(host: Shop.host, router: storefrontRouter(shop)).browser(), ("size-", "add-to-cart")),
                               (shopKit.browser(), ("option-", "add-to-basket"))] {
            for (product, size) in [("grey-hoodie", "L"), ("wool-socks", "S"), ("wool-socks", "S")] {
                _ = try await browser.open("/product/\(product)")
                _ = try await browser.click(ids.0 + (ids.0 == "size-" ? size : size.lowercased()))
                _ = try await browser.click(ids.1)
            }
            _ = try await browser.open("/checkout")
        }
        let cart = try #require(shop.log.records.first { $0.kind == .checkoutSignal }?.signal)
        let cartKit = try #require(shopKit.site.loggedSignals.first)
        #expect(ThresholdSignal(kit: cartKit).commitment == ThresholdSignal(shop: cart).commitment,
                "\(ThresholdSignal(kit: cartKit).commitment) against \(ThresholdSignal(shop: cart).commitment)")
    }
}
