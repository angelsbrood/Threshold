import Foundation
import Grants
import Household
import Link

/// A task's grant (milestone 6 grants, item 6), after the draw and before the brief: when the
/// phone offers its calendar and the ask hangs on a date or a free time the vault doesn't hold,
/// the Mac asks the phone for one grant, and the answer becomes the brief writer's note
/// ("[calendar] the dinner with Wren: Friday 11 December, 7 pm"). The "about" words are the ask's
/// own, so nothing new about the person is described to the Mac.
///
/// When the phone couldn't say which event it was (no model to judge, or nothing matched), the
/// person is asked the draw's missing-detail question for a date: go on without one, or stop.
/// Any other outcome (Don't Allow, no calendar allowed, the sheet's expiry) goes on without a
/// date. The report and the footprint give kinds and counts, never the ask's words.
@MainActor
struct RunGrants {
    /// What the ask needs, by the rule; nil if nothing.
    let need: GrantNeed?
    /// The grant asked, and its reply, or why there was none.
    let grant: Grant?
    let reply: GrantReply?
    let failure: String?
    let took: Duration
    /// The missing-detail question for a date, when it was asked.
    let asked: DrawQuestion?
    /// What the brief's writer gets, after the draw's notes.
    let notes: [String]

    /// The detector kept (item 6's probe): the rule, the simplest at 95% or better on the
    /// development set.
    static let detector = "rule"

    /// Runs `ask`'s grant on `channel`, if it needs one and the phone offers the calendar.
    /// Throws what stops the run before the room: the person's stop on the question, or the
    /// task's withdrawal.
    static func run(ask: String, channel: any GrantChannel, source: (any ContextSource)?, now: Date = Date(),
                    calendar: Calendar = .current, detect: (String) -> GrantNeed? = GrantNeedRule.detect, pasted: String? = nil) async throws -> RunGrants? {
        guard await channel.sources.contains(.calendar), let need = detect(ask) else { return nil }
        let grant = need.grant(task: channel.task, from: now)
        let started = ContinuousClock.now
        var reply: GrantReply?
        var failure: String?
        do {
            reply = try await channel.ask(grant)
        } catch let error as ContextError where error == .withdrawn || error == .cancelled {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            failure = Self.kind(of: error)
        }
        let took = started.duration(to: .now)
        var asked: DrawQuestion?
        if let outcome = reply?.outcome, outcome.asksForADate, let source {
            let question = DrawQuestion(missingDate: true)
            let answer = try await source.ask(question)
            guard question.admits(answer) else { throw ContextError.answerOutOfRange }
            asked = question
        }
        var notes = reply.flatMap { Self.note(for: grant, outcome: $0.outcome, calendar: calendar) }.map { [$0] } ?? []
        // The canary row's positive control: a run that pastes the calendar's text into its note.
        if let pasted { notes = notes.map { "\($0) (\(pasted))" } }
        return RunGrants(need: need, grant: grant, reply: reply, failure: failure, took: took, asked: asked, notes: notes)
    }

    /// The brief writer's note for `outcome`: the event's start, or the free times' starts. Nil
    /// when it gave back no date.
    static func note(for grant: Grant, outcome: GrantOutcome, calendar: Calendar) -> String? {
        switch (grant.operation, outcome) {
        case (.findEvent(let about), .found(let interval)):
            return "[calendar] \(about): \(when(interval.start, calendar: calendar))"
        case (.freeTime(let minutes), .free(let times)) where !times.isEmpty:
            return "[calendar] free for \(minutes) minutes: " + times.map { when($0.start, calendar: calendar) }.joined(separator: "; ")
        default:
            return nil
        }
    }

    /// "Friday 11 December, 7 pm", "Monday 14 December, 10:30 am".
    static func when(_ date: Date, calendar: Calendar) -> String {
        let style = Date.FormatStyle(locale: Locale(identifier: "en_GB"), calendar: calendar, timeZone: calendar.timeZone)
        let day = date.formatted(style.weekday(.wide).day().month(.wide))
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        let hour = parts.hour ?? 0
        let minute = parts.minute ?? 0
        let twelve = hour % 12 == 0 ? 12 : hour % 12
        return "\(day), \(twelve)" + (minute == 0 ? "" : String(format: ":%02d", minute)) + (hour < 12 ? " am" : " pm")
    }

    /// An error's kind, never its words: a desk's error may quote what it was given.
    static func kind(of error: any Error) -> String {
        switch error {
        case let error as ContextError:
            switch error {
            case .expired: "expired"
            case .malformed: "malformed"
            case .unavailable: "unavailable"
            default: "other"
            }
        default: String(describing: type(of: error))
        }
    }

    /// The run's grant rows (item 7). The answer's shape: no text on the wire. With `canary`
    /// (the synthetic calendar's title of an in-window event), that it reached none of the
    /// run's files, its notes, brief, footprint or report so far.
    func check(_ run: RoomCheck, canary: String?, folder: URL, brief: String?, footprint: Footprint?) {
        if let wire = reply?.wire {
            do {
                let shape = try GrantAnswerShape.read(wire)
                run.check(shape.outside.isEmpty, "grant answer: no text on the wire, \(shape.strings) strings, each a key, an id or a fixed value"
                          + (shape.outside.isEmpty ? "" : "; \(shape.outside.count) outside them"))
            } catch {
                run.fail("grant answer: the frame's body isn't JSON")
            }
        } else if grant != nil {
            run.note("    grant answer: none came, so no shape to check")
        }
        guard let canary else { return }
        let found = Self.canary(canary, in: folder, texts: [("its notes", notes.joined(separator: "\n")), ("its brief", brief ?? ""),
                                                          ("its footprint", footprint.flatMap { try? String(decoding: JSONEncoder().encode($0), as: UTF8.self) } ?? ""),
                                                          ("its report", run.report.joined(separator: "\n"))])
        run.check(found.places.isEmpty, "grant canary: the calendar's canary title is in none of the run's \(found.files) files, its notes, brief, footprint or report"
                  + (found.places.isEmpty ? "" : "; it is in \(found.places.joined(separator: ", "))"))
    }

    /// Where `canary` is: the files under `folder` that hold its bytes, by path from it, and the
    /// texts named that hold it.
    static func canary(_ canary: String, in folder: URL, texts: [(String, String)]) -> (files: Int, places: [String]) {
        let needle = Data(canary.utf8)
        var files = 0
        var places: [String] = []
        let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey])
        while let url = enumerator?.nextObject() as? URL {
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { continue }
            files += 1
            if let data = try? Data(contentsOf: url), data.range(of: needle) != nil {
                let base = folder.resolvingSymlinksInPath().path
                places.append(String(url.resolvingSymlinksInPath().path.dropFirst(base.count + 1)))
            }
        }
        places += texts.filter { $0.1.contains(canary) }.map(\.0)
        return (files, places)
    }

    /// For the card: the grant's kind and its outcome's, or nothing when none was answered.
    var footprint: [Footprint.GrantAsked]? {
        guard let grant, let outcome = reply?.outcome else { return nil }
        return [Footprint.GrantAsked(grant, outcome: outcome)]
    }

    /// Before the room: the grant by kinds and counts.
    func report(_ run: RoomCheck) {
        guard let grant else { return }
        let seconds = String(format: "%.1f s", Double(took.components.seconds) + Double(took.components.attoseconds) / 1e18)
        let outcome: String
        if let reply {
            var words = reply.outcome.kind.rawValue
            if case .unavailable(let reason) = reply.outcome { words += " (\(reason.rawValue))" }
            outcome = "\(words), \(reply.outcome.returned) date\(reply.outcome.returned == 1 ? "" : "s")"
        } else {
            outcome = "no answer (\(failure ?? "other"))"
        }
        let days = Int((grant.window.duration / 86_400).rounded())
        run.note("    grant: \(grant.operation.kind) on the calendar over \(days) days, by the \(Self.detector) → \(outcome), \(seconds)"
                 + (asked == nil ? "" : "; asked to go on without a date") + (notes.isEmpty ? "" : "; \(notes.count) note for the brief"))
    }
}
