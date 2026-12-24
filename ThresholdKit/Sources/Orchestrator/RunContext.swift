import Fields
import Foundation
import Handoff
import Household

/// The person's context for one run (milestone 5, item 2): the compartment, read before the
/// draw (`RunDraw`, item 3) and held in memory for the run only. The report gives it by
/// counts, never an entry's text or a label.
@MainActor
struct RunContext {
    let compartment: Compartment
    let took: Duration

    /// Reads the compartment from `source` and checks it can be used. Throws what stops the run
    /// before the room.
    static func read(_ source: any ContextSource) async throws -> RunContext {
        let started = ContinuousClock.now
        let compartment = try await source.compartment()
        if let why = compartment.malformation { throw ContextError.malformed(why) }
        return RunContext(compartment: compartment, took: started.duration(to: .now))
    }

    /// Before the room: the compartment by its shape.
    func report(_ run: RoomCheck) {
        let kinds = compartment.kinds.sorted { $0.key.rawValue < $1.key.rawValue }.map { "\($0.value) \($0.key.rawValue)" }
        let entries = compartment.entries.count
        run.note("context: read in \(took.brief), before the draw: \(entries) entr\(entries == 1 ? "y" : "ies")"
                 + (kinds.isEmpty ? "" : " (\(kinds.joined(separator: ", ")))")
                 + ", \(compartment.entries.filter(\.sensitive).count) asking first, \(compartment.profiles.count) profile\(compartment.profiles.count == 1 ? "" : "s"), \(compartment.heldBack) held back by the vault")
    }

    /// The report of a run stopped before its room because the context couldn't be read or
    /// used. `opening` is the report's first lines.
    static func stoppedBeforeTheRoom(_ error: any Error, out: URL, opening: [String]) -> [String] {
        RunBrief.stoppedBeforeTheRoom(error, out: out, opening: opening, check: "the person's context was read and drawn on, and a delivery profile chosen")
    }

    /// The report of a run the person cancelled at the draw's question: nothing went wrong, and no
    /// profile was chosen as no run goes on. It fails only if one did: if the run's folder holds a
    /// request to the provider or a frame of a room. `opening` is the report's first lines.
    static func cancelledAtTheQuestion(out: URL, opening: [String]) -> [String] {
        let run = RoomCheck(out: out, tag: "run", host: DemoShop.host)
        for line in opening { run.note(line) }
        let went = ["requests.jsonl", "frames.jsonl"].filter { FileManager.default.fileExists(atPath: out.appending(path: $0).path) }
        run.check(went.isEmpty, "the person cancelled the task at its question, and the run went no further: "
            + (went.isEmpty ? "no profile was chosen, no room started, and nothing was sent to the provider" : "its folder holds \(went.joined(separator: " and "))"))
        try? run.finish()
        return run.report
    }
}
