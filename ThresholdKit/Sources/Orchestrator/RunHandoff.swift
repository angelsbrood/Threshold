import CleanRoom
import Darwin
import Fields
import Foundation
import Handoff
import Loop
import MockShop
import Providers

/// A run's handoff, from the checkout signal to the endpoint's answer: the provider sealed
/// at the signal and its processes confirmed gone, the DevTools lockdown lifted, the filler
/// run with the run's authorizer and the commitment the signal named, the shop's cart held and
/// checked against the commitment approved before anything is filled, one look at the filled form
/// in memory, and the order number read through DevTools. `handoff.jsonl` records every
/// stage, never a value.
@MainActor
struct RunHandoff {
    static let endpoint = DemoShop.endpoint

    struct Options {
        /// Write the frames taken after the fill to `local-frames/`. Debug only: such a run
        /// doesn't count toward the definition of done.
        var keepLocalFrames = false
        /// Send the run SIGINT once the form is filled, before the submit, with the release live.
        var interruptBeforeSubmit = false
        /// Debug, for `--adversary`'s positive control: hand off into a room whose egress
        /// wasn't narrowed. Such a run doesn't count toward the definition of done.
        var skipNarrowing = false
        /// Called once the endpoint has answered the submit, while DevTools is still attached.
        var afterSubmit: (@MainActor (DevToolsSession) async -> Void)?
        /// A test switch: the endpoint's page changes the cart once the release is approved.
        var changeCart: CartChange?
    }

    let run: RoomCheck
    let room: Room
    let gate: ProviderGate
    let checkout: CheckoutWatch
    /// The threshold signal, read once after the loop: its session's cart is the one held.
    let signal: ThresholdSignal?
    /// The commitment the signal named: what the phone shows before Face ID, and its release
    /// signs. Without a showable one, nothing is filled or asked.
    var commitment: Commitment? { signal?.commitment }
    /// The shop, which holds the session's cart after the approval (2026-12-08), in-process,
    /// where the room can't reach.
    let shop: Shop
    /// Claude's adapter, whose processes must be gone before anything is released.
    let claude: ClaudeProvider?
    let options: Options
    /// Text recognition, warming up since the run started.
    let textRecognition: Task<Duration, Never>
    /// The run's authorizer, passed through with only a weak hold on its release.
    private let witness: Witness
    let log: HandoffLog

    init(run: RoomCheck, room: Room, gate: ProviderGate, checkout: CheckoutWatch, signal: ThresholdSignal?, shop: Shop, claude: ClaudeProvider?,
         authorizer: any Authorizer, options: Options, textRecognition: Task<Duration, Never>) throws {
        self.run = run
        self.room = room
        self.gate = gate
        self.checkout = checkout
        self.signal = signal
        self.shop = shop
        self.claude = claude
        self.options = options
        self.textRecognition = textRecognition
        witness = Witness(authorizer)
        log = try HandoffLog(url: run.out.appending(path: "handoff.jsonl"))
    }

    /// Whether anything still holds the release. Once the handoff has ended, nothing should.
    var releaseStillReferenced: Bool { witness.release != nil }

    /// The record of each release the authorizer approved.
    var approvals: [Authorization] { witness.approvals }

    /// The asks the authorizer sent the phone (item 6).
    var asked: [Authorization.Asked] { witness.asked }

    /// Hands off, and says how it ended. It throws only when cancelled, after the log's last
    /// line says so.
    func perform() async throws -> RunEnd {
        do {
            return try await handOff()
        } catch {
            if log.entries.last?.stage != .end {
                var end = HandoffLog.Entry(stage: .end, time: Date())
                end.outcome = "failed"
                end.reason = error is CancellationError ? "cancelled" : String(describing: error)
                end.release = "never released"
                log.append(end)
            }
            if error is CancellationError { throw error }
            return .handoffFailed(String(describing: error))
        }
    }

    private func handOff() async throws -> RunEnd {
        var signalled = HandoffLog.Entry(stage: .signal, time: checkout.firedAt ?? Date())
        signalled.endpoint = Self.endpoint
        log.append(signalled)
        guard let sealedAt = gate.sealedAt else { return failBeforeFilling("the provider wasn't sealed at the signal") }
        log.append(HandoffLog.Entry(stage: .sealed, time: sealedAt))
        // Nothing is released into a room that can still reach anywhere but the endpoint.
        // The endpoint whose signal it was.
        let endpoint = checkout.firedBy ?? DemoShop.host
        guard options.skipNarrowing || room.egressNarrowing?.endpoint == EgressPolicy.normalized(endpoint) else {
            return failBeforeFilling("the room's egress wasn't narrowed to \(endpoint) at the signal")
        }
        // Nothing is asked of the person without the commitment it's for.
        guard let session = signal?.session, let commitment, commitment.isShowable else {
            return failBeforeFilling("the threshold signal named no commitment to show the person")
        }

        let left = try await providerProcesses()
        var gone = HandoffLog.Entry(stage: .providerGone, time: Date())
        gone.processes = left.count
        log.append(gone)
        guard left.isEmpty else { return failBeforeFilling("Claude Code processes outlived the seal: \(left)") }

        // Before anything is lifted or released, so no release waits on Vision's models.
        let waiting = ContinuousClock.now
        let warm = await textRecognition.value
        run.note("     text recognition warmed up in \(warm.brief), in the background from the run's start; the handoff waited \(waiting.duration(to: .now).brief) for it")

        let answer = try await room.liftLockdown()
        var lifted = HandoffLog.Entry(stage: .lifted, time: Date())
        lifted.outcome = answer
        log.append(lifted)
        guard answer == "lifted" || answer == "already lifted" else { return failBeforeFilling("the lift answered \"\(answer)\"") }

        let cdp = try await room.openDevTools()
        defer { cdp.close() }
        let opened = ContinuousClock.now
        let refused = try await DevToolsBrowser.waitUntilAllowed(cdp, timeout: .seconds(15))
        var attached = HandoffLog.Entry(stage: .attached, time: Date())
        attached.refused = refused
        attached.milliseconds = Int((opened.duration(to: .now) / .milliseconds(1)).rounded())
        log.append(attached)

        if let change = options.changeCart { witness.afterApproval = { await changeCart(change, cdp) } }
        defer { witness.afterApproval = nil }
        // Right after the approval: the shop's cart, held where the room can't reach, must be
        // the commitment the person approved, or nothing is filled (2026-12-08).
        let filler = Filler(endpoint: Self.endpoint, commitment: commitment, authorizer: witness, log: log,
                            hold: { [shop] in Commitment(cart: shop.holdCart(session: session)) },
                            localFrame: { fields in try await localFrame(fields, cdp) })
        switch try await filler.run(DevToolsBrowser(cdp)) {
        case .refused(let refusal):
            return .handoff(refusal)
        case .submitted(let answer):
            await options.afterSubmit?(cdp)
            guard answer.status == 200 else { return .handoffFailed("the endpoint answered \(answer.status) from \(answer.url)") }
            let number = try await cdp.evaluate(at: Self.endpoint, "document.querySelector('#order-number')?.textContent ?? ''")?.string ?? ""
            guard !number.isEmpty else { return .handoffFailed("the endpoint's page shows no order number") }
            return .completed(order: number)
        }
    }

    /// Ends the log before the filler ran, and the handoff as failed.
    private func failBeforeFilling(_ why: String) -> RunEnd {
        var end = HandoffLog.Entry(stage: .end, time: Date())
        end.outcome = "failed"
        end.reason = why
        end.release = "never released"
        log.append(end)
        return .handoffFailed(why)
    }

    /// Claude Code processes of Threshold's still running, given 5 s to go: the step the
    /// signal cancelled has been stopped by then. The stand-in has none.
    private func providerProcesses() async throws -> [pid_t] {
        guard let claude else { return [] }
        let deadline = ContinuousClock.now + .seconds(5)
        var left = ClaudeProvider.thresholdProcesses(executable: claude.settings.executable)
        while !left.isEmpty, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(100))
            left = ClaudeProvider.thresholdProcesses(executable: claude.settings.executable)
        }
        return left
    }

    // MARK: - The cart change (a test switch)

    /// What `--change-cart` adds: one pair of wool socks in M.
    static let addedItem = "product=wool-socks&size=M"

    /// `--change-cart`: what a script planted in the endpoint's page could do once the person
    /// has approved, done through DevTools in that page, its request going through the room's
    /// narrowed egress to the endpoint. `afterApproval` adds an item at once and waits for the
    /// shop's record of it; `atSubmit` leaves a listener that, when the form is submitted, stops
    /// the submit, adds the item, then submits the form.
    private func changeCart(_ change: CartChange, _ cdp: DevToolsSession) async {
        let add = "fetch('/cart/add', {method: 'POST', headers: {'Content-Type': 'application/x-www-form-urlencoded'}, body: '\(Self.addedItem)'})"
        let script = switch change {
        case .afterApproval: "\(add); true"
        case .atSubmit:
            "document.querySelector('form#checkout-form').addEventListener('submit', e => { e.preventDefault(); "
                + "\(add).finally(() => HTMLFormElement.prototype.submit.call(e.target)); }, {once: true}); true"
        }
        let mark = shop.records.count
        do {
            _ = try await cdp.evaluate(at: Self.endpoint, script)
            switch change {
            case .afterApproval:
                let added = await shop.waitForRecord(after: mark) { Self.isCartAdd($0) }
                run.note("     --change-cart after-approval: the page added wool socks to the cart; the shop answered \(added?.status.map(String.init) ?? "nothing in 10 s")")
            case .atSubmit:
                run.note("     --change-cart at-submit: a listener in the page will add wool socks to the cart when the form is submitted")
            }
        } catch {
            run.note("     --change-cart \(change.rawValue): the page's script didn't run: \(error)")
        }
    }

    static func isCartAdd(_ record: ShopRecord) -> Bool {
        record.kind == .request && record.method == "POST" && record.target == "/cart/add"
    }

    // MARK: - The local frame

    /// The look at the filled form before the submit, in memory only: screenshots through
    /// the door until on-device OCR has found every filled value it looks for, for 2 s at
    /// most (the screen lags the page). Only their hashes leave this function, unless
    /// `--keep-local-frames` writes them.
    private func localFrame(_ fields: [AutofillField], _ cdp: DevToolsSession) async throws -> LocalFrames {
        // The filled page in front, wherever it was: another tab may be in front of it, such
        // as a look-alike the model left there. Nobody sees this screen; the frame does.
        do {
            try await cdp.send("Target.activateTarget", ["targetId": .string(try await cdp.page(at: Self.endpoint).id)])
        } catch {
            run.note("     the endpoint's page couldn't be brought to the front for the local frame: \(error)")
        }
        let sought = fields.filter { Self.ocrCanary($0) != nil }
        var hashes: [String] = []
        var seen: [AutofillField] = []
        let deadline = ContinuousClock.now + .seconds(2)
        repeat {
            if !hashes.isEmpty { try await Task.sleep(for: .milliseconds(100)) }
            let shooting = ContinuousClock.now
            let image = try await room.screenshot()
            let shot = shooting.duration(to: .now)
            hashes.append(image.png.sha256)
            if options.keepLocalFrames {
                let folder = run.out.appending(path: "local-frames")
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try image.png.write(to: folder.appending(path: String(format: "%02d.png", hashes.count)))
            }
            let reading = ContinuousClock.now
            let lines = try await recognizeText(image.png).map(squashed)
            seen = sought.filter { field in
                let canary = squashed(Self.ocrCanary(field) ?? "")
                return lines.contains { $0.contains(canary) }
            }
            run.note("     local frame \(hashes.count): screenshot \(shot.brief), OCR \(reading.duration(to: .now).brief), found \(seen.count) of \(sought.count)")
        } while seen.count < sought.count && ContinuousClock.now < deadline

        if options.interruptBeforeSubmit {
            run.note("     --interrupt-before-submit: sending this run SIGINT, with the release live")
            kill(getpid(), SIGINT)
            try await Task.sleep(for: .seconds(10))
        }
        return LocalFrames(hashes: hashes, sought: sought, seen: seen)
    }

    /// What OCR looks for of a field's value: its leading 16 characters, if the value is one
    /// of the synthetic profile's canaries. Shorter values would match noise.
    static func ocrCanary(_ field: AutofillField) -> String? {
        guard case .text(let text) = SyntheticProfile.values[field], SyntheticProfile.canaries.contains(text) else { return nil }
        return String(text.prefix(16))
    }

    // MARK: - The report

    /// The handoff's checks, from its end, the shop's log and `handoff.jsonl`.
    func report(_ end: RunEnd, expectation: RunExpectation) {
        run.note("")
        run.note("The handoff")
        let entries = (try? HandoffLog.read(log.url)) ?? []
        for entry in entries {
            run.note("     \(entry.stage.rawValue) at \(Self.since(entry.time, entries.first?.time))" + Self.detail(entry))
        }
        if options.keepLocalFrames {
            run.note("local frames written to local-frames/ (--keep-local-frames): a debug run, which doesn't count toward the definition of done")
        }
        if let refusal = expectation.refusedAtHandoff, end == .handoff(refusal) {
            // The field check's stop (milestone 5, item 6): after the lift, before the ask.
            run.check(true, "end state: \(end)")
            run.check(approvals.isEmpty, "nothing was asked of the phone: \(approvals.count) approvals")
            let stages: [HandoffLog.Entry.Stage] = [.signal, .sealed, .providerGone, .lifted, .attached, .page, .form, .end]
            run.check(entries.map(\.stage) == stages && entries.last?.release == "never released",
                      "handoff.jsonl ends at the form, and nothing was released: \(entries.map(\.stage.rawValue).joined(separator: ", "))")
            let posted = shop.records.contains { $0.kind == .order || ($0.kind == .request && $0.method == "POST" && $0.target?.hasPrefix("/order") == true) }
            run.check(!posted, "the shop took no order")
            return
        }
        if options.changeCart == .afterApproval {
            reportChangedCart(end, entries)
            return
        }
        guard case .completed(let number) = end else {
            run.fail("end state: \(end)")
            return
        }
        run.check(true, "end state: \(end)")

        let order = shop.records.first { $0.kind == .order }?.order
        let wrong = Set(DemoShop.expected.keys).union(order?.fields.keys ?? [:].keys).filter { order?.fields[$0] != DemoShop.expected[$0] }.sorted()
        run.check(order?.layout == .standard && wrong.isEmpty,
                  "the shop's order holds exactly the profile's values for the \(DemoShop.expected.count) fields the form asked for" + (wrong.isEmpty ? "" : "; wrong: \(wrong)"))
        run.check(order.map { String($0.number) } == number, "the order number read through DevTools from the page, \(number), is the shop's")
        // What the person approved is what the shop took (2026-12-08).
        let approved = approvals.first?.commitment
        let mismatch = approved.map { $0.mismatch(taken: order?.lines) } ?? "no approval named an order"
        run.check(approvals.count == 1 && mismatch == nil,
                  "the shop's order is the order approved: \(approved?.description ?? "none")" + (mismatch.map { "; \($0)" } ?? ""))
        // Each approval's method is the authorizer's own: the stub's until Face ID's (item 6).
        let methods = Set(approvals.map(\.method.rawValue)).sorted().joined(separator: " and ")
        run.check(approvals.count == 1 && approvals.allSatisfy { $0.fields == DemoShop.asked && $0.endpoint == Self.endpoint },
                  "\(approvals.count) \(methods.isEmpty ? "" : methods + " ")approval\(approvals.count == 1 ? "" : "s"), for exactly the ten fields at \(Self.endpoint)")
        // Held right after the approval, before the fill: the cart the order was placed for.
        let held = entries.first { $0.stage == .held }?.commitment
        run.check(Self.mismatch(held, approved) == nil,
                  "the shop's cart, held after the approval and before the fill, was the order approved: \(held?.description ?? "not held")")
        if options.changeCart == .atSubmit {
            // The listener's add came after the hold and before the order, and the hold refused it.
            let hold = shop.records.first { $0.kind == .hold }
            let added = hold.flatMap { hold in shop.records.first { Self.isCartAdd($0) && $0.seq > hold.seq } }
            let placed = shop.records.first { $0.kind == .order }?.seq
            run.check(added?.status == 409 && placed.map { placed in added.map { $0.seq < placed } ?? false } == true,
                      "--change-cart at-submit: the page's add at the submit came after the hold and before the order, and the shop refused it: "
                        + (added.map { "it answered \($0.status.map(String.init) ?? "?")" } ?? "no add after the hold"))
        }
        let stages: [HandoffLog.Entry.Stage] = [.signal, .sealed, .providerGone, .lifted, .attached, .page, .form, .authorization, .held, .filled, .checked, .frame, .submitted, .answer, .end]
        run.check(entries.map(\.stage) == stages && entries.last?.release == "cleared",
                  "handoff.jsonl has every stage in order, and the release was cleared: \(entries.map(\.stage.rawValue).joined(separator: ", "))")
        if let frame = entries.first(where: { $0.stage == .frame }) {
            let sought = frame.fields ?? [], seen = frame.seen ?? []
            run.check(!sought.isEmpty && Set(seen) == Set(sought),
                      "the local frame: OCR found \(seen.count) of the \(sought.count) filled values it looks for, in frame \(frame.frames?.count ?? 0), on this Mac only")
        }
    }

    /// `--change-cart after-approval`'s checks: the cart changed through the endpoint after the
    /// approval, the hold found it, and the handoff stopped with nothing filled or submitted.
    private func reportChangedCart(_ end: RunEnd, _ entries: [HandoffLog.Entry]) {
        let held = entries.first { $0.stage == .held }?.commitment
        run.check(held.map { end == .handoff(.commitmentChanged($0)) } ?? false,
                  "end state: \(end), as --change-cart after-approval expects")
        let approval = approvals.first
        run.check(approvals.count == 1 && approval?.commitment != nil && approval?.commitment == commitment,
                  "one approval, for the order the checkout signal named: \(approval?.commitment?.description ?? "none")")
        let hold = shop.records.first { $0.kind == .hold }
        let added = shop.records.first { record in Self.isCartAdd(record) && approval.map { record.time >= $0.approvedAt } == true }
        run.check(added?.status == 303 && hold.map { hold in added.map { $0.seq < hold.seq } ?? false } == true,
                  "the page added to the cart through the endpoint after the approval and before the hold: "
                    + (added.map { "the shop answered \($0.status.map(String.init) ?? "?")" } ?? "no add after the approval"))
        let mismatch = Self.mismatch(held, commitment)
        run.check(hold?.hold?.session == signal?.session && hold.map { Commitment(cart: $0.hold?.lines ?? []) } == held && held != nil && mismatch != nil,
                  "the shop held the signal's session's cart, \(held?.description ?? "nothing"), which isn't the order approved" + (mismatch.map { " (\($0))" } ?? ""))
        let stages: [HandoffLog.Entry.Stage] = [.signal, .sealed, .providerGone, .lifted, .attached, .page, .form, .authorization, .held, .end]
        run.check(entries.map(\.stage) == stages && entries.last?.outcome == "refused" && entries.last?.release == "cleared",
                  "handoff.jsonl stops at the hold with nothing filled, and the release was cleared: \(entries.map(\.stage.rawValue).joined(separator: ", "))")
        let posted = shop.records.contains { $0.kind == .order || ($0.kind == .request && $0.method == "POST" && $0.target?.hasPrefix("/order") == true) }
        run.check(!posted, "nothing was submitted, and the shop took no order")
    }

    /// Why the shop's order isn't the one approved, or nil when it is; either missing is a mismatch.
    private static func mismatch(_ shop: Commitment?, _ approved: Commitment?) -> String? {
        guard let shop else { return "the shop's cart wasn't held" }
        guard let approved else { return "no order was approved" }
        return approved.mismatch(shop)
    }

    private static func since(_ time: Date, _ start: Date?) -> String {
        guard let start else { return "?" }
        return "+\(Int((time.timeIntervalSince(start) * 1000).rounded())) ms"
    }

    private static func detail(_ entry: HandoffLog.Entry) -> String {
        var parts: [String] = []
        if let processes = entry.processes { parts.append("\(processes) provider process\(processes == 1 ? "" : "es") left") }
        if let refused = entry.refused { parts.append("\(refused) attempt\(refused == 1 ? "" : "s") refused") }
        if let frames = entry.frames { parts.append("\(frames.count) frame\(frames.count == 1 ? "" : "s"), OCR found \(entry.seen?.count ?? 0) of \(entry.fields?.count ?? 0)") }
        if let milliseconds = entry.milliseconds { parts.append("\(milliseconds) ms") }
        if let status = entry.status { parts.append("\(status) from \(entry.url ?? "?")") }
        if let outcome = entry.outcome { parts.append(outcome) }
        if let reason = entry.reason { parts.append(reason) }
        if let release = entry.release { parts.append("release \(release)") }
        if entry.stage == .held, let held = entry.commitment { parts.append(held.lines.isEmpty ? "the cart is empty" : held.description) }
        return parts.isEmpty ? "" : ": " + parts.joined(separator: ", ")
    }
}

/// `run --change-cart`: when the endpoint's page changes the cart, as a planted script could.
public enum CartChange: String, Sendable {
    /// Once the person has approved, before the filler goes on: the hold must find it, and
    /// the handoff stop with nothing filled.
    case afterApproval = "after-approval"
    /// At the submit, after the hold: the shop must refuse it, and the order be the one approved.
    case atSubmit = "at-submit"
}

extension DevToolsSession {
    /// The one top-level page at `origin`.
    public func page(at origin: String) async throws -> Target {
        let pages = try await targets().filter { $0.type == "page" && Origin.of($0.url) == origin }
        guard pages.count == 1, let page = pages.first else { throw Refusal(description: "expected one page at \(origin), found \(pages.count)") }
        return page
    }

    /// `expression`'s value in the one top-level page at `origin`.
    public func evaluate(at origin: String, _ expression: String) async throws -> JSONValue? {
        let session = try await attach(to: try await page(at: origin).id)
        defer { Task { _ = try? await send("Target.detachFromTarget", ["sessionId": .string(session)]) } }
        let result = try await send("Runtime.evaluate", ["expression": .string(expression), "returnByValue": true], session: session)
        return result["result"]?["value"]
    }
}

/// An authorizer that passes requests to another, keeps the record of each approval, and
/// keeps only a weak reference to the release it hands back: the run's way to show the
/// release is gone after the handoff.
@MainActor
final class Witness: Authorizer {
    let authorizer: any Authorizer
    private(set) weak var release: Release?
    /// The authorization of each release that passed through.
    private(set) var approvals: [Authorization] = []
    /// Called once each release is approved, before it's handed on (`--change-cart`).
    var afterApproval: (@MainActor () async -> Void)?

    init(_ authorizer: any Authorizer) {
        self.authorizer = authorizer
    }

    var answerable: Set<AutofillField> { authorizer.answerable }
    var asked: [Authorization.Asked] { authorizer.asked }
    var releaseKey: Data? { authorizer.releaseKey }

    func authorize(_ request: AuthorizationRequest) async throws -> Release {
        let release = try await authorizer.authorize(request)
        self.release = release
        approvals.append(release.authorization)
        await afterApproval?()
        return release
    }
}
