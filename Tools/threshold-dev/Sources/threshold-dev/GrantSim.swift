import Foundation
import Grants
import Handoff
import Link
import Local
import Orchestrator

/// `link serve --test --enroll --grant`'s one task (milestone 6 grants, item 7): the calendar
/// task, run end to end with the scripted provider as Threshold for macOS runs a phone's task.
/// The context is the phone's, the grant is asked of the phone over the link, the local layer is
/// the stand-ins', and the run ends at the checkout signal. The report's grant rows run with the
/// synthetic calendar's canary. Its lines name kinds, counts and the run's folder, never a date or
/// an entry.
@MainActor
enum GrantOnce {
    /// The ask: it times against an event the synthetic calendar holds, in its own words.
    static let task = "Buy a birthday card for Wren, arriving before \(SyntheticCalendar.about)"

    /// The controls: none, the canary pasted into the note (the canary row must fail), or the
    /// footprint telling the card another outcome (the phone's card row must fail).
    enum Control: String, Sendable {
        case none
        case pasteCanary = "paste-canary"
        case misreport
    }

    static func run(_ run: LinkDesk.Run, releaseKey: Data, control: Control, out: URL, tell: @Sendable (String) -> Void) async {
        // The run's report lines go to stderr: the server's stdout carries only pairing codes.
        RoomCheck.echo = { FileHandle.standardError.write(Data("\($0)\n".utf8)) }
        await run.update(.working, provider: "scripted")
        let folder = out.appending(path: "run-\(ThresholdPaths.stamp())")
        var options: Orchestrator.Options
        do {
            options = Orchestrator.Options(task: task, provider: .scripted, out: folder, room: try VM.RoomOptions.parse([]).settings)
        } catch {
            tell("GRANT not run: \(error)")
            await run.update(.failed, detail: "the test host couldn't set up the run")
            return
        }
        options.local = .scripted
        options.stopAtCheckout = true
        options.context = PhoneContext(run: run)
        options.grants = PhoneGrants(run: run)
        options.grantCanary = SyntheticCalendar.canary
        options.pasteCanary = control == .pasteCanary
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
                footprint.grants = [Footprint.GrantAsked(operation: asked.operation, outcome: asked.outcome == "found" ? "not-found" : "found")]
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
        tell("GRANT \(record.passed ? "passed" : "failed") (\(control.rawValue)), \(record.endState.map { "\($0)" } ?? "no end"); report in \(folder.path)")
    }
}
