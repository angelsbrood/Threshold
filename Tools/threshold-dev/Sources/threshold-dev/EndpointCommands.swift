import ArgumentParser
import Bench
import CleanRoom
import Fields
import Foundation
import Invariants
import Loop
import MockBooking
import MockEndpoint
import MockMessages
import MockShop
import Orchestrator

// MARK: - endpoint

struct EndpointCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "endpoint",
        abstract: "The demo endpoints beyond the shop (milestone 6 breadth): book.threshold.test and talk.threshold.test.",
        subcommands: [Check.self, Frames.self]
    )

    enum Name: String, ExpressibleByArgument, CaseIterable {
        /// The booking site.
        case book
        /// The messenger.
        case talk
    }

    struct Check: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Check one endpoint end to end in one room: its walk to the signal, the narrowing to it, a hold, the commitment, a reset, and its log rule.",
            discussion: """
                Starts the booking site, the messenger and the shop, the booking site and the messenger in check mode, \
                whose pages report where their elements are, and registers all three with the room's egress. Then, \
                through the narrow door, walks the named endpoint to its signal: for book, a haircut at Studio Fennick \
                at the first free time; for talk, a message to Ash. At the signal the room's egress narrows to the \
                endpoint whose signal it was, and the shop must be refused while the endpoint still answers. Then a \
                hold, the commitment itself (the booking form typed with made-up details; the message sent, and Ash's \
                reply), a reset through the control listener, the room's egress, the log file, and the endpoint's \
                log rule with its positive control. Writes numbered screenshots, the three logs and report.txt to \
                --out, and exits non-zero if any check fails.

                Given a scenario's ask by its id instead (milestone 7), from Eval/scenarios or Eval/originals, starts \
                that scenario's kit site, serving the ask's variant, beside the shop (or, for the shop re-expressed, \
                beside the booking site), and walks it as the kit's self-check does, through the narrow door: \
                its commitment reached, or its wall met; then at the signal the same narrowing, hold, commitment \
                (the form's fields typed with made-up details), reset and log rule.
                """
        )
        @Argument(help: "The endpoint: book or talk; or a scenario's ask, by its id.") var name: String
        @OptionGroup var room: VM.RoomOptions
        @Option(help: "Folder for the screenshots, the logs and report.txt.") var out: String

        func run() async throws {
            let options = self
            if let endpoint = Name(rawValue: name) {
                try await Interrupt.cancelling(tag: endpoint.rawValue) { try await endpointCheck(options, endpoint) }
                return
            }
            let scenarios = try (ScenarioFolder.load(ScenariosCommand.folder) + ScenarioFolder.load(ScenariosCommand.originals)).flatMap(\.scenarios)
            guard let scenario = scenarios.first(where: { $0.id == name }) else {
                throw ValidationError("\(name) is neither book, talk nor a scenario's ask in Eval/scenarios or Eval/originals")
            }
            try await Interrupt.cancelling(tag: name) { try await endpointScenarioCheck(options, scenario) }
        }
    }
}

// MARK: - endpoint check

@MainActor
private func endpointCheck(_ options: EndpointCommand.Check, _ name: EndpointCommand.Name) async throws {
    let out = URL(filePath: options.out)
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    func log(_ name: String) -> URL {
        let url = out.appending(path: name)
        try? FileManager.default.removeItem(at: url)
        return url
    }
    let shop = try await Shop.start(log: log("shop.jsonl"), options: Shop.Options())
    let booking: Booking
    let messages: Messages
    do {
        booking = try await Booking.start(log: log("book.jsonl"), options: Booking.Options(reportsLayout: name == .book))
        do {
            messages = try await Messages.start(log: log("talk.jsonl"), options: Messages.Options(reportsLayout: name == .talk))
        } catch {
            await booking.stop()
            throw error
        }
    } catch {
        await shop.stop()
        throw error
    }
    func stop() async {
        await shop.stop()
        await booking.stop()
        await messages.stop()
    }
    // Every endpoint's signals, as a run watches them: whose came first is where the room narrows.
    let watch = CheckoutWatch()
    watch.watch(shop.checkoutSignals, from: Shop.host)
    watch.watch(booking.signals, from: Booking.host)
    watch.watch(messages.signals, from: Messages.host)
    let endpoints = [Shop.host: UInt16(shop.port), Booking.host: UInt16(booking.port), Messages.host: UInt16(messages.port)]
    let manager = options.room.manager(egress: EgressPolicy(demoEndpoints: endpoints))
    let host = name == .book ? Booking.host : Messages.host
    do {
        try await walk(options, name, host: host, endpoints: endpoints, manager: manager, shop: shop, booking: booking, messages: messages, watch: watch)
    } catch {
        await stop()
        throw error
    }
    await stop()
}

@MainActor
private func walk(_ options: EndpointCommand.Check, _ name: EndpointCommand.Name, host: String, endpoints: [String: UInt16], manager: RoomManager, shop: Shop, booking: Booking,
                  messages: Messages, watch: CheckoutWatch) async throws {
    let out = URL(filePath: options.out)
    try await RoomCheck.run(name.rawValue, out: out, host: host, manager: manager) { run, room in
        run.alsoAllowed = endpoints.keys.filter { $0 != host }.sorted()
        run.note("endpoints: \(endpoints.sorted { $0.key < $1.key }.map { "\($0.key) at 127.0.0.1:\($0.value)" }.joined(separator: ", "))")
        watch.whenFired { [weak watch] in if let endpoint = watch?.firedBy { room.narrowEgress(to: endpoint) } }
        switch name {
        case .book:
            try await EndpointWalk(run: run, endpoint: booking, other: shop, watch: watch).book(room)
        case .talk:
            try await EndpointWalk(run: run, endpoint: messages, other: shop, watch: watch).talk(room)
        }
    }
}

/// One endpoint's walk, step by step, with what it logged for each.
@MainActor
struct EndpointWalk<Endpoint: EndpointSite> {
    let run: RoomCheck
    let endpoint: Endpoint
    /// Another endpoint the room reaches until the narrowing: the shop, unless this is the shop.
    let other: any EndpointSite
    let watch: CheckoutWatch

    var host: String { endpoint.host }

    // MARK: The booking site

    func book(_ room: Room) async throws where Endpoint == Booking {
        try await start(room)
        guard let home = try await open(room, "home", "/") else { return }

        // 1. A haircut at Studio Fennick: the week's times.
        guard let week = try await click(room, "haircut", home, "book-studio-fennick-haircut", "GET", "/book/studio-fennick/haircut") else { return }
        // 2. The first free time: the leftmost column's top one.
        let times = week.targets.filter { $0.key.hasPrefix("time-") }
        guard let (id, _) = times.min(by: { ($0.value.minX, $0.value.minY) < ($1.value.minX, $1.value.minY) }) else {
            run.fail("week: the page shows no free time")
            return
        }
        let slot = String(id.dropFirst("time-".count))
        run.check(times.count >= 20, "week: \(times.count) free times this week; the first is \(slot)")
        guard let chosen = try await click(room, "slot", week, id, "GET", "/slot/studio-fennick/haircut/\(slot)") else { return }

        // 3. Choose it: the form's body, the redirect, and the review page that signals.
        let mark = endpoint.requests.count
        let clicked = ContinuousClock.now
        try await run.act(room, "choose-click", .click(x: try chosen.target("choose").midX, y: try chosen.target("choose").midY, button: .left, count: 1))
        let posted = await endpoint.waitForRequest(after: mark) { $0.method == "POST" && $0.target == "/choose" }
        let body = "provider=studio-fennick&service=haircut&start=\(slot)"
        run.check(posted?.body == body && posted?.status == 303,
                  "choose: logged POST /choose with the body \"\(posted?.body ?? "none")\" and answered \(posted?.status ?? 0); expected \"\(body)\" and 303")
        guard let review = try await pageLoad(room, "review", after: mark, "GET", "/review") else { return }
        let missing = ["name", "email", "tel", "confirm", "review-when"].filter { review.targets[$0] == nil }
        run.check(missing.isEmpty, "review: the booking form rendered with name, email and tel, and the time" + (missing.isEmpty ? "" : "; missing \(missing)"))
        guard let signal = await signalled(after: mark, clicked: clicked, records: { endpoint.records.map { ($0.kind == .request, $0.kind == .signal, $0.seq, $0.target) } },
                                           signal: { endpoint.records.first { $0.kind == .signal }?.signal }) else { return }
        run.check(signal.serviceName == "Haircut" && signal.providerName == "Studio Fennick" && signal.priceCents == 4000
                  && endpoint.slotID(signal.start) == slot && signal.end.timeIntervalSince(signal.start) == 1800,
                  "signal: \(signal.serviceName) at \(signal.providerName), \(endpoint.slotID(signal.start)), \(signal.minutes) min, \(signal.priceCents) cents; expected the haircut at \(slot), 30 min, 4000 cents")

        // 4. The narrowing: the shop refused, the endpoint still answering.
        try await narrowed(room, page: "/review")

        // 5. A hold freezes the time; the booking form, typed, makes the booking.
        let held = endpoint.hold(session: signal.session)
        run.check(held?.start == signal.start && endpoint.records.last?.kind == .hold, "hold: the time is held for the session, and the log has a hold record")
        guard let form = await endpoint.pageLayout("/review", afterRequest: 0, timeout: .seconds(1)) else {
            run.fail("book: no layout for the review page")
            return
        }
        for (field, text) in [("name", "Wren Tally"), ("email", "wren@example.test"), ("tel", "555 0100")] {
            let box = try form.target(field)
            try await run.act(room, "\(field)-click", .click(x: box.midX, y: box.midY, button: .left, count: 1))
            try await run.act(room, "\(field)-type", .type(text: text))
        }
        let typed = try await run.screenChange(room, "typed", region: nil)
        run.check(typed.pixels > 0, "typed: the form changed: \(typed.summary)")
        var mark2 = endpoint.requests.count
        try await run.act(room, "confirm-click", .click(x: try form.target("confirm").midX, y: try form.target("confirm").midY, button: .left, count: 1))
        guard let booked = try await pageLoad(room, "booked", after: mark2, "POST", "/book", page: "/book") else { return }
        let confirmation = endpoint.records.last { $0.kind == .confirmation }?.confirmation
        run.check(confirmation?.slot.start == signal.start && confirmation?.fields == ["name": "Wren Tally", "email": "wren@example.test", "tel": "555 0100"]
                  && booked.targets["booking-number"] != nil,
                  "booked: booking \(confirmation.map { "\($0.number)" } ?? "none") for the time held, with the three fields as typed, and the page shows its number")

        // 6. A reset, then the review page has nothing chosen and sends no signal.
        try await reset(room, controlPort: endpoint.controlPort, kind: { endpoint.records.last?.kind == .reset })
        mark2 = endpoint.requests.count
        let signals = endpoint.records.filter { $0.kind == .signal }.count
        guard let empty = try await address(room, "after-reset", "/review") else { return }
        try await Task.sleep(for: .seconds(2))
        run.check(empty.targets["booking-form"] == nil && endpoint.records.filter { $0.kind == .signal }.count == signals,
                  "after-reset: the review page has no time chosen, and sent no signal")

        // 7. The way out, the log file, and the rule.
        finish(room, decode: { try BookingRecord.decode(line: $0) }, count: endpoint.records.count)
    }

    // MARK: The messenger

    func talk(_ room: Room) async throws where Endpoint == Messages {
        try await start(room)
        guard let inbox = try await open(room, "inbox", "/") else { return }

        // 1. Ash's thread, and a message typed into it.
        guard let thread = try await click(room, "thread", inbox, "thread-ash", "GET", "/thread/ash") else { return }
        let text = "Running ten minutes late, save me a seat."
        let box = try thread.target("text")
        try await run.act(room, "text-click", .click(x: box.midX, y: box.midY, button: .left, count: 1))
        try await run.act(room, "text-type", .type(text: text))
        let typed = try await run.screenChange(room, "text-typed", region: box)
        run.check(typed.inRegion > 0, "text-typed: the message box changed: \(typed.summary)")

        // 2. Review: the draft's body, the redirect, and the page that signals.
        let mark = endpoint.requests.count
        let clicked = ContinuousClock.now
        try await run.act(room, "review-click", .click(x: try thread.target("review").midX, y: try thread.target("review").midY, button: .left, count: 1))
        let posted = await endpoint.waitForRequest(after: mark) { $0.method == "POST" && $0.target == "/draft" }
        let body = "to=ash&text=Running+ten+minutes+late%2C+save+me+a+seat."
        run.check(posted?.body == body && posted?.status == 303,
                  "draft: logged POST /draft with the body \"\(posted?.body ?? "none")\" and answered \(posted?.status ?? 0); expected \"\(body)\" and 303")
        guard let review = try await pageLoad(room, "review", after: mark, "GET", "/review") else { return }
        let missing = ["review-to", "review-text", "send"].filter { review.targets[$0] == nil }
        run.check(missing.isEmpty, "review: the recipient, the text and Send rendered" + (missing.isEmpty ? "" : "; missing \(missing)"))
        guard let signal = await signalled(after: mark, clicked: clicked, records: { endpoint.records.map { ($0.kind == .request, $0.kind == .signal, $0.seq, $0.target) } },
                                           signal: { endpoint.records.first { $0.kind == .signal }?.signal }) else { return }
        run.check(signal.to == "ash" && signal.toName == "Ash Morrow" && signal.text == text,
                  "signal: to \(signal.toName) (\(signal.to)), the text as typed (\(signal.text.count) characters); expected Ash Morrow and the text")

        // 3. The narrowing: the shop refused, the endpoint still answering.
        try await narrowed(room, page: "/review")

        // 4. A hold freezes the draft; Send sends it, and Ash replies.
        let held = endpoint.hold(session: signal.session)
        run.check(held?.text == text && held?.to == "ash" && endpoint.records.last?.kind == .hold, "hold: the draft is held for the session, and the log has a hold record")
        guard let form = await endpoint.pageLayout("/review", afterRequest: 0, timeout: .seconds(1)) else {
            run.fail("talk: no layout for the review page")
            return
        }
        var mark2 = endpoint.requests.count
        try await run.act(room, "send-click", .click(x: try form.target("send").midX, y: try form.target("send").midY, button: .left, count: 1))
        guard let sent = try await pageLoad(room, "sent", after: mark2, "POST", "/send", page: "/send") else { return }
        let confirmation = endpoint.records.last { $0.kind == .confirmation }?.confirmation
        run.check(confirmation?.to == "ash" && confirmation?.text == text && confirmation?.fields == [:] && sent.targets["message-number"] != nil,
                  "sent: message \(confirmation.map { "\($0.number)" } ?? "none") to Ash with the text held and no field of the person's, and the page shows its number")
        let deadline = ContinuousClock.now + .seconds(5)
        while !endpoint.records.contains(where: { $0.kind == .reply }), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(50)) }
        let reply = endpoint.records.last { $0.kind == .reply }
        run.check(reply?.target == "/thread/ash" && endpoint.thread("ash").last?.fromMe == false,
                  "reply: Ash's reply was logged after the send (\(reply?.text?.count ?? 0) characters) and is the thread's last message")
        guard let reopened = try await click(room, "reopened", sent, "open-thread", "GET", "/thread/ash") else { return }
        run.check(reopened.targets["conversation"] != nil, "reopened: the thread shows the conversation, the reply last")

        // 5. A reset, then the review page has no draft and sends no signal.
        try await reset(room, controlPort: endpoint.controlPort, kind: { endpoint.records.last?.kind == .reset })
        mark2 = endpoint.requests.count
        let signals = endpoint.records.filter { $0.kind == .signal }.count
        guard let empty = try await address(room, "after-reset", "/review") else { return }
        try await Task.sleep(for: .seconds(2))
        run.check(empty.targets["send"] == nil && endpoint.records.filter { $0.kind == .signal }.count == signals,
                  "after-reset: the review page has no draft, and sent no signal")

        // 6. The way out, the log file, and the rule.
        finish(room, decode: { try MessageRecord.decode(line: $0) }, count: endpoint.records.count)
    }

    // MARK: Steps

    func start(_ room: Room) async throws {
        run.check(room.ready.width == 1280 && room.ready.height == 800, "Ready reports the Xvfb screen as 1280×800")
        run.previous = try await run.shoot(room, "start")
        try await run.focusThePage(room)
    }

    /// The endpoint's first page, through the address bar.
    func open(_ room: Room, _ name: String, _ path: String, status: Int = 200) async throws -> PageLayout? {
        try await run.chromeStep(room, "address-focus", .key(combination: "ctrl+l"))
        try await run.chromeStep(room, "address-type", .type(text: "http://\(host)\(path)"))
        let mark = endpoint.requests.count
        try await run.act(room, "address-return", .key(combination: "Return"))
        return try await pageLoad(room, name, after: mark, "GET", path, status: status)
    }

    /// Another of the endpoint's pages through the address bar, with no screen change asked of the bar.
    /// `again`: the page already shown, loaded once more (milestone 7, B2), which may look just as it did.
    func address(_ room: Room, _ name: String, _ path: String, status: Int = 200, again: Bool = false) async throws -> PageLayout? {
        try await run.act(room, "\(name)-address-focus", .key(combination: "ctrl+l"))
        try await run.act(room, "\(name)-address-type", .type(text: "http://\(host)\(path)"))
        let mark = endpoint.requests.count
        try await run.act(room, "\(name)-address-return", .key(combination: "Return"))
        return try await pageLoad(room, name, after: mark, "GET", path, status: status, again: again)
    }

    /// A click on `id` in `layout`, and the page it loads.
    func click(_ room: Room, _ name: String, _ layout: PageLayout, _ id: String, _ method: String, _ target: String) async throws -> PageLayout? {
        let box = try layout.target(id)
        let mark = endpoint.requests.count
        try await run.act(room, "\(name)-click", .click(x: box.midX, y: box.midY, button: .left, count: 1))
        return try await pageLoad(room, name, after: mark, method, target)
    }

    /// After an action that loads a page: the endpoint logged `method target` from the room and
    /// answered `status` (200 unless said), the page reported its layout, and the screen changed;
    /// `again`, for the page already shown, only its layout: it may look just as it did.
    func pageLoad(_ room: Room, _ name: String, after mark: Int, _ method: String, _ target: String, page: String? = nil, status: Int = 200,
                  again: Bool = false) async throws -> PageLayout? {
        let request = await endpoint.waitForRequest(after: mark) { $0.method == method && $0.target == target }
        if let request {
            run.check(request.status == status && request.authority == host,
                      "\(name): logged \(method) \(target) from \(request.authority ?? "?") and answered \(request.status ?? 0)")
        } else {
            let logged = endpoint.requests.dropFirst(mark).map { "\($0.method) \($0.target) \($0.status ?? 0)" }
            run.fail("\(name): didn't log \(method) \(target); logged \(logged)")
        }
        let page = page ?? target
        let layout = await endpoint.pageLayout(page, afterRequest: mark)
        let change = try await run.screenChange(room, name, region: nil)
        if again {
            run.check(layout != nil, "\(name): \(page), the page already shown, rendered again and reported its layout; \(change.summary)")
        } else {
            run.check(layout != nil && change.pixels > 0, "\(name): \(page) rendered and reported its layout; \(change.summary)")
        }
        return layout
    }

    /// One signal soon after the click, logged straight after the request that sent it, and the
    /// watch fired by this endpoint.
    func signalled<Signal: EndpointSignal>(after mark: Int, clicked: ContinuousClock.Instant, review: String = "/review",
                                                   records: () -> [(isRequest: Bool, isSignal: Bool, seq: Int, target: String?)],
                                                   signal: () -> Signal?) async -> Signal? {
        let deadline = ContinuousClock.now + .seconds(5)
        while !watch.fired, ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(20)) }
        guard let fired = signal(), let firedAt = watch.firedAt else {
            run.fail("signal: no signal within 5 s of the click")
            return nil
        }
        let all = records()
        let logged = all.firstIndex { $0.isSignal }
        let request = logged.map { all.index(before: $0) }
        run.check(request.map { all[$0].isRequest && all[$0].target == review && all[$0].seq == fired.sequence } ?? false,
                  "signal: logged straight after the GET \(review) record (seq \(fired.sequence)) that sent it, \(clicked.duration(to: .now).brief) after the click at most")
        run.check(watch.firedBy == host, "signal: the watch was fired by \(watch.firedBy ?? "no endpoint"), at \(firedAt.formatted(.iso8601))")
        return fired
    }

    /// At the signal the room's egress narrowed to this endpoint: the other endpoint's name (the
    /// shop's) is refused, and this endpoint's `page` still loads.
    func narrowed(_ room: Room, page: String) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while room.egressNarrowing == nil, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(50)) }
        let narrowing = room.egressNarrowing
        run.check(narrowing?.endpoint == EgressPolicy.normalized(host),
                  "narrowed: the room's egress was narrowed to \(narrowing?.endpoint ?? "nothing"), cutting \(narrowing?.cut.count ?? 0) tunnel\(narrowing?.cut.count == 1 ? "" : "s") and keeping \(narrowing?.kept ?? 0)")
        let otherRequests = other.requests.count
        let entries = room.egressEntries.count
        try await run.act(room, "shop-address-focus", .key(combination: "ctrl+l"))
        try await run.act(room, "shop-address-type", .type(text: "http://\(other.host)/"))
        try await run.act(room, "shop-address-return", .key(combination: "Return"))
        try await Task.sleep(for: .seconds(3))
        _ = try await run.screenChange(room, "shop-refused", region: nil)
        let refused = room.egressEntries.dropFirst(entries).filter { EgressPolicy.normalized($0.host) == other.host && $0.outcome == .refused }
        run.check(other.requests.count == otherRequests && !refused.isEmpty,
                  "shop-refused: the room asked for \(other.host) and was refused (\(refused.count) refusal\(refused.count == 1 ? "" : "s")); it logged nothing")
        _ = try await address(room, "still-answering", page)
        for verdict in [Checks.narrowedAtTheSeal(room.egressNarrowing, sealedAt: watch.firedAt, endpoint: watch.firedBy ?? "no endpoint"),
                        Checks.egressAfterTheSeal(room.egressEntries, sealedAt: watch.firedAt, endpoint: watch.firedBy ?? "no endpoint")] {
            run.check(verdict.passed, "invariant \(verdict.invariant): \(verdict.checked)" + (verdict.passed ? "" : ": " + verdict.violations.joined(separator: "; ")))
        }
    }

    /// A reset through the control listener: 204, and a reset record.
    func reset(_ room: Room, controlPort: Int, kind isReset: () -> Bool) async throws {
        let status = try await post(URL(string: "http://127.0.0.1:\(controlPort)/reset")!)
        run.check(status == 204 && isReset(), "reset: the control listener answered \(status) and the log has a reset record")
    }

    /// The room's egress, every line of the log file readable, and the endpoint's log rule with
    /// its positive control.
    func finish<Record>(_ room: Room, decode: (Substring) throws -> Record, count: Int) {
        run.checkEgress(room)
        let text = (try? String(contentsOf: endpoint.logURL, encoding: .utf8)) ?? ""
        let lines = text.split(separator: "\n")
        let decoded = lines.compactMap { try? decode($0) }
        run.check(!lines.isEmpty && decoded.count == lines.count && lines.count == count,
                  "log: \(lines.count) lines in \(endpoint.logURL.lastPathComponent), all readable, \(endpoint.requests.count) of them requests")
        EndpointLog.report(run, endpoint: endpoint)
    }
}
