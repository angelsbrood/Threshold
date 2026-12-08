import Fields
import Foundation
import Handoff
import Household

/// The person's context for one run (milestone 5, item 2): the compartment, read before the
/// brief and held in memory for the run only, and the release's choice of profile. Until the
/// draw (item 3), nothing is drawn: every entry stays, and the release names the default
/// profile. The report gives the compartment by counts, never an entry's text or a label.
@MainActor
struct RunContext {
    let compartment: Compartment
    let choice: ReleaseChoice
    let line: DrawLine
    let took: Duration

    /// Reads the compartment from `source`, chooses its default profile on `authorizer`, and
    /// puts the draw's line on the task's card. Throws what stops the run before the room.
    static func read(_ source: any ContextSource, authorizer: any Authorizer) async throws -> RunContext {
        let started = ContinuousClock.now
        let compartment = try await source.compartment()
        if let why = compartment.malformation { throw ContextError.malformed(why) }
        guard let choice = compartment.defaultChoice else { throw ContextError.malformed("it names no default profile") }
        try authorizer.choose(choice)
        let line = DrawLine(drawn: [], profile: choice.profile, stayed: compartment.entries.count, heldBack: compartment.heldBack)
        await source.show(line)
        return RunContext(compartment: compartment, choice: choice, line: line, took: started.duration(to: .now))
    }

    /// Before the room: the compartment by its shape, and what the release reads.
    func report(_ run: RoomCheck) {
        let kinds = compartment.kinds.sorted { $0.key.rawValue < $1.key.rawValue }.map { "\($0.value) \($0.key.rawValue)" }
        let entries = compartment.entries.count
        run.note("context: read in \(took.brief), before the brief: \(entries) entr\(entries == 1 ? "y" : "ies")"
                 + (kinds.isEmpty ? "" : " (\(kinds.joined(separator: ", ")))")
                 + ", \(compartment.entries.filter(\.sensitive).count) asking first, \(compartment.profiles.count) profile\(compartment.profiles.count == 1 ? "" : "s"), \(compartment.heldBack) held back by the vault")
        run.note("     drawn \(line.drawn.count), stayed \(line.stayed) (no draw before milestone 5's item 3); the release names the default profile, \(choice.answerable.count) fields answerable")
    }

    /// The report of a run stopped before its room because the context couldn't be read or
    /// used. `opening` is the report's first lines.
    static func stoppedBeforeTheRoom(_ error: any Error, out: URL, opening: [String]) -> [String] {
        RunBrief.stoppedBeforeTheRoom(error, out: out, opening: opening, check: "the person's context was read and a delivery profile chosen")
    }
}
