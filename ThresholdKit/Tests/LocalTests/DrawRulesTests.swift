import Foundation
import Household
@testable import Local
import Testing

/// The draw's rules (milestone 5, item 3), over the synthetic household. Each rule is tested
/// with a value only it decides.
@Suite("The draw's rules")
struct DrawRulesTests {
    static let compartment = HouseholdFile.synthetic.compartment
    static let today = Date(timeIntervalSince1970: 1_796_644_800) // 2026-12-07, noon UTC
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()
    static func id(_ n: Int) -> UUID { UUID(uuidString: String(format: "5EED0000-0000-4000-8000-1000000000%02d", n))! }
    static let home = SyntheticHousehold.home, studio = SyntheticHousehold.studio, grans = SyntheticHousehold.grans

    /// Scores sending the entries `to` names where it says (0.8 there, 0.1 elsewhere), the rest
    /// staying, with Home at 0.9 unless `profiles` says otherwise.
    static func scores(_ to: [Int: Destination] = [:], profiles: [UUID: Double] = [home: 0.9, studio: 0.05, grans: 0.05], ask: Double = 0,
                       conflict: Double = 0, missing: Double = 0) -> DrawScores {
        var entries: [UUID: [Destination: Double]] = [:]
        for n in 1...13 {
            let destination = to[n] ?? .stays
            entries[id(n)] = Dictionary(uniqueKeysWithValues: Destination.allCases.map { ($0, $0 == destination ? 0.8 : 0.1) })
        }
        return DrawScores(entries: entries, profiles: profiles, ask: ask, conflict: conflict, missing: missing)
    }

    static func decide(_ scores: DrawScores, today: Date = today, compartment: Compartment = compartment) -> Draw {
        DrawRules.decide(scores, compartment: compartment, today: today, calendar: calendar, commits: true)
    }

    @Test("Each entry goes where it's likeliest to, a tie or no score stays, and a person, place or delivery entry never goes to the brief")
    func routing() {
        var tied = Self.scores([1: .brief])
        tied.entries[Self.id(2)] = [.brief: 0.45, .stays: 0.45, .lastMile: 0.1]
        tied.entries[Self.id(3)] = nil
        let draw = Self.decide(tied)
        #expect(draw.destination(Self.id(1)) == .brief && draw.destination(Self.id(2)) == .stays && draw.destination(Self.id(3)) == .stays)

        let kinds = Self.decide(Self.scores([8: .brief, 9: .brief, 12: .brief, 4: .lastMile, 6: .brief]))
        #expect(kinds.destination(Self.id(8)) == .stays, "a person entry stays")
        #expect(kinds.destination(Self.id(9)) == .lastMile && kinds.destination(Self.id(12)) == .lastMile, "a place or delivery entry goes to the last mile")
        #expect(kinds.destination(Self.id(4)) == .lastMile && kinds.destination(Self.id(6)) == .brief, "other kinds go where the drawer sends them")
        #expect(kinds.drawn(Self.compartment) == [4, 6, 9, 12].map(Self.id))
    }

    @Test("The top profile is suggested at 0.6 and above \"ask\"; at 0.59, or below \"ask\", none is, and nothing's asked before the approval")
    func margin() {
        let chosen = Self.decide(Self.scores(profiles: [Self.home: 0.1, Self.studio: 0.6, Self.grans: 0.1], ask: 0.2))
        #expect(chosen.profile == Self.studio && chosen.source == .drawn && chosen.question.isEmpty)

        let below = Self.decide(Self.scores(profiles: [Self.home: 0.2, Self.studio: 0.59, Self.grans: 0.21], ask: 0))
        #expect(below.profile == nil && below.source == .unsure && below.question.isEmpty)

        let askWins = Self.decide(Self.scores(profiles: [Self.home: 0.65, Self.studio: 0, Self.grans: 0], ask: 0.7))
        #expect(askWins.profile == nil && askWins.source == .unsure && askWins.question.isEmpty)

        // One profile leaves nothing to choose, however low its score.
        var one = Self.compartment
        one.profiles = one.profiles.filter { $0.id == Self.home }
        let sole = Self.decide(Self.scores(profiles: [Self.home: 0.1], ask: 0.7), compartment: one)
        #expect(sole.profile == Self.home && sole.source == .defaulted)
    }

    @Test("A site that commits to nothing never asks whether to go on without what's missing; what else is asked stays")
    func missingWhereNothingIsMade() {
        let scores = Self.scores([6: .brief], profiles: [Self.home: 0.8], missing: 0.9)
        for lastMile in [true, false] {
            func draw(_ commits: Bool) -> Draw {
                DrawRules.decide(scores, compartment: Self.compartment, today: Self.today, calendar: Self.calendar, commits: commits, lastMile: lastMile)
            }
            #expect(draw(true).question.missing && !draw(false).question.missing)
            var asked = draw(true)
            asked.question.missing = false
            #expect(asked == draw(false), "nothing else changes")
        }
    }

    @Test("With no last mile (a message), nothing goes there, and the release names the default profile with no question about it")
    func noLastMile() {
        let scores = Self.scores([9: .brief, 4: .lastMile, 6: .brief], profiles: [Self.home: 0.1, Self.studio: 0.9, Self.grans: 0.1])
        let draw = DrawRules.decide(scores, compartment: Self.compartment, today: Self.today, calendar: Self.calendar, commits: true, lastMile: false)
        #expect(draw.destination(Self.id(9)) == .stays && draw.destination(Self.id(4)) == .stays, "a place entry or a last-mile one stays")
        #expect(draw.destination(Self.id(6)) == .brief, "the brief's entries still go")
        #expect(draw.profile == Self.compartment.defaultProfile && draw.source == .defaulted)
        // With one, the same scores choose a profile.
        #expect(Self.decide(scores).profile == Self.studio)
    }

    @Test("Drawn ask-first entries are asked about; missing above 0.5 asks to go on; a conflict above it asks nothing and follows the ask")
    func asking() {
        let draw = Self.decide(Self.scores([10: .brief, 1: .brief], conflict: 0.51, missing: 0.51))
        #expect(draw.question == DrawQuestion(sensitive: [Self.id(10)], missing: true))
        #expect(draw.followedTheAsk && draw.profile == Self.home)

        // Answered, the card's line says the task went on without what was missing (milestone
        // 6); unanswered, or with nothing missing, it doesn't.
        #expect(draw.applying(DrawAnswer()).line(Self.compartment).wentOnWithout)
        #expect(!draw.line(Self.compartment).wentOnWithout)

        let atTheLine = Self.decide(Self.scores([11: .lastMile], conflict: 0.5, missing: 0.5))
        #expect(atTheLine.question == DrawQuestion(sensitive: [Self.id(11)]) && !atTheLine.followedTheAsk)
        #expect(!atTheLine.applying(DrawAnswer()).line(Self.compartment).wentOnWithout)
        #expect(Self.decide(Self.scores()).question.isEmpty, "an ask-first entry that stays isn't asked about")
    }

    @Test("The answer applies: an ask-first entry not allowed stays, and it says nothing of whose details go")
    func applying() {
        let draw = Self.decide(Self.scores([10: .brief, 11: .lastMile, 1: .brief], profiles: [Self.home: 0.5, Self.studio: 0.5, Self.grans: 0]))
        #expect(draw.question.sensitive == [Self.id(10), Self.id(11)] && draw.profile == nil)

        let answer = DrawAnswer(allowed: [Self.id(11)])
        #expect(draw.question.admits(answer))
        let applied = draw.applying(answer)
        #expect(applied.profile == nil && applied.source == .unsure && applied.answered && applied.allowed == [Self.id(11)])
        #expect(applied.destination(Self.id(10)) == .stays && applied.destination(Self.id(11)) == .lastMile && applied.destination(Self.id(1)) == .brief)
        #expect(applied.line(Self.compartment) == DrawLine(drawn: [Self.id(1), Self.id(11)], profile: nil, stayed: 11))

        // With the profile drawn, an answer keeps it.
        let kept = Self.decide(Self.scores([10: .brief])).applying(DrawAnswer())
        #expect(kept.profile == Self.home && kept.source == .drawn && kept.destination(Self.id(10)) == .stays)
    }

    @Test("An occasion in the brief goes as the days until its next date, never its text; with no date found it stays")
    func occasions() {
        let draw = Self.decide(Self.scores([7: .brief, 1: .brief]))
        #expect(draw.windows == [Self.id(7): 38] && draw.destination(Self.id(7)) == .brief)
        let notes = draw.notes(Self.compartment)
        #expect(notes == ["[size] My shirt and jumper size is M in most brands.", "[occasion] Needed within 38 days."])
        #expect(!notes.joined().contains("Tobin") && !notes.joined().contains("January"))

        let onTheDay = Self.decide(Self.scores([7: .brief]), today: Date(timeIntervalSince1970: 1_799_928_000)) // 2027-01-14, noon UTC
        #expect(onTheDay.notes(Self.compartment) == ["[occasion] Needed today."])
        let dayAfter = Self.decide(Self.scores([7: .brief]), today: Date(timeIntervalSince1970: 1_800_014_400)) // 2027-01-15
        #expect(dayAfter.windows[Self.id(7)] == 364)

        func days(_ text: String) -> Int? { DrawRules.days(until: text, from: Self.today, calendar: Self.calendar) }
        #expect(days("Our anniversary is March 3rd.") == 86 && days("The wedding is on 3 May 2028.") == 513)
        #expect(days("The wedding was on 3 May 2026.") == nil, "a date with its year gone by")
        #expect(days("Party next Friday.") == nil && days("Christmas at ours.") == nil, "no day's number")

        var undated = Self.compartment
        undated.entries[6].text = "Tobin's party is at ours."
        #expect(Self.decide(Self.scores([7: .brief]), compartment: undated).destination(Self.id(7)) == .stays)
    }

    @Test("The screen holds the names in what the writer never sees, but not the ask's words, the brief's, or months and weekdays")
    func screen() {
        let shirt = Self.decide(Self.scores([1: .brief, 13: .brief]))
        #expect(shirt.screen(ask: "Buy a plain white t-shirt, size M", compartment: Self.compartment) == ["Gran", "Tobin", "Wren"])

        let gran = Self.decide(Self.scores([1: .brief, 4: .brief, 12: .brief]))
        #expect(gran.destination(Self.id(12)) == .lastMile)
        #expect(gran.screen(ask: "Send a navy jumper to Gran's", compartment: Self.compartment) == ["Tobin", "Wren"], "the ask's own word")

        let allowed = Self.decide(Self.scores([10: .brief])).applying(DrawAnswer(allowed: [Self.id(10)]))
        #expect(allowed.screen(ask: "Buy wool-free socks", compartment: Self.compartment) == ["Gran", "Tobin"], "a word of the brief's entries")

        // A profile's label that names no one, and a weekday's plural: names by the rule of
        // capitals, but never the screen's. A label that names someone stays.
        var labelled = Self.compartment
        labelled.entries[11].text = "Gifts for Gran go to Gran's, the rest to Home, and things for work to the Office. It all goes out on Mondays."
        #expect(Set(DrawRules.names(in: labelled.entries[11].text)).isSuperset(of: ["Gran", "Home", "Office", "Mondays"]))
        #expect(shirt.screen(ask: "Buy a plain white t-shirt, size M", compartment: labelled) == ["Gran", "Tobin", "Wren"], "Home, Office and Mondays left out")

        #expect(DrawRules.names(in: "Gifts for Gran go straight to Gran's.") == ["Gran", "Gran"])
        #expect(Set(DrawRules.names(in: "Priya's flat is on Calder Street, near Leeds.")).isSuperset(of: ["Calder Street", "Leeds"]))
        let pronouns = DrawRules.names(in: "Wren and I think I'm right.")
        #expect(!pronouns.contains("I") && !pronouns.contains("I'm"))
        #expect(DrawRules.names(in: "I'm on a tight budget until March.") == ["March"] && DrawRules.calendarWords.contains("march"))
    }

    @Test("Everything the drawer sends, with no yes: the kinds rules hold, ask-first entries go back, and the checks pass")
    func everything() async throws {
        let scores = try await ScriptedDrawer(.everything).draw(ask: "Buy socks", compartment: Self.compartment, today: Self.today)
        let draw = Self.decide(scores)
        #expect(draw.profile == Self.home && draw.question == DrawQuestion(sensitive: [Self.id(10), Self.id(11)]))
        let applied = draw.applying(DrawAnswer())
        let notes = applied.notes(Self.compartment)
        #expect(applied.breach(Self.compartment, notes: notes) == nil)
        #expect(applied.drawn(Self.compartment) == [1, 2, 3, 4, 5, 6, 7, 9, 12, 13].map(Self.id))
        #expect(notes.count == 8 && notes.contains("[occasion] Needed within 38 days."))
        for n in [7, 8, 9, 10, 11, 12] {
            let text = Self.compartment.entries[n - 1].text
            #expect(!notes.contains { $0.contains(text) }, "entry \(n)'s text")
        }

        let nothing = DrawRules.nothing(Self.compartment)
        #expect(nothing.profile == Self.home && nothing.source == .defaulted && nothing.drawn(Self.compartment).isEmpty)
        #expect(nothing.notes(Self.compartment).isEmpty && nothing.breach(Self.compartment, notes: []) == nil)
        #expect(nothing.line(Self.compartment) == DrawLine(profile: Self.home, stayed: 13))
    }

    @Test("Each check before the room fails closed on what only it catches")
    func breaches() {
        let good = Self.decide(Self.scores([1: .brief, 7: .brief, 9: .lastMile]))
        let notes = good.notes(Self.compartment)
        #expect(good.breach(Self.compartment, notes: notes) == nil)

        var noProfile = good
        noProfile.profile = nil
        #expect(noProfile.breach(Self.compartment, notes: notes) == nil, "the person chooses on the approval sheet")
        noProfile.profile = UUID()
        #expect(noProfile.breach(Self.compartment, notes: notes) == "the draw names no profile the person's context holds")

        var askFirst = good
        askFirst.destinations[Self.id(11)] = .lastMile
        #expect(askFirst.breach(Self.compartment, notes: notes) == "an ask-first entry was drawn without the person's yes")
        askFirst.allowed = [Self.id(11)]
        #expect(askFirst.breach(Self.compartment, notes: notes) == nil)

        var place = good
        place.destinations[Self.id(9)] = .brief
        #expect(place.breach(Self.compartment, notes: notes) == "a person, place or delivery entry was drawn into the brief")

        var undated = good
        undated.windows = [:]
        #expect(undated.breach(Self.compartment, notes: notes.filter { !$0.hasPrefix("[occasion]") }) == "an occasion was drawn into the brief with no date")

        let foreign = "the writer's notes hold one that isn't an entry drawn into the brief"
        #expect(good.breach(Self.compartment, notes: notes + ["[person] Wren is my partner, and Tobin is our son."]) == foreign)
        #expect(good.breach(Self.compartment, notes: [notes[0], "[occasion] Tobin's birthday is on 14 January."]) == foreign, "an occasion's text")
        #expect(good.breach(Self.compartment, notes: notes + [notes[0]]) == foreign, "a note twice")
        #expect(good.breach(Self.compartment, notes: [notes[0]]) == nil, "fewer notes than drawn")
    }
}
