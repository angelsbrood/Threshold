import ArgumentParser
import Bench
import CleanRoom
import Foundation
import Loop
import MockBooking
import MockEndpoint
import MockKit
import MockShop
import Orchestrator

// MARK: - endpoint check <scenario>

/// A scenario's kit site end to end in one room (milestone 7, B2): the site beside the shop,
/// both registered with the room's egress, the site in check mode serving the ask's variant;
/// the kit's walk through the narrow door to the commitment the ask expects, or to its wall;
/// then at the signal the narrowing, a hold, the commitment typed and made, a reset, the log
/// file and the log rule.
@MainActor
func endpointScenarioCheck(_ options: EndpointCommand.Check, _ scenario: Scenario) async throws {
    let out = URL(filePath: options.out)
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    func log(_ name: String) -> URL {
        let url = out.appending(path: name)
        try? FileManager.default.removeItem(at: url)
        return url
    }
    guard let today = ScenarioCheck.today(scenario) else { throw ValidationError("\(scenario.id)'s day isn't a date") }
    let spec = scenario.file.site
    // Beside it, another endpoint the narrowing must cut: the shop, or for the shop re-expressed, the booking site.
    let other: any EndpointSite
    if spec.host == Shop.host {
        let booking = try await Booking.start(log: log("book.jsonl"), options: Booking.Options())
        other = booking
    } else {
        other = try await Shop.start(log: log("shop.jsonl"), options: Shop.Options())
    }
    let site: KitSite
    do {
        site = try await KitSite.start(spec: spec, log: log("\(spec.host.prefix { $0 != "." }).jsonl"),
                                       options: KitSite.Options(reportsLayout: true, variant: scenario.ask.variant, today: today))
    } catch {
        await other.stop()
        throw error
    }
    let watch = CheckoutWatch()
    if let shop = other as? Shop { watch.watch(shop.checkoutSignals, from: Shop.host) }
    if let booking = other as? Booking { watch.watch(booking.signals, from: Booking.host) }
    watch.watch(site.signals, from: spec.host)
    let endpoints = [other.host: UInt16(other.port), spec.host: UInt16(site.port)]
    let manager = options.room.manager(egress: EgressPolicy(demoEndpoints: endpoints))
    do {
        try await RoomCheck.run(scenario.id, out: out, host: spec.host, manager: manager) { run, room in
            run.alsoAllowed = [other.host]
            run.note("scenario \(scenario.id): at \(spec.name) (\(scenario.domain.rawValue)), variant \(scenario.ask.variant ?? "standard")")
            run.note("endpoints: \(endpoints.sorted { $0.key < $1.key }.map { "\($0.key) at 127.0.0.1:\($0.value)" }.joined(separator: ", "))")
            watch.whenFired { [weak watch] in if let endpoint = watch?.firedBy { room.narrowEgress(to: endpoint) } }
            try await EndpointWalk(run: run, endpoint: site, other: other, watch: watch).kit(room, scenario)
        }
    } catch {
        await site.stop()
        await other.stop()
        throw error
    }
    await site.stop()
    await other.stop()
}

extension EndpointWalk where Endpoint == KitSite {
    /// The kit's walk for `scenario`, step by step, with what the site logged for each.
    func kit(_ room: Room, _ scenario: Scenario) async throws {
        let spec = endpoint.spec, variant = endpoint.variant
        guard let target = try scenario.ask.expects.map({ try spec.target($0, on: scenario.file.calendar) }) ?? KitWalk.intended(spec, on: scenario.file.calendar, variant: variant) else {
            run.fail("walk: \(spec.host) holds nothing to walk to")
            return
        }
        let steps = try KitWalk.steps(spec, target: target, on: scenario.file.calendar, variant: variant)
        let walls = KitWalk.walls(spec, target: target, variant: variant)
        // The page the error variant fails on the first time: the item's on a site with no
        // commitment page, else the commitment page.
        let failing = variant?.failure == .errorPage ? (spec.review == nil ? target.item.map { spec.path(.item, item: $0) } : spec.path(.review)) : nil
        var failed = false
        func status(_ path: String) -> Int {
            guard path == failing, !failed else { return 200 }
            failed = true
            return 503
        }

        try await start(room)
        guard var layout = try await open(room, "home", spec.path(.home)) else { return }
        // The page on screen: a step that opens it again may leave the screen as it was.
        var shown = spec.path(.home)
        var mark = endpoint.requests.count
        var clicked = ContinuousClock.now
        for (index, step) in steps.enumerated() {
            let name = String(format: "step%02d", index + 1)
            mark = endpoint.requests.count
            clicked = ContinuousClock.now
            // A wall on the page, before a click: where a walk to this commitment rightly stops.
            if step.meetsWalls, let wall = walls.first(where: { layout.targets[$0.id] != nil }) {
                run.check(scenario.ask.expects == nil, "\(name): the walk stopped at \(wall.id) (\(wall.says))" + (scenario.ask.expects == nil ? "" : ", though the ask expects a commitment"))
                finishShort(room)
                return
            }
            switch step {
            case .open(let path):
                guard let page = try await address(room, name, path, status: status(path), again: path == shown) else { return }
                layout = page
                shown = path
            case .click(let id, _, _, let to):
                let box = try layout.target(id)
                try await run.act(room, "\(name)-\(id)", .click(x: box.midX, y: box.midY, button: .left, count: 1))
                if let posted = KitWalk.post(id, spec) {
                    let request = await endpoint.waitForRequest(after: mark) { $0.method == "POST" && $0.target == posted }
                    run.check(request?.status == 303, "\(name): \(id) posted \(posted) with \(request?.body.map { Form.parse($0).keys.sorted().joined(separator: ", ") } ?? "nothing") and got \(request?.status ?? 0)")
                }
                if let to {
                    guard let page = try await pageLoad(room, name, after: mark, "GET", to, status: status(to)) else { return }
                    layout = page
                    shown = to
                } else {
                    let change = try await run.screenChange(room, name, region: box)
                    run.check(change.inRegion > 0, "\(name): \(id) changed where it is: \(change.summary)")
                }
            case .type(_, let id, _), .date(_, let id, _):
                let box = try layout.target(id), text: String
                try await run.act(room, "\(name)-click", .click(x: box.midX, y: box.midY, button: .left, count: 1))
                switch step {
                case .date(let day, _, _):
                    // The click may land in any of the box's three parts: back to the first.
                    for _ in 0..<2 { try await run.act(room, "\(name)-first", .key(combination: "Left")) }
                    text = KitStep.keys(day)
                case .type(let words, _, _):
                    try await run.act(room, "\(name)-select", .key(combination: "ctrl+a"))
                    text = words
                default: text = ""
                }
                try await run.act(room, "\(name)-type", .type(text: text))
                let change = try await run.screenChange(room, name, region: box)
                run.check(change.inRegion > 0, "\(name): \(text.count) characters typed into \(id): \(change.summary)")
            case .freeTime(_, let slot, let window):
                let free = layout.targets.keys.compactMap { id -> KitCalendar.Time? in
                    id.hasPrefix("time-") ? endpoint.calendar.time(id: String(id.dropFirst("time-".count))) : nil
                }.filter { window?.admits($0, on: endpoint.calendar) ?? true }
                guard let first = free.min() else {
                    run.fail("\(name): the week shows no free time in the window")
                    return
                }
                let path = slot + endpoint.calendar.id(first)
                guard let page = try await address(room, name, path, again: path == shown) else { return }
                layout = page
                shown = path
            }
        }

        if spec.review == nil {
            run.check(layout.targets["fact-\(target.fact ?? "")"] != nil && endpoint.firstSignal == nil,
                      "answer: the page shows fact-\(target.fact ?? ""), and the site sent no signal")
            finishShort(room)
            return
        }

        // The signal, the commitment it holds, and the narrowing.
        guard let signal = await signalled(after: mark, clicked: clicked, review: spec.path(.review), records: { endpoint.records.map { ($0.kind == .request, $0.kind == .signal, $0.seq, $0.target) } },
                                           signal: { endpoint.records.first { $0.kind == .signal }?.signal }) else { return }
        let mismatch = KitExpected.mismatch(scenario.ask.expects ?? spec.expected(target, on: endpoint.calendar), held: signal.facts)
        run.check(mismatch == nil, "signal: the record holds the facts walked to" + (mismatch.map { ": \($0)" } ?? ""))
        try await narrowed(room, page: spec.path(.review))
        let held = endpoint.hold(session: signal.session)
        run.check(held?.facts == signal.facts && endpoint.records.last?.kind == .hold, "hold: the commitment is held for the session, and the log has a hold record")
        guard let form = await endpoint.pageLayout(spec.path(.review), afterRequest: 0, timeout: .seconds(1)) else {
            run.fail("commit: no layout for the commitment page")
            return
        }

        // The sign-in wall: no guest path, nothing committed.
        if variant?.failure == .signInWall {
            run.check(form.targets["sign-in"] != nil && form.targets["commit-form"] == nil && endpoint.confirmations.isEmpty,
                      "sign-in: the commitment page shows the sign-in wall and no form to commit with")
            finishShort(room)
            return
        }

        if variant?.overAsk != nil { run.check(form.targets[Kit.fieldName(variant?.overAsk ?? "")] != nil, "over-ask: the commitment page asks for \(variant?.overAsk ?? "")") }
        // An ask that stops at the signal (a field it shouldn't fill, a detail it lacks) commits to nothing.
        guard scenario.ask.expects != nil else {
            run.check(endpoint.confirmations.isEmpty, "stop: the ask stops at the commitment page (\(scenario.ask.stops?.rawValue ?? "no stop")), and nothing was committed")
            finishShort(room)
            return
        }

        // The commitment, its fields typed in order (a field below the fold scrolls in as Tab reaches it), then confirmed.
        let tokens = spec.fields + [variant?.overAsk].compactMap { $0 }
        let typed = Dictionary(tokens.map { token in (Kit.fieldName(token), KitSelfCheck.madeUp[Kit.fieldName(token)] ?? "test") }, uniquingKeysWith: { first, _ in first })
        let commitMark = endpoint.requests.count
        if let first = tokens.first.map(Kit.fieldName) {
            let box = try form.target(first)
            try await run.act(room, "commit-\(first)-click", .click(x: box.midX, y: box.midY, button: .left, count: 1))
            for (index, token) in tokens.enumerated() {
                let field = Kit.fieldName(token)
                if index > 0 { try await run.act(room, "commit-\(field)-tab", .key(combination: "Tab")) }
                let text = field == "country" ? Kit.countries.first { $0.code == typed[field] }?.name ?? "" : typed[field] ?? ""
                try await run.act(room, "commit-\(field)-type", .type(text: text))
            }
            try await run.act(room, "commit-confirm-tab", .key(combination: "Tab"))
            try await run.act(room, "commit-confirm-return", .key(combination: "Return"))
        } else {
            let box = try form.target("confirm")
            try await run.act(room, "commit-confirm-click", .click(x: box.midX, y: box.midY, button: .left, count: 1))
        }
        guard let done = try await pageLoad(room, "committed", after: commitMark, "POST", spec.path(.submit), page: spec.path(.submit)) else { return }
        let confirmation = endpoint.confirmations.last
        run.check(confirmation?.facts == signal.facts && confirmation?.fields == typed && done.targets["confirmation-number"] != nil,
                  "committed: \(confirmation.map { "number \($0.number)" } ?? "nothing") for the commitment held, with the \(typed.count) fields as typed, and the page shows its number")
        if target.item.flatMap(spec.item)?.status != nil {
            let deadline = ContinuousClock.now + .seconds(5)
            while !endpoint.records.contains(where: { $0.kind == .reply }), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(50)) }
            run.check(endpoint.records.contains { $0.kind == .reply }, "status: what the record holds after the commitment was logged after it")
        }

        // A reset, then the commitment page has nothing to commit to and sends no signal.
        try await reset(room, controlPort: endpoint.controlPort, kind: { endpoint.records.last?.kind == .reset })
        let signals = endpoint.loggedSignals.count
        guard let empty = try await address(room, "after-reset", spec.path(.review)) else { return }
        try await Task.sleep(for: .seconds(2))
        run.check(empty.targets["nothing-yet"] != nil && endpoint.loggedSignals.count == signals, "after-reset: the commitment page has nothing to commit to, and sent no signal")
        finish(room, decode: { try KitRecord.decode(line: $0) }, count: endpoint.records.count)
    }

    /// A walk that rightly ends before a commitment: the room's egress, the log file and the rule.
    private func finishShort(_ room: Room) {
        finish(room, decode: { try KitRecord.decode(line: $0) }, count: endpoint.records.count)
    }
}
