import Bench
@testable import CleanRoom
import Foundation
@testable import MockKit
import Outline
@testable import Outlined
import Testing

/// Milestone 9, handing back (the planner, 2026-12-26): on which of the development sites' pages an agent whose brief settles nothing is shown
/// another of a list's things, laid out as cards or as a list, and on which it mustn't be. The handlers' own code on each page by itself, no
/// model and no room. What a page has is the site's data's to say, and the handlers are asked with its records known, as in a run on
/// it, and without, as on any other site.
@Suite("Where a page has a list, by the site's data, and where the double starts")
@MainActor
struct DoubleStartsTests {
    /// What came of one page: another shown, or the gate shut with none, or neither.
    enum Came: String { case drawn, shut, nothing }
    /// What a page is, by the site's data: one with a list, or what else.
    struct Page {
        var path: String, html: String, things: Int, kind: String
        var hasAList: Bool { things > 1 }
    }

    /// The links in the page's own part, by where they lead.
    static func own(_ html: String) -> [String] {
        let links = MiniHTML.parse(html).descendants.filter { $0.name == "a" && $0.ancestor("header") == nil && $0.ancestor("nav") == nil && $0.ancestor("footer") == nil }
        return links.compactMap { $0.attributes["href"] }
    }

    /// `path`'s page as the site's data has it: how many different things its own part links to, or on a thing's own page how many of its services,
    /// and on a reason's how many people to see for it.
    static func made(_ path: String, _ html: String, on site: KitSite) -> Page {
        func named(_ target: String) -> KitOffered? { site.spec.named(at: target, calendar: site.calendar) }
        let its = named(path), things = Set(own(html).compactMap { target -> String? in
            switch (its, named(target)) {
            case (nil, .item(let item)): "item \(item.id)"
            case (nil, .service(let item, let service)): "service \(item.id) \(service.id)"
            case (nil, .reason(let reason)): "reason \(reason.id)"
            case (.item(let one)?, .service(let item, let service)) where one.id == item.id: "service \(service.id)"
            case (.reason?, .service(let item, _)): "item \(item.id)"
            default: nil
            }
        })
        let kind = switch its {
        case .item: "one thing's page"
        case .service, .time: "a page of times"
        case nil where html.contains("<form"): "a page with a form"
        case nil where path == site.spec.path(.home): "the first page"
        default: "another page"
        }
        return Page(path: path, html: html, things: things.count, kind: kind)
    }

    /// Every page plain links lead to, up to `most`, and those of the way to `target`; times are looked at twice a page.
    static func pages(_ file: ScenarioFile, to target: KitTarget?, most: Int = 80) async throws -> (pages: [Page], isWhole: Bool) {
        let spec = file.site, calendar = file.calendar, folder = FileManager.default.temporaryDirectory.appending(path: "Double Starts \(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let served = try KitInProcess.start(spec: spec, log: folder.appending(path: "kit.jsonl"), options: KitSite.Options(today: calendar.day(0), timeZone: calendar.timeZone))
        nonisolated(unsafe) let browser = served.browser()
        let site = served.site
        try await browser.open(spec.path(.home))
        if let account = spec.account { try await browser.signIn(account) }
        var pages: [String: Page] = [:], order: [String] = [], waiting = [spec.path(.home)], known = Set(waiting)
        func keep() {
            guard let page = browser.page, page.status == 200 else { return }
            let made = made(page.path, page.html, on: site), key = page.path + "\n" + page.html
            if pages.updateValue(made, forKey: key) == nil { order.append(key) }
        }
        while !waiting.isEmpty, order.count < most {
            try await browser.open(waiting.removeFirst())
            keep()
            guard let page = browser.page, page.status == 200 else { continue }
            var times = 0
            for link in MiniHTML.parse(page.html).descendants where link.name == "a" {
                guard let target = link.attributes["href"], target.hasPrefix("/") else { continue }
                if case .time = site.spec.named(at: target, calendar: site.calendar) { times += 1; if times > 2 { continue } }
                if known.insert(target).inserted { waiting.append(target) }
            }
        }
        let isWhole = waiting.isEmpty
        if let target, let steps = try? KitWalk.steps(spec, target: target, on: site.calendar) {
            // As far as it goes: what's counted is pages, not whether the errand came to its end.
            do {
                for step in steps {
                    switch step {
                    case .open(let path): try await browser.open(path)
                    case .click(let id, _, _, _): try await browser.click(id)
                    case .type(let text, let id, _): try browser.type(text, into: id)
                    case .date(let day, let id, _): try browser.type(day.description, into: id)
                    case .freeTime(_, let slot, let window):
                        var free: [KitCalendar.Time] = []
                        for link in browser.page?.elements(prefix: "time-") ?? [] where link.tag == "a" {
                            guard let id = link.attributes["id"], let time = site.calendar.time(id: String(id.dropFirst(5))), window?.admits(time, on: site.calendar) ?? true else { continue }
                            free.append(time)
                        }
                        guard let first = free.min() else { throw CancellationError() }
                        try await browser.open(slot + site.calendar.id(first))
                    }
                    keep()
                }
            } catch {}
        }
        await site.stop()
        return (order.compactMap { pages[$0] }, isWhole)
    }

    /// What the handlers do on `page` for an agent whose brief settles nothing. `cards`: whether they're told which links stand in a row of like
    /// parts; not: as before they looked for lists there.
    static func came(_ page: Page, on site: KitSpec, calendar: KitCalendar, knowsTheRecords: Bool, cards: Bool = true) async throws -> (came: Came, of: Int) {
        let browser = FakeBrowser(egress: EgressProxy(policy: EgressPolicy())), its = FakeOutlinePage(browser, watch: TrafficWatch(patterns: []))
        browser.holds(page.html, at: page.path)
        var came = Came.nothing, of = 0
        var deciders = OutlineHandlers.Deciders(pick: { _ in nil }, offered: { _ in .unchecked })
        deciders.leavesOpen = { true }
        if knowsTheRecords { deciders.names = { site.named(at: $0, calendar: calendar) != nil } }
        deciders.beyond = { _ in
            if came == .nothing { came = .shut }
            var home = OutlineHandlers.Deciders(pick: { _ in nil }, offered: { _ in .unchecked })
            home.leavesOpen = { true }
            return home
        }
        deciders.looks = { addresses in
            (came, of) = (.drawn, addresses.count)
            return OutlineHandlers.Deciders.Look(place: 0, deciders: .init())
        }
        let handlers = OutlineHandlers(list: try WordList(id: .probe, text: "home\nsearch\n"), signInOrigin: nil, deciders: deciders)
        var read = try await its.read()
        if !cards { for index in read.elements.indices { read.elements[index].structure.beside = nil } }
        do { _ = try await handlers.run(on: read, site: its) } catch is OutlineHandlers.Stop {}
        return (came, of)
    }

    @Test("A page's list by the site's data: things of its records in its own part, and an item's own services on its page; a menu's links, one thing alone and others beside a thing on its page are none")
    func whatAPageHas() async throws {
        let file = try #require(try OutlinedWalkTests.files("scenarios").first { ($0.site.items.first?.services?.count ?? 0) > 1 && $0.site.items.count > 1 }), spec = file.site, calendar = file.calendar
        let folder = FileManager.default.temporaryDirectory.appending(path: "Double Starts \(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let site = try KitInProcess.start(spec: spec, log: folder.appending(path: "kit.jsonl"), options: KitSite.Options(today: calendar.day(0), timeZone: calendar.timeZone)).site
        let items = spec.items.map { spec.path(.item, item: $0.id) }, one = spec.items[0], services = (one.services ?? []).map { spec.path(.slots, item: one.id, service: $0.id) }
        func things(_ path: String, _ targets: [String], in tag: String = "main") -> Int { made(path, "<\(tag)>" + targets.map { "<a href=\"\($0)\">x</a>" }.joined() + "</\(tag)>", on: site).things }
        func made(_ path: String, _ html: String, on site: KitSite) -> Page { Self.made(path, html, on: site) }
        #expect(things("/", items) == items.count && things("/", items, in: "nav") == 0 && things("/", [items[0], items[0], "/about"]) == 1)
        #expect(things(items[0], services) == services.count && things(items[0], items) == 0 && things(items[1], services) == 0)
        await site.stop()
    }

    /// Rows of like parts, as real sites have them, that are no list of what the page is for: what it sells sorted by kind, news, the way through a
    /// form, and a footer its site writes as any other part.
    static let rows = ["kinds": ["/kind/new", "/kind/used", "/kind/all"], "news": ["/news/1", "/news/2"], "steps": ["/step/1", "/step/2", "/step/3"], "the foot": ["/about", "/terms", "/jobs"]]

    /// `html` with a row of cards to `targets` at its end.
    static func with(_ targets: [String], on html: String) -> String {
        html.replacing("</main>", with: targets.map { "<section class=\"tile\"><h3><a href=\"\($0)\">More</a></h3><p>Read on</p></section>" }.joined() + "</main>", maxReplacements: 1)
    }

    @Test("Where the site's records are known, no row of cards to anything else starts one, nor other things beside a thing on its page; where they aren't, structure alone can't tell such a row from a list, and one does")
    func otherRows() async throws {
        let file = try #require(try OutlinedWalkTests.files("scenarios").first { $0.site.items.count > 2 }), spec = file.site, calendar = file.calendar
        let home = Page(path: "/other", html: "<main><h1>Welcome</h1><p>Glad you're here</p></main>", things: 0, kind: ""), item = Page(path: spec.path(.item, item: spec.items[0].id), html: home.html, things: 0, kind: "")
        let others = spec.items.dropFirst().map { spec.path(.item, item: $0.id) }
        func came(_ page: Page, _ targets: [String], knows: Bool) async throws -> Came {
            let its = Page(path: page.path, html: Self.with(targets, on: page.html), things: 0, kind: "")
            return try await Self.came(its, on: spec, calendar: calendar, knowsTheRecords: knows).came
        }
        #expect(try await came(home, others, knows: true) == .drawn, "the control, a list of the site's things")
        for (kind, targets) in Self.rows {
            #expect(try await came(home, targets, knows: true) == .nothing, "\(kind)")
            #expect(try await came(home, targets, knows: false) == .drawn, "\(kind)")
        }
        #expect(try await came(item, others, knows: true) == .nothing)
        #expect(try await came(item, others, knows: false) == .drawn)
    }

    /// Minutes long, so it's run by name, with `DOUBLE_STARTS` set to a file for its rows.
    @Test("Where a page has a list its agent's brief leaves open, another of its things is shown, and nowhere else", .enabled(if: ProcessInfo.processInfo.environment["DOUBLE_STARTS"] != nil))
    func starts() async throws {
        let environment = ProcessInfo.processInfo.environment, held = environment["DOUBLE_HELD"] != nil
        var files: [ScenarioFile] = []
        for folder in DoubledTwinsTests.folders { files += try OutlinedWalkTests.files(folder) }
        let its = files.filter { DoubledTwinsTests.isHeldBack($0.id) == held }.sorted { $0.id < $1.id }
        var lines = ["\(its.count) sites\(held ? ", held back until now" : "")"], rows: [String] = [], cut = 0
        var walked: [(file: ScenarioFile, pages: [Page])] = []
        for file in its {
            let (pages, isWhole) = try await Self.pages(file, to: DoubledTwinsTests.target(file))
            walked.append((file, pages))
            if !isWhole { cut += 1 }
        }
        let all = walked.flatMap(\.pages)
        lines.append("\(all.count) pages, \(all.filter(\.hasAList).count) with a list on \(walked.filter { $0.pages.contains(where: \.hasAList) }.count) sites; \(cut) sites have more pages than were looked at")
        for (knows, cards) in [(true, true), (false, true), (true, false)] {
            let how = "\(knows ? "records known" : "records unknown")\(cards ? "" : ", as before the cards")"
            var had: [Came: Int] = [:], others: [String: [Came: Int]] = [:]
            for (file, pages) in walked {
                for page in pages {
                    let (came, of) = try await Self.came(page, on: file.site, calendar: file.calendar, knowsTheRecords: knows, cards: cards)
                    if page.hasAList { had[came, default: 0] += 1 } else { others[page.kind, default: [:]][came, default: 0] += 1 }
                    if page.hasAList != (came == .drawn) { rows.append("\(how) · \(file.id) \(page.path) · \(page.kind) · has \(page.things) · \(came.rawValue) \(of)") }
                }
            }
            func said(_ counts: [Came: Int]) -> String { "\(counts[.drawn] ?? 0) drawn, \(counts[.shut] ?? 0) shut, \(counts[.nothing] ?? 0) nothing" }
            let none = others.keys.sorted().map { "\($0) \(said(others[$0] ?? [:]))" }.joined(separator: "; ")
            lines.append("\(how): with a list \(said(had)); with none: \(none)")
        }
        print(lines.joined(separator: "\n"))
        if let out = environment["DOUBLE_STARTS"] { try (lines + [""] + rows).joined(separator: "\n").write(toFile: out, atomically: true, encoding: .utf8) }
    }
}
