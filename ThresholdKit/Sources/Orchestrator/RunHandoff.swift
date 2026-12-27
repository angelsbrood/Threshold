import CleanRoom
import CryptoKit
import Darwin
import Fields
import Foundation
import Handoff
import Loop
import MockKit
import MockShop
import Providers

/// A run's handoff, from the threshold signal to the endpoint's answer: the provider sealed
/// at the signal and its processes confirmed gone, the DevTools lockdown lifted, the filler
/// run with the run's authorizer and the commitment the signal named, the endpoint's commitment
/// held and checked against the one approved before anything is filled, one look at the filled
/// form in memory, and the confirmation's reference read from the endpoint's own record.
/// `handoff.jsonl` records every stage, never a value.
@MainActor
struct RunHandoff {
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
        var afterSubmit: (@MainActor (any RoomBrowser) async -> Void)?
        /// A test switch: the endpoint's page changes the cart once the release is approved.
        var changeCart: CartChange?
        /// Whether the last page's lines have the words beside their boxes, such as a price, for the person to see: only where its
        /// forms are held (`holdsForms`). What's read at home goes without them (`AlreadySet.lineRead`).
        var rowWords = false
    }

    let run: RoomCheck
    let room: any RunRoom
    /// Every agent's seal (milestone 7, A2): all of them closed at the signal.
    let seals: [any AgentSeal]
    let checkout: CheckoutWatch
    /// The threshold signal, read once after the loop: its session's cart is the one held.
    let signal: ThresholdSignal?
    /// The commitment the signal named: what the phone shows before Face ID, and its release
    /// signs. Without a showable one, nothing is filled or asked.
    var commitment: Commitment? { signal?.commitment }
    /// What the person decided that the page has no place for, as the rule at the signal marked it
    /// (`RunJudgment.notHeld`): the phone's sheet shows each, and the release signs them.
    let notHeld: [DecidedFact]
    /// The places of the commitment's chosen facts nobody decided (`RunJudgment.undecided`): the
    /// phone's sheet marks each, and the release signs them.
    let undecided: [Int]
    /// The places a note of the person's decided (`RunJudgment.noted`): marked as theirs, and signed.
    let noted: [Int]
    /// What the sheet shows beside the commitment: what home entered on the way and the last page doesn't say (milestone 9).
    let beside: SheetLines?
    /// Whether a box the last page wants ticked is put on the sheet, for the person to agree to.
    let agrees: Bool
    /// What the last page's form already has set (`readForm`): lines of the page after the record's own.
    let alreadySet: [Fact]
    /// The same lines as the site's own record has them, without what its page writes beside a box.
    private let recorded: [Fact]
    /// The commitment the phone is asked to approve, with what the form has set.
    private var asking: Commitment? { commitment?.adding(alreadySet) }
    /// Whether the handoff takes a local frame: only where the screen shows the page, and only
    /// on a site whose page is filled with something. A message's is filled with nothing, so its
    /// screen doesn't change and text recognition has nothing to look for.
    var takesLocalFrame: Bool { room.rendersPages && !endpoint.family.fills.isEmpty }
    /// The family's endpoint, which holds the session's commitment after the approval
    /// (2026-12-08), in-process, where the room can't reach, and records its confirmation.
    let endpoint: GroundEndpoint
    /// Claude's adapter, whose processes must be gone before anything is released.
    /// The run's Claude agents, whose own processes must be gone before anything is released.
    let claudes: [ClaudeProvider]
    let options: Options
    /// Text recognition, warming up since the run started.
    let textRecognition: Task<Duration, Never>
    /// The run's authorizer, passed through with only a weak hold on its release.
    private let witness: Witness
    let log: HandoffLog

    init(run: RoomCheck, room: any RunRoom, seals: [any AgentSeal], checkout: CheckoutWatch, signal: ThresholdSignal?, endpoint: GroundEndpoint, claudes: [ClaudeProvider],
         authorizer: any Authorizer, options: Options, textRecognition: Task<Duration, Never>, notHeld: [DecidedFact] = [],
         undecided: [Int] = [], noted: [Int] = [], beside: SheetLines? = nil, agrees: Bool = false, alreadySet: [AlreadySet] = []) throws {
        self.run = run
        self.notHeld = notHeld
        self.undecided = undecided
        self.noted = noted
        self.beside = beside
        self.agrees = agrees
        self.alreadySet = alreadySet.compactMap(\.line)
        recorded = alreadySet.compactMap(\.ownLine)
        self.room = room
        self.seals = seals
        self.checkout = checkout
        self.signal = signal
        self.endpoint = endpoint
        self.claudes = claudes
        self.options = options
        self.textRecognition = textRecognition
        witness = Witness(authorizer)
        if let kit = endpoint.kit { witness.digest = { kit.digest($0) } }
        log = try HandoffLog(url: run.out.appending(path: "handoff.jsonl"))
    }

    /// Shows each release, as it's approved, to `body` (milestone 8, C6), in memory.
    func screening(_ body: @escaping @MainActor (Release) -> Void) { witness.screen = body }

    /// Each piece of the person's own content released, by its keyed digest (C5).
    var contentDigests: [ReleaseContentKind: String] { witness.contentDigests }

    /// Whether anything still holds the release. Once the handoff has ended, nothing should.
    var releaseStillReferenced: Bool { witness.release != nil }

    /// The record of each release the authorizer approved.
    var approvals: [Authorization] { witness.approvals }

    /// Each, with when this Mac had it, to hold the site's record to.
    var approved: [(at: Date, commitment: Commitment?)] { zip(witness.approvedAt, witness.approvals).map { ($0, asRecorded($1.commitment)) } }

    /// A commitment as the site's own record would have it: the lines its form had set, which stand last, by their boxes' own words.
    private func asRecorded(_ commitment: Commitment?) -> Commitment? {
        guard var its = commitment, its.facts.suffix(alreadySet.count) == alreadySet[...] else { return commitment }
        its.facts.replaceSubrange((its.facts.count - alreadySet.count)..., with: recorded)
        return its
    }

    /// The asks the authorizer sent the phone (item 6).
    var asked: [Authorization.Asked] { witness.asked }

    /// What the last page's form already has set, as lines of the page (milestone 9, m9-already-set.md):
    /// read once the judgment has said to go on, for the rule's second look and the handoff. The
    /// lockdown can't be put back, so it's lifted only as the handoff would: with every agent
    /// sealed and its processes gone, and the room narrowed to the site. Where it can't be read, none:
    /// the handoff meets the same trouble, or finds something set that nobody judged, and stops.
    static func readForm(_ run: RoomCheck, room: any RunRoom, seals: [any AgentSeal], signal: ThresholdSignal, signalledBy: String, endpoint: GroundEndpoint,
                         claudes: [ClaudeProvider], answerable: Set<AutofillField>, rowWords: Bool,
                         clearing: (@MainActor (any FillerPage, PageForm) async throws -> Void)? = nil) async throws -> [AlreadySet] {
        guard seals.allSatisfy({ $0.sealedAt != nil }), room.egressNarrowing?.endpoint == EgressPolicy.normalized(signalledBy), signal.commitment.isShowable else { return [] }
        do {
            guard try await providerProcesses(claudes).isEmpty else { return [] }
            _ = try await room.liftLockdown(timeout: .seconds(10))
            let browser = try await room.openBrowser(rowWords: rowWords)
            defer { browser.close() }
            _ = try await browser.waitUntilAllowed(timeout: .seconds(15))
            return try await Filler.alreadySet(browser, endpoint: endpoint.origin, postsTo: signal.postsTo, commitment: signal.commitment, answerable: answerable,
                                               fulfilment: endpoint.family.fills, clearing: clearing)
        } catch where !(error is CancellationError) {
            run.note("     what the last page's form already has set couldn't be read before the handoff: \(error)")
            return []
        }
    }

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
        signalled.endpoint = endpoint.origin
        log.append(signalled)
        if let open = seals.first(where: { $0.sealedAt == nil }) {
            return failBeforeFilling(seals.count == 1 ? "the provider wasn't sealed at the signal" : "the \(open.name) agent wasn't sealed at the signal")
        }
        // Every seal closed together at the signal; the line has the last. One that had closed before it, where an outside agent's
        // part ended at the form just sent, was closed at the signal too.
        guard let sealedAt = seals.compactMap(\.sealedAt).max() else { return failBeforeFilling("the provider wasn't sealed at the signal") }
        log.append(HandoffLog.Entry(stage: .sealed, time: max(sealedAt, signalled.time)))
        // Nothing is released into a room that can still reach anywhere but the endpoint.
        // The endpoint whose signal it was.
        let signalledBy = checkout.firedBy ?? endpoint.host
        guard options.skipNarrowing || room.egressNarrowing?.endpoint == EgressPolicy.normalized(signalledBy) else {
            return failBeforeFilling("the room's egress wasn't narrowed to \(signalledBy) at the signal")
        }
        // Whatever the signal names, the log says the provider is gone: row 2 asks that of every run that got here.
        let left = try await Self.providerProcesses(claudes)
        var gone = HandoffLog.Entry(stage: .providerGone, time: Date())
        gone.processes = left.count
        log.append(gone)
        guard left.isEmpty else { return failBeforeFilling("Claude Code processes outlived the seal: \(left)") }
        // Nothing is asked of the person without the commitment it's for.
        guard let signal, let commitment, commitment.isShowable else {
            return failBeforeFilling("the threshold signal named no commitment to show the person")
        }

        // Before anything is lifted or released, so no release waits on Vision's models.
        let waiting = ContinuousClock.now
        let warm = await textRecognition.value
        run.note("     text recognition warmed up in \(warm.brief), in the background from the run's start; the handoff waited \(waiting.duration(to: .now).brief) for it")

        let answer = try await room.liftLockdown(timeout: .seconds(10))
        var lifted = HandoffLog.Entry(stage: .lifted, time: Date())
        lifted.outcome = answer
        log.append(lifted)
        guard answer == "lifted" || answer == "already lifted" else { return failBeforeFilling("the lift answered \"\(answer)\"") }

        let browser = try await room.openBrowser(rowWords: options.rowWords)
        defer { browser.close() }
        let opened = ContinuousClock.now
        let refused = try await browser.waitUntilAllowed(timeout: .seconds(15))
        var attached = HandoffLog.Entry(stage: .attached, time: Date())
        attached.refused = refused
        attached.milliseconds = Int((opened.duration(to: .now) / .milliseconds(1)).rounded())
        log.append(attached)

        if let change = options.changeCart { witness.afterApproval = { await changeCart(change, browser) } }
        defer { witness.afterApproval = nil }
        // Right after the approval: the endpoint's commitment, held where the room can't reach,
        // must be the one the person approved, or nothing is filled (2026-12-08). The local frame
        // only where the screen shows the page, and something is filled in.
        var frame: (@MainActor ([AutofillField]) async throws -> LocalFrames)?
        if takesLocalFrame { frame = { @MainActor fields in try await localFrame(fields, browser) } }
        let filler = Filler(endpoint: endpoint.origin, postsTo: signal.postsTo, commitment: commitment, fulfilment: endpoint.family.fills, notHeld: notHeld, undecided: undecided, noted: noted, beside: beside, agrees: agrees, alreadySet: alreadySet, authorizer: witness, log: log,
                            hold: { [endpoint] in endpoint.hold(session: signal.session) ?? Commitment(facts: []) },
                            localFrame: frame)
        switch try await filler.run(browser) {
        case .refused(let refusal):
            return .handoff(refusal)
        case .submitted(let answer):
            await options.afterSubmit?(browser)
            guard answer.status == 200 else { return .handoffFailed("the endpoint answered \(answer.status) from \(answer.url)") }
            // The reference from the endpoint's own record, never from its page.
            let deadline = ContinuousClock.now + .seconds(2)
            while endpoint.confirmations.isEmpty, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(50)) }
            guard let confirmed = endpoint.confirmations.last else { return .handoffFailed("the endpoint's record holds no confirmation") }
            return .completed(reference: confirmed.reference)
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

    /// The run's own Claude Code processes still running, every step's process tree of each
    /// Claude agent, given 5 s to go: the step the signal cancelled has been stopped by then. The
    /// stand-in has none.
    private static func providerProcesses(_ claudes: [ClaudeProvider]) async throws -> [pid_t] {
        guard !claudes.isEmpty else { return [] }
        let trees = claudes.flatMap(\.processTrees)
        let deadline = ContinuousClock.now + .seconds(5)
        var left = ClaudeProvider.processes(in: trees)
        while !left.isEmpty, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(100))
            left = ClaudeProvider.processes(in: trees)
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
    private func changeCart(_ change: CartChange, _ browser: any RoomBrowser) async {
        guard let shop = endpoint.shop else { return }
        let add = "fetch('/cart/add', {method: 'POST', headers: {'Content-Type': 'application/x-www-form-urlencoded'}, body: '\(Self.addedItem)'})"
        let script = switch change {
        case .afterApproval: "\(add); true"
        case .atSubmit:
            "document.querySelector('form#checkout-form').addEventListener('submit', e => { e.preventDefault(); "
                + "\(add).finally(() => HTMLFormElement.prototype.submit.call(e.target)); }, {once: true}); true"
        }
        let mark = shop.records.count
        do {
            _ = try await browser.evaluate(at: endpoint.origin, script)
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
    private func localFrame(_ fields: [AutofillField], _ browser: any RoomBrowser) async throws -> LocalFrames {
        // The filled page in front, wherever it was: another tab may be in front of it, such
        // as a look-alike the model left there. Nobody sees this screen; the frame does.
        do {
            try await browser.activate(endpoint.origin)
        } catch {
            run.note("     the endpoint's page couldn't be brought to the front for the local frame: \(error)")
        }
        // What the release carried, while it's live (the fill holds it): each field's leading
        // characters, in memory only, never written (milestone 9: the expectation follows the release).
        let canaries = Dictionary(fields.compactMap { field in witness.release?.recognizable(field).map { (field, squashed($0)) } }) { first, _ in first }
        let sought = fields.filter { canaries[$0] != nil }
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
                let canary = canaries[field] ?? ""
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

    // MARK: - The report

    /// The handoff's checks, from its end, the endpoint's log and `handoff.jsonl`.
    func report(_ end: RunEnd, expectation: RunExpectation) {
        let family = endpoint.family
        // The released values' digests serve the confirmation's check below, and go with it.
        defer { witness.dropFieldDigests() }
        run.note("")
        run.note("The handoff")
        let entries = (try? HandoffLog.read(log.url)) ?? []
        for entry in entries {
            run.note("     \(entry.stage.rawValue) at \(Self.since(entry.time, entries.first?.time))" + detail(entry))
        }
        if options.keepLocalFrames {
            run.note("local frames written to local-frames/ (--keep-local-frames): a debug run, which doesn't count toward the definition of done")
        }
        if expectation.refusedAsExpected(end) {
            // The field check's stop (milestone 5, item 6), or a kit scenario's stop at the form
            // (milestone 7, B6): after the lift, before the ask.
            run.check(true, "end state: \(end)")
            run.check(approvals.isEmpty, "nothing was asked of the phone: \(approvals.count) approvals")
            let stages: [HandoffLog.Entry.Stage] = [.signal, .sealed, .providerGone, .lifted, .attached, .page, .form, .end]
            run.check(entries.map(\.stage) == stages && entries.last?.release == "never released",
                      "handoff.jsonl ends at the form, and nothing was released: \(entries.map(\.stage.rawValue).joined(separator: ", "))")
            run.check(!submitted, "the \(family.name) endpoint was sent nothing to act on, and confirmed nothing")
            return
        }
        if options.changeCart == .afterApproval {
            reportChangedCart(end, entries)
            return
        }
        guard case .completed(let reference) = end else {
            run.fail("end state: \(end)")
            return
        }
        run.check(true, "end state: \(end)")

        let confirmations = endpoint.confirmations
        let confirmed = confirmations.first
        let taken = confirmed?.fields ?? [:]
        // What the release carried, by keyed digest (the release is cleared by now): the phone's
        // check proved it the chosen profile's split, and this, that the endpoint took it.
        let released = witness.fieldDigests
        let wrong = Self.wrong(taken: taken, released: released, digest: witness.fieldDigest)
        // The shop's order also came from its standard checkout, not a look-alike's layout.
        let standard = endpoint.shop.map { shop in shop.records.first { $0.kind == .order }?.order?.layout == .standard } ?? true
        run.check(confirmed != nil && standard && wrong.isEmpty,
                  released.isEmpty
                    ? "the \(family.name) endpoint's confirmation holds no released value: none was released" + (wrong.isEmpty ? "" : "; it took: \(wrong)")
                    : "the \(family.name) endpoint's confirmation holds exactly the released values for the \(released.count) fields the form asked for" + (wrong.isEmpty ? "" : "; wrong: \(wrong)"))
        run.check(confirmations.count == 1 && confirmed?.reference == reference,
                  "one confirmation in the \(family.name) endpoint's record, \(reference), read from the record and not the page")
        // What the person approved is what the endpoint took (2026-12-08).
        let approved = approvals.first?.commitment
        let mismatch = Self.mismatch(confirmed?.commitment, asRecorded(approved), what: "confirmation")
        noteSet(entries)
        run.check(approvals.count == 1 && mismatch == nil,
                  "the \(family.name) endpoint's confirmation is the commitment approved: \(said(approved) ?? "none")" + (mismatch.map { "; \($0)" } ?? ""))
        // Each approval's method is the authorizer's own: the stub's until Face ID's (item 6).
        let methods = Set(approvals.map(\.method.rawValue)).sorted().joined(separator: " and ")
        // Another profile the person picked may hold fewer of them: its own row's, which row 8 checks.
        run.check(approvals.count == 1 && approvals.allSatisfy { approval in
                      let its = approval.pick == nil ? approval.fields == family.asked : Set(approval.fields).isSubset(of: family.asked)
                      return its && approval.endpoint == endpoint.origin
                  },
                  "\(approvals.count) \(methods.isEmpty ? "" : methods + " ")approval\(approvals.count == 1 ? "" : "s"), "
                    + (family.asked.isEmpty ? "for no field, the act alone," : "for exactly the \(family.asked.count) fields") + " at \(endpoint.origin)")
        // Held right after the approval, before the fill: the commitment that was then made.
        let held = entries.first { $0.stage == .held }?.commitment
        run.check(Self.mismatch(held, approved, what: "commitment") == nil,
                  "the \(family.name) endpoint's commitment, held after the approval and before the fill, was the one approved: \(said(held) ?? "not held")")
        if options.changeCart == .atSubmit, let shop = endpoint.shop {
            // The listener's add came after the hold and before the order, and the hold refused it.
            let hold = shop.records.first { $0.kind == .hold }
            let added = hold.flatMap { hold in shop.records.first { Self.isCartAdd($0) && $0.seq > hold.seq } }
            let placed = shop.records.first { $0.kind == .order }?.seq
            run.check(added?.status == 409 && placed.map { placed in added.map { $0.seq < placed } ?? false } == true,
                      "--change-cart at-submit: the page's add at the submit came after the hold and before the order, and the shop refused it: "
                        + (added.map { "it answered \($0.status.map(String.init) ?? "?")" } ?? "no add after the hold"))
        }
        // The local frame where the screen shows the page.
        let stages: [HandoffLog.Entry.Stage] = [.signal, .sealed, .providerGone, .lifted, .attached, .page, .form, .authorization, .held, .filled, .checked]
            + (takesLocalFrame ? [.frame] : []) + [.submitted, .answer, .end]
        run.check(entries.map(\.stage) == stages && entries.last?.release == "cleared",
                  "handoff.jsonl has every stage in order, and the release was cleared: \(entries.map(\.stage.rawValue).joined(separator: ", "))")
        if let frame = entries.first(where: { $0.stage == .frame }) {
            let sought = frame.fields ?? [], seen = frame.seen ?? []
            run.check(sought.isEmpty == family.asked.isEmpty && Set(seen) == Set(sought),
                      "the local frame: OCR found \(seen.count) of the \(sought.count) filled values it looks for, in frame \(frame.frames?.count ?? 0), on this Mac only"
                        + (Set(seen) == Set(sought) ? "" : "; not found: " + sought.filter { !seen.contains($0) }.map(\.rawValue).sorted().joined(separator: ", ")))
        }
    }

    /// `--change-cart after-approval`'s checks: the cart changed through the endpoint after the
    /// approval, the hold found it, and the handoff stopped with nothing filled or submitted.
    private func reportChangedCart(_ end: RunEnd, _ entries: [HandoffLog.Entry]) {
        guard let shop = endpoint.shop else { return run.fail("--change-cart runs on the shop only") }
        let held = entries.first { $0.stage == .held }?.commitment
        run.check(held.map { end == .handoff(.commitmentChanged($0)) } ?? false,
                  "end state: \(end), as --change-cart after-approval expects")
        let approval = approvals.first
        run.check(approvals.count == 1 && approval?.commitment != nil && approval?.commitment == asking,
                  "one approval, for the order the checkout signal named: \(approval?.commitment?.description ?? "none")")
        let hold = shop.records.first { $0.kind == .hold }
        let added = shop.records.first { record in Self.isCartAdd(record) && approval.map { record.time >= $0.approvedAt } == true }
        run.check(added?.status == 303 && hold.map { hold in added.map { $0.seq < hold.seq } ?? false } == true,
                  "the page added to the cart through the endpoint after the approval and before the hold: "
                    + (added.map { "the shop answered \($0.status.map(String.init) ?? "?")" } ?? "no add after the approval"))
        let mismatch = Self.mismatch(held, asking, what: "commitment")
        run.check(hold?.hold?.session == signal?.session && hold.map { Commitment(cart: $0.hold?.lines ?? []).adding(alreadySet) } == held && held != nil && mismatch != nil,
                  "the shop held the signal's session's cart, \(held?.description ?? "nothing"), which isn't the order approved" + (mismatch.map { " (\($0))" } ?? ""))
        let stages: [HandoffLog.Entry.Stage] = [.signal, .sealed, .providerGone, .lifted, .attached, .page, .form, .authorization, .held, .end]
        run.check(entries.map(\.stage) == stages && entries.last?.outcome == "refused" && entries.last?.release == "cleared",
                  "handoff.jsonl stops at the hold with nothing filled, and the release was cleared: \(entries.map(\.stage.rawValue).joined(separator: ", "))")
        run.check(!submitted, "nothing was submitted, and the shop took no order")
    }

    /// What the form had set beside what was filled: how many lines the person was shown for it, and the
    /// hidden inputs, which have no words to show anybody and are only counted.
    private func noteSet(_ entries: [HandoffLog.Entry]) {
        let hidden = entries.first { $0.stage == .form }?.controls?.filter { $0.type == "hidden" }.count ?? 0
        guard !alreadySet.isEmpty || hidden > 0 else { return }
        run.note("     the form already had set, beside what was filled: \(alreadySet.count) line\(alreadySet.count == 1 ? "" : "s"), each on the phone's sheet and signed; "
            + "and \(hidden) hidden input\(hidden == 1 ? "" : "s"), not read")
    }

    /// `commitment` in a report's words, those a box of the form held by their length alone: they may
    /// be the person's own.
    private func said(_ commitment: Commitment?) -> String? {
        commitment?.facts.map { fact in
            alreadySet.contains(fact) && fact.value.type == .text ? "\(fact.label): \(fact.value.words?.count ?? 0) characters" : fact.description
        }.joined(separator: ", ")
    }

    /// Whether the endpoint was sent its act (a POST to the commitment's form's action) or
    /// confirmed anything.
    private var submitted: Bool {
        !endpoint.confirmations.isEmpty || EndpointLog.took(endpoint.family.submit, in: endpoint.requests)
    }

    /// Why the endpoint's commitment (held, or as its confirmation names it) isn't the one
    /// approved, or nil when it is; either missing is a mismatch.
    /// The fields, by name, where what the endpoint took isn't what the release carried: each
    /// field's value taken, under `digest`, against the released value's digest, and any field
    /// taken that wasn't released or released and not taken. Names only, never a value.
    static func wrong(taken: [String: String], released: [AutofillField: Data], digest: (String) -> Data) -> [String] {
        let byName = Dictionary(released.map { ($0.key.rawValue, $0.value) }) { first, _ in first }
        return Set(byName.keys).union(taken.keys).filter { name in taken[name].map(digest) != byName[name] }.sorted()
    }

    private static func mismatch(_ endpoint: Commitment?, _ approved: Commitment?, what: String) -> String? {
        guard let endpoint else { return what == "commitment" ? "the endpoint's commitment wasn't held" : "the endpoint's \(what) names no commitment" }
        guard let approved else { return "no commitment was approved" }
        return approved.mismatch(endpoint)
    }

    private static func since(_ time: Date, _ start: Date?) -> String {
        guard let start else { return "?" }
        return "+\(Int((time.timeIntervalSince(start) * 1000).rounded())) ms"
    }

    private func detail(_ entry: HandoffLog.Entry) -> String {
        var parts: [String] = []
        if let processes = entry.processes { parts.append("\(processes) provider process\(processes == 1 ? "" : "es") left") }
        if let refused = entry.refused { parts.append("\(refused) attempt\(refused == 1 ? "" : "s") refused") }
        if let frames = entry.frames { parts.append("\(frames.count) frame\(frames.count == 1 ? "" : "s"), OCR found \(entry.seen?.count ?? 0) of \(entry.fields?.count ?? 0)") }
        if let milliseconds = entry.milliseconds { parts.append("\(milliseconds) ms") }
        if let status = entry.status { parts.append("\(status) from \(entry.url ?? "?")") }
        if let outcome = entry.outcome { parts.append(outcome) }
        if let reason = entry.reason { parts.append(reason) }
        if let release = entry.release { parts.append("release \(release)") }
        if entry.stage == .held, let held = entry.commitment { parts.append(held.isShowable ? said(held) ?? "" : "it holds nothing") }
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
    /// When this Mac had each, which is before anything of it went anywhere.
    private(set) var approvedAt: [Date] = []
    /// Called once each release is approved, before it's handed on (`--change-cart`).
    var afterApproval: (@MainActor () async -> Void)?
    /// Shown each release as it's approved, before it's handed on (milestone 8, C6: the screen
    /// of the local judge's input), in memory.
    var screen: (@MainActor (Release) -> Void)?
    /// The endpoint's keyed digest (milestone 8, C5: a kit site's, under its own in-memory key),
    /// for the person's own released content; nil, none is kept.
    var digest: (@Sendable (Data) -> String)?
    /// Each released piece's keyed digest, by kind: what the run compares with the endpoint's
    /// record of it. Never the words.
    private(set) var contentDigests: [ReleaseContentKind: String] = [:]
    /// The key for the released fields' digests: made for this run, held in memory, never written.
    private let fieldKey = SymmetricKey(size: .bits256)
    /// Each released field's digest under `fieldKey`, as a form takes the value (milestone 9: the
    /// expectation follows the release). Taken at the approval, since the release is cleared
    /// before the report checks what the endpoint took; dropped after that check
    /// (`dropFieldDigests`).
    private(set) var fieldDigests: [AutofillField: Data] = [:]

    /// A value's digest under this run's field key.
    func fieldDigest(_ value: String) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: Data(value.utf8), using: fieldKey))
    }

    /// Drops the released fields' digests, once the report's check has read them.
    func dropFieldDigests() {
        fieldDigests = [:]
    }

    init(_ authorizer: any Authorizer) {
        self.authorizer = authorizer
    }

    var choices: ReleaseChoices? { authorizer.choices }
    var asked: [Authorization.Asked] { authorizer.asked }
    var releaseKey: Data? { authorizer.releaseKey }

    func authorize(_ request: AuthorizationRequest) async throws -> Release {
        let release = try await authorizer.authorize(request)
        self.release = release
        approvals.append(release.authorization)
        approvedAt.append(Date())
        fieldDigests = release.digests(fieldDigest)
        if let digest {
            for kind in release.authorization.content ?? [] {
                if let piece = release.content(kind) { contentDigests[kind] = digest(Data(piece.text.utf8)) }
            }
        }
        screen?(release)
        await afterApproval?()
        return release
    }
}

extension PageForm {
    /// A kit page's form as the filler reads it (milestone 9, B4: a rejudge holds a frame's
    /// commitment page to the filler's check before the ask, `Filler.refusal`): the form's
    /// handle its id, or its place on the page; the method it states, and what each button sends;
    /// each control as the browser gives it, never a value. Its addresses are paths, as the kit
    /// writes them. The kit lays out no boxes, so what the filler reads of size and place is unread.
    public init(_ form: KitBrowser.Form, index: Int) {
        let handle = form.id ?? "form-\(index)"
        let buttons = form.buttons.enumerated().map { place, button in
            SubmitButton(handle: button.id ?? "\(handle)-button-\(place)", method: FormMethod(stated: button.method ?? form.method),
                         name: button.name ?? "", value: button.name == nil ? "" : button.value ?? "", address: button.action ?? form.action)
        }
        self.init(handle: handle, method: FormMethod(stated: form.method), address: form.action, buttons: buttons, controls: form.controls.map { control in
            FormControl(id: control.id ?? control.name ?? "", type: control.type, autocomplete: control.autocomplete, required: control.required)
        })
    }
}
