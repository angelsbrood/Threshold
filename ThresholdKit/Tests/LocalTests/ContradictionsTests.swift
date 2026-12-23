import Foundation
import Household
@testable import Local
import Testing

/// Entries that disagree about the time of day (milestone 6 breadth's follow-up): the times
/// of day an entry names, the groups the draw asks about, the person's answer applied, and the
/// question and answer as they're written, unchanged when there's nothing of it.
@Suite("Entries that disagree about the time of day")
struct ContradictionsTests {
    static let today = Date(timeIntervalSince1970: 1_796_644_800) // 2026-12-07, noon UTC
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()
    static func id(_ n: Int) -> UUID { UUID(uuidString: String(format: "5EED0000-0000-4000-8000-1000000000%02d", n))! }

    /// The synthetic household with the development households' times, and three that name
    /// none the check reads: one that says what it doesn't want, one with no time of day, and
    /// an avoid.
    static let extra: [(Int, String, ContextEntry.Kind)] = [
        (20, "I only book appointments in the morning.", .preference),
        (21, "I can only get away from work at lunchtime.", .circumstance),
        (22, "Afternoons suit me best for appointments.", .preference),
        (23, "I get anxious at the dentist and need the first slot of the day.", .health),
        (24, "I can't do mornings.", .preference),
        (25, "I work late on Tuesdays and Wednesdays.", .circumstance),
        (26, "Avoid evening appointments.", .avoid),
    ]
    static let compartment: Compartment = {
        var compartment = HouseholdFile.synthetic.compartment
        compartment.entries += extra.map { Compartment.Entry(id: id($0.0), text: $0.1, kind: $0.2, sensitive: false, written: today, profile: nil) }
        return compartment
    }()

    /// Scores sending the entries `brief` names to the brief, the rest staying, Home chosen.
    static func scores(_ brief: [Int]) -> DrawScores {
        let entries = Dictionary(uniqueKeysWithValues: compartment.entries.map { entry in
            let there = brief.map(id).contains(entry.id)
            return (entry.id, [Destination.brief: there ? 0.8 : 0.1, .lastMile: 0.1, .stays: there ? 0.1 : 0.8])
        })
        return DrawScores(entries: entries, profiles: [SyntheticHousehold.home: 0.9], ask: 0, conflict: 0, missing: 0)
    }

    static func decide(_ brief: [Int], contradictions: Bool = true) -> Draw {
        DrawRules.decide(scores(brief), compartment: compartment, today: today, calendar: calendar, commits: true, contradictions: contradictions)
    }

    @Test("Each time of day by its words; what an entry doesn't want, and no time of day, name none")
    func dayParts() {
        let morning = 0..<720, lunch = 720..<840, afternoon = 720..<1020, evening = 1020..<1440
        #expect(DrawRules.dayParts(in: "I only book appointments in the morning.") == [morning])
        #expect(DrawRules.dayParts(in: "I get anxious at the dentist and need the first slot of the day.") == [morning])
        #expect(DrawRules.dayParts(in: "I can only get away from work at lunchtime.") == [lunch])
        #expect(DrawRules.dayParts(in: "Afternoons suit me best for appointments.") == [afternoon])
        #expect(DrawRules.dayParts(in: "Evenings after work are easiest.") == [evening])
        #expect(DrawRules.dayParts(in: "Mornings or evenings suit me.") == [morning, evening])
        for none in ["I can't do mornings.", "Never in the afternoon.", "No evening slots, please.", "I work late on Tuesdays and Wednesdays.",
                     "My shirt and jumper size is M in most brands."] {
            #expect(DrawRules.dayParts(in: none).isEmpty, "\(none)")
        }
    }

    @Test("Entries in the brief with no time in common are one group, in the compartment's order; one that stays, an avoid, and one with no time take no part")
    func groups() {
        let all = Self.decide([20, 21, 22, 23, 24, 25, 26])
        // Lunchtime and the afternoon share noon to two, as the morning and the first slot share
        // the morning; each of those pairs disagrees with the other.
        #expect(all.question.contradictions == [[20, 21, 22, 23].map(Self.id)])
        #expect(!all.question.isEmpty)
        #expect(Self.decide([20, 21]).question.contradictions == [[20, 21].map(Self.id)])
        #expect(Self.decide([21, 22]).question.contradictions.isEmpty, "lunchtime is in the afternoon")
        #expect(Self.decide([20, 23]).question.contradictions.isEmpty, "the first slot is in the morning")
        #expect(Self.decide([20]).question.contradictions.isEmpty, "lunchtime stays")
        #expect(Self.decide([22, 24, 25, 26]).question.contradictions.isEmpty)
        let off = Self.decide([20, 21], contradictions: false)
        #expect(off.question.contradictions.isEmpty && off.question.isEmpty, "off, the draw is milestone 5's")
    }

    @Test("The entry kept goes to the brief and the rest of its group stays; with none kept, all of it stays; drawn together unanswered is a breach")
    func applying() {
        let draw = Self.decide([1, 20, 21, 22])
        let group = [20, 21, 22].map(Self.id)
        #expect(draw.question.contradictions == [group])
        #expect(draw.breach(Self.compartment, notes: draw.notes(Self.compartment)) == "entries that disagree about the time of day were drawn into the brief together")

        let morning = draw.applying(DrawAnswer(kept: [Self.id(20)]))
        #expect(morning.destination(Self.id(20)) == .brief && morning.destination(Self.id(21)) == .stays && morning.destination(Self.id(22)) == .stays)
        #expect(morning.destination(Self.id(1)) == .brief, "an entry outside the group is untouched")
        #expect(morning.breach(Self.compartment, notes: morning.notes(Self.compartment)) == nil)
        #expect(morning.notes(Self.compartment) == ["[size] My shirt and jumper size is M in most brands.", "[preference] I only book appointments in the morning."])

        let neither = draw.applying(DrawAnswer())
        #expect(group.allSatisfy { neither.destination($0) == .stays })
        #expect(neither.breach(Self.compartment, notes: neither.notes(Self.compartment)) == nil)
    }

    @Test("An answer keeps at most one of each group, only what it asked about, each once")
    func admits() {
        let question = DrawQuestion(contradictions: [[Self.id(20), Self.id(21)]])
        #expect(question.admits(DrawAnswer(kept: [Self.id(20)])))
        #expect(question.admits(DrawAnswer()))
        #expect(!question.admits(DrawAnswer(kept: [Self.id(20), Self.id(21)])), "two of one group")
        #expect(!question.admits(DrawAnswer(kept: [Self.id(20), Self.id(20)])), "one twice")
        #expect(!question.admits(DrawAnswer(kept: [Self.id(5)])), "not asked about")
        #expect(!DrawQuestion().admits(DrawAnswer(kept: [Self.id(20)])))
    }

    @Test("Written as before when there's nothing of it, and read back when there is")
    func coding() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let before = DrawQuestion(profiles: [Self.id(1)], sensitive: [], missing: true)
        #expect(String(decoding: try encoder.encode(before), as: UTF8.self)
                == #"{"missing":true,"profiles":["5EED0000-0000-4000-8000-100000000001"],"sensitive":[]}"#)
        #expect(String(decoding: try encoder.encode(DrawAnswer(profile: nil, allowed: [])), as: UTF8.self) == #"{"allowed":[]}"#)
        let old = try JSONDecoder().decode(DrawAnswer.self, from: Data(#"{"allowed":[]}"#.utf8))
        #expect(old == DrawAnswer())

        let question = DrawQuestion(contradictions: [[Self.id(20), Self.id(21)]])
        #expect(try JSONDecoder().decode(DrawQuestion.self, from: encoder.encode(question)) == question)
        let answer = DrawAnswer(kept: [Self.id(21)])
        #expect(try JSONDecoder().decode(DrawAnswer.self, from: encoder.encode(answer)) == answer)
    }

    @Test("A household file's scripted answers keep each group's first, or none; with neither given, the question stops the run")
    func scripted() async throws {
        let household = HouseholdFile(defaultProfile: SyntheticHousehold.home, profiles: Self.compartment.profiles, entries: Self.compartment.entries)
        let question = DrawQuestion(contradictions: [[Self.id(20), Self.id(21)]])
        let first = try ScriptedContext(household: household, answers: [try #require(ScriptedContext.Answer("contradictions:first"))])
        #expect(try await first.ask(question).kept == [Self.id(20)])
        let none = try ScriptedContext(household: household, answers: [try #require(ScriptedContext.Answer("contradictions:none"))])
        #expect(try await none.ask(question).kept.isEmpty)
        await #expect(throws: ContextError.unscripted) { try await ScriptedContext(household: household, answers: []).ask(question) }
        #expect(ScriptedContext.Answer("contradictions:both") == nil)
    }

    @Test("Siri leaves the question to the app: it would say the notes' words aloud")
    func siri() {
        let labels = [SyntheticHousehold.home: "Home", SyntheticHousehold.studio: "Studio"]
        #expect(SiriQuestion(DrawQuestion(profiles: [SyntheticHousehold.home, SyntheticHousehold.studio]), labels: labels) != nil)
        #expect(SiriQuestion(DrawQuestion(profiles: [SyntheticHousehold.home, SyntheticHousehold.studio], contradictions: [[Self.id(20), Self.id(21)]]),
                             labels: labels) == nil)
    }

    @Test("The phone's test entries disagree, by the rule")
    func phoneEntries() {
        let times = SyntheticHousehold.times
        #expect(times.map(\.id) == [Self.id(20), Self.id(21)])
        #expect(times.map(\.text) == [Self.extra[0].1, Self.extra[1].1])
        #expect(Self.decide([20, 21]).question.contradictions == [times.map(\.id)])
    }
}
