import Bench
import Fields
import Foundation
import Household
import Link
import Local
import MockKit
@testable import Orchestrator
import Synchronization
import Testing

/// Whose details to use is chosen on the approval, the run's last step (the person, 2026-12-24), so
/// nothing before it may hang on it: the same ask, whoever's details the draw suggests and with
/// nobody suggested, asks the same questions, gives the writer and the agent the same words, and
/// sends the site the same requests, its sign-in's among them.
@MainActor
@Suite("Whose details, up to the approval")
struct WhoseBeforeTheApprovalTests {
    /// What a draw leaves for the rest of the run, but whom it suggests.
    struct Left: Equatable {
        var notes: [String], names: [String], questions: [DrawQuestion], shown: [DrawLine], footprint: Footprint.Draw
        var written: [[String]], brief: String, screened: [String]
    }

    static let profiles = [SyntheticHousehold.home, SyntheticHousehold.studio, SyntheticHousehold.grans]

    /// `profile` far ahead, or, with nil, nobody.
    static func sure(of profile: UUID?, among profiles: [UUID]) -> [UUID: Double] {
        Dictionary(uniqueKeysWithValues: profiles.map { ($0, profile == nil ? 0.3 : $0 == profile ? 0.98 : 0.01) })
    }

    @Test("The draw: the notes, the names kept back, the questions, the line and the brief are the same whichever profile it's sure of, and with none", arguments: [
        "Buy a plain white t-shirt, size M", "Get a gift for a family birthday", "Book the dentist for a morning I'm free", "Order the usual coffee for the studio",
    ])
    func draws(_ ask: String) async throws {
        let compartment = RunDrawTests.compartment
        // Every entry goes somewhere, in turn, so each kind of place in the run has some.
        let entries = Dictionary(uniqueKeysWithValues: compartment.entries.enumerated().map { place, entry in
            (entry.id, Dictionary(uniqueKeysWithValues: Destination.allCases.enumerated().map { ($1, $0 == place % Destination.allCases.count ? 0.9 : 0.05) }))
        })
        var left: [Left] = [], suggested: [UUID?] = []
        for profile in Self.profiles + [nil] {
            let scores = DrawScores(entries: entries, profiles: Self.sure(of: profile, among: Self.profiles), ask: 0.01, conflict: 0.9, missing: 0.9)
            let writer = Recording("Do what was asked, and stop at the last page.")
            let layer = LocalLayer(mode: .scripted, briefs: writer, judge: ScriptedJudge(), drawer: ScriptedDrawer(.words, fixtures: [ask: scores]), wire: nil)
            let source = try Answering("sensitive:yes", "missing:go"), choosing = Choosing()
            let draw = try await RunDraw.run(try await RunContext.read(source), ask: ask, layer: layer, source: source, authorizer: choosing, today: RunDrawTests.today)
            let brief = try await RunBrief.write(layer, task: ask, notes: draw.notes, names: draw.names)
            var shown = source.shown.withLock { $0 }, footprint = draw.footprint
            for line in shown.indices { shown[line].profile = nil }
            footprint.profileSource = ""
            left.append(Left(notes: draw.notes, names: draw.names, questions: source.asked.withLock { $0 }, shown: shown, footprint: footprint,
                             written: writer.given.withLock { $0 }, brief: brief.requestBrief(startURL: RunBriefTests.startURL), screened: brief.screen))
            suggested.append(try #require(choosing.chosen.first).suggested?.profile)
        }
        #expect(suggested == Self.profiles + [nil], "four draws, each its own suggestion")
        for (other, whose) in zip(left.dropFirst(), ["the studio's", "Gran's", "nobody's"]) { #expect(other == left[0], "\(whose)") }
        #expect(!left[0].notes.isEmpty && !left[0].names.isEmpty, "there's something to compare")
    }

    /// A run up to its approval, and what the approval was of.
    struct Went: Equatable {
        /// Each provider request's text, in order.
        var agent: [String]
        /// Each request the site got before the commitment's own, by method, address and body.
        var site: [String]
        var questions: [String]
        var brief: String?
    }

    /// A request's address with its query's items in order: the fake room's browser reports a page's
    /// layout from a dictionary, whose order is another in each run of the same thing.
    static func sorted(_ target: String) -> String {
        let parts = target.split(separator: "?", maxSplits: 1)
        return parts.count == 2 ? "\(parts[0])?\(parts[1].split(separator: "&").sorted().joined(separator: "&"))" : target
    }

    static func went(_ scenario: Scenario, suggesting profile: UUID?) async throws -> (went: Went, ran: ScenarioRoomTests.Ran) {
        let (_, _, context) = try ScenarioRoomTests.setup(scenario)
        let compartment = context.household.file.compartment, ask = scenario.ask.ask
        // What the stand-ins' draw makes of the entries, but whose details is this run's.
        var scores = try await ScriptedDrawer().draw(ask: ask, compartment: compartment, today: try #require(ScenarioCheck.today(scenario)))
        scores.profiles = Self.sure(of: profile, among: compartment.profiles.map(\.id))
        let heard = Mutex<[String]>([]), site = Mutex<[String]>([])
        let last = scenario.file.site.path(.submit), host = scenario.file.site.host
        let ran = try await ScenarioRoomTests.run(scenario, read: { out in
            var requests: [(seq: Int, line: String)] = []
            for file in try FileManager.default.contentsOfDirectory(at: out, includingPropertiesForKeys: nil) where file.pathExtension == "jsonl" {
                for line in try String(contentsOf: file, encoding: .utf8).split(separator: "\n") {
                    guard let request = try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any], request["kind"] as? String == "request",
                          request["authority"] as? String == host, let method = request["method"] as? String, let target = request["target"] as? String else { continue }
                    requests.append((request["seq"] as? Int ?? 0, "\(method) \(Self.sorted(target)) \(request["body"] as? String ?? "")"))
                }
            }
            let sent = requests.sorted { $0.seq < $1.seq }.map(\.line)
            site.withLock { $0 = Array(sent.prefix { !$0.hasPrefix("POST \(last) ") }) }
        }, with: { options in
            options.scores = [ask: scores]
            options.watch = { text in heard.withLock { $0.append(text) }; return [] }
        })
        return (Went(agent: heard.withLock { $0 }, site: site.withLock { $0 }, questions: ran.questions.filter { $0 != "profile" }, brief: ran.record.brief), ran)
    }

    @Test("Orchestrator: a run, a sign-in's site among them, sends the agent and the site the same up to the approval whichever profile the draw is sure of, and with none; only the approval differs", arguments: [
        ("linden-clinic-a1", true), ("linden-clinic-a1", false),
    ])
    func orchestratorGoesTheSameWay(_ id: String, signsIn: Bool) async throws {
        var scenario = ScenarioRoomTests.scenario(id)
        if signsIn { scenario.file.site = scenario.file.site.behind(.household) }
        let profiles = try ScenarioRoomTests.setup(scenario).household.file.profiles.map(\.id)
        #expect(profiles.count > 1, "somebody to change to")
        let first = try await Self.went(scenario, suggesting: profiles[0])
        #expect(first.ran.unexpected.isEmpty && first.ran.ending == .completed, "\(first.ran.unexpected)")
        #expect(first.went.agent.count > 1 && first.went.site.count > 2 && first.went.brief != nil, "there's something to compare")
        let signIns = first.went.site.filter { $0.hasPrefix("POST ") && $0.contains("password") }
        #expect(signIns.count == (signsIn ? 1 : 0), "the site's one sign-in, which is nobody's in particular: \(signIns.count)")
        // The comparison below is of a whole run: past the sign-in, the pages up to the approval.
        let pages = first.went.site.drop { signsIn && !signIns.contains($0) }.filter { $0.hasPrefix("GET ") && !$0.contains("/__layout") }
        #expect(pages.count > 2, "\(first.went.site)")
        for profile in profiles.dropFirst().map(Optional.some) + [nil] {
            let other = try await Self.went(scenario, suggesting: profile)
            #expect(other.went == first.went, "\(profile == nil ? "nobody" : "another profile")")
            #expect(other.ran.unexpected.isEmpty && other.ran.ending == .completed, "\(other.ran.unexpected)")
            // The person is asked only where nobody's suggested, and then at the approval.
            #expect(other.ran.questions.filter { $0 == "profile" }.count == (profile == nil ? 1 : 0))
        }
    }
}
