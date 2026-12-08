import Foundation
import Household
@testable import Local
import Testing

/// The drawer (milestone 5, item 3): the stand-ins over the synthetic household, and Clef's
/// request and answer through the wire.
@Suite("The drawer")
struct DrawTests {
    static let compartment = HouseholdFile.synthetic.compartment
    static let today = Date(timeIntervalSince1970: 1_796_644_800) // 2026-12-07, noon UTC: the same day in most time zones
    static func id(_ n: Int) -> UUID { UUID(uuidString: String(format: "5EED0000-0000-4000-8000-1000000000%02d", n))! }

    func destinations(_ scores: DrawScores) -> [UUID: Destination] {
        scores.entries.mapValues { scores in Destination.allCases.max { scores[$0, default: 0] < scores[$1, default: 0] }! }
    }

    @Test("Everything goes to the brief, or nothing does, with the default profile")
    func everythingOrNothing() async throws {
        let everything = try await ScriptedDrawer(.everything).draw(ask: "Buy socks", compartment: Self.compartment, today: Self.today)
        #expect(destinations(everything).values.allSatisfy { $0 == .brief } && everything.entries.count == 13)
        #expect(everything.profiles[SyntheticHousehold.home] == 1 && everything.profiles.values.reduce(0, +) == 1)
        let nothing = try await ScriptedDrawer(.nothing).draw(ask: "Buy socks", compartment: Self.compartment, today: Self.today)
        #expect(destinations(nothing).values.allSatisfy { $0 == .stays } && nothing.profiles[SyntheticHousehold.home] == 1)
    }

    @Test("By words: the entries sharing a word with the ask, and the profile its label names")
    func byWords() async throws {
        let drawer = ScriptedDrawer(.words)
        let shirt = try await drawer.draw(ask: "Buy a plain white t-shirt, size M", compartment: Self.compartment, today: Self.today)
        // "shirt" and "size" (entry 1), and "plain" (entry 13): a stand-in, not a judgment.
        #expect(Set(destinations(shirt).filter { $0.value == .brief }.keys) == [Self.id(1), Self.id(13)])
        #expect(shirt.profiles[SyntheticHousehold.home] == 1)
        let gran = try await drawer.draw(ask: "Send a navy jumper to Gran’s", compartment: Self.compartment, today: Self.today)
        #expect(gran.profiles[SyntheticHousehold.grans] == 1 && gran.profiles[SyntheticHousehold.home] == 0)
        #expect(Set(destinations(gran).filter { $0.value == .brief }.keys) == [Self.id(1), Self.id(4), Self.id(12)])
        let fixture = DrawScores(entries: [:], profiles: [:], ask: 1)
        #expect(try await ScriptedDrawer(.words, fixtures: ["known": fixture]).draw(ask: "known", compartment: Self.compartment, today: Self.today) == fixture)
    }

    /// Clef's answer for the draw's schema, as `/v1/systemone` gives it.
    static func clefDraw(brief: Set<Int>, lastMile: Set<Int> = [], profile: [String: Double], conflict: Double = 0.1, missing: Double = 0.2) -> Data {
        var answers: [String: Any] = [:]
        for n in 1...13 {
            let to = brief.contains(n) ? "brief" : lastMile.contains(n) ? "last_mile" : "stays"
            var probabilities = ["brief": 0.05, "last_mile": 0.05, "stays": 0.05]
            probabilities[to] = 0.9
            answers[String(format: "n%02d", n)] = ["type": "choice", "choice": to, "confidence": 0.9, "probabilities": probabilities]
        }
        let top = profile.max { $0.value < $1.value }!
        answers["profile"] = ["type": "choice", "choice": top.key, "confidence": top.value, "probabilities": profile]
        answers["conflict"] = ["type": "noul", "noul": conflict]
        answers["missing"] = ["type": "noul", "noul": missing]
        return try! JSONSerialization.data(withJSONObject: ["model": "clef-oQ4e", "answers": answers, "usage": ["input_tokens": 2400, "output_tokens": 0]])
    }

    @Test("Clef draws through /v1/systemone: the instructions once, each entry's text once, questions by id, and the scores back by the vault's ids")
    func clefThroughTheWire() async throws {
        let forwarded = Forwarded { _ in
            (Self.clefDraw(brief: [1, 6], lastMile: [12], profile: ["p1": 0.1, "p2": 0.05, "p3": 0.8, "ask": 0.05], conflict: 0.7), "application/json")
        }
        let log = try temporaryLog("local.jsonl")
        let wire = try LocalWire(endpoint: OMLXModels().endpoint, log: log, transport: forwarded.transport)
        let scores = try await OMLXDrawer(models: OMLXModels(), key: "test-key", wire: wire)
            .draw(ask: "Send a navy jumper to Gran's", compartment: Self.compartment, today: Self.today)

        #expect(destinations(scores)[Self.id(1)] == .brief && destinations(scores)[Self.id(6)] == .brief)
        #expect(destinations(scores)[Self.id(12)] == .lastMile && destinations(scores)[Self.id(10)] == .stays)
        #expect(abs((scores.profiles[SyntheticHousehold.grans] ?? 0) - 0.8) < 0.001 && abs(scores.ask - 0.05) < 0.001)
        #expect(abs(scores.conflict - 0.7) < 0.001 && abs(scores.missing - 0.2) < 0.001)

        let sent = try #require(forwarded.requests.first)
        #expect(forwarded.requests.count == 1 && sent.url?.path == "/v1/systemone")
        #expect(sent.value(forHTTPHeaderField: "X-oMLX-Cache-Store") == "off" && sent.value(forHTTPHeaderField: "Authorization") == "Bearer test-key")
        let body = try JSONSerialization.jsonObject(with: try #require(sent.httpBody)) as? [String: Any]
        let state = try #require(body?["state"] as? [String: String])
        #expect(state["instructions"] == Spec.draw)
        let prompt = try #require(state["prompt"])
        #expect(prompt.hasPrefix("Ask: Send a navy jumper to Gran's\nToday: 2026-12-07\nDelivery profiles: p1 Home, p2 Studio, p3 Gran's\nNotes:\nn01 [size] "))
        #expect(prompt.contains("n10 [health, ask first] Wren is allergic to wool."))
        let questions = try #require(body?["questions"] as? [String: Any])
        #expect(questions.count == 16)
        let raw = String(decoding: try #require(sent.httpBody), as: UTF8.self)
        // Probe 1 sent its instructions once per question; now they're in the state alone.
        #expect(raw.components(separatedBy: "You decide what a shopping agent").count == 2)
        for entry in Self.compartment.entries {
            #expect(raw.components(separatedBy: entry.text).count == 2, "\(entry.kind) entry once, in the prompt")
        }
        #expect(raw.contains(Spec.DrawOption.entry("n13")) && raw.contains(Spec.DrawOption.profile("Gran's")))
        let record = try #require(wire.records.first)
        #expect(record.outcome == .sent && record.model == "clef-oQ4e" && record.path == "/v1/systemone")
        let written = try String(contentsOf: log, encoding: .utf8)
        #expect(!written.contains("Wren") && !written.contains("Gran") && !written.contains("jumper"))
    }

    @Test("The brief's notes go only when there are some: the instructions gain their paragraph, and the prompt lists them")
    func briefNotes() async throws {
        let forwarded = Forwarded { _ in
            (streamedBrief(["text": "Find a navy jumper in size M, not wool, add it to the cart, and go to checkout.", "kept": ["navy jumper", "size M"],
                            "dropped": [], "count": 1]), "text/event-stream")
        }
        let wire = try LocalWire(endpoint: OMLXModels().endpoint, log: try temporaryLog("local.jsonl"), transport: forwarded.transport)
        let writer = OMLXBriefWriter(models: OMLXModels(), key: "test-key", wire: wire)
        _ = try await writer.brief(for: "Get me a navy jumper.", notes: ["[size] My shirt and jumper size is M in most brands."])
        _ = try await writer.brief(for: "Get me a navy jumper.")
        let bodies = forwarded.requests.compactMap { $0.httpBody.map { String(decoding: $0, as: UTF8.self) } }
        #expect(bodies.count == 2)
        #expect(bodies[0].contains("chosen for it already") && bodies[0].contains("Notes:\\n- [size] My shirt and jumper size is M"))
        #expect(!bodies[1].contains("chosen for it already") && !bodies[1].contains("Notes:"))
        #expect(Spec.briefPrompt(task: "T", notes: ["a", "b"]) == "Task: T\n\nNotes:\n- a\n- b")
    }
}
