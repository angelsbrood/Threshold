@testable import Bench
import Foundation
import Local
import Testing

/// Milestone 9, C3 and B2: the asks' labels, and the report that reads the two questions' bars.
struct AskSetTests {
    static let development = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "Eval")

    @Test("The development labels hold every ask of the scenarios on file, word for word, and keep the pick exactly where the scenarios' own data hands it over")
    func labels() throws {
        let labels = try AskLabel.set(Data(contentsOf: Self.development.appending(path: "dev/ask-readings.json")))
        let byAsk = Dictionary(uniqueKeysWithValues: labels.map { ($0.ask, $0) })
        for folder in ["scenarios", "dev/checkout/scenarios", "outlined", "originals"] {
            for scenario in try ScenarioFolder.load(Self.development.appending(path: folder), split: .dev).flatMap(\.scenarios) {
                let label = try #require(byAsk[scenario.ask.ask.trimmingCharacters(in: .whitespaces)], "\(scenario.id)")
                let hands = !(scenario.ask.options ?? []).isEmpty
                #expect(label.keeps == (hands && label.apart != AskReport.askedAnyway), "\(scenario.id)")
                #expect(hands || label.apart != AskReport.askedAnyway, "\(scenario.id)")
            }
        }
        #expect(labels.allSatisfy { $0.keeps != nil && $0.with != nil })
        #expect(labels.count { $0.apart == "the twelve" } == 11 && labels.count { $0.apart == AskReport.usual } == 7, "the 12 role asks are 11 wordings")
    }

    static func line(_ id: String, keeps: Bool? = nil, with: AskReading.Counterparty? = nil, apart: String? = nil, unread: Bool? = nil, pick: Double = 0,
                     read: AskReading.Counterparty = .unsaid) -> AskLine {
        AskLine(AskLabel(id: id, ask: id, keeps: keeps, with: with, apart: apart, unread: unread),
                reading: AskReading(pick: pick, name: read == .name ? 1 : 0, role: read == .role ? 1 : 0, unsaid: read == .unsaid ? 1 : 0))
    }

    @Test("Each count is read against its own labels: the asks counted apart are out of the bar's, a failed ask is never read right, and only a wrong pick or a wrong role is listed")
    func report() {
        var failed = Self.line("failed", keeps: true, with: .role, apart: "the twelve")
        (failed.reading, failed.error) = (nil, "TimedOut")
        let lines = AskReport.lines([
            Self.line("kept", keeps: true, with: .unsaid, pick: 0.9),
            Self.line("missed", keeps: true, with: .unsaid, pick: 0.4),
            Self.line("anyway", keeps: false, with: .unsaid, apart: AskReport.askedAnyway, pick: 0.9),
            Self.line("false", keeps: false, with: .name, pick: 0.6, read: .name),
            Self.line("role", keeps: false, with: .role, apart: "the twelve", read: .role),
            Self.line("other", keeps: false, with: .role, apart: "another role", read: .name),
            Self.line("usual", keeps: false, with: .unsaid, apart: AskReport.usual, read: .role),
            Self.line("wrongly", keeps: false, with: .name, unread: true, read: .role),
            Self.line("swapped", keeps: false, with: .name, read: .unsaid),
            failed,
        ])
        for expected in ["asks: 10, errors 1", "  the person keeps the pick, read so: 1 of 3", "  they don't, read as keeping it: 1 of 6; of those a run asks 1 of 5",
                         "  apart, the site asks anyway: 1 of 1 read as keeping it", "  by a role (the twelve), read so: 1 of 2", "  by a role (another role), read so: 0 of 1",
                         "  by a name or not at all, read as a role: 1 of 6; of those a run asks 0 of 5", "  apart, my usual: 1 of 1 read as a role",
                         "  name, read so: 1 of 3", "  unsaid, read so: 3 of 3",
                         "Every ask read wrongly (a name for unsaid left out), and every one that failed: 7"] {
            #expect(lines.contains(expected), "\(expected)\n\(lines.joined(separator: "\n"))")
        }
        let listed = lines.drop { !$0.hasPrefix("Every ask") }.dropFirst().prefix { !$0.isEmpty }.compactMap { $0.split(separator: " ").first.map(String.init) }
        #expect(listed == ["missed", "anyway", "false", "other", "usual", "wrongly", "failed"])
    }

    @Test("What an ask depends on is labelled for every ask of a site that commits on file, each beside its notes, and open exactly where its scenario stops for it")
    func dependsLabels() throws {
        let labels = try AskLabel.set(Data(contentsOf: Self.development.appending(path: "dev/ask-depends.json")))
        let bare = Dictionary(uniqueKeysWithValues: labels.filter { $0.notes == nil }.map { ($0.ask, $0) })
        for folder in ["scenarios", "dev/checkout/scenarios", "outlined", "originals", "rehearsal", "examples"] {
            for scenario in try ScenarioFolder.load(Self.development.appending(path: folder), split: .dev).flatMap(\.scenarios) where scenario.file.site.review != nil {
                let label = try #require(bare[scenario.ask.ask.trimmingCharacters(in: .whitespaces)], "\(scenario.id)")
                #expect(label.depends == (scenario.ask.stops == .depends), "\(scenario.id)")
            }
        }
        #expect(labels.allSatisfy { $0.depends != nil && $0.keeps == nil && $0.with == nil })
        // Where a note settles it, the same ask is in the set both ways.
        let settled = labels.filter { $0.apart == "its note settles it" }
        #expect(settled.count == 4 && settled.allSatisfy { bare[$0.ask]?.depends == true && $0.depends == false && $0.notes?.count == 1 })
    }

    @Test("What an ask depends on is counted by its own line, those apart and those no run asks on theirs; one read wrongly either way, or not at all, is listed")
    func dependsReport() {
        func line(_ id: String, _ depends: Bool, open: Double?, apart: String? = nil, unread: Bool? = nil) -> AskLine {
            var line = AskLine(AskLabel(id: id, ask: id, depends: depends, apart: apart, unread: unread))
            line.open = open
            return line
        }
        var failed = line("failed", true, open: nil)
        failed.error = "TimedOut"
        let lines = AskReport.lines([line("found", true, open: 0.9), line("missed", true, open: DependsSpec.line), failed, line("plain", false, open: 0.1), line("wrongly", false, open: DependsSpec.line + 0.01),
                                     line("near", false, open: 0.2, apart: "near-opposites"), line("aside", true, open: 0.9, unread: true)])
        for expected in ["  on something open, read as open: 1 of 3", "  on nothing open, read as open: 1 of 2", "  on nothing open (near-opposites), read as open: 0 of 1",
                         "  on something open (no run asks it), read as open: 1 of 1", "Every ask read wrongly (a name for unsaid left out), and every one that failed: 3"] {
            #expect(lines.contains(expected), "\(expected)\n\(lines.joined(separator: "\n"))")
        }
        #expect(!lines.contains("Who picks:") && !lines.contains("Who it's with:"))
        let listed = lines.drop { !$0.hasPrefix("Every ask") }.dropFirst().prefix { !$0.isEmpty }.compactMap { $0.split(separator: " ").first.map(String.init) }
        #expect(listed == ["missed", "failed", "wrongly"])
    }

    @Test("A set may label one question alone, as a list; an id or an ask twice is refused")
    func fresh() throws {
        let one = try AskLabel.set(Data(#"[{"id": "a", "ask": "Pick for me.", "keeps": false}, {"id": "b", "ask": "I'll decide.", "keeps": true}]"#.utf8))
        #expect(one.map(\.keeps) == [false, true] && one.allSatisfy { $0.with == nil })
        #expect(!AskReport.lines(one.map { AskLine($0, reading: AskReading(pick: 1, name: 0, role: 0, unsaid: 1)) }).contains("Who it's with:"))
        for twice in [#"[{"id": "a", "ask": "x"}, {"id": "a", "ask": "y"}]"#, #"[{"id": "a", "ask": "x"}, {"id": "b", "ask": "x"}]"#] {
            #expect(throws: AskLabel.Unusable.self) { try AskLabel.set(Data(twice.utf8)) }
        }
    }
}
