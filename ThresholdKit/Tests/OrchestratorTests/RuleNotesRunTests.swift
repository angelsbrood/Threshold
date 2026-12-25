import Fields
import Foundation
import Household
import Link
@testable import Local
@testable import Orchestrator
import Providers
import Testing

/// Milestone 9, C3 (the planner, 2026-12-23): in a run given an ask-first note the person's picks
/// answer nothing at the signal, so the rule must be told which notes the writer was given and
/// which of them are plain. A scripted run, whose scans plant their controls in Threshold's folder,
/// so its name starts with "orchestrator".
@Suite("The notes a run was given, at the rule (milestone 9, C3)", .serialized)
@MainActor
struct RuleNotesRunTests {
    /// The shirt's own facts, and one from the note holding `text`, in a word of it.
    struct FromNote: DecidedWriter {
        let text: String
        let written: [WrittenFact]
        var name: String { "scripted" }
        func decide(ask: String, notes: [String], today: Date, site: String?, commits: Bool, calendar: Calendar) async throws -> DecidedTask {
            guard let note = notes.firstIndex(where: { $0.contains(text) }), let word = text.split(whereSeparator: { !$0.isLetter }).first(where: { $0.count > 3 }) else {
                return DecidedTask(action: "buy", facts: written)
            }
            return DecidedTask(action: "buy", facts: written + [WrittenFact(label: "Noted", relation: .equal, type: .text, value: String(word), source: "note \(note + 1)")])
        }
    }

    /// Needs what the ask says, and leaves a note's out of the brief.
    struct AskAlone: FactNeeds {
        var name: String { "scripted" }
        func needs(_ facts: [DecidedFact], site: NeedsSite) async throws -> [Need] { facts.map { $0.source == .ask ? 1 : 0 } }
        func tells(_ facts: [DecidedFact], site: NeedsSite) async throws -> [Double] { facts.map { _ in 0 } }
        func reads(_ facts: [DecidedFact], left: [String], site: NeedsSite) async throws -> BriefRead { BriefRead(task: site.task.map { _ in 1 }, lines: facts.map { _ in LineRead() }) }
        func goesOut(_ question: String, beside: [String], ask: String, site: String?) async throws -> Double { 1 }
    }

    @Test("Orchestrator: a fact from an ask-first note reaches the rule as one, a plain note's doesn't")
    func orchestratorTellsTheRuleWhichNotesArePlain() async throws {
        let entries = HouseholdFile.synthetic.compartment.entries.filter { [.preference, .health, .note, .circumstance].contains($0.kind) }
        for (entry, askFirst) in [(try #require(entries.first { $0.sensitive }), true), (try #require(entries.first { !$0.sensitive }), false)] {
            let (_, report, out) = try await AgentRunTests.run("L·–·S") { options in
                options.draw = .everything
                options.context = try? Answering("sensitive:yes", "missing:go")
                options.facts = FactsLayer(decided: FromNote(text: entry.text, written: DroppedFactRunTests.written), chooser: ScriptedOptionChooser(), needs: AskAlone(), pairer: ScriptedPairer())
            }
            defer { try? FileManager.default.removeItem(at: out) }
            let check = try #require(try JSONLines<RunJudgment.Line>.read(out.appending(path: "judgment.jsonl")).compactMap(\.rule).last, "the rule acted at the signal: \(report.suffix(600))")
            #expect(check.askFirst == (askFirst ? [2] : nil), "\(entry.kind)")
        }
    }

    /// Holds the size's label back for what it tells of someone; the rest of the brief goes.
    struct SizeTells: FactNeeds {
        var name: String { "scripted" }
        func needs(_ facts: [DecidedFact], site: NeedsSite) async throws -> [Need] { facts.map { _ in 1 } }
        func tells(_ facts: [DecidedFact], site: NeedsSite) async throws -> [Double] { facts.map { _ in 0 } }
        func reads(_ facts: [DecidedFact], left: [String], site: NeedsSite) async throws -> BriefRead {
            BriefRead(task: site.task.map { _ in 1 }, lines: facts.map { $0.label == "Size" ? LineRead(goes: 0.01, label: 0.9, words: 0.09) : LineRead() })
        }
        func goesOut(_ question: String, beside: [String], ask: String, site: String?) async throws -> Double { 1 }
    }

    /// What was held back is said where the person and a pass look for it, the report and the
    /// record, by label and count (milestone 9, B2).
    @Test("Orchestrator: a run's report says what the brief's reading held back, and its record counts it")
    func orchestratorSaysWhatTheReadingHeld() async throws {
        let (record, report, out) = try await AgentRunTests.run("L·–·S") { options in
            options.facts = FactsLayer(decided: ScriptedDecidedWriter(fixtures: [AgentRunTests.task: DecidedTask(action: "buy", facts: DroppedFactRunTests.written)]),
                                       chooser: ScriptedOptionChooser(), needs: SizeTells(), pairer: ScriptedPairer())
        }
        defer { try? FileManager.default.removeItem(at: out) }
        #expect(record.reading == BriefReading(taskHeld: false, lines: 2, renamed: 1), "\(String(describing: record.reading))")
        #expect(report.contains("the judge read the brief as it would go: the task line goes (1.00); of 2 lines") && report.contains("a label that tells of someone: Size (0.90); left out"), "\(report.suffix(1200))")
    }

    @Test("A rule nobody told which notes were given counts them as unknown: the picks answer nothing")
    func untold() {
        #expect(RunRule(decided: [], needed: [], pairer: ScriptedPairer()).notes == .unknown && RuleCheck.Notes.unknown.askFirst && !RuleCheck.Notes.none.askFirst)
    }
}
