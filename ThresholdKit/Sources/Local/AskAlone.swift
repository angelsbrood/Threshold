import Foundation
import Household

// Milestone 9, the mask (the planner, 2026-12-25): under `ask-alone` a brief is written from the ask and the
// site alone. A note tells more than its own words do: in kestrelrow-ballots-a1 the person typed "Cast my vote
// in the board election before it closes", and the brief named a relative of theirs, since the writer had been
// given a note about him. No check of words sees that, so no note reaches the writer at all.

extension Draw {
    /// This draw with every note it would send the brief's writer left at home, and those notes, as the
    /// writer would have been given them. It's taken once the person has answered the draw's question, so an
    /// ask-first note is among them only by their yes.
    public func keepingHome(_ compartment: Compartment) -> (draw: Draw, notes: [HomeNotes.Note]) {
        let notes = zip(noteEntries(compartment), notes(compartment)).map { HomeNotes.Note(id: $0, words: $1) }
        var draw = self
        draw.atHome = Set(notes.map(\.id))
        for id in draw.atHome {
            draw.destinations[id] = .stays
            draw.windows[id] = nil
        }
        return (draw, notes)
    }
}

/// Where `ask-alone` holds (milestone 9, the mask; the planner, 2026-12-25). Said here and nowhere else: a run and the
/// swap take their layer from here once they know how the agent sees the site, and all the switch does after that, from
/// the draw to the pages, goes by whether the layer still has it.
extension LocalLayer {
    /// This layer for a site the agent sees as an outline, or by its own pages. On an outline Threshold's own hand enters
    /// what the brief leaves out, so there the brief may be the ask's alone. On a site's own pages nobody would, so there
    /// the layer is as it is without the switch.
    public func forSite(isOutlined: Bool) -> LocalLayer {
        guard !isOutlined, fixes.brief.contains(.askAlone) else { return self }
        var fixes = fixes
        fixes.brief.remove(.askAlone)
        var layer = LocalLayer(mode: mode, briefs: briefs, judge: judge, drawer: drawer, wire: wire, fixes: fixes, facts: facts)
        layer.switches = switches
        return layer
    }

    /// Which of the two a run had, for its report; nil when it wasn't asked for one.
    public func askAloneSaid(isOutlined: Bool) -> String? {
        guard fixes.brief.contains(.askAlone) else { return nil }
        return isOutlined ? "`ask-alone` holds: the agent sees this site as an outline, so its brief says nothing that only a note says, and Threshold's own hand enters that where the site asks"
            : "`ask-alone` doesn't hold: the agent reads this site's own pages, where nobody would enter what the brief leaves out, so the brief is written with the draw's notes, as without the switch"
    }
}
