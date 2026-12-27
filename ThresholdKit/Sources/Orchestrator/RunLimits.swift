import Facts
import Foundation
import Household
import Local
import MockKit

// Milestone 9, F7's last part (the planner, 2026-12-25): the limits of the notes kept from the writer, in a run.

extension RunBrief {
    /// Reads what `notes`, those no writer was given, rule out or require (`HeldLimits.read`). Whatever keeps a
    /// note from the writer calls this once the brief stands, so not a word of the brief can come from it.
    /// A site that commits to nothing has no last page to hold, and a brief that can't go has no run.
    mutating func hold(limitsOf notes: [HomeNotes.Note], facts: FactsLayer, site: NeedsSite, choices: [SiteChoice], commits: Bool, today: Date, zone: TimeZone = .current) async throws {
        guard commits, refusal == nil else { return }
        limits = try await HeldLimits.read(notes, ask: task, site: site, choices: choices, facts: facts, today: today, zone: zone)
    }

    /// For the run's report: counts and labels, never a value.
    var limitsSaid: String? {
        guard limits.requests > 0 || !limits.isEmpty else { return nil }
        return "from notes the writer wasn't given, what they rule out or require, held at the last page and in no line of the brief: "
            + (limits.facts.isEmpty ? "none" : "\(limits.facts.count) (\(limits.facts.map(\.label).joined(separator: ", ")))")
            + (limits.lost == 0 ? "" : ", and \(limits.lost) lost both times, so only the last page's reader can tell, with the note as it stands") + "; \(limits.requests) more requests"
    }
}

extension Orchestrator {
    /// What `notes` rule out or require for `ask` on `spec`'s site, as a run reads it, for measuring.
    public static func limits(of notes: [HomeNotes.Note], ask: String, spec: KitSpec, facts: FactsLayer, today: Date, zone: TimeZone = .current) async throws -> HeldLimits {
        try await HeldLimits.read(notes, ask: ask, site: NeedsSite(line: "\(spec.name): \(spec.tagline)", record: spec.recordLabels, form: spec.fields), choices: spec.choices, facts: facts, today: today, zone: zone)
    }

    /// `held`, a last page of `spec`'s site, read whole beside `ask` and `limits` as a run's page is with no other
    /// note and nothing answered, for measuring: each reading, in order.
    @MainActor
    public static func readings(of held: [Fact], ask: String, limits: HeldLimits, whole: Bool = false, in compartment: Compartment, spec: KitSpec, reader: any PageReader, today: Date, zone: TimeZone = .current) async throws -> [PageReading] {
        let page = RunPageCheck.question(ask: ask, notes: limits.said(of: compartment, whole: whole), decided: [], today: today, on: spec, calendar: KitCalendar(today: today, timeZone: zone), holding: held, showtimes: nil)
        var readings: [PageReading] = []
        while readings.count < PageSpec.readings, readings.last?.answer != .different { readings.append(try await reader.read(page)) }
        return readings
    }
}

extension HeldLimits {
    /// For the last page's reader, on this Mac: each limit, and a note a limit of which was lost as the person
    /// wrote it in `compartment`. `whole`, the switch `whole-notes`: every note read for them so, and no limit's line, which leaves out why
    /// the person has it.
    func said(of compartment: Compartment?, whole: Bool = false) -> [String] {
        let notes = whole ? notes : unread
        return (whole ? [] : lines) + (compartment.map { RunPageCheck.plain(notes.map(\.words), entries: notes.map(\.id), of: $0) } ?? notes.map(\.words))
    }
}

extension RunRule {
    /// The places on a page the person gave themself: what they picked on the phone, and what their own words or
    /// their answer say there by code. A note's limit doesn't go against those.
    @MainActor
    func theirs(_ check: RuleCheck, _ held: [Fact]) -> Set<Int> {
        picked(held).union(check.pairs.filter { pair in
            pair.outcome == .holds && decided.indices.contains(pair.decided) && decided[pair.decided].relation == .equal && [.ask, .person].contains(decided[pair.decided].source)
        }.compactMap(\.held))
    }

    /// `held` against the limits (`HeldLimits.broken`), beside `check`, the rule's own look at it: the first
    /// `signalled` of it are the site's record, and the rest what its form already had set. Nil with none.
    @MainActor
    func limits(_ check: RuleCheck, _ held: [Fact], signalled: Int, pairer: any Pairer) async throws -> RunJudgment.Line.Limits? {
        guard !limits.isEmpty else { return nil }
        let broken = try await limits.broken(by: held, theirs: theirs(check, held), offerings: site?.offerings(in: held) ?? [], set: Set(held.indices.dropFirst(signalled)),
                                             items: site?.itemNames ?? [], about: about(held), totals: site?.totals(in: held) ?? [], pairer: pairer)
        return RunJudgment.Line.Limits(held: limits.facts.count, lost: limits.lost, against: broken.map { held[$0.held].label }.reduce(into: []) { labels, label in if !labels.contains(label) { labels.append(label) } })
    }
}

extension RunJudgment.Line {
    /// What a last page is against the limits held at home: counts, and the page's own labels for what goes
    /// against one. Never a limit's own words or its label, which are the note's.
    struct Limits: Codable, Sendable, Equatable {
        var held: Int
        var lost: Int
        var against: [String]

        /// Whether the page may go on. Code can say nothing of a limit that was lost: then every one of
        /// `readings`, the whole page read at home beside the note as it stands, has to have called it what was
        /// asked for.
        func isKept(_ readings: [RunJudgment.Line.Reading]?) -> Bool {
            against.isEmpty && (lost == 0 || RunJudgment.Line.Reading.allAsked(readings))
        }

        /// For the run's report.
        var said: String {
            "the limits of the notes kept at home: \(held) held" + (lost == 0 ? "" : ", \(lost) lost, so only the whole page read beside the note can tell")
                + (against.isEmpty ? "; nothing on the page goes against one" : "; against one: " + against.map { "\"\($0)\"" }.joined(separator: ", "))
        }
    }
}
