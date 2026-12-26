import Foundation
import Household
@testable import Local
import Testing

/// Milestone 9, the mask (the planner, 2026-12-25): under `ask-alone` every note the draw picked stays at home,
/// where the site's question and Threshold's own hand can still use it.
struct AskAloneDrawTests {
    typealias Kit = ToldNotesTests

    @Test("Nothing the draw picked is a writer's note any more; it's read at home as those that never went, an occasion by its window, and one the person turned down is nowhere")
    func keptHome() {
        let aisle = Kit.entry(.preference, "An aisle, always."), knee = Kit.entry(.health, "My knee needs room.", sensitive: true), no = Kit.entry(.health, "I carry an inhaler.", sensitive: true)
        let party = Kit.entry(.occasion, "Ros turns nine on the 12th."), stayed = Kit.entry(.note, "The cat eats at six."), sister = Kit.entry(.person, "My sister is Ada.")
        let compartment = Compartment(entries: [aisle, knee, no, party, stayed, sister], profiles: [], defaultProfile: UUID())
        var question = DrawQuestion()
        question.sensitive = [knee.id, no.id]
        let draw = Draw(destinations: Dictionary(uniqueKeysWithValues: [aisle, knee, no, party].map { ($0.id, Destination.brief) }), profile: nil, source: .defaulted, question: question, windows: [party.id: 3])
            .applying(DrawAnswer(allowed: [knee.id]))
        let before = draw.notes(compartment), (kept, atHome) = draw.keepingHome(compartment)
        #expect(before.count == 3 && kept.notes(compartment).isEmpty && kept.noteEntries(compartment).isEmpty)
        #expect(atHome.map(\.words) == before && atHome.map(\.id) == [aisle.id, knee.id, party.id] && !atHome.contains { $0.words.contains("nine") })
        #expect([aisle, knee, party].allSatisfy { kept.destination($0.id) == .stays } && kept.windows.isEmpty)
        // For the site's question: with those that never went, the one allowed too, the refused one still not.
        let home = kept.home(compartment)
        #expect(home.plain.map(\.id) == [aisle.id, stayed.id] && home.askFirst.map(\.id) == [knee.id])
        #expect(draw.home(compartment).plain.map(\.id) == [stayed.id] && draw.home(compartment).askFirst.isEmpty, "the control: what goes isn't at home")
        // The names in what stays are looked for in all that's sent, those of the notes kept back too.
        #expect(kept.screen(ask: "Book me a seat", compartment: compartment).contains("Ada"))
        #expect(kept.profile == draw.profile && kept.source == draw.source && kept.allowed == draw.allowed)
    }

    @Test("The facts' writer names a temperature only for a pass that asks for it, and its request is a run's in all else")
    func greedy() async throws {
        func body(_ greedy: Bool) async throws -> [String: Any] {
            let text = try await QuestionBriefTests.sent { models, wire in
                var models = models
                models.greedyFacts = greedy
                _ = try await OMLXDecidedWriter(models: models, key: "k", wire: wire).decide(ask: "Book me a seat", notes: [], today: Date(timeIntervalSince1970: 0), site: nil, commits: true, calendar: Grounding.calendar)
            }
            return try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        }
        let run = try await body(false)
        var greedy = try await body(true)
        #expect(run["temperature"] == nil && greedy["temperature"] as? Double == 0)
        greedy["temperature"] = nil
        #expect(NSDictionary(dictionary: greedy).isEqual(to: run) && !OMLXModels.run.greedyFacts)
    }
}
