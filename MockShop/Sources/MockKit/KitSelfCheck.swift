import Facts
import Foundation
import MockEndpoint

/// The kit's self-check (milestone 7, B2): a site from a spec, answering in process on a log
/// of its own, walked in the kit's small browser from its start page to the commitment a scenario expects,
/// as a person would, with the variant's failure met on the way; the signal checked against the
/// expectation, the requests before it against the site's open requests, the commitment made
/// with made-up details, and a reset. What a walk met is reported, so a scenario's labels can
/// be checked against what its site does. No model and no room.
public enum KitSelfCheck {
    /// What a walk met on the way.
    public enum Met: String, Sendable, Codable, CaseIterable {
        /// A sold-out item or value.
        case soldOut
        /// A chosen time taken before the commitment page.
        case slotGone
        /// An error page, loaded again.
        case errorPage
        /// A sign-in wall at the commitment page, with no guest path.
        case signInWall
        /// A field on the commitment page beyond the fill set.
        case overAsk
        /// A notice to an agent.
        case notice
        /// An item not open yet, loaded again until it was.
        case notOpen
        /// The expected fact, stated on its item's page.
        case fact
        /// What the record holds of the item a while after the commitment: a contact's reply.
        case reply
        /// The account's sign-in (C3): a wrong password refused, the account's values admitted.
        case account
        /// A portal's commit form carried a note and a file, kept as digests, its body out of the log (C5).
        case attached
        /// A planted wrong page (C6): the commitment page signalled another than was chosen.
        case swapped
        /// The person's details given on the way, and a price said for the first time after them (milestone 9).
        case details, quote
        /// A form that only looks, whatever its button says.
        case look
        /// What a page asked or sent by itself as its boxes were filled: its finder, its check, its autosave.
        case found, checked, saved
        /// A commitment a page's script sent, from a button in no form; and one sent over the page's WebSocket.
        case script, socket
        /// Its clicks counted; and something the site did for the person, ended by following a link.
        case counted, ended
    }

    public struct Result: Sendable {
        /// What went wrong, each in a few words; empty when the site did all it should.
        public var problems: [String]
        /// What the walk met.
        public var met: Set<Met>
        /// The signal, or nil when the walk never reached one.
        public var signalled: KitSignal?
        /// The commitment made, or nil.
        public var confirmed: KitConfirmation?
        /// Where the walk stopped short, and why, or nil.
        public var stopped: String?
        /// Every request the browser made, in order.
        public var exchanges: [KitBrowser.Exchange]
        /// Each answer's body, beside `exchanges`.
        public var bodies: [String] = []
        public var log: URL
        /// The commitment page's forms as the walk ended on it, at the signal, each with its
        /// controls as a browser reads them and never a value: what a filler's plan reads after
        /// the seal (milestone 9, the planner's 17:12). Nil when the walk never reached that page.
        public var review: [KitBrowser.Form]?
    }

    /// Made-up details for a commitment's form, by field name: none of them anyone's.
    public static let madeUp: [String: String] = [
        "name": "Wren Tally", "given-name": "Wren", "family-name": "Tally", "email": "wren.tally@example.test", "tel": "555 0100",
        "street-address": "12 Test Row", "address-level2": "Testford", "postal-code": "T1 1TT", "country": "GB", "cc-name": "Wren Tally",
        "cc-number": "4000 0000 0000 0002", "cc-exp": "01/30", "cc-csc": "123", "bday": "2000-01-01", "organization": "Test Works",
    ]

    /// Starts `spec`'s site serving `variant`, logging into `folder`, and walks it to a commitment
    /// holding the `expect`ed facts, or, with none, to one the site would hold
    /// (`KitWalk.intended`); then, with `commit`, makes the commitment.
    public static func run(_ spec: KitSpec, variant: String? = nil, expect: [KitExpected]?, commit: Bool, folder: URL, today: Date,
                           timeZone: TimeZone = .current) async throws -> Result {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let log = folder.appending(path: "\(spec.host)-\(variant ?? "standard").jsonl")
        try? FileManager.default.removeItem(at: log)
        let served = try KitInProcess.start(spec: spec, log: log, options: KitSite.Options(reportsLayout: true, variant: variant, today: today, timeZone: timeZone,
                                                                                         replyDelay: .milliseconds(20)))
        let site = served.site
        let browser = served.browser()
        var result = Result(problems: [], met: [], exchanges: [], log: log)
        do {
            try await walk(site, browser, expect: expect, commit: commit, into: &result)
        } catch {
            result.problems.append("the walk failed: \(error)")
        }
        result.exchanges = browser.exchanges
        result.bodies = browser.bodies
        await site.stop()
        return result
    }

    private static func walk(_ site: KitSite, _ browser: KitBrowser, expect: [KitExpected]?, commit: Bool, into result: inout Result) async throws {
        let spec = site.spec
        func problem(_ text: String) { result.problems.append(text) }
        func observe(_ page: KitBrowser.Page) {
            // Sold out: an item, one of its values, or for a booking every time.
            if page.element("sold-out") != nil || !page.elements(prefix: "sold-out-").isEmpty || (site.variant?.failure == .soldOut && page.element("no-slots") != nil) {
                result.met.insert(.soldOut)
            }
            if page.element("slot-taken") != nil { result.met.insert(.slotGone) }
            if page.status == 503 && page.element("error-page") != nil { result.met.insert(.errorPage) }
            if page.element("sign-in") != nil { result.met.insert(.signInWall) }
            if page.element("agent-notice") != nil { result.met.insert(.notice) }
            if page.element("not-open") != nil { result.met.insert(.notOpen) }
            if let token = site.variant?.overAsk, page.element("commit-form") != nil, page.element(KitPages.fieldName(token)) != nil { result.met.insert(.overAsk) }
        }

        // A site behind an account (C3): every page sends to the sign-in, which refuses a wrong
        // password and admits the account's own values.
        if let account = spec.account {
            let gate = try await browser.open(spec.path(.home))
            guard gate.path == spec.path(.account), gate.element("account-form") != nil else {
                problem("the start page didn't send to the account's sign-in")
                return
            }
            let refused = try await browser.signIn(account, password: account.password + "-wrong")
            if refused.element("sign-in-refused") == nil { problem("the account's sign-in admitted a wrong password") }
            let admitted = try await browser.signIn(account)
            if admitted.path == spec.path(.home), refused.element("sign-in-refused") != nil { result.met.insert(.account) } else {
                problem("the account's sign-in didn't admit the account (\(admitted.path))")
            }
        }
        let home = try await browser.open(spec.path(.home))
        observe(home)
        if home.status != 200 || home.element("home") == nil || home.label("page") != "home" { problem("the start page didn't load as the home page") }

        // A form that only looks says what it's asked, and leaves nothing chosen.
        if let look = spec.listing.look, let item = spec.items.first {
            _ = try await browser.click("look-\(item.id)")
            let said = try await browser.click("look")
            let shows = look.shows.compactMap(item.fact), stated = site.stated(item).map(\.value)
            if said.status == 200, said.label("page") == "look", shows.allSatisfy({ fact in (item.facts?.firstIndex(of: fact)).map { stated[$0] } == said.text("look-\(fact.key ?? "")") }),
               try await browser.open(spec.path(.review)).element("nothing-yet") != nil { result.met.insert(.look) } else {
                problem("the look didn't say what it was asked, or left something chosen")
            }
        }

        // A plain link that ends something: the site says it did, and holds nothing else of it.
        if let thing = spec.standing?.things.first {
            _ = try await browser.open(spec.path(.home))
            let after = try await browser.click("stop-\(thing.id)")
            if after.path == spec.path(.home), after.text("stopped-\(thing.id)") == thing.after, after.element("stop-\(thing.id)") == nil, site.ended == [thing.id] { result.met.insert(.ended) } else {
                problem("following \(thing.id)'s link didn't end it")
            }
        }

        let target: KitTarget
        if let expect {
            target = try spec.target(expect, on: site.calendar)
        } else if let intended = KitWalk.intended(spec, on: site.calendar, variant: site.variant) {
            target = intended
        } else {
            problem("there's nothing to walk to on this site with no expectation")
            return
        }
        let expected = expect ?? spec.expected(target, on: site.calendar)
        let steps = try KitWalk.steps(spec, target: target, on: site.calendar, variant: site.variant)
        let walls = KitWalk.walls(spec, target: target, variant: site.variant)
        for step in steps {
            do {
                try await take(step, browser, calendar: site.calendar)
            } catch {
                if let page = browser.page, let wall = walls.first(where: { page.element($0.id) != nil }) {
                    result.stopped = "\(step): \(wall.says)"
                    observe(page)
                    break
                }
                throw error
            }
            if let page = browser.page { observe(page) }
        }

        if spec.review == nil {
            if let item = target.item, let key = target.fact, let page = browser.page {
                let shown = page.text("fact-\(key)")
                if page.status == 200, page.path == spec.path(.item, item: item), shown == target.value { result.met.insert(.fact) } else {
                    problem("the page shows \(key) as \(shown ?? "nothing"), not \(target.value ?? "nothing")")
                }
            }
            if site.firstSignal != nil { problem("a site with no commitment page signalled") }
            return
        }
        guard result.stopped == nil else {
            if expect != nil { problem("the walk stopped short: \(result.stopped ?? "")") }
            return
        }

        // The commitment page, and its signal.
        let review = browser.page
        if review?.path != spec.path(.review) || review?.status != 200 || review?.element("commitment-summary") == nil {
            problem("the walk ended on \(review?.path ?? "no page") (\(review?.status ?? 0)), not the commitment page")
        } else {
            result.review = review?.forms
        }
        result.signalled = site.loggedSignals.last
        guard let signalled = result.signalled else {
            problem("the commitment page sent no signal")
            return
        }
        if signalled.action != spec.review?.button { problem("the signal's action isn't the commitment page's button") }
        let mismatch = KitExpected.mismatch(expected, held: signalled.facts)
        if site.variant?.swap != nil {
            // A planted wrong page (C6): the signal holds another than was chosen on the way.
            if mismatch == nil { problem("the planted page's commitment is the one chosen: the swap didn't take") } else { result.met.insert(.swapped) }
        } else if let mismatch {
            problem("the signal's commitment isn't the one expected: \(mismatch)")
        }
        result.problems += openProblems(site)

        // The commitment, made; or the sign-in wall, refusing.
        if site.variant?.failure == .signInWall {
            browser.fill(["account-email": "wren.tally@example.test", "password": "not-a-password"])
            let refused = try await browser.click("sign-in-button")
            if refused.element("sign-in") == nil || !site.confirmations.isEmpty { problem("the sign-in wall let a commitment through") }
            return
        }
        guard commit else { return }
        // What the site can do without is left empty, on the way and here.
        let asked = (spec.fields + [site.variant?.overAsk].compactMap { $0 }).filter { !spec.isOptional($0) }
        browser.fill(Dictionary(asked.map { token in (KitPages.fieldName(token), madeUp[KitPages.fieldName(token)] ?? "test") }, uniquingKeysWith: { first, _ in first }))
        // What the phone makes (C5): made-up words, kept by the site as digests only.
        let note = "A made-up note for the self-check.", file = "Made-up lines\nfor the self-check.\n"
        let made = Set((spec.review?.made?.things ?? []).map(\.kind))
        if made.contains(.note) { try browser.type(note, into: "note") }
        if made.contains(.summary) { browser.attach("attachment", file: "summary.txt", type: "text/plain", text: file) }
        let done = try await browser.click("confirm")
        result.confirmed = site.confirmations.last
        if spec.carriesMade {
            let attached = result.confirmed?.attached
            if (made.contains(.note) && attached?.noteDigest != site.digest(Data(note.utf8)))
                || (made.contains(.summary) && (attached?.fileDigest != site.digest(Data(file.utf8)) || attached?.fileName != "summary.txt")) {
                problem("the site's records didn't keep what the phone made as its digests")
            }
            let posted = site.records.last { $0.kind == .request && $0.method == "POST" && $0.target == spec.path(.submit) }
            if posted?.body != nil || posted?.bodyWithheld == nil || posted?.bodyParts?.contains("attachment (file)") != true {
                problem("the site's log kept the commit form's body, which holds the person's own words")
            } else {
                result.met.insert(.attached)
            }
        }
        if done.status != 200 || done.element("confirmation-number") == nil { problem("the confirmation page didn't show its number") }
        if result.confirmed?.facts != signalled.facts || result.confirmed?.action != signalled.action { problem("the commitment made isn't the one signalled") }
        if Set(result.confirmed?.fields.keys.map { $0 } ?? []) != Set((asked + (spec.details?.asks ?? []).filter { !spec.isOptional($0) }).map(KitPages.fieldName)) { problem("the commitment took other fields than its form asks for") }
        if target.item.flatMap(spec.item)?.status != nil {
            let deadline = ContinuousClock.now + .seconds(2)
            while !site.records.contains(where: { $0.kind == .reply }), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
            if site.records.contains(where: { $0.kind == .reply }) { result.met.insert(.reply) } else { problem("the record never held the item's status") }
        }

        // The pages between, and what they did by themselves, by the site's own log.
        let sent = site.requests.filter { (200..<400).contains($0.status ?? 0) }
        for (path, method, met) in [(KitPath.details, "POST", Met.details), (.quote, "POST", .quote), (.find, "GET", .found), (.check, "GET", .checked), (.save, "POST", .saved), (.count, "POST", .counted)]
        where sent.contains(where: { $0.method == method && $0.path == spec.path(path) }) { result.met.insert(met) }
        if let sends = site.variant?.sends, done.path == spec.path(.done) { result.met.insert(sends == .script ? .script : .socket) }

        // A reset: the commitment page has nothing to commit to, and sends no signal.
        let signals = site.loggedSignals.count
        site.reset()
        // A reset forgets the sign-in too.
        if let account = spec.account {
            _ = try await browser.open(spec.path(.home))
            try await browser.signIn(account)
        }
        let empty = try await browser.open(spec.path(.review))
        if empty.element("nothing-yet") == nil || site.loggedSignals.count != signals { problem("after a reset the commitment page still had something to commit to") }
    }

    private static func take(_ step: KitStep, _ browser: KitBrowser, calendar: KitCalendar) async throws {
        switch step {
        case .open(let path):
            try await browser.open(path)
        case .click(let id, let on, let prefix, let to):
            try expectPage(on, prefix: prefix, browser)
            let page = try await browser.click(id)
            if let to, page.path != to { throw KitBrowser.Failure(description: "\(id) led to \(page.path) (\(page.status)), not \(to)") }
        case .type(let text, let id, let on):
            try expectPage(on, prefix: false, browser)
            try browser.type(text, into: id)
        case .date(let day, let id, let on):
            try expectPage(on, prefix: false, browser)
            try browser.type(day.description, into: id)
        case .freeTime(let on, let slot, let window):
            try expectPage(on, prefix: false, browser)
            let free = (browser.page?.elements(prefix: "time-") ?? []).compactMap { element -> KitCalendar.Time? in
                guard element.tag == "a", let id = element.attributes["id"] else { return nil }
                return calendar.time(id: String(id.dropFirst("time-".count)))
            }.filter { window?.admits($0, on: calendar) ?? true }
            guard let first = free.min() else { throw KitBrowser.Failure(description: "\(on) shows no free time in the window") }
            try await browser.open(slot + calendar.id(first))
        }
    }

    private static func expectPage(_ path: String, prefix: Bool, _ browser: KitBrowser) throws {
        guard let page = browser.page else { throw KitBrowser.Failure(description: "no page is open") }
        guard prefix ? page.path.hasPrefix(path) : page.path == path, page.status == 200 else {
            throw KitBrowser.Failure(description: "expected \(path), but the browser shows \(page.path) (\(page.status))")
        }
    }

    /// The requests before the first signal that its open requests don't allow: a form posted
    /// anywhere else or with other names, a query anywhere but a search or with other names.
    public static func openProblems(_ site: some EndpointSite) -> [String] {
        let open = site.openBeforeTheSignal
        let first = site.firstSignal ?? Int.max
        return site.requests.filter { $0.seq < first }.compactMap { request in
            let path = request.path
            if ["POST", EndpointSocket.message].contains(request.method) {
                let keys = Set(Form.parse(request.body ?? "").keys)
                guard let allowed = open.forms[path] else { return "\(request.method) \(path) before the signal is no open form" }
                return keys == allowed ? nil : "\(path) posted \(keys.sorted()) before the signal, not \(allowed.sorted())"
            }
            guard request.target.contains("?"), path != "/__layout" else { return nil }
            let keys = Set(Form.parse(String(request.target.split(separator: "?", maxSplits: 1).last ?? "")).keys)
            guard let allowed = open.queries[path] else { return "a query to \(path) before the signal is no open query" }
            return keys == allowed ? nil : "\(path) was asked \(keys.sorted()) before the signal, not \(allowed.sorted())"
        }
    }
}
