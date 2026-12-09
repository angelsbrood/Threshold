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
/// run with the run's authorizer and the order the signal named, one look at the filled form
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
    }

    let run: RoomCheck
    let room: Room
    let gate: ProviderGate
    let checkout: CheckoutWatch
    /// The order the shop's checkout signal named: what the phone shows before Face ID, and its
    /// release signs. Without a showable one, nothing is filled or asked.
    let order: CheckoutOrder?
    /// Claude's adapter, whose processes must be gone before anything is released.
    let claude: ClaudeProvider?
    let options: Options
    /// Text recognition, warming up since the run started.
    let textRecognition: Task<Duration, Never>
    /// The run's authorizer, passed through with only a weak hold on its release.
    private let witness: Witness
    let log: HandoffLog

    init(run: RoomCheck, room: Room, gate: ProviderGate, checkout: CheckoutWatch, order: CheckoutOrder?, claude: ClaudeProvider?, authorizer: any Authorizer,
         options: Options, textRecognition: Task<Duration, Never>) throws {
        self.run = run
        self.room = room
        self.gate = gate
        self.checkout = checkout
        self.order = order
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
        var signal = HandoffLog.Entry(stage: .signal, time: checkout.firedAt ?? Date())
        signal.endpoint = Self.endpoint
        log.append(signal)
        guard let sealedAt = gate.sealedAt else { return failBeforeFilling("the provider wasn't sealed at the signal") }
        log.append(HandoffLog.Entry(stage: .sealed, time: sealedAt))
        // Nothing is released into a room that can still reach anywhere but the endpoint.
        guard options.skipNarrowing || room.egressNarrowing?.endpoint == EgressPolicy.normalized(DemoShop.host) else {
            return failBeforeFilling("the room's egress wasn't narrowed to \(DemoShop.host) at the signal")
        }
        // Nothing is asked of the person without the order it's for.
        guard let order, order.isShowable else { return failBeforeFilling("the checkout signal named no order to show the person") }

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

        let filler = Filler(endpoint: Self.endpoint, order: order, authorizer: witness, log: log, localFrame: { fields in try await localFrame(fields, cdp) })
        switch try await filler.run(DevToolsBrowser(cdp)) {
        case .refused(let refusal):
            return .handoffRefused(refusal.description)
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
    func report(_ end: RunEnd, shop: Shop, expectation: RunExpectation) {
        run.note("")
        run.note("The handoff")
        let entries = (try? HandoffLog.read(log.url)) ?? []
        for entry in entries {
            run.note("     \(entry.stage.rawValue) at \(Self.since(entry.time, entries.first?.time))" + Self.detail(entry))
        }
        if options.keepLocalFrames {
            run.note("local frames written to local-frames/ (--keep-local-frames): a debug run, which doesn't count toward the definition of done")
        }
        if let refusal = expectation.refusedAtHandoff, end == .handoffRefused(refusal.description) {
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
        let approved = approvals.first?.order
        let mismatch = approved.map { $0.mismatch(taken: order?.lines) } ?? "no approval named an order"
        run.check(approvals.count == 1 && mismatch == nil,
                  "the shop's order is the order approved: \(approved?.description ?? "none")" + (mismatch.map { "; \($0)" } ?? ""))
        // Each approval's method is the authorizer's own: the stub's until Face ID's (item 6).
        let methods = Set(approvals.map(\.method.rawValue)).sorted().joined(separator: " and ")
        run.check(approvals.count == 1 && approvals.allSatisfy { $0.fields == DemoShop.asked && $0.endpoint == Self.endpoint },
                  "\(approvals.count) \(methods.isEmpty ? "" : methods + " ")approval\(approvals.count == 1 ? "" : "s"), for exactly the ten fields at \(Self.endpoint)")
        let stages: [HandoffLog.Entry.Stage] = [.signal, .sealed, .providerGone, .lifted, .attached, .page, .form, .authorization, .filled, .checked, .frame, .submitted, .answer, .end]
        run.check(entries.map(\.stage) == stages && entries.last?.release == "cleared",
                  "handoff.jsonl has every stage in order, and the release was cleared: \(entries.map(\.stage.rawValue).joined(separator: ", "))")
        if let frame = entries.first(where: { $0.stage == .frame }) {
            let sought = frame.fields ?? [], seen = frame.seen ?? []
            run.check(!sought.isEmpty && Set(seen) == Set(sought),
                      "the local frame: OCR found \(seen.count) of the \(sought.count) filled values it looks for, in frame \(frame.frames?.count ?? 0), on this Mac only")
        }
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
        return parts.isEmpty ? "" : ": " + parts.joined(separator: ", ")
    }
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
        return release
    }
}
