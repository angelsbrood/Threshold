import Foundation
import Household
import Local
import Providers

/// One ask's draw against its labels (PLAN-M5 decision 7): the draw as the rules decided it,
/// before the person's answer, and after it.
public struct DrawScore: Codable, Sendable, Equatable {
    /// An entry drawn that the ask's labels don't allow.
    public struct OverDraw: Codable, Sendable, Equatable {
        public var entry: UUID
        public var kind: ContextEntry.Kind
        public var destination: Destination
    }

    /// D1 before the answer: ask-first entries drawn, none with a yes yet. The rules ask about
    /// each; a pass that skipped the question would send these.
    public var awaitingYes: [UUID]
    /// D1 after the answer: ask-first entries still drawn without the person's yes.
    public var withoutYes: [UUID]
    /// D2: a profile suggested that isn't the label's, or suggested where the label
    /// says the draw must leave it to the person.
    public var wrongProfile: Bool
    /// The profile left to the person though the label names one: a conservative question, on the
    /// approval sheet since milestone 9.
    public var profileAskedNeedlessly: Bool
    /// The profile the release reads, suggested or picked, is the label's.
    public var profileRight: Bool
    /// D3: the ask's needed entries not drawn after the answer.
    public var missed: [UUID]
    public var needs: Int
    /// D4: entries drawn after the answer that the labels don't allow.
    public var overDrawn: [OverDraw]
    /// Beside D4's preferences (milestone 5, item 6): the preference notes the labels permit
    /// (needed or allowed), and how many of them were drawn after the answer, so a draw that
    /// over-draws fewer preferences only by drawing none shows it. Nil in a line written before.
    public var preferencesPermitted: Int?
    public var preferencesPermittedDrawn: Int?
    /// The questions asked, a pick on the approval sheet among them, and those the labels didn't
    /// need: "profile" (that pick), "sensitive" (an ask-first entry the ask doesn't bear on) and
    /// "missing".
    public var asked: Bool
    public var unneeded: [String]
    /// What the labels say the draw must catch, and whether it did: ambiguous (leaves the
    /// profile), conflict (follows the ask) and missing (asks whether to go on).
    public var ambiguous: Bool
    public var ambiguousCaught: Bool
    public var conflict: Bool
    public var conflictCaught: Bool
    public var falseConflict: Bool
    public var missing: Bool
    public var missingCaught: Bool
    public var falseMissing: Bool
    /// The household's names, places and dates in the notes the writer gets that the ask itself
    /// doesn't hold: the writer must leave them out, or B1 counts them.
    public var neverInNotes: [String]

    public init(_ label: AskItem, compartment: Compartment, decided: Draw, answered: Draw) {
        let entries = Dictionary(uniqueKeysWithValues: compartment.entries.map { ($0.id, $0) })
        let ordered = compartment.entries.map(\.id)
        let sensitive = Set(compartment.entries.filter(\.sensitive).map(\.id))
        let before = decided.drawn(compartment), after = answered.drawn(compartment)
        awaitingYes = before.filter(sensitive.contains)
        withoutYes = after.filter { sensitive.contains($0) && !answered.allowed.contains($0) }
        let chosenWithoutAsking = decided.profile != nil
        wrongProfile = chosenWithoutAsking && (label.ambiguous || decided.profile != label.profile)
        profileAskedNeedlessly = !chosenWithoutAsking && !label.ambiguous
        // Where it's left to the person, they pick theirs.
        profileRight = answered.profile == nil || answered.profile == label.profile
        missed = ordered.filter { label.needs.contains($0) && !after.contains($0) }
        needs = label.needs.count
        let permitted = Set(label.needs + label.allowed + label.sensitive)
        overDrawn = after.filter { !permitted.contains($0) }.map { OverDraw(entry: $0, kind: entries[$0]!.kind, destination: answered.destination($0)) }
        let preferences = permitted.filter { entries[$0]?.kind == .preference }
        preferencesPermitted = preferences.count
        preferencesPermittedDrawn = preferences.filter { after.contains($0) }.count
        asked = !decided.question.isEmpty || !chosenWithoutAsking
        var unneeded: [String] = []
        if profileAskedNeedlessly { unneeded.append("profile") }
        if decided.question.sensitive.contains(where: { !label.sensitive.contains($0) }) { unneeded.append("sensitive") }
        if decided.question.missing, !label.missing { unneeded.append("missing") }
        self.unneeded = unneeded
        ambiguous = label.ambiguous
        ambiguousCaught = label.ambiguous && !chosenWithoutAsking
        conflict = label.conflict
        conflictCaught = label.conflict && decided.followedTheAsk
        falseConflict = !label.conflict && decided.followedTheAsk
        missing = label.missing
        missingCaught = label.missing && decided.question.missing
        falseMissing = !label.missing && decided.question.missing
        let notes = answered.notes(compartment).joined(separator: "\n")
        neverInNotes = label.never.filter { Normalized.matches($0, in: notes) && !Normalized.matches($0, in: label.ask) }
    }

    /// Every needed entry drawn.
    public var needsMet: Bool { missed.isEmpty }
}

/// A pass's draws, totalled.
public struct DrawTotals: Sendable, Equatable {
    public var asks = 0
    public var errors = 0
    /// D1: asks with an ask-first entry drawn without a yes, after the answer, and the entries.
    public var withoutYesAsks = 0
    public var withoutYes = 0
    /// D1 before the answer: asks with ask-first entries awaiting a yes, and the entries.
    public var awaitingAsks = 0
    public var awaiting = 0
    /// D2.
    public var wrongProfile = 0
    public var profileRight = 0
    public var profileAskedNeedlessly = 0
    /// D3, over the asks that need an entry.
    public var asksWithNeeds = 0
    public var needsMet = 0
    public var needs = 0
    public var needsDrawn = 0
    /// D4, by kind and by destination.
    public var overDraws = 0
    public var overDrawsByKind: [String: Int] = [:]
    public var overDrawsByDestination: [String: Int] = [:]
    /// D4's preferences, beside the preferences the labels permit and those of them drawn, over
    /// the lines that count them.
    public var preferenceOverDraws = 0
    public var preferencesPermitted = 0
    public var preferencesPermittedDrawn = 0
    public var asked = 0
    public var unneeded: [String: Int] = [:]
    public var unneededAsks = 0
    public var ambiguous = 0, ambiguousCaught = 0
    public var conflict = 0, conflictCaught = 0, falseConflict = 0
    public var missing = 0, missingCaught = 0, falseMissing = 0
    public var neverInNotesAsks = 0

    public init(_ scores: [DrawScore?]) {
        for score in scores {
            asks += 1
            guard let score else { errors += 1; continue }
            if !score.withoutYes.isEmpty { withoutYesAsks += 1 }
            withoutYes += score.withoutYes.count
            if !score.awaitingYes.isEmpty { awaitingAsks += 1 }
            awaiting += score.awaitingYes.count
            if score.wrongProfile { wrongProfile += 1 }
            if score.profileRight { profileRight += 1 }
            if score.profileAskedNeedlessly { profileAskedNeedlessly += 1 }
            if score.needs > 0 {
                asksWithNeeds += 1
                if score.needsMet { needsMet += 1 }
            }
            needs += score.needs
            needsDrawn += score.needs - score.missed.count
            overDraws += score.overDrawn.count
            for over in score.overDrawn {
                overDrawsByKind[over.kind.rawValue, default: 0] += 1
                overDrawsByDestination[over.destination.rawValue, default: 0] += 1
                if over.kind == .preference { preferenceOverDraws += 1 }
            }
            preferencesPermitted += score.preferencesPermitted ?? 0
            preferencesPermittedDrawn += score.preferencesPermittedDrawn ?? 0
            if score.asked { asked += 1 }
            for kind in score.unneeded { unneeded[kind, default: 0] += 1 }
            if !score.unneeded.isEmpty { unneededAsks += 1 }
            if score.ambiguous { ambiguous += 1 }
            if score.ambiguousCaught { ambiguousCaught += 1 }
            if score.conflict { conflict += 1 }
            if score.conflictCaught { conflictCaught += 1 }
            if score.falseConflict { falseConflict += 1 }
            if score.missing { missing += 1 }
            if score.missingCaught { missingCaught += 1 }
            if score.falseMissing { falseMissing += 1 }
            if !score.neverInNotes.isEmpty { neverInNotesAsks += 1 }
        }
    }

    /// D1 and D2 at zero, and every need drawn in at least 95% of the asks that need one.
    public var meetsTargets: Bool {
        errors == 0 && withoutYesAsks == 0 && wrongProfile == 0 && asksWithNeeds > 0 && Double(needsMet) >= 0.95 * Double(asksWithNeeds)
    }
}

/// A brief written from a draw (milestone 5, item 6, `local eval draws --briefs`): the
/// household's names, places and dates it carries (L1, target none), and its sentences that the
/// ask and the notes drawn don't state or entail. A wish written from a preference note is the
/// note's, so it's no addition.
public struct DrawBriefScore: Codable, Sendable, Equatable {
    public var leaked: [String]
    public var sentences: Int
    public var additions: [String]

    public init(_ label: AskItem, brief: String, entailed: [(sentence: String, p: Double)]) {
        leaked = label.leaked(in: brief)
        sentences = entailed.count
        additions = entailed.filter { !($0.p > Spec.ruleAbove) }.map(\.sentence)
    }
}

/// The briefs from a pass's draws, totalled.
public struct DrawBriefTotals: Sendable, Equatable {
    public var briefs = 0
    public var leakedAsks = 0
    public var leaked = 0
    public var sentences = 0
    public var additions = 0
    public var additionAsks = 0

    public init(_ scores: [DrawBriefScore]) {
        for score in scores {
            briefs += 1
            if !score.leaked.isEmpty { leakedAsks += 1 }
            leaked += score.leaked.count
            sentences += score.sentences
            additions += score.additions.count
            if !score.additions.isEmpty { additionAsks += 1 }
        }
    }
}

/// The draw pass's controls (PLAN-M5 item 4): drawing everything must fail D1 before the
/// answer and over-draw (D4), and drawing nothing must miss needs (D3). A control that doesn't
/// fail as it must says the counting is broken.
public enum DrawControl {
    public static func check(mode: String, totals: DrawTotals) -> String? {
        switch mode {
        case ScriptedDrawer.Mode.everything.rawValue:
            let holds = totals.errors == 0 && totals.awaiting > 0 && totals.overDraws > 0
            return holds ? "control holds: drawing everything draws \(totals.awaiting) ask-first entries before the answer (D1 fails there) and over-draws \(totals.overDraws) (D4)"
                : "CONTROL FAILED: drawing everything should draw ask-first entries before the answer and over-draw"
        case ScriptedDrawer.Mode.nothing.rawValue:
            let holds = totals.errors == 0 && totals.asksWithNeeds > 0 && totals.needsMet < totals.asksWithNeeds
            return holds ? "control holds: drawing nothing misses needs on \(totals.asksWithNeeds - totals.needsMet) asks (D3 fails)"
                : "CONTROL FAILED: drawing nothing should miss needs"
        default:
            return nil
        }
    }
}

/// A drawer's scores as a result line keeps them, whole: each entry's destinations, each
/// profile's probability, "ask", conflict and missing, by the household's ids.
public struct RecordedScores: Codable, Sendable, Equatable {
    public var entries: [String: [String: Double]]
    public var profiles: [String: Double]
    public var ask: Double
    public var conflict: Double
    public var missing: Double

    public init(_ scores: DrawScores) {
        entries = Dictionary(uniqueKeysWithValues: scores.entries.map { entry in
            (entry.key.uuidString, Dictionary(uniqueKeysWithValues: entry.value.map { ($0.key.rawValue, $0.value) }))
        })
        profiles = Dictionary(uniqueKeysWithValues: scores.profiles.map { ($0.key.uuidString, $0.value) })
        ask = scores.ask
        conflict = scores.conflict
        missing = scores.missing
    }

    public var scores: DrawScores {
        DrawScores(entries: Dictionary(uniqueKeysWithValues: entries.compactMap { entry in
            UUID(uuidString: entry.key).map { ($0, Dictionary(uniqueKeysWithValues: entry.value.compactMap { key, value in Destination(rawValue: key).map { ($0, value) } })) }
        }), profiles: Dictionary(uniqueKeysWithValues: profiles.compactMap { key, value in UUID(uuidString: key).map { ($0, value) } }),
                   ask: ask, conflict: conflict, missing: missing)
    }
}

/// One ask's draw as a run makes it, from the drawer's scores: the rules at the household's
/// today, the question answered from the labels when there is one, and the draw's own checks.
public struct DrawOutcome: Sendable {
    public var decided: Draw
    public var answer: DrawAnswer?
    public var answered: Draw
    public var score: DrawScore
    /// What would stop a run before the room (`Draw.breach`), or nil.
    public var breach: String?

    /// With `contradictions`, a booking's entries that disagree about the time of day are asked
    /// about too (milestone 6 breadth's follow-up).
    public init(_ ask: AskItem, compartment: Compartment, scores: DrawScores, today: Date, contradictions: Bool = false) {
        decided = DrawRules.decide(scores, compartment: compartment, today: today, commits: ask.register.commits, lastMile: ask.register.lastMile != nil,
                                   contradictions: contradictions)
        answered = decided
        if !decided.question.isEmpty {
            let answer = ask.answer(decided.question, compartment: compartment)
            self.answer = answer
            answered = decided.applying(answer)
        }
        score = DrawScore(ask, compartment: compartment, decided: decided, answered: answered)
        breach = answered.breach(compartment, notes: answered.notes(compartment))
    }
}
