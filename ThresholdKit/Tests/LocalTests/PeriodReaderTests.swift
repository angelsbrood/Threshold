import Fields
import Foundation
@testable import Local
import Synchronization
import Testing

/// Milestone 9, D: a period the person set both ends of, wanted whole or any time in it: what's asked
/// about, what the answer changes, and the question.
@Suite("A period, whole or any time in it")
struct PeriodReaderTests {
    /// Wednesday 9 December 2026, noon UTC.
    static let today = GroundingTests.today
    static let ask = "Rent the hut for 4 of us from 5 January to 9 January, and have the boiler looked at next week", notes = ["Evenings are 18:00 to 22:00 for us."]
    static let stay = fact("Stay", "2027-01-05 to 2027-01-09"), week = fact("Week", "2026-12-14 to 2026-12-20"), evening = fact("Evening", "18:00 to 22:00", source: "note 1")

    static func fact(_ label: String, _ value: String, _ relation: WrittenFact.Relation = .within, source: String = "ask") -> WrittenFact {
        WrittenFact(label: label, relation: relation, type: .window, value: value, source: source)
    }

    @Test("Asked about: each period written as within, in its own note or else the ask; never a week by its name, one written as exactly that, or any other fact")
    func asked() async throws {
        let count = WrittenFact(label: "People", relation: .equal, type: .count, value: "4"), exact = Self.fact("Hire", "2027-01-05 to 2027-01-09", .equal)
        let grounded = Grounding.ground([Self.stay, Self.week, Self.evening, count, exact], ask: Self.ask, notes: Self.notes, today: Self.today)
        #expect(grounded.dropped.isEmpty)
        let none = try await ScriptedPeriodReader().settled(grounded.kept, ask: Self.ask, notes: Self.notes, today: Self.today, calendar: Grounding.calendar)
        #expect(none.asked == 2 && none.kept == grounded.kept, "any time will do: nothing changes")
        let whole = try await ScriptedPeriodReader(whole: ["Stay", "Week"]).settled(grounded.kept, ask: Self.ask, notes: Self.notes, today: Self.today, calendar: Grounding.calendar)
        #expect(whole.asked == 2 && whole.kept.map(\.fact.relation) == [.equal, .within, .within, .equal, .equal])
        #expect(Typed.decided(whole.kept, entries: [UUID()], zone: .gmt).decided.map(\.label) == ["Stay, from", "Stay, to", "Week", "Evening", "People", "Hire, from", "Hire, to"])
    }

    @Test("A week a note says by its name is any day of it and isn't asked about; the ask naming it says nothing of a period a note gives by its days", arguments: [
        ("Book the physio", "I'm free next week.", 0), ("Book the physio for next week", "I'm away from 14 to 20 December.", 1),
    ])
    func namedInItsNote(_ ask: String, _ note: String, asked: Int) async throws {
        let kept = [Grounding.Kept(fact: Self.fact("Week", "2026-12-14 to 2026-12-20"), note: 0)]
        let settled = try await ScriptedPeriodReader(whole: ["Week"]).settled(kept, ask: ask, notes: [note], today: Self.today, calendar: Grounding.calendar)
        #expect(settled.asked == asked && settled.kept.map(\.fact.relation) == [asked == 0 ? .within : .equal])
    }

    @Test("Clef is asked once, with the day, the ask, the note and the period by its first and its last")
    func request() async throws {
        let bodies = Mutex<[Data]>([])
        let answer = #"{"model":"clef-oQ4e","answers":{"period":{"type":"choice","choice":"whole","confidence":0.7,"probabilities":{"whole":0.7,"not1":0.2,"not2":0.05,"not3":0.05}}}}"#
        let transport: LocalWire.Transport = { request in
            bodies.withLock { $0.append(request.httpBody ?? Data()) }
            return (Data(answer.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!)
        }
        let log = FileManager.default.temporaryDirectory.appending(path: "PeriodReaderTests-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: log) }
        let models = OMLXModels(), wire = try LocalWire(endpoint: models.endpoint, log: log, transport: transport)
        defer { wire.close() }
        let period = try #require(Typed.decided([Grounding.Kept(fact: Self.evening, note: 0)], entries: [UUID()], zone: .gmt).decided.first)
        #expect(try await OMLXPeriodReader(models: models, key: "k", wire: wire).whole(period, ask: "Hire a hall", note: Self.notes[0], today: Self.today, calendar: Grounding.calendar) == 0.7)
        struct Sent: Decodable {
            struct State: Decodable { var instructions: String; var prompt: String }
            struct Question: Decodable { var instructions: String; var criteria: [String: String] }
            var state: State
            var questions: [String: Question]
        }
        let sent = try JSONDecoder().decode(Sent.self, from: try #require(bodies.withLock { $0 }.first))
        #expect(wire.records.count == 1 && sent.state.instructions == PeriodWords.ours.instructions && sent.questions["period"]?.criteria["whole"] == PeriodWords.ours.whole)
        #expect(sent.state.prompt == "Today: Wednesday 9 December 2026.\nThe person's ask: Hire a hall\nA note of the person's: \(Self.notes[0])\nThe period, as the helper wrote it: Evening, first 18:00, last 22:00")
    }

    @Test("The stand-in's layer wants no period whole; oMLX's reads with Clef")
    func layers() async throws {
        #expect(FactsLayer.scripted().periods is ScriptedPeriodReader)
        let log = FileManager.default.temporaryDirectory.appending(path: "PeriodReaderTests-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: log) }
        var models = OMLXModels()
        models.fixes = LocalFixes(brief: [.facts])
        let layer = try LocalLayer.omlx(key: "k", log: log, models: models)
        defer { layer.close() }
        #expect(layer.facts?.periods is OMLXPeriodReader)
    }
}
