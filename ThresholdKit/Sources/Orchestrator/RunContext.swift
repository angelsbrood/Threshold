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
}
