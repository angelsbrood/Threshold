import Foundation
import Grants
import Household
import Link

/// A task's grant (milestone 6 grants, item 6), after the draw and before the brief: when the
/// phone offers its calendar and the ask hangs on a date the vault doesn't hold,
/// the Mac asks the phone for one grant, and the answer becomes the brief writer's note
/// ("[calendar] the dinner with Wren: Friday 11 December, 7 pm"). The "about" words are the ask's
/// own, so nothing new about the person is described to the Mac. An ask for a time the person is
/// free waits for the site's own times (`RunFreeTime`), and nothing of it reaches a brief.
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
    /// The standing Health grant's use, when the run asked it (milestone 8, C4).
    var health: HealthUse?

    /// A use of the standing Health grant: the hours to avoid, for the slot handler inside
    /// Threshold (C3). They never reach a note or a brief.
    struct HealthUse {
        let grant: Grant
        let reply: GrantReply?
        let failure: String?
        let took: Duration

        /// The hours, when the phone gave them and the grant admits them.
        var hours: HourRange? {
            guard let outcome = reply?.outcome, grant.admits(outcome), case .hours(let range) = outcome else { return nil }
            return range
        }
    }

    /// The detector kept (item 6's probe): the rule, the simplest at 95% or better on the
    /// development set.
    static let detector = "rule"

    /// A run that asked for none before the brief.
    static let none = RunGrants(need: nil, grant: nil, reply: nil, failure: nil, took: .zero, asked: nil, notes: [])

    /// Runs `ask`'s grant on `channel`, if it needs one and the phone offers the calendar, and
    /// with `health`, the standing Health grant's hours to avoid when the phone offers Health.
    /// Throws what stops the run before the room: the person's stop on the question, or the
    /// task's withdrawal.
    static func run(ask: String, channel: any GrantChannel, source: (any ContextSource)?, now: Date = Date(),
                    calendar: Calendar = .current, detect: (String) -> GrantNeed? = GrantNeedRule.detect, pasted: String? = nil,
                    health: Bool = false) async throws -> RunGrants? {
        let sources = await channel.sources
        let need = sources.contains(.calendar) ? detect(ask).flatMap { $0.kind == .find ? $0 : nil } : nil
        let wantsHealth = health && sources.contains(.health)
        guard need != nil || wantsHealth else { return nil }
        var run = try await Self.calendar(need, channel: channel, source: source, now: now, calendar: calendar, pasted: pasted)
        if wantsHealth {
            let grant = Grant.hoursToAvoid(now: now, task: channel.task)
            let started = ContinuousClock.now
            let (reply, failure) = try await Self.ask(grant, on: channel)
            run.health = HealthUse(grant: grant, reply: reply, failure: failure, took: started.duration(to: .now))
            // The canary row's positive control, with no calendar note to paste into: a note of its own.
            if let pasted, run.notes.isEmpty { run = RunGrants(need: run.need, grant: run.grant, reply: run.reply, failure: run.failure, took: run.took,
                                                                asked: run.asked, notes: ["(\(pasted))"], health: run.health) }
        }
        return run
    }

    /// Asks `grant` on `channel`: its reply, or why none came. Throws the task's withdrawal.
    private static func ask(_ grant: Grant, on channel: any GrantChannel) async throws -> (GrantReply?, String?) {
        do {
            return (try await channel.ask(grant), nil)
        } catch let error as ContextError where error == .withdrawn || error == .cancelled {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            return (nil, Self.kind(of: error))
        }
    }

    /// The calendar's grant, when the ask needs one.
    private static func calendar(_ need: GrantNeed?, channel: any GrantChannel, source: (any ContextSource)?, now: Date,
                                 calendar: Calendar, pasted: String?) async throws -> RunGrants {
        guard let need, let grant = need.grant(task: channel.task, from: now) else { return RunGrants(need: nil, grant: nil, reply: nil, failure: nil, took: .zero, asked: nil, notes: []) }
        let started = ContinuousClock.now
        let (reply, failure) = try await Self.ask(grant, on: channel)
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

    /// The brief writer's note for `outcome`: the event's start. Nil when it gave back no date.
    static func note(for grant: Grant, outcome: GrantOutcome, calendar: Calendar) -> String? {
        switch (grant.operation, outcome) {
        case (.findEvent(let about), .found(let interval)):
            return "[calendar] \(about): \(when(interval.start, calendar: calendar))"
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
            case .withdrawn: "withdrawn"
            default: "other"
            }
        default: String(describing: type(of: error))
        }
    }

    /// The run's grant rows (item 7), invariant 16 for each source asked (milestone 8, C4). The
    /// answer's shape: no text on the wire. With `canary` (the synthetic source's planted string:
    /// the calendar's title of an in-window event, or the journal's metadata), that it reached
    /// none of the run's files, its notes, brief, footprint or report so far. `free` are the
    /// questions about the site's times (milestone 9), held to the same.
    func check(_ run: RoomCheck, free: [RunFreeTime.Asked] = [], canary: String?, folder: URL, brief: String?, footprint: Footprint?) {
        for (source, grant, reply) in [(GrantSource.calendar, grant, reply)] + free.map({ (.calendar, $0.grant, $0.reply) }) + [(.health, health?.grant, health?.reply)] {
            guard grant != nil else { continue }
            let label = source == .calendar ? "grant answer" : "grant answer (health)"
            if let wire = reply?.wire {
                do {
                    let shape = try GrantAnswerShape.read(wire)
                    run.check(shape.outside.isEmpty, "\(label): no text on the wire, \(shape.strings) strings, each a key, an id or a fixed value"
                              + (shape.outside.isEmpty ? "" : "; \(shape.outside.count) outside them"))
                } catch {
                    run.fail("\(label): the frame's body isn't JSON")
                }
            } else {
                run.note("    \(label): none came, so no shape to check")
            }
        }
        guard let canary else { return }
        let found = Self.canary(canary, in: folder, texts: [("its notes", notes.joined(separator: "\n")), ("its brief", brief ?? ""),
                                                          ("its footprint", footprint.flatMap { try? String(decoding: JSONEncoder().encode($0), as: UTF8.self) } ?? ""),
                                                          ("its report", run.report.joined(separator: "\n"))])
        let whose = grant == nil && free.isEmpty && health != nil ? "the journal's canary" : "the calendar's canary title"
        run.check(found.places.isEmpty, "grant canary: \(whose) is in none of the run's \(found.files) files, its notes, brief, footprint or report"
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

    /// For the card: each grant's source and kind and its outcome's, the questions about the site's
    /// times (`free`) among them, or nothing when none was answered.
    func footprint(free: [Footprint.GrantAsked] = []) -> [Footprint.GrantAsked]? {
        var asked: [Footprint.GrantAsked] = []
        if let grant, let outcome = reply?.outcome { asked.append(Footprint.GrantAsked(grant, outcome: outcome)) }
        asked += free
        if let health, let outcome = health.reply?.outcome { asked.append(Footprint.GrantAsked(health.grant, outcome: outcome)) }
        return asked.isEmpty ? nil : asked
    }

    /// Before the room: each grant by kinds and counts.
    func report(_ run: RoomCheck) {
        if let health {
            let seconds = String(format: "%.1f s", Double(health.took.components.seconds) + Double(health.took.components.attoseconds) / 1e18)
            let outcome: String
            if let reply = health.reply {
                var words = reply.outcome.kind.rawValue
                if case .unavailable(let reason) = reply.outcome { words += " (\(reason.rawValue))" }
                outcome = "\(words), \(health.hours == nil ? "no range" : "1 range") for the slot handler"
            } else {
                outcome = "no answer (\(health.failure ?? "other"))"
            }
            run.note("    grant: hours on the standing Health grant over 90 days → \(outcome), \(seconds); never in a note or a brief")
        }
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
