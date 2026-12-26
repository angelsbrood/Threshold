import Foundation
import Local
import MockKit

/// What the run's ask says about itself (milestone 9, C3 and B2): whether the person keeps the
/// pick, and how it says who it's with. The facts layer reads both from the ask alone, before the
/// run chooses its room, so the app's runs and the bench's read them in this one place.
struct RunReading: Sendable {
    let reading: AskReading
    let reader: String
    /// Its requests through the layer's wire: row 14 counts them with the route's and the draw's.
    let requests: Int
    let took: Duration
    /// Whether the ask depends on something open, asked once the run has the writer's notes.
    var depends: RunDepends?

    /// Every request the ask was read with, both readings': what row 14 counts.
    var asked: Int { requests + (depends?.requests ?? 0) }

    static func run(ask: String, reader: any AskReader, wire: LocalWire?) async throws -> RunReading {
        let started = ContinuousClock.now
        let before = wire?.records.count ?? 0
        let reading = try await reader.read(ask)
        return RunReading(reading: reading, reader: reader.name, requests: (wire?.records.count ?? 0) - before, took: started.duration(to: .now))
    }

    /// The report's line: both answers and their scores, never the ask's words.
    var line: String {
        let with = switch reading.counterparty {
        case .name: "by a name"
        case .role: "only by what they are to the person"
        case .unsaid: "not at all"
        }
        return "the ask, read by \(reader): the person \(reading.keepsThePick ? "keeps" : "doesn't keep") the pick, p \(String(format: "%.2f", reading.pick)); it says who it's with \(with), "
            + String(format: "name %.2f, role %.2f, unsaid %.2f", reading.name, reading.role, reading.unsaid)
            + ", in \(took.brief), \(requests) request\(requests == 1 ? "" : "s") through the local wire"
    }
}

/// Whether the run's ask depends on something that neither it nor its notes settle (the planner,
/// 2026-12-23). Read with the brief writer's notes, right before the brief: over the line the run
/// stops there, so no brief ever holds a branch its writer picked unseen.
struct RunDepends: Sendable {
    /// The probability that it does; nil when a scenario's own data said so in the place of a reader.
    let p: Double?
    let holds: Bool
    let reader: String
    let requests: Int
    let took: Duration

    static func run(ask: String, notes: [String], reader: any AskReader, wire: LocalWire?) async throws -> RunDepends {
        let started = ContinuousClock.now
        let before = wire?.records.count ?? 0
        let p = try await reader.depends(ask, notes: notes)
        return RunDepends(p: p, holds: p > DependsSpec.line, reader: reader.name, requests: (wire?.records.count ?? 0) - before, took: started.duration(to: .now))
    }

    /// Whether an ask that hangs on something starts all the same (milestone 9, `no-early-stop`; the planner, 2026-12-25):
    /// only under the sieve, which settles what the provider is told of it, and with a reader of the whole last page there to let it
    /// go on, on a site whose record it can read, and never where the brief is by code, which says nothing of the ask.
    @MainActor
    static func startsAnyway(_ layer: LocalLayer?, spec: KitSpec?, byCode: Bool) -> Bool {
        guard let layer, layer.fixes.brief.isSuperset(of: [.noEarlyStop, .ownWords, .understand]), layer.facts?.pages != nil else { return false }
        return spec != nil && !byCode
    }

    static func given(_ holds: Bool) -> RunDepends { RunDepends(p: nil, holds: holds, reader: "the scenario's data", requests: 0, took: .zero) }

    /// The report's line: the answer and its score, never the ask's words.
    var line: String {
        "what to do \(holds ? "depends" : "doesn't depend") on something open, by \(reader)" + (p.map { ", p \(String(format: "%.2f", $0))" } ?? "")
            + ", in \(took.brief), \(requests) request\(requests == 1 ? "" : "s") through the local wire"
    }

    /// The check's words, which `CardsCheck` finds in the report of a run it stopped.
    static let check = "the local layer read what the ask depends on before anything was sent: "

    /// The report of a run it stopped: it passes, as nothing went wrong and nothing was sent.
    /// `opening` is the report's first lines.
    @MainActor func stopped(out: URL, opening: [String]) -> [String] {
        let run = RoomCheck(out: out, tag: "run", host: DemoShop.host)
        for line in opening { run.note(line) }
        run.check(true, Self.check + "neither it nor its notes settle that, so the run asks what's wanted")
        run.note("the run stopped before any brief was written or any room started, and nothing was sent anywhere")
        try? run.finish()
        return run.report
    }
}
