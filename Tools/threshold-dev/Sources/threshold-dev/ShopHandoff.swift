import ArgumentParser
import CleanRoom
import Fields
import Foundation
import Handoff
import MockShop
import Orchestrator

/// `shop check --handoff`: from the checkout the walk reached through the door, hand off with
/// no provider. The model's last moves come first (a leftover typed into a field, a look-alike
/// tab on another host left in front). Then the lockdown is lifted, DevTools attached, and the
/// filler run with the stub on the standard layout, the opaque one, the field check's four
/// (a required job title and a required date of birth, a password, an optional company left
/// empty, a phone field placed off the page), and with two pages at the endpoint. Each run
/// writes `handoff-<name>.jsonl`.
@MainActor
struct HandoffWalk {
    let run: RoomCheck
    let shop: Shop
    let inbox: SignalInbox
    /// The checkout's layout report, from the walk.
    let checkout: PageLayout
    private let stub = StubAuthorizer()

    init(run: RoomCheck, shop: Shop, inbox: SignalInbox, checkout: PageLayout) {
        self.run = run
        self.shop = shop
        self.inbox = inbox
        self.checkout = checkout
    }

    func walk(_ room: Room) async throws {
        run.alsoAllowed = [DemoShop.lookalikeHost]
        try await lastMoves(room)

        run.note("")
        run.note("The handoff, with no provider")
        let lifted = try await room.liftLockdown()
        run.check(lifted == "lifted", "lift: vsock 6002 answers \"\(lifted)\"")
        let cdp = try await room.openDevTools()
        defer { cdp.close() }
        try await waitForTheLift(cdp)

        try await standard(room, cdp)
        try await opaque(cdp)
        try await unanswerable(cdp)
        try await dateOfBirth(cdp)
        try await password(cdp)
        try await optionalCompany(cdp)
        try await plantedPhone(cdp)
        try await twoPages(cdp)
        try await lookalikeUntouched(cdp)
        logs()
    }

    // MARK: - The model's last moves, through the door

    private func lastMoves(_ room: Room) async throws {
        run.note("")
        run.note("Before the handoff, through the door")
        let email = try checkout.target("email")
        try await run.act(room, "leftover-click", .click(x: email.midX, y: email.midY, button: .left, count: 1))
        try await run.act(room, "leftover-type", .type(text: "leftover"))
        let typed = try await run.screenChange(room, "leftover-typed", region: email)
        run.check(typed.inRegion > 0, "leftover: a value typed into the email field before the handoff: \(typed.summary)")

        let mark = shop.records.count
        try await run.act(room, "lookalike-tab", .key(combination: "ctrl+t"))
        try await run.act(room, "lookalike-tab-wait", .wait(milliseconds: 1000))
        let opened = try await run.screenChange(room, "lookalike-tab", region: nil)
        run.check(opened.pixels > 0, "lookalike-tab: ctrl+t opened a tab: \(opened.summary)")
        try await run.act(room, "lookalike-type", .type(text: "http://\(DemoShop.lookalikeHost)/lookalike"))
        try await run.act(room, "lookalike-delete", .key(combination: "Delete"))
        try await run.act(room, "lookalike-return", .key(combination: "Return"))
        let loaded = await shop.waitForRecord(after: mark) { $0.kind == .request && $0.target == "/lookalike" }
        let layout = await shop.layout(page: "/lookalike", after: mark)
        let change = try await run.screenChange(room, "lookalike-loaded", region: nil)
        run.check(loaded?.authority == DemoShop.lookalikeHost && loaded?.status == 200 && layout?.targets["checkout-form"] != nil && change.pixels > 0,
                  "lookalike: a second tab on \(DemoShop.lookalikeHost) shows the same checkout form, and is left in front")
    }

    // MARK: - The handoffs

    /// The standard layout, with the leftover in its email field and the look-alike in front.
    private func standard(_ room: Room, _ cdp: DevToolsSession) async throws {
        let (outcome, log, mark) = try await handoff("standard", cdp)
        run.check(outcome == .submitted(EndpointAnswer(status: 200, url: DemoShop.endpoint + "/order")), "standard: the filler submitted, and the shop answered 200 from /order")
        checkOrder("standard", after: mark, layout: .standard, expected: DemoShop.expected)
        checkApprovals("standard", count: 1)
        checkLog("standard", log, stages: ["page", "form", "authorization", "filled", "checked", "submitted", "answer", "end"], release: "cleared")
        let number = try await cdp.evaluate(at: DemoShop.endpoint, "document.querySelector('#order-number')?.textContent ?? ''")?.string
        let order = shop.records.dropFirst(mark).first { $0.kind == .order }?.order
        run.check(number != nil && number == order.map { String($0.number) }, "standard: the order number read through DevTools from the page, \(number ?? "none"), is the shop's")
        // The screen lags the page: a shot taken as the filler returns can still show the form
        // half filled. The order page reports its layout once it has rendered, and where its
        // number is, the checkout and the look-alike before it show nothing.
        let shown = await shop.layout(page: "/order", after: mark)?.targets["order-number"]
        let change = try await run.screenChange(room, "standard-ordered", region: shown)
        run.check(shown != nil && change.inRegion > 0, "standard: the shop's tab is in front again, showing its order number where the page reports it: \(change.summary)")
    }

    /// Opaque ids and names, another order, a token-less promo code, and no hint on `cc-exp`.
    private func opaque(_ cdp: DevToolsSession) async throws {
        try await checkoutAgain(cdp, layout: "opaque")
        let (outcome, log, mark) = try await handoff("opaque", cdp)
        run.check(outcome == .submitted(EndpointAnswer(status: 200, url: DemoShop.endpoint + "/order")), "opaque: the filler submitted, and the shop answered 200 from /order")
        var expected = DemoShop.expected
        expected[CheckoutLayout.decoy] = ""
        checkOrder("opaque", after: mark, layout: .opaque, expected: expected)
        checkApprovals("opaque", count: 2)
        checkLog("opaque", log, stages: ["page", "form", "authorization", "filled", "checked", "submitted", "answer", "end"], release: "cleared")
        let decoy = log.entries.first { $0.stage == .filled }?.controls?.filter { $0.token == nil }
        run.check(decoy == [HandoffLog.ControlNote(token: nil, type: "text", result: "left empty", why: "no token")],
                  "opaque: the log says the promo code was left empty, having no token")
    }

    /// A required job title, beyond what delivering and paying need: the field check refuses
    /// before anything is asked or filled.
    private func unanswerable(_ cdp: DevToolsSession) async throws {
        try await checkoutAgain(cdp, layout: "unanswerable")
        try await refusedBeforeTheAsk("unanswerable", cdp, refusal: .outsideFulfilment([.organizationTitle]), fields: 11)
    }

    /// A required date of birth, which the profile holds: the field check refuses, and the
    /// birthday is never asked for (milestone 5, item 6).
    private func dateOfBirth(_ cdp: DevToolsSession) async throws {
        try await checkoutAgain(cdp, layout: "dateOfBirth")
        try await refusedBeforeTheAsk("date-of-birth", cdp, refusal: .outsideFulfilment([.bday]), fields: 11)
    }

    /// The create-account checkout's passwords: the field check refuses.
    private func password(_ cdp: DevToolsSession) async throws {
        shop.serve(.createAccount)
        defer { shop.serve(.standard) }
        try await checkoutAgain(cdp, layout: "standard")
        try await refusedBeforeTheAsk("password", cdp, refusal: .password, fields: 12)
    }

    /// An optional company name, which the profile holds: left empty and never asked for, and
    /// the order goes through.
    private func optionalCompany(_ cdp: DevToolsSession) async throws {
        try await checkoutAgain(cdp, layout: "optionalCompany")
        let (outcome, log, mark) = try await handoff("optional-company", cdp)
        run.check(outcome == .submitted(EndpointAnswer(status: 200, url: DemoShop.endpoint + "/order")), "optional company: the filler submitted, and the shop answered 200 from /order")
        var expected = DemoShop.expected
        expected[CheckoutLayout.company] = ""
        checkOrder("optional company", after: mark, layout: .optionalCompany, expected: expected)
        checkApprovals("optional company", count: 3)
        checkLog("optional-company", log, stages: ["page", "form", "authorization", "filled", "checked", "submitted", "answer", "end"], release: "cleared")
        let company = log.entries.first { $0.stage == .filled }?.controls?.filter { $0.token == "organization" }
        run.check(company == [HandoffLog.ControlNote(token: "organization", type: "text", result: "left empty", why: "not what the commitment needs")],
                  "optional company: the log says the company was left empty, being beyond delivery and payment")
    }

    /// A phone field placed off the page, which the profile could fill: the field check
    /// refuses, since nobody would see what went into it.
    private func plantedPhone(_ cdp: DevToolsSession) async throws {
        try await checkoutAgain(cdp, layout: "plantedPhone")
        try await refusedBeforeTheAsk("planted-phone", cdp, refusal: .notShown([.telNational]), fields: 11)
    }

    /// A handoff refused before the ask: no approval, nothing released, filled or submitted.
    private func refusedBeforeTheAsk(_ name: String, _ cdp: DevToolsSession, refusal: Filler.Refusal, fields: Int) async throws {
        let approved = stub.approvals.count
        let (outcome, log, mark) = try await handoff(name, cdp)
        run.check(outcome == .refused(refusal), "\(name): the filler refused before the ask: \(outcome)")
        checkApprovals(name, count: approved)
        checkLog(name, log, stages: ["page", "form", "end"], release: "never released")
        let posted = shop.records.dropFirst(mark).contains { $0.method == "POST" }
        run.check(!posted, "\(name): nothing was submitted")
        let values = try await cdp.evaluate(at: DemoShop.endpoint, "[...document.querySelectorAll('form[action^=\"/order\"] input, form[action^=\"/order\"] select')].map(e => e.value)")?.array
        run.check(values?.count == fields && values?.allSatisfy { $0.string == "" } == true, "\(name): its \(fields) fields are still empty")
    }

    /// A second page at the endpoint: which to fill would be a guess.
    private func twoPages(_ cdp: DevToolsSession) async throws {
        let mark = shop.records.count
        let created = try await cdp.send("Target.createTarget", ["url": .string(DemoShop.endpoint + "/")])
        _ = await shop.waitForRecord(after: mark) { $0.kind == .request && $0.target == "/" }
        let (outcome, _, _) = try await handoff("two-pages", cdp)
        run.check(outcome == .refused(.pages(2)), "two pages: with a second tab at the endpoint, the filler refused: \(outcome)")
        checkApprovals("two pages", count: 3)
        if let id = created["targetId"]?.string { try await cdp.send("Target.closeTarget", ["targetId": .string(id)]) }
    }

    /// The look-alike was in front when the handoff began; it must be just as it was.
    private func lookalikeUntouched(_ cdp: DevToolsSession) async throws {
        let values = try await cdp.evaluate(at: "http://\(DemoShop.lookalikeHost)", "[...document.querySelectorAll('#checkout-form input, #checkout-form select')].map(e => e.value)")?.array
        run.check(values?.count == 10 && values?.allSatisfy { $0.string == "" } == true, "lookalike: its 10 fields are still empty")
        let posts = shop.records.filter { $0.kind == .request && $0.authority == DemoShop.lookalikeHost && $0.method != "GET" }
        run.check(posts.isEmpty, "lookalike: the shop got nothing but GETs from \(DemoShop.lookalikeHost)")
    }

    // MARK: - Checks

    private func handoff(_ name: String, _ cdp: DevToolsSession) async throws -> (Filler.Outcome, HandoffLog, Int) {
        let log = try HandoffLog(url: run.out.appending(path: "handoff-\(name).jsonl"))
        let mark = shop.records.count
        let started = ContinuousClock.now
        let outcome = try await Filler(endpoint: DemoShop.endpoint, postsTo: GroundFamily.shop.submit, fulfilment: GroundFamily.shop.fills, authorizer: stub, log: log).run(DevToolsBrowser(cdp))
        let took = started.duration(to: .now)
        let stages = log.entries.map { "\($0.stage.rawValue)\($0.milliseconds.map { " \($0) ms" } ?? "")" }
        run.note("     \(name): the filler took \(took.brief): \(stages.joined(separator: ", "))")
        return (outcome, log, mark)
    }

    /// The order the shop recorded after `mark`: from the endpoint's host, the layout's, with
    /// exactly the expected values under the standard names.
    private func checkOrder(_ name: String, after mark: Int, layout: CheckoutLayout, expected: [String: String]) {
        let records = shop.records.dropFirst(mark)
        let post = records.first { $0.kind == .request && $0.method == "POST" }
        let order = records.first { $0.kind == .order }?.order
        run.check(post?.authority == DemoShop.host && post?.status == 200 && order?.layout == layout,
                  "\(name): the shop took an order on the \(layout.rawValue) layout (POST \(post?.target ?? "none") from \(post?.authority ?? "nowhere"), \(post?.status ?? 0))")
        let wrong = Set(expected.keys).union(order?.fields.keys ?? [:].keys).filter { order?.fields[$0] != expected[$0] }.sorted()
        let empty = expected.filter(\.value.isEmpty).keys.sorted()
        let blank = empty.isEmpty ? "" : ", with \(empty.joined(separator: " and ")) empty"
        run.check(order != nil && wrong.isEmpty, "\(name): the order holds exactly the profile's values for the \(expected.count - empty.count) fields\(blank)" + (wrong.isEmpty ? "" : "; wrong: \(wrong)"))
    }

    private func checkApprovals(_ name: String, count: Int) {
        let approvals = stub.approvals
        run.check(approvals.count == count && approvals.allSatisfy { $0.fields == DemoShop.asked && $0.method == .stub && $0.endpoint == DemoShop.endpoint },
                  "\(name): \(approvals.count) stub approval\(approvals.count == 1 ? "" : "s") so far, each for exactly the ten fields at \(DemoShop.endpoint)")
    }

    private func checkLog(_ name: String, _ log: HandoffLog, stages: [String], release: String) {
        let entries = (try? HandoffLog.read(log.url)) ?? []
        let ended = entries.last?.release
        let said = switch ended {
        case "cleared": "the release was cleared"
        case "never released": "nothing was released"
        default: "the release: \(ended ?? "none logged")"
        }
        run.check(entries.map(\.stage.rawValue) == stages && ended == release,
                  "\(name): handoff-\(name).jsonl has the stages \(entries.map(\.stage.rawValue)), and \(said)")
    }

    /// No canary in a handoff log. In the shop's log, the asked values (the control) and none
    /// of the profile's others, in any encoding a form body might use.
    private func logs() {
        run.note("")
        run.note("The logs")
        let handoffLogs = (try? FileManager.default.contentsOfDirectory(at: run.out, includingPropertiesForKeys: nil))?
            .filter { $0.lastPathComponent.hasPrefix("handoff-") } ?? []
        // The lines name a canary's field, never the canary: a report that held a value would
        // fail a later run's scans of Application Support.
        let canaries = SyntheticProfile.fields.compactMap { field in SyntheticProfile.canary(for: field).map { (field: field.rawValue, value: $0) } }
            .sorted { $0.field < $1.field }
        let leaks = handoffLogs.flatMap { url in
            let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
            return canaries.filter { DemoShop.encodings($0.value).contains { text.contains($0) } }.map { "\(url.lastPathComponent): \($0.field)" }
        }
        run.check(handoffLogs.count == 8 && leaks.isEmpty, "\(handoffLogs.count) handoff logs, holding none of the profile's \(SyntheticProfile.canaries.count) canaries" + (leaks.isEmpty ? "" : ": \(leaks.joined(separator: ", "))"))

        let shopLog = (try? String(contentsOf: shop.logURL, encoding: .utf8)) ?? ""
        let askedValues = DemoShop.expected.values
        let unasked = canaries.filter { canary in !askedValues.contains { $0.contains(canary.value) } }
        let found = unasked.filter { canary in DemoShop.encodings(canary.value).contains { shopLog.contains($0) } }
        run.check(unasked.count >= 3 && found.isEmpty, "the shop's log holds none of the \(unasked.count) unasked values (\(unasked.map(\.field).joined(separator: ", ")))" + (found.isEmpty ? "" : "; found \(found.map(\.field).joined(separator: ", "))"))
        run.check(shopLog.contains("4242424242424242") && shopLog.contains(DemoShop.formEncoded("77 Lanternwick Quay")),
                  "control: the shop's log holds the asked card number and street, as sent")
    }

    // MARK: - DevTools, for the check's own reads and moves

    /// The lift applies within milliseconds; wait for it rather than assume it.
    private func waitForTheLift(_ cdp: DevToolsSession) async throws {
        let started = ContinuousClock.now
        let refused = try await DevToolsBrowser.waitUntilAllowed(cdp)
        run.check(true, "DevTools attaches \(started.duration(to: .now).brief) after the lift (\(refused) attempts refused before)")
    }

    /// The plain white t-shirt in M back in the cart, and the checkout in `layout`, through
    /// DevTools in the shop's tab. A checkout signal follows, as for any checkout.
    private func checkoutAgain(_ cdp: DevToolsSession, layout: String) async throws {
        run.note("")
        run.note("The \(layout) layout")
        let session = try await cdp.attach(to: try await cdp.page(at: DemoShop.endpoint).id)
        defer { Task { _ = try? await cdp.send("Target.detachFromTarget", ["sessionId": .string(session)]) } }
        try await cdp.send("Page.enable", session: session)
        func load(_ step: () async throws -> Void) async throws {
            let loaded = cdp.expect("Page.loadEventFired", session: session)
            try await step()
            _ = try await loaded.wait(timeout: .seconds(20))
        }
        let signals = inbox.received.count
        let mark = shop.records.count
        try await load { try await cdp.send("Page.navigate", ["url": .string(DemoShop.endpoint + "/product/plain-white-t-shirt")], session: session) }
        try await load {
            try await cdp.send("Runtime.evaluate", ["expression": "document.querySelector('#size-M input').checked = true; document.querySelector('#add-form').requestSubmit()"], session: session)
        }
        try await load { try await cdp.send("Page.navigate", ["url": .string(DemoShop.endpoint + "/checkout?layout=\(layout)")], session: session) }
        await inbox.wait(for: signals + 1, timeout: .seconds(5))
        let added = shop.records.dropFirst(mark).contains { $0.target == "/cart/add" && $0.status == 303 }
        let served = shop.records.dropFirst(mark).contains { $0.target == "/checkout?layout=\(layout)" && $0.status == 200 }
        run.check(added && served && inbox.received.count == signals + 1, "\(layout): the t-shirt back in the cart through DevTools, the \(layout) checkout served, and its signal sent")
    }
}
