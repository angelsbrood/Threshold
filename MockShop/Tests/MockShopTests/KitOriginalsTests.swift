import Foundation
@testable import MockBooking
import MockEndpoint
import MockKit
@testable import MockMessages
@testable import MockShop
import Testing

/// The three endpoints re-expressed as specs (milestone 7, B3): each original and its kit site,
/// both answering in process, walked by the same steps (the kit's walk, through each site's own
/// element ids), reach the same commitments with the same records: the same requests, form keys
/// included; the same signal's content; the same confirmation's fields; the same kinds of record,
/// in order; and where an ask stops, the same wall.
@Suite("The three endpoints in the kit")
struct KitOriginalsTests {
    static let today = Date(timeIntervalSince1970: 1_796_817_600)  // 2026-12-09 12:00 UTC, the files' today
    static let utc = TimeZone(identifier: "UTC")!

    // MARK: The files

    struct File: Decodable {
        struct Ask: Decodable {
            var id: String
            var variant: String?
            var expects: [KitExpected]?
            var stops: String?
        }

        var site: KitSpec
        var asks: [Ask]
    }

    static func file(_ name: String) throws -> File {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try JSONDecoder().decode(File.self, from: Data(contentsOf: root.appending(path: "Eval/originals/\(name).json")))
    }

    // MARK: One walk

    /// What a walk left: its requests (method, target, form keys), its record kinds, the wall it
    /// stopped at, and the commitment page's signal and the confirmation, each as plain fields.
    struct Walked: Equatable, CustomStringConvertible {
        var requests: [String] = []
        var kinds: [String] = []
        var wall: String?
        var signal: [String: String]?
        var confirmed: [String: String]?

        var description: String {
            "requests \(requests)\nkinds \(kinds)\nwall \(wall ?? "none")\nsignal \(signal ?? [:])\nconfirmed \(confirmed ?? [:])"
        }
    }

    /// A site's own element ids for the kit's, and its submit button.
    struct Site {
        var ids: [String: String]
        var prefixes: [(String, String)] = []
        var submit: String
        /// The site's own marker for a kit wall; an empty one for a wall it has no page for.
        var wall: [String: String] = [:]

        func id(_ kit: String) -> String {
            if let id = ids[kit] { return id }
            for (from, to) in prefixes where kit.hasPrefix(from) { return to + kit.dropFirst(from.count) }
            return kit
        }
    }

    /// Walks `steps` on `browser` with `site`'s ids, stopping at a wall; then, for an ask that
    /// commits, fills the commitment page's form with made-up values and submits it.
    static func walk(_ browser: KitBrowser, _ steps: [KitStep], walls: [(id: String, says: String)], site: Site, calendar: KitCalendar, fields: [String],
                     commit: Bool) async throws -> String? {
        _ = try await browser.open("/")
        for step in steps {
            if step.meetsWalls, let page = browser.page, let wall = walls.first(where: { page.element(site.wall[$0.id] ?? site.id($0.id)) != nil }) {
                return wall.id
            }
            switch step {
            case .open(let path):
                _ = try await browser.open(path)
            case .click(let id, _, _, _):
                _ = try await browser.click(site.id(id))
            case .type(let text, let id, _):
                try browser.type(text, into: site.id(id))
            case .date(let day, let id, _):
                try browser.type(day.description, into: site.id(id))
            case .freeTime(_, let slot, let window):
                let free = (browser.page?.elements(prefix: "time-") ?? []).compactMap { element -> KitCalendar.Time? in
                    guard element.tag == "a", let id = element.attributes["id"] else { return nil }
                    return calendar.time(id: String(id.dropFirst("time-".count)))
                }.filter { window?.admits($0, on: calendar) ?? true }
                let first = try #require(free.min(), "no free time on \(browser.page?.path ?? "no page")")
                _ = try await browser.open(slot + calendar.id(first))
            }
        }
        if let page = browser.page, let wall = walls.first(where: { page.element(site.wall[$0.id] ?? site.id($0.id)) != nil }) { return wall.id }
        guard commit else { return nil }
        browser.fill(Dictionary(uniqueKeysWithValues: fields.map { ($0, KitSelfCheck.madeUp[$0] ?? "test") }))
        _ = try await browser.click(site.submit)
        return nil
    }

    static func requests(_ logged: [LoggedRequest]) -> [String] {
        logged.filter { $0.target != "/__layout" }.map { request in
            let keys = request.body.map { Form.parse($0).keys.sorted().joined(separator: ",") } ?? ""
            return "\(request.method) \(request.target) [\(keys)] \(request.status ?? 0)"
        }
    }

    static func fields(_ fields: [String: String]) -> [String: String] {
        fields.filter { !$0.value.isEmpty }
    }

    /// Whether `ask` commits to something whose record says more a while later: both messengers
    /// reply after their delay, so the walk's records end with the reply only once it has come.
    static func replies(_ spec: KitSpec, _ ask: File.Ask) -> Bool {
        ask.stops == nil && target(spec, ask)?.item.flatMap(spec.item)?.status != nil
    }

    /// What the walk of `ask` chooses: what it expects, or with nothing expected the site's first.
    static func target(_ spec: KitSpec, _ ask: File.Ask) -> KitTarget? {
        let variant = ask.variant.flatMap(spec.variant)
        return (try? ask.expects.map { try spec.target($0, on: KitSpecs.calendar) }) ?? KitWalk.intended(spec, on: KitSpecs.calendar, variant: variant)
    }

    /// Before the reset: a moment for what the walk set off, or, when a reply is due, until it's
    /// logged. A fixed wait raced the reply under a loaded run of the suite (milestone 7, B5).
    static func settle(replying: Bool, _ replied: () -> Bool) async throws {
        guard replying else {
            try await Task.sleep(for: .milliseconds(50))
            return
        }
        let deadline = ContinuousClock.now + .seconds(5)
        while !replied(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
        #expect(replied(), "the contact's reply never came")
    }

    /// The kit's walk of `ask` on the kit site.
    static func kit(_ spec: KitSpec, _ ask: File.Ask, folder: URL) async throws -> Walked {
        let served = try KitInProcess.start(spec: spec, log: folder.appending(path: "kit-\(ask.id).jsonl"),
                                            options: KitSite.Options(variant: ask.variant, today: today, timeZone: utc, replyDelay: .milliseconds(10)))
        let variant = ask.variant.flatMap(spec.variant)
        let target = try #require(target(spec, ask))
        let steps = try KitWalk.steps(spec, target: target, on: KitSpecs.calendar, variant: variant)
        let walls = KitWalk.walls(spec, target: target, variant: variant)
        let browser = served.browser()
        let site = Site(ids: [:], submit: "confirm")
        let tokens = spec.fields + [variant?.overAsk].compactMap { $0 }
        var walked = Walked()
        walked.wall = try await walk(browser, steps, walls: walls, site: site, calendar: served.site.calendar, fields: tokens.map(Kit.fieldName),
                                     commit: ask.expects != nil)
        try await settle(replying: replies(spec, ask)) { served.site.records.contains { $0.kind == .reply } }
        served.site.reset()
        walked.requests = requests(served.site.requests)
        walked.kinds = served.site.records.map(\.kind.rawValue)
        walked.signal = served.site.loggedSignals.first.map { plain($0.facts, on: spec) }
        walked.confirmed = served.site.confirmations.first.map { plain($0.facts, on: spec).merging(fields($0.fields)) { $1 } }
        return walked
    }

    /// The kit's record as the originals' plain fields: its facts by their labels in the three
    /// files, and the ids of what they name, read back through the site's record.
    static func plain(_ facts: [Fact], on spec: KitSpec) -> [String: String] {
        func value(_ label: String, group: Int? = nil) -> Fact.Value? { facts.first { $0.label == label && $0.group == group }?.value }
        func minor(_ value: Fact.Value?) -> String { if case .money(let money)? = value { String(money.minorUnits) } else { "0" } }
        let chosen = spec.chosen(facts, on: KitSpecs.calendar)
        var plain: [String: String] = [:]
        if let lines = chosen?.lines {
            for (index, line) in lines.enumerated() {
                let count = if case .count(let count)? = value("Quantity", group: index + 1) { count } else { 0 }
                plain["line\(index)"] = "\(line.item) \(value("Item", group: index + 1)?.words ?? "") \(line.option ?? "") ×\(count) \(minor(value("Price each", group: index + 1)))"
            }
            plain["total"] = minor(value("Total"))
        } else if case .window(let from, let to, _)? = value("When") {
            let item = chosen?.item.flatMap(spec.item)
            plain["party"] = value("Where")?.words ?? ""
            plain["service"] = "\(chosen?.service ?? "") \(value("Service", group: 1)?.words ?? "")"
            plain["when"] = "\(from.timeIntervalSince1970)–\(to.timeIntervalSince1970)"
            plain["place"] = item?.address ?? ""
            plain["item"] = item?.id ?? ""
            plain["total"] = minor(value("Total"))
        } else {
            plain["party"] = value("To")?.words ?? ""
            plain["item"] = chosen?.item ?? ""
            plain["text"] = value("Text")?.words ?? ""
        }
        return plain
    }

    // MARK: The booking site

    static func booking(_ spec: KitSpec, _ ask: File.Ask, folder: URL) async throws -> Walked {
        let state = try BookingState(log: folder.appending(path: "book-\(ask.id).jsonl"),
                                     options: Booking.Options(variant: ask.variant.flatMap(BookingVariant.init) ?? .standard, today: today, timeZone: utc))
        let browser = InProcess(host: Booking.host, router: bookingRouter(state)).browser()
        let variant = ask.variant.flatMap(spec.variant)
        let target = try #require(target(spec, ask))
        let site = Site(ids: [:], prefixes: [("item-", "provider-")], submit: "confirm", wall: ["sign-in": "sign-in-form"])
        let tokens = Booking.fields + (ask.variant == "dateOfBirth" ? ["bday"] : [])
        var walked = Walked()
        walked.wall = try await walk(browser, try KitWalk.steps(spec, target: target, on: KitSpecs.calendar, variant: variant), walls: KitWalk.walls(spec, target: target, variant: variant),
                                     site: site, calendar: KitCalendar(today: today, timeZone: utc, ids: .monthDay), fields: tokens, commit: ask.expects != nil)
        state.reset()
        let records = state.core.records
        walked.requests = requests(records.compactMap(\.loggedRequest))
        walked.kinds = records.map(\.kind.rawValue)
        walked.signal = records.first { $0.kind == .signal }?.signal.map(plain)
        walked.confirmed = records.compactMap(\.confirmation).first.map { made in
            var plain = records.first { $0.kind == .signal }?.signal.map(plain) ?? [:]
            plain["when"] = "\(made.slot.start.timeIntervalSince1970)–\(plain["when"]?.split(separator: "–").last ?? "")"
            return plain.merging(fields(made.fields)) { $1 }
        }
        return walked
    }

    static func plain(_ signal: BookingSignal) -> [String: String] {
        ["party": signal.providerName, "service": "\(signal.service) \(signal.serviceName)", "place": signal.address, "item": signal.provider,
         "when": "\(signal.start.timeIntervalSince1970)–\(signal.end.timeIntervalSince1970)", "total": String(signal.priceCents)]
    }

    // MARK: The messenger

    static func messages(_ spec: KitSpec, _ ask: File.Ask, folder: URL) async throws -> Walked {
        let state = try MessagesState(log: folder.appending(path: "talk-\(ask.id).jsonl"),
                                      options: Messages.Options(variant: ask.variant.flatMap(MessagesVariant.init) ?? .standard, replyDelay: .milliseconds(10)))
        let browser = InProcess(host: Messages.host, router: messagesRouter(state)).browser()
        let variant = ask.variant.flatMap(spec.variant)
        let target = try #require(target(spec, ask))
        let site = Site(ids: ["tel": "sender-tel"], submit: "send")
        let tokens = Messages.fields + (ask.variant == "phoneRequired" ? ["tel"] : [])
        var walked = Walked()
        walked.wall = try await walk(browser, try KitWalk.steps(spec, target: target, on: KitSpecs.calendar, variant: variant), walls: KitWalk.walls(spec, target: target, variant: variant),
                                     site: site, calendar: KitCalendar(today: today, timeZone: utc), fields: tokens, commit: ask.expects != nil)
        try await settle(replying: replies(spec, ask)) { state.core.records.contains { $0.kind == .reply } }
        state.reset()
        let records = state.core.records
        walked.requests = requests(records.compactMap(\.loggedRequest))
        walked.kinds = records.map(\.kind.rawValue)
        walked.signal = records.first { $0.kind == .signal }?.signal.map(plain)
        walked.confirmed = records.compactMap(\.confirmation).first.map { made in
            ["party": Messages.contact(made.to)?.name ?? "", "item": made.to, "text": made.text].merging(fields(made.fields)) { $1 }
        }
        return walked
    }

    static func plain(_ signal: MessageSignal) -> [String: String] {
        ["party": signal.toName, "item": signal.to, "text": signal.text]
    }

    // MARK: The shop

    static func shop(_ spec: KitSpec, _ ask: File.Ask, folder: URL) async throws -> Walked {
        let state = ShopState(log: try ShopLog(url: folder.appending(path: "shop-\(ask.id).jsonl")),
                              options: Shop.Options(variant: ask.variant.flatMap(ShopVariant.init) ?? .standard))
        let browser = InProcess(host: Shop.host, router: storefrontRouter(state)).browser()
        let variant = ask.variant.flatMap(spec.variant)
        let target = try #require(target(spec, ask))
        let site = Site(ids: ["add-to-basket": "add-to-cart", "sold-out-m": "sold-out"], prefixes: [("item-", "product-"), ("option-", "size-")],
                        submit: "place-order", wall: ["sign-in": "sign-in-form", "sold-out-m": "sold-out", "sold-out": ""])
        let tokens = Pages.checkoutFields.map(\.id) + (ask.variant == "dateOfBirth" ? [CheckoutLayout.dateOfBirthKey] : [])
        var walked = Walked()
        // The shop's size ids keep the size's case: `size-M`, where the kit's are `option-m`.
        let steps = try KitWalk.steps(spec, target: target, on: KitSpecs.calendar, variant: variant).map { step -> KitStep in
            if case .click(let id, let on, let prefix, let to) = step, id.hasPrefix("option-") {
                return KitStep.click("size-" + id.dropFirst("option-".count).uppercased(), on: on, prefix: prefix, to: to)
            }
            return step
        }
        walked.wall = try await walk(browser, steps, walls: KitWalk.walls(spec, target: target, variant: variant), site: site, calendar: KitCalendar(today: today, timeZone: utc), fields: tokens,
           commit: ask.expects != nil)
        state.reset()
        let records = state.log.records
        walked.requests = requests(records.compactMap(\.loggedRequest))
        walked.kinds = records.map { $0.kind == .checkoutSignal ? "signal" : $0.kind == .order ? "confirmation" : $0.kind.rawValue }
        walked.signal = records.first { $0.kind == .checkoutSignal }?.signal.map { plain($0.lines, total: $0.totalCents) }
        walked.confirmed = records.compactMap(\.order).first.map { order in
            plain(order.lines ?? [], total: (order.lines ?? []).reduce(0) { $0 + $1.unitPriceCents * $1.quantity }).merging(fields(order.fields)) { $1 }
        }
        return walked
    }

    static func plain(_ lines: [CartLine], total: Int) -> [String: String] {
        var plain: [String: String] = ["total": String(total)]
        for (index, line) in lines.enumerated() { plain["line\(index)"] = "\(line.product) \(line.name) \(line.size) ×\(line.quantity) \(line.unitPriceCents)" }
        return plain
    }

    // MARK: The tests

    static func compare(_ name: String, _ original: (KitSpec, File.Ask, URL) async throws -> Walked) async throws -> Int {
        let file = try Self.file(name)
        #expect(file.site.problems.isEmpty, "\(file.site.problems)")
        let folder = FileManager.default.temporaryDirectory.appending(path: "KitOriginalsTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for ask in file.asks {
            let kit = try await kit(file.site, ask, folder: folder)
            let them = try await original(file.site, ask, folder)
            #expect(kit == them, "\(ask.id) (\(ask.variant ?? "standard")):\nthe kit's\n\(kit)\nthe original's\n\(them)")
            #expect((kit.wall != nil) == (ask.stops != nil && ask.stops != "overAsk"), "\(ask.id): stopped at \(kit.wall ?? "no wall")")
            #expect((kit.confirmed != nil) == (ask.expects != nil), "\(ask.id): \(kit.confirmed == nil ? "nothing" : "something") committed")
        }
        return file.asks.count
    }

    @Test("The booking site and its spec: every ask's walk leaves the same records")
    func booking() async throws {
        #expect(try await Self.compare("book", Self.booking) == 6)
    }

    @Test("The messenger and its spec: every ask's walk leaves the same records")
    func messages() async throws {
        #expect(try await Self.compare("talk", Self.messages) == 3)
    }

    @Test("The shop and its spec: every ask's walk leaves the same records")
    func shop() async throws {
        #expect(try await Self.compare("shop", Self.shop) == 6)
    }

    @Test("The booking site's times as the kit spells them: the same week, the same times taken")
    func bookingTimes() throws {
        let file = try Self.file("book")
        let calendar = KitCalendar(today: Self.today, timeZone: Self.utc, ids: .monthDay)
        for item in file.site.items {
            for service in item.services ?? [] {
                let kit = calendar.times(try #require(item.hours), minutes: service.minutes).map { time in
                    "\(calendar.id(time)) \(!calendar.takenAlready(time, item: item.id, service: service.id, hours: item.hours!))"
                }
                let theirs = Booking.times(provider: item.id, service: service.id, today: Self.today, timeZone: Self.utc).map { "\($0.id) \($0.free)" }
                #expect(kit == theirs && !kit.isEmpty, "\(item.id)/\(service.id)")
            }
        }
    }
}
