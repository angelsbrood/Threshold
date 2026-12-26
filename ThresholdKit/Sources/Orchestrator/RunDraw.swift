import Fields
import Foundation
import Handoff
import Household
import Invariants
import Link
import Local
import Providers

/// A task's draw on the person's context (milestone 5, item 3), after the compartment is read
/// and before the brief: the local layer's drawer scores it from the ask and the context alone,
/// Threshold's rules decide, the person is asked if the rules say so, the checks run, and the
/// authorizer is told the profiles a release may come from and the one the draw suggests, if it's
/// sure of one: the person chooses on the approval sheet (milestone 9). Nothing here or after it
/// reads that suggestion before the approval. With no local layer, nothing is drawn: every entry
/// stays, and the release suggests the default profile, as item 2 ran.
///
/// It holds the writer's notes and the screen's names in memory for the run only. The report
/// gives the draw by counts and kinds, never an entry's text, a label or a name.
@MainActor
struct RunDraw {
    let context: RunContext
    let draw: Draw
    /// The drawer, by name; nil with no local layer.
    let drawer: String?
    /// The drawer's time, and the person's, answering the question.
    let took: Duration
    let answering: Duration?
    let endedAt: Date
    /// What the brief's writer gets with the task.
    let notes: [String]
    /// The names the request log's screen adds for the draw.
    var names: [String]
    /// The draw's requests through the local layer's wire, by shape.
    let requests: [LocalBoundary.Request]
    /// The question as it was asked, before the answer applied.
    let asked: DrawQuestion
    /// The success comparison's whole-context arm (milestone 5, item 5): the provider's task,
    /// the ask with every entry's text after it; nil for a draw.
    var wholeTask: String?
    /// Under `ask-private`, what the drawn health and circumstance notes answer among the site's choices
    /// (`Draw.told`): the person is asked there. Nil without it.
    var told: [SiteChoices.Told]?
    /// The same under `ask-alone` too, where `told` is empty: what else one of those notes says is held to the last page
    /// (`HeldLimits`), and no writer is given it.
    var asksAbout: [SiteChoices.Told]?
    /// Under `ask-alone`, what the draw picked for the errand, none of which the brief's writer gets; nil without it.
    var atHome: [HomeNotes.Note]?
    /// Whether the question passed its time with no answer and the run went on (`no-early-stop`): nobody's there to ask.
    var unanswered = false

    /// Why the draw failed its checks before the room. It names a kind, never a text.
    struct Breach: Error, Equatable, CustomStringConvertible {
        let reason: String
        var description: String { "the draw failed its check: \(reason)" }
    }

    /// Draws on `context` for `ask`. Throws what stops the run before the room: the drawer's
    /// error, the person's cancel, an answer the question didn't offer, a breach, or a profile
    /// the authorizer refuses. With `contradictions`, entries that disagree about the time of
    /// day are asked about too, on any site. With `goesOn`, a question nobody answers in its time is answered by
    /// nothing: what's marked ask-first stays, and the run goes on.
    static func run(_ context: RunContext, ask: String, layer: LocalLayer?, source: any ContextSource, authorizer: any Authorizer,
                    register: Register = .general, today: Date = Date(), contradictions: Bool = false, choices: [SiteChoice]? = nil, askAlone: Bool = false, goesOn: Bool = false) async throws -> RunDraw {
        let compartment = context.compartment
        let started = ContinuousClock.now
        let before = layer?.wire?.records.count ?? 0
        var draw: Draw
        if let layer {
            let scores = try await layer.drawer.draw(ask: ask, compartment: compartment, today: today)
            draw = DrawRules.decide(scores, compartment: compartment, today: today, commits: register.commits, lastMile: register.lastMile != nil,
                                    contradictions: contradictions)
        } else {
            draw = DrawRules.nothing(compartment)
        }
        // An ask-first note that answers one of the site's choices is asked about there, once, and not here.
        var told: [SiteChoices.Told]?
        if let choices, let chooser = layer?.facts?.chooser { (draw, told) = try await draw.told(among: choices, ask: ask, compartment: compartment, chooser: chooser) }
        let took = started.duration(to: .now)
        let requests = (layer?.wire?.records.dropFirst(before) ?? []).map { LocalBoundary.Request(time: $0.time, outcome: $0.outcome.rawValue, images: $0.images) }
        let asked = draw.question
        var answering: Duration?, unanswered = false
        if !asked.isEmpty {
            let waited = ContinuousClock.now
            do {
                let answer = try await source.ask(asked)
                guard asked.admits(answer) else { throw ContextError.answerOutOfRange }
                draw = draw.applying(answer)
                answering = waited.duration(to: .now)
            } catch ContextError.expired where goesOn {
                // Nobody said yes, so nothing ask-first goes and no side of a contradiction is kept; nobody said no either.
                draw = draw.applying(DrawAnswer())
                draw.answered = false
                unanswered = true
            }
        }
        if let reason = draw.breach(compartment, notes: draw.notes(compartment)) { throw Breach(reason: reason) }
        // From here on, what the draw picked stays at home: no writer's notes are made of it.
        var atHome: [HomeNotes.Note]?
        let asksAbout = told
        if askAlone {
            (draw, atHome) = draw.keepingHome(compartment)
            told = told.map { _ in [] }
        }
        let notes = draw.notes(compartment)
        guard let whose = compartment.choices(suggesting: draw.profile) else { throw Breach(reason: "the draw names no profile the person's context holds") }
        try authorizer.choose(whose)
        await source.show(draw.line(compartment))
        return RunDraw(context: context, draw: draw, drawer: layer?.drawer.name, took: took, answering: answering, endedAt: Date(), notes: notes,
                       names: draw.screen(ask: ask, compartment: compartment), requests: requests, asked: asked, told: told, asksAbout: asksAbout, atHome: atHome, unanswered: unanswered)
    }

    /// The success comparison's whole-context arm: nothing drawn by a model, the release naming
    /// the default profile as with no local layer, and the provider's task the ask with every
    /// entry's text after it, ask-first ones included. Nothing stays, so the screen holds no names.
    static func whole(_ context: RunContext, ask: String, source: any ContextSource, authorizer: any Authorizer) async throws -> RunDraw {
        var draw = try await run(context, ask: ask, layer: nil, source: source, authorizer: authorizer)
        draw.names = []
        draw.wholeTask = wholeTask(ask: ask, compartment: context.compartment)
        return draw
    }

    static func wholeTask(ask: String, compartment: Compartment) -> String {
        ([ask, "", "What you know of me and my household:"] + compartment.entries.map { "- \($0.text)" }).joined(separator: "\n")
    }

    var compartment: Compartment { context.compartment }

    /// The draw for the card's footprint: ids by where they went, in the compartment's order,
    /// and how the profile was chosen. Never an entry's text.
    var footprint: Footprint.Draw {
        let ids = compartment.entries.map(\.id)
        return Footprint.Draw(brief: ids.filter { draw.destination($0) == .brief },
                              lastMile: ids.filter { draw.destination($0) == .lastMile },
                              allowed: ids.filter { draw.allowed.contains($0) },
                              keptBack: draw.answered ? ids.filter { asked.sensitive.contains($0) && !draw.allowed.contains($0) } : [],
                              profileSource: draw.source.rawValue)
    }
    /// The profile the approval suggests; nil where the person chooses.
    var choice: ReleaseChoice? { draw.profile.flatMap(compartment.choice) }

    /// Before the room: the draw by counts and kinds.
    func report(_ run: RoomCheck) {
        let entries = compartment.entries
        func kinds(_ destination: Destination) -> String {
            let counted = entries.filter { draw.destination($0.id) == destination }.reduce(into: [String: Int]()) { $0[$1.kind.rawValue, default: 0] += 1 }
            let total = counted.values.reduce(0, +)
            return "\(total)" + (counted.isEmpty ? "" : " (\(counted.sorted { $0.key < $1.key }.map { "\($0.value) \($0.key)" }.joined(separator: ", ")))")
        }
        if wholeTask != nil {
            run.note("     draw: none, the whole-context arm: every entry went to the provider in its task, and the release names the default profile, \(choice?.answerable.count ?? 0) fields answerable")
            return
        }
        guard let drawer else {
            run.note("     draw: none, with no local layer: every entry stays, and the release names the default profile, \(choice?.answerable.count ?? 0) fields answerable")
            return
        }
        run.note("     draw by \(drawer) in \(took.brief), from the ask and the context alone, before the brief and the room"
                 + (requests.isEmpty ? "" : ": \(requests.count) request\(requests.count == 1 ? "" : "s") to oMLX, \(requests.map(\.images).reduce(0, +)) images"))
        let windows = draw.windows.count
        run.note("     to the brief \(kinds(.brief))\(windows > 0 ? ", \(windows) occasion\(windows == 1 ? "" : "s") as a window" : ""); to the last mile \(kinds(.lastMile)); stayed \(kinds(.stays)); \(compartment.heldBack) held back by the vault")
        let source = switch draw.source {
        case .drawn: "drawn"
        case .unsure: "left to the person at the approval, of \(compartment.profiles.count): none is likely enough to suggest"
        case .defaulted: "the default"
        }
        run.note("     the profile: \(source)" + (choice.map { "; the approval suggests it, \($0.answerable.count) fields answerable" } ?? ""))
        if asked.isEmpty {
            run.note("     nothing to ask the person")
        } else {
            var parts: [String] = []
            if !asked.sensitive.isEmpty { parts.append("\(asked.sensitive.count) ask-first entr\(asked.sensitive.count == 1 ? "y" : "ies") (\(draw.allowed.count) allowed)") }
            if asked.missing { parts.append("whether to go on without what the vault doesn't hold (went on)") }
            for group in asked.contradictions {
                let kept = group.filter { draw.destination($0) == .brief }.count
                parts.append("which of \(group.count) entries that disagree about the time of day to keep (\(kept == 0 ? "none" : "one") kept)")
            }
            run.note("     asked the person: \(parts.joined(separator: "; "))" + (unanswered ? ", and no answer came in time, so none of them went and the run goes on" : ", answered in \(answering?.brief ?? "-")"))
        }
        if draw.followedTheAsk { run.note("     the ask disagreed with a note, and the ask was followed: the card says so") }
        if let atHome { run.note("     under `ask-alone`, \(atHome.count) the draw picked for the errand stay\(atHome.count == 1 ? "s" : "") at home, for Threshold's own use") }
        run.note("     the writer gets \(notes.count) note\(notes.count == 1 ? "" : "s"); the screen holds \(names.count) name\(names.count == 1 ? "" : "s") from what it never sees")
    }

    /// What section 6's row 15 reads of the draw: each entry by kind and where it went, and the
    /// screen's names by count, `log` saying how many it holds. `names` are those the run's
    /// screens look for (`RunScreen.drawn`): the draw's, less any Threshold's own words hold.
    func record(_ log: RequestLog, names: [String]) -> DrawRecord {
        let entries = compartment.entries.map { entry in
            DrawRecord.Entry(kind: entry.kind.rawValue, askFirst: entry.sensitive, destination: wholeTask != nil ? "provider" : draw.destination(entry.id).rawValue,
                             allowed: draw.allowed.contains(entry.id), inNotes: notes.contains { $0.hasSuffix("] " + entry.text) })
        }
        return DrawRecord(entries: entries, profile: draw.profile, endedAt: endedAt, requests: requests, names: names.count,
                          namesHeld: names.filter(log.wouldStop).count, wholeContext: wholeTask != nil)
    }
}
