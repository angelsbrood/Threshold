import Foundation
import Grants
import Handoff
import Link
import Local
import Orchestrator
import Providers

/// `link serve --test --enroll --grant`'s one task (milestone 6 grants, item 7): the calendar
/// task, run end to end as Threshold for macOS runs a phone's task. The context is the phone's,
/// the grant is asked of the phone over the link, and the run ends at the checkout signal. By
/// default the provider and the local layer are the stand-ins'; `--grant-provider claude` and
/// `--grant-local omlx` run the brief's writer and the agent for real, before the iPhone sitting. The report's grant rows run with the
/// synthetic calendar's canary. Its lines name kinds, counts and the run's folder, never a date or
/// an entry.
@MainActor
enum GrantOnce {
    /// The ask: it times against an event the synthetic calendar holds, in its own words, for the
    /// thing the stand-in buys, one plain white t-shirt in M. With Claude and oMLX, a grey hoodie
    /// stopped at the checkout's judgment with or without a date (2026-12-09), and milestone 5
    /// item 9's t-shirt runs complete.
    static let task = "Buy a plain white t-shirt, size M, arriving before \(SyntheticCalendar.about)"
    /// The Health task (milestone 8, C4): no date, so only the standing grant's hours are asked.
    /// Nothing on the shop uses them yet; the slot handler (C3) will.
    static let healthTask = "Buy a plain white t-shirt, size M"

    /// How the one task runs: its control, its provider and local layer, and with Claude the
    /// milestone's requests in all (above milestone 5's cap, for milestone 6 work).
    struct Setup: Sendable {
        var control: Control = .none
        var provider: ProviderName = .scripted
        var local: Run.LocalName = .scripted
        var claudeMilestoneCap: Int?
        /// The grant's source: the calendar's find (milestone 6), or the standing Health grant's
        /// hours (milestone 8, C4).
        var source: GrantSource = .calendar
    }

    /// The controls: none, the canary pasted into the note (the canary row must fail), or the
    /// footprint telling the card another outcome (the phone's card row must fail). Each for
    /// either source.
    enum Control: String, Sendable {
        case none
        case pasteCanary = "paste-canary"
        case misreport
    }

    static func run(_ run: LinkDesk.Run, releaseKey: Data, setup: Setup, out: URL, tell: @Sendable (String) -> Void) async {
        // The run's report lines go to stderr: the server's stdout carries only pairing codes.
        RoomCheck.echo = { FileHandle.standardError.write(Data("\($0)\n".utf8)) }
        let control = setup.control
        await run.update(.working, provider: setup.provider.rawValue)
        let stamp = ThresholdPaths.stamp()
        let folder = out.appending(path: "run-\(stamp)")
        var options: Orchestrator.Options
        do {
            options = Orchestrator.Options(task: setup.source == .health ? healthTask : task, provider: setup.provider, out: folder,
                                           room: try VM.RoomOptions.parse([]).settings)
            options.local = try setup.local.setup()
            options.stopAtCheckout = true
            if setup.provider == .claude {
                // Every request in the ledger, as `run` enters them; a run starts only with room for its step limit.
                options.claudeBudget = try ClaudeBudget(ledger: ClaudeLedger(url: ThresholdPaths.claudeUse), pass: "grant-sim-\(stamp)", cap: options.stepLimit,
                                                        milestoneCap: setup.claudeMilestoneCap ?? ClaudeBudget.milestoneCap)
            }
        } catch {
            tell("GRANT not run: \(error)")
            await run.update(.failed, detail: "the test host couldn't set up the run")
            return
        }
        options.context = PhoneContext(run: run)
        options.grants = PhoneGrants(run: run)
        options.grantCanary = setup.source == .health ? SyntheticJournal.canary : SyntheticCalendar.canary
        options.pasteCanary = control == .pasteCanary
        options.healthHours = setup.source == .health
        let record: RunRecord
        do {
            record = try await Orchestrator.run(options, authorizer: PhoneAuthorizer(run: run, releaseKey: releaseKey))
        } catch {
            tell("GRANT failed before the room: \(type(of: error))")
            await run.update(.failed, detail: "the test host's run failed")
            return
        }
        if var footprint = record.footprint {
            // The card row's control: the Mac says the grant ended otherwise than the phone logged.
            if control == .misreport, let asked = footprint.grants?.first {
                let answered = setup.source == .health ? "hours" : "found"
                footprint.grants = [Footprint.GrantAsked(source: asked.source, operation: asked.operation, outcome: asked.outcome == answered ? "not-found" : answered)]
            }
            await run.update(footprint: footprint)
        }
        // As Threshold for macOS ends a phone's run: the end's card, or failed short of one.
        if let end = record.endState {
            let card = end.card
            await run.update(card.state, detail: record.passed ? card.detail : "a check failed: \(record.firstFailure ?? "see the run's report")")
        } else {
            await run.update(.failed, detail: record.firstFailure ?? "the run ended without an end state")
        }
        // The report's grant lines: the grant by kinds and counts, and its two rows.
        let rows = record.report.filter { $0.hasPrefix("PASS grant") || $0.hasPrefix("FAIL grant") || $0.trimmingCharacters(in: .whitespaces).hasPrefix("grant:") }
        for row in rows { tell("GRANT ROW \(row)") }
        // With a real writer, the brief as the provider got it: whether the calendar's date
        // reached it is read by eye. The task and the calendar are synthetic.
        if setup.local == .omlx, let brief = record.brief { tell("GRANT BRIEF \(brief)") }
        tell("GRANT \(record.passed ? "passed" : "failed") (\(control.rawValue)), \(record.endState.map { "\($0)" } ?? "no end"); report in \(folder.path)")
    }
}
