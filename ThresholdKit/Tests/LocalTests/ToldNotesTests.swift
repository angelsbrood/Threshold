import Foundation
import Household
@testable import Local
import Testing

/// Milestone 9, F7 (the person, 2026-12-24): what a drawn health or circumstance note answers among a site's
/// choices is found by reading, never decided, and a note asked about there is asked about once.
struct ToldNotesTests {
    static func entry(_ kind: ContextEntry.Kind, _ text: String, sensitive: Bool = false) -> Compartment.Entry {
        Compartment.Entry(id: UUID(), text: text, kind: kind, sensitive: sensitive, written: Date(timeIntervalSince1970: 0), profile: nil)
    }
    static let choices = [SiteChoice(label: "Seat", options: ["Aisle", "Window"]), SiteChoice(label: "Meal", options: ["Hot", "Cold"]), SiteChoice(label: "Coach", options: ["Quiet"])]

    @Test("Only drawn health and circumstance notes are read, the ask-first ones apart; one that answers a choice stays at home and leaves the draw's question, and the rest is as it was")
    func told() async throws {
        let knee = Self.entry(.health, "An aisle helps my knee.", sensitive: true), nuts = Self.entry(.health, "I carry an inhaler.", sensitive: true)
        let shift = Self.entry(.circumstance, "I come off nights, so a window."), taste = Self.entry(.preference, "A cold lunch, always.", sensitive: true), kept = Self.entry(.health, "Hot meals only.")
        let compartment = Compartment(entries: [knee, nuts, shift, taste, kept], profiles: [], defaultProfile: UUID()), chooser = HomeNotesTests.Reading()
        var question = DrawQuestion()
        question.sensitive = [knee.id, nuts.id, taste.id]
        question.contradictions = [[knee.id, shift.id], [nuts.id, taste.id]]
        var places = Dictionary(uniqueKeysWithValues: [knee, nuts, shift, taste].map { ($0.id, Destination.brief) })
        places[kept.id] = .stays
        let draw = Draw(destinations: places, profile: nil, source: .defaulted, question: question)
        let read = try await draw.told(among: Self.choices, ask: "Book me a seat to Leeds", compartment: compartment, chooser: chooser)
        #expect(read.told == [SiteChoices.Told(label: "Seat", option: "Window", entry: shift.id), SiteChoices.Told(label: "Seat", option: "Aisle", entry: knee.id)])
        #expect(read.draw.destination(knee.id) == .stays && [nuts, shift, taste].allSatisfy { read.draw.destination($0.id) == .brief })
        #expect(read.draw.question.sensitive == [nuts.id, taste.id] && read.draw.question.contradictions == [[nuts.id, taste.id]])
        // Two reads for each choice there is something to choose in, and no other note in any of them.
        #expect(chooser.requests.count == 4 && Set(chooser.requests.map(\.question)) == ["Seat", "Meal"])
        #expect(chooser.requests.allSatisfy { !$0.notes.contains { $0.contains("lunch") || $0.contains("Hot") } && ($0.notes.count == 2) != $0.notes.contains { $0.contains("nights") } })
    }

    @Test("With no such note drawn nothing is asked of the local model, and the draw is the same")
    func nothingDrawn() async throws {
        let taste = Self.entry(.preference, "An aisle, always."), chooser = HomeNotesTests.Reading()
        let draw = Draw(destinations: [taste.id: .brief], profile: nil, source: .defaulted, question: DrawQuestion())
        let read = try await draw.told(among: Self.choices, ask: "Book me a seat", compartment: Compartment(entries: [taste], profiles: [], defaultProfile: UUID()), chooser: chooser)
        #expect(read.told.isEmpty && chooser.requests.isEmpty && read.draw.destinations == draw.destinations)
    }
}
