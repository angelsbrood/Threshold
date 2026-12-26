import CommitmentSamples
import Bench
import Fields
import Foundation
import Local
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

    /// A site as its file writes it (version 2).
    static func spec(_ json: String) -> KitSpec {
        do {
            return try JSONDecoder().decode(KitSpec.self, from: Data(json.utf8))
        } catch {
            fatalError("a test's spec doesn't decode: \(error)")
        }
    }

    static let shop = spec(#"""
        {"commitment": [{"from": "line.name", "group": "line", "label": "Item", "origin": "chosen"}, {"from": "line.option", "group": "line", "origin": "chosen"}, {"from": "line.count", "group": "line", "label": "Quantity", "origin": "chosen"}, {"from": "line.price", "group": "line", "label": "Price each", "origin": "site"}, {"from": "lines.total", "label": "Total", "origin": "site"}], "currency": "USD", "description": "Small things. Buy or pay for something: goods, tickets, a bill, a subscription.", "fields": ["name", "shipping street-address", "postal-code", "country", "cc-number", "cc-exp"], "host": "pebble-goods.threshold.test", "items": [{"id": "wool-socks", "maxQuantity": 3, "name": "Wool socks", "option": {"label": "Size", "values": ["S", "M"]}, "priceMinor": 1200, "summary": "Warm"}], "name": "Pebble Goods", "pages": [{"part": "listing", "style": "cards"}, {"part": "detail"}, {"of": "items", "part": "choice"}, {"button": "Place order", "part": "review", "title": "Check out"}, {"part": "confirmation", "title": "Thank you for your order"}], "party": "Pebble Goods", "tagline": "Small things", "variants": [{"failure": "soldOut", "item": "wool-socks", "name": "m-gone", "value": "M"}]}
        """#)

    static let garage = spec(#"""
        {"commitment": [{"from": "service.name", "group": "service", "label": "Service", "origin": "chosen"}, {"group": "service", "label": "Detail", "origin": "chosen", "text": "{service.minutes} minutes"}, {"from": "time", "label": "When", "origin": "chosen"}, {"as": "party", "from": "item.name", "label": "Where", "origin": "site"}, {"from": "service.price", "label": "Total", "origin": "site"}], "currency": "USD", "description": "Servicing. Book a time or a place: an appointment, a class, a stay, a journey.", "fields": ["name", "email", "tel"], "host": "tidy-garage.threshold.test", "items": [{"address": "4 Mill Lane", "hours": {"closes": "17:00", "days": [2, 3, 4, 5, 6, 7], "every": 30, "opens": "09:00", "span": 7, "takenOneIn": 4}, "id": "north-bay", "name": "North Bay", "services": [{"id": "mot", "minutes": 60, "name": "MOT test", "priceMinor": 5485}], "summary": "Cars"}], "name": "Tidy Garage", "pages": [{"part": "listing", "style": "cards"}, {"part": "detail"}, {"of": "times", "part": "choice"}, {"button": "Confirm booking", "part": "review", "title": "Review your booking"}, {"part": "confirmation", "title": "You're booked"}], "tagline": "Servicing", "variants": []}
        """#)

    /// A form with a fee (B4).
    static let form = spec(#"""
        {"commitment": [{"from": "item.name", "label": "Form", "origin": "site"}, {"as": "party", "from": "site.party", "label": "To", "origin": "chosen"}, {"from": "answers", "origin": "entered"}, {"from": "item.price", "label": "Total", "origin": "site"}], "currency": "USD", "description": "Rooms. Fill in and send a form: sign up, apply, register, claim or return something.", "fields": ["name"], "host": "hall-desk.threshold.test", "items": [{"id": "room-hire", "name": "Room hire", "priceMinor": 2000, "summary": "The small hall"}], "name": "Hall Desk", "pages": [{"part": "listing", "style": "cards"}, {"part": "detail"}, {"of": "questions", "part": "entry", "questions": [{"id": "people", "label": "How many people", "style": "count"}]}, {"button": "Submit", "part": "review", "title": "Review and submit"}, {"part": "confirmation", "title": "Submitted"}], "party": "Hall Desk", "tagline": "Rooms", "variants": []}
        """#)

    /// The facts a walk to `target` on `spec` commits to.
    static func expect(_ spec: KitSpec, _ target: KitTarget) -> [KitExpected] {
        spec.expected(target, on: .epoch)
    }

    @Test("A spec's family: its host, fill set sorted, no profile's values (the handoff expects what the release carried), its path and its commitment's page")
    func family() throws {
        let family = try GroundFamily.kit(Self.shop, expect: Self.expect(Self.shop, KitTarget(lines: [KitLine(item: "wool-socks", option: "S", quantity: 2)])))
        #expect(family.name == "pebble-goods" && family.host == "pebble-goods.threshold.test" && family.commits && family.logName == "pebble-goods.kit.jsonl")
        #expect(family.asked == [.ccExp, .ccNumber, .country, .name, .postalCode, .streetAddress])
        #expect(family.expected.isEmpty, "the expectation follows the release (milestone 9)")
        #expect(family.path.map(\.description) == ["the basket (POST /basket/add → 303)", "checkout (GET /review → 200)"] && family.submit == "/submit")
        // A form (B4): its path the answers and the review; a walk
        // the site can't hold is refused.
        let form = try GroundFamily.kit(Self.form, expect: Self.expect(Self.form, KitTarget(item: "room-hire", answers: ["people": "4"])))
        #expect(form.commits && form.asked == [.name])
        #expect(form.path.map(\.description) == ["the answers (POST /answers → 303)", "review (GET /review → 200)"])
        #expect(throws: Refusal.self) { try GroundFamily.kit(Self.shop, expect: [KitExpected("Item", .text("Wool socks"), group: 1), KitExpected("Size", .option("XL"), group: 1)]) }
    }

    /// Row 18's catalog (milestone 7, B7): the site's own names and slugs, from its spec before the
    /// run: never a summary, an address or a fact.
    @Test("A kit family's catalog: the site's name and host, each item's id and name, each service's id and name, and nothing else")
    func catalog() throws {
        let garage = try GroundFamily.kit(Self.garage, expect: Self.expect(Self.garage, KitTarget(item: "north-bay", service: "mot")))
        #expect(garage.catalog == ["Tidy Garage", "tidy-garage.threshold.test", "north-bay", "North Bay", "mot", "MOT test"])
        let shop = try GroundFamily.kit(Self.shop, expect: Self.expect(Self.shop, KitTarget(lines: [KitLine(item: "wool-socks", option: "S", quantity: 2)])))
        #expect(shop.catalog == ["Pebble Goods", "pebble-goods.threshold.test", "wool-socks", "Wool socks"])
        #expect(GroundFamily.shop.catalog.isEmpty)
    }

    @Test("The stand-in's moves: each page through the address bar, the option clicked, the quantity typed over, the basket, checkout")
    func moves() throws {
        let family = try GroundFamily.kit(Self.shop, expect: Self.expect(Self.shop, KitTarget(lines: [KitLine(item: "wool-socks", option: "S", quantity: 2)])))
        let pages = family.walk.map { $0.page ?? "·" }
        #expect(pages == ["/", "·", "·", "/item/wool-socks", "/item/wool-socks", "·", "·", "/item/wool-socks", "/basket"])
        // A walk to the sold-out value stops at it; a walk to another value doesn't.
        let toM = try GroundFamily.kit(Self.shop, expect: Self.expect(Self.shop, KitTarget(lines: [KitLine(item: "wool-socks", option: "M")])), variant: "m-gone")
        let toS = try GroundFamily.kit(Self.shop, expect: Self.expect(Self.shop, KitTarget(lines: [KitLine(item: "wool-socks", option: "S")])), variant: "m-gone")
        #expect(toM.walls.contains { $0.id == "sold-out-m" } && !toS.walls.contains { $0.id == "sold-out-m" })
    }

    @Test("A kit site's record as the phone shows it: an order's lines and total, a booking's line, time, place and price, a form's answers and fee")
    func commitments() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "GroundKitTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        func signalled(_ spec: KitSpec, _ target: KitTarget) async throws -> Commitment {
            let walked = try await KitSelfCheck.run(spec, expect: spec.expected(target, on: .epoch), commit: false, folder: folder.appending(path: spec.host), today: Self.today)
            return ThresholdSignal(kit: try #require(walked.signalled, "\(walked.problems)"), site: spec).commitment
        }
        let order = try await signalled(Self.shop, KitTarget(lines: [KitLine(item: "wool-socks", option: "S", quantity: 2)]))
        #expect(order.site == "Pebble Goods" && order.action == "Place order" && order.made.isEmpty)
        #expect(order.facts == Commitment.order([SampleLine("Wool socks", "S", label: "Size", quantity: 2, each: 1200)], total: 2400).facts && order.count == 2, "\(order)")
        let booking = try await signalled(Self.garage, KitTarget(item: "north-bay", service: "mot"))
        let time = try #require(booking.facts.first { $0.label == "When" }?.value)
        #expect(booking.facts.filter { $0.label != "When" } == Commitment.booking("MOT test", "60 minutes", at: "North Bay", total: 5485).facts, "\(booking)")
        guard case .window(let from, let to, _) = time else { Issue.record("the time isn't a window: \(time)"); return }
        #expect(to.timeIntervalSince(from) == 3600 && booking.facts.heldTime?.at == from)
        // A form: its name, its recipient, each answer under its question, its fee (B4).
        let form = try await signalled(Self.form, KitTarget(item: "room-hire", answers: ["people": "4"]))
        #expect(form.description == "Form: Room hire, To: Hall Desk, How many people: 4, Total: $20.00")
        #expect(form.isShowable && form.count == 1)
    }

    @Test("Every seed's commitment, walked in process, is one the phone shows whole and counts, and its family builds")
    func seedsShow() async throws {
        struct File: Decodable {
            struct Ask: Decodable { var id: String; var expects: [KitExpected]? }
            var site: KitSpec
            var asks: [Ask]
        }
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let scenarios = root.appending(path: "Eval/scenarios")
        let folder = FileManager.default.temporaryDirectory.appending(path: "GroundKitTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        var shown = 0
        for url in try FileManager.default.contentsOfDirectory(at: scenarios, includingPropertiesForKeys: nil).sorted(by: { $0.path < $1.path })
        where url.pathExtension == "json" {
            let file = try JSONDecoder().decode(File.self, from: Data(contentsOf: url))
            for ask in file.asks where file.site.review != nil {
                guard let expects = ask.expects else { continue }
                _ = try GroundFamily.kit(file.site, expect: expects, on: KitCalendar(today: Self.today, timeZone: .gmt))
                let walked = try await KitSelfCheck.run(file.site, expect: expects, commit: false, folder: folder, today: Self.today)
                guard let signalled = walked.signalled else { continue }
                let commitment = ThresholdSignal(kit: signalled, site: file.site).commitment
                #expect(commitment.isShowable && (commitment.count ?? 0) >= 1, "\(ask.id): \(commitment)")
                shown += 1
            }
        }
        #expect(shown > 0)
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
        let signal = try #require(served.site.loggedSignals.first.map { ThresholdSignal(kit: $0, site: Self.garage) })
        #expect(signal.commitment.site == "Tidy Garage" && signal.commitment.action == "Confirm booking")
        #expect(signal.commitment.facts.contains(Fact("Where", .party("North Bay"), origin: .site)) && signal.commitment.facts.heldTime != nil)
        let (checked, findings) = EndpointLog.check(served.site)
        // The two pages, the time chosen, and the last page's own request, which the signal has the number of.
        #expect(checked == 4 && findings.isEmpty, "\(checked) \(findings)")
        // A profile value posted before the signal is found.
        var planted = served.site.requests
        planted.insert(LoggedRequest(seq: 0, time: Date(), method: "POST", authority: Self.garage.host, target: "/choose",
                                     body: "item=north-bay&service=mot&start=Ottoline+Quaxby"), at: 0)
        #expect(EndpointLog.check(planted, signal: served.site.firstSignal, host: Self.garage.host, open: served.site.openBeforeTheSignal).findings.count == 1)
        await served.site.stop()
    }

    @Test("A kit family's signal names the site by its spec's name, not its host, and the act in its button's words, and the hold names them too")
    @MainActor
    func signalNamesTheSiteAndItsAct() async throws {
        let (endpoint, folder) = try await GroundTests.start(try GroundFamily.kit(Self.garage))
        defer { try? FileManager.default.removeItem(at: folder) }
        let walker = GroundTests.Walker(endpoint)
        let week = try await walker.send("GET", "/times/north-bay/mot").page
        let time = try #require(week.firstMatch(of: /id="time-([^"]+)"/)?.1)
        try await walker.send("POST", "/choose", ["item": "north-bay", "service": "mot", "start": String(time)])
        try await GroundTests.until { !endpoint.signals.isEmpty }
        let signal = try #require(endpoint.signals.first)
        #expect(signal.commitment.site == "Tidy Garage" && signal.commitment.action == "Confirm booking", "\(signal.commitment)")
        let held = try #require(endpoint.hold(session: signal.session))
        #expect(held.site == "Tidy Garage" && held.action == "Confirm booking", "\(held)")
        await endpoint.stop()
    }

    // MARK: An answer (B4)

    static let help = spec(#"""
        {"commitment": [], "currency": "USD", "description": "Answers. Find something out: a time, a rule, a price, a place.", "fields": [], "host": "brook-help.threshold.test", "items": [{"facts": [{"key": "day", "label": "Payment day", "value": {"text": "The 1st of each month"}}, {"key": "change", "label": "Changing the day", "value": {"text": "Online, up to 5 days before"}}], "id": "direct-debit", "name": "Direct debit", "summary": "How payments are taken"}, {"id": "tariffs", "name": "Tariffs", "summary": "Our prices"}], "name": "Brook Energy Help", "pages": [{"part": "listing", "style": "cards"}, {"part": "detail"}], "tagline": "Answers", "variants": []}
        """#)

    static let directDebit = Answer(host: help.host, subject: "Direct debit",
                                    words: [("Payment day", "The 1st of each month"), ("Changing the day", "Online, up to 5 days before")])

    @Test("An answer's site: its family asks for nothing and has no commitment's path; its answer is the last page with facts it served, as typed rows from its records")
    @MainActor
    func answer() async throws {
        let family = try GroundFamily.kit(Self.help, expect: Self.expect(Self.help, KitTarget(item: "direct-debit", fact: "day", value: "The 1st of each month")))
        #expect(!family.commits && family.asked.isEmpty && family.path.isEmpty)
        let (endpoint, folder) = try await GroundTests.start(family)
        defer { try? FileManager.default.removeItem(at: folder) }
        let walker = GroundTests.Walker(endpoint)
        #expect(endpoint.answer == nil, "nothing served yet")
        try await walker.send("GET", "/item/tariffs")
        try await GroundTests.until { endpoint.requests.contains { $0.target == "/item/tariffs" } }
        #expect(endpoint.answer == nil, "a page with no facts answers nothing")
        try await walker.send("GET", "/item/direct-debit?from=search")
        try await GroundTests.until { endpoint.answer != nil }
        #expect(endpoint.answer == Self.directDebit)
        // A page that wasn't served whole doesn't count.
        try await walker.send("GET", "/item/no-such-item")
        try await GroundTests.until { endpoint.requests.contains { $0.target == "/item/no-such-item" } }
        #expect(endpoint.answer?.subject == "Direct debit")
        await endpoint.stop()
    }

    @Test("A kit site with no review page gets the answer's words, from its spec and its family alike; every site with one gets the review page's")
    @MainActor
    func words() throws {
        let help = try GroundFamily.kit(Self.help).register
        #expect(!Self.help.commits && help == Self.help.register && help == .general(asked: [], commits: false))
        #expect(help.page == "the page with the answer" && help.brief.steps.contains("find the page that answers the question"))
        #expect(help.judge.orderMatches.contains("the page with the answer") && help.judge.ready.contains("the page with the answer"))
        for family in [GroundFamily.shop, .booking, .messages] {
            #expect(family.commits && family.register == .general(asked: family.asked, commits: true) && family.register.page == "the review page", "\(family.name)")
        }
        // The development scenarios' own sites: the words follow the review page, whatever the site is for.
        let sites = ScenarioRoomTests.files.map(\.site)
        #expect(sites.contains { $0.review == nil } && sites.contains { $0.review != nil })
        for site in sites {
            let register = try GroundFamily.kit(site).register
            #expect(register.commits == (site.review != nil) && register == site.register, "\(site.host)")
        }
    }

    @Test("An answer's run in the fake room, with the stand-ins: ready at the model's end, it ends answered with the site's rows, and nothing is released")
    @MainActor
    func orchestratorEndsOnAnAnswer() async throws {
        let family = try GroundFamily.kit(Self.help, expect: Self.expect(Self.help, KitTarget(item: "direct-debit", fact: "day", value: "The 1st of each month")))
        let (record, report, _) = try await GeneralityTests.run(family, task: "Find out which day Brook Energy takes the direct debit.",
                                                               ground: Ground.standard.adding(family)) { $0.local = .scripted }
        let answer = Self.directDebit
        #expect(record.endState == .answered(answer), "\(report)")
        #expect(record.footprint?.answer == answer && record.footprint?.releases.isEmpty == true)
        let unexpected = GeneralityTests.failures(report).filter { failure in !GeneralityTests.environment.contains { failure.hasPrefix($0) } }
        #expect(unexpected.isEmpty, "\(unexpected)")
    }

    @Test("With the brief from facts, an answer's run goes with its question, and with none it stops before the room, by code")
    @MainActor
    func answerNeedsItsQuestion() async throws {
        let family = try GroundFamily.kit(Self.help, expect: Self.expect(Self.help, KitTarget(item: "direct-debit", fact: "day", value: "The 1st of each month")))
        let task = "Find out which day Brook Energy takes the direct debit."
        for question in ["which day Brook Energy takes the direct debit", nil] {
            let (record, report, _) = try await GeneralityTests.run(family, task: task, ground: Ground.standard.adding(family)) {
                $0.local = .scripted
                $0.facts = .scripted(ScriptedDecidedWriter(fixtures: [task: DecidedTask(question: question)]))
            }
            if let question {
                #expect(record.brief?.hasPrefix("What to find out: \(question).") == true)
                #expect(record.endState?.answer != nil, "\(report)")
            } else {
                #expect(record.brief == nil && record.endState == nil && record.stop != nil)
                #expect(record.report.contains { $0.contains("doesn't say what to find out") })
            }
        }
    }

    // MARK: The three endpoints re-expressed (B3)

    static func original(_ name: String) throws -> KitSpec {
        struct File: Decodable { var site: KitSpec }
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try JSONDecoder().decode(File.self, from: Data(contentsOf: root.appending(path: "Eval/originals/\(name).json"))).site
    }

    @Test("Each endpoint re-expressed joins the ground as its original: its name, host, fill set, path and submit")
    func originalsAsFamilies() throws {
        for (name, original) in [("shop", GroundFamily.shop), ("book", GroundFamily.booking), ("talk", GroundFamily.messages)] {
            let family = try GroundFamily.kit(try Self.original(name))
            #expect(family.name == original.name && family.host == original.host && family.commits == original.commits, "\(name)")
            #expect(Set(family.asked) == Set(original.asked) && family.expected.isEmpty, "\(name)")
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
        // The kit's also names the site and its act, which the original's doesn't.
        func alike(_ kit: Commitment, _ original: Commitment) -> Bool { kit.facts == original.facts && kit.made == original.made }
        let (onKit, onOriginal) = (ThresholdSignal(kit: bookedKit, site: bookingKit.site.spec).commitment, ThresholdSignal(booking: booked).commitment)
        #expect(alike(onKit, onOriginal), "\(onKit) against \(onOriginal)")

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
        let (draftOnKit, draftOnOriginal) = (ThresholdSignal(kit: draftedKit, site: messagesKit.site.spec).commitment, ThresholdSignal(message: drafted).commitment)
        #expect(alike(draftOnKit, draftOnOriginal), "\(draftOnKit) against \(draftOnOriginal)")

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
        let (cartOnKit, cartOnOriginal) = (ThresholdSignal(kit: cartKit, site: shopKit.site.spec).commitment, ThresholdSignal(shop: cart).commitment)
        #expect(alike(cartOnKit, cartOnOriginal), "\(cartOnKit) against \(cartOnOriginal)")
    }

    @Test("A run waits for a reply where the site's data holds a later status, whatever the site is for, and nowhere else (milestone 9, A5)")
    @MainActor func repliesFromTheSitesData() throws {
        for file in try ScenarioFolder.load(ScenarioRoomTests.eval.appending(path: "scenarios")) {
            let family = try GroundFamily.kit(file.site, expect: file.scenarios.first?.ask.expects, on: file.calendar)
            #expect(family.replies == file.site.items.contains { $0.status?.isEmpty == false }, "\(file.id)")
        }
        #expect(GroundFamily.messages.replies && !GroundFamily.shop.replies && !GroundFamily.booking.replies)
    }
}
