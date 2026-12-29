import Foundation
@testable import Mask
import Synchronization
import Testing

/// A note of the person's against the cases Claude wrote, whom a thing would be wrong for.
struct MatchingTests {
    /// Says which case of a note is so by a word of each, and keeps what it was asked.
    private final class Matching: Picking {
        struct Silent: Error {}
        let fits: [String: [String]], elses: [String], near: [String], taken: [String], isSilent: Bool
        let asked = Mutex<[String]>([])
        init(_ fits: [String: [String]] = [:], elses: [String] = [], near: [String] = [], taken: [String] = [], isSilent: Bool = false) { (self.fits, self.elses, self.near, self.taken, self.isSilent) = (fits, elses, near, taken, isSilent) }
        func picks(_ question: Question, from things: [String]) async throws -> Set<Int> {
            if question.kind == .isTaken { asked.withLock { $0 += things.map { "\($0) | \(question.each)" } }; if isSilent { throw Silent() } }
            guard let yes = [.isElses: elses, .reaches: near, .isTaken: taken][question.kind] else { return question.kind == .isNeeded ? Set(things.indices) : [] }
            return Set(things.indices.filter { at in yes.contains { things[at].contains($0) } })
        }
        func cases(_ question: Question, in notes: [Note]) async throws -> [Case] {
            asked.withLock { $0 += notes.map { "\($0.words) | \($0.cases.joined(separator: "; "))" } }
            guard !isSilent else { throw Silent() }
            return notes.map { note in
                let its = note.cases.indices.filter { at in fits.contains { note.words.contains($0.key) && $0.value.contains { note.cases[at].contains($0) } } }
                return its.count > 1 ? .unsure : its.first.map { .one($0) } ?? .none
            }
        }
    }
    private let today = Date(timeIntervalSince1970: 1_798_000_000) // 22 December 2026
    private func key(_ ask: String, _ notes: [String], _ picker: Matching?) -> Key { Key(Errand(ask: ask, notes: notes, site: "Quillfeather Spa", today: today), picker: picker) }

    @Test func eachNoteHasItsCase() async throws {
        let quick = Matching(["pacemaker": ["pacemaker"], "flat": ["lie flat", "back"]], elses: ["grandmother", "Ida"], near: ["Ida"]), notes = ["I've had a pacemaker since May", "My grandmother has a pacemaker", "Ida has a pacemaker", "We're out of oat milk", "I can't lie flat"]
        let cases = ["people with a pacemaker", "people who can't lie flat", "people with a bad back"]
        #expect(await key("Book me something for my back", notes, quick).matched(notes, among: cases, for: "Magnet therapy") == [.wrong(cases[0]), .none, .wrong(cases[0]), .none, .unsure])
        // Whose a note is was settled before: one about somebody it can't reach isn't held against anything.
        #expect(!quick.asked.withLock { $0 }.contains { $0.contains("grandmother") })
    }

    @Test func whereNobodyCanSayThePersonIsAsked() async throws {
        let notes = ["I've had a pacemaker since May"]
        #expect(await key("Book me a massage", notes, nil).matched(notes, among: ["people with a pacemaker"], for: "Magnet therapy") == [.unsure])
        #expect(await key("Book me a massage", notes, Matching(isSilent: true)).matched(notes, among: ["people with a pacemaker"], for: "Magnet therapy") == [.unsure])
    }

    /// What's wrong for nobody nobody is asked about, not even where no model answers.
    @Test func whatIsWrongForNobodyIsTaken() async throws {
        let quick = Matching(), notes = ["I've had a pacemaker since May", "We're out of oat milk"]
        #expect(await key("Book me a massage", notes, quick).matched(notes, among: [], for: "Hot stones") == [.none, .none] && quick.asked.withLock { $0 }.isEmpty)
        #expect(await key("Book me a massage", notes, Matching(isSilent: true)).matched(notes, among: [], for: "Hot stones") == [.none, .none])
    }

    /// A model that only says yes or no of each case: of two that are so the first will do.
    @Test func aModelWithoutChoicesIsAskedEachCase() async throws {
        struct Plain: Picking { func picks(_ question: Question, from things: [String]) async throws -> Set<Int> { question.kind == .isSo ? Set(things.indices.filter { things[$0].contains(question.context.contains("flat") ? "people" : "pacemaker") }) : [] } }
        let key = Key(Errand(ask: "Book me a massage", site: "Quillfeather Spa", today: today), picker: Plain()), cases = ["people with a pacemaker", "people with a bad back"]
        #expect(await key.matched(["I've had a pacemaker since May", "I can't lie flat"], among: cases, for: "Magnet therapy") == [.wrong(cases[0]), .wrong(cases[0])])
    }

    /// What Claude was told as it stands it has thought of; what stayed home it hasn't.
    @Test func whatClaudeKnowsIsntHeldAgainstIt() async throws {
        let quick = Matching(["allergic": ["nuts"]]), ask = "Book me a table, I'm allergic to nuts"
        let key = key(ask, [], quick)
        _ = try await key.told()
        #expect(key.state.withLock { $0.said } == [ask])
        #expect(await key.matched([ask], among: ["people allergic to nuts"], for: "Walnut cake") == [.none])
        // A note is held against it whatever Claude was told: that it knows doesn't say it has minded.
        let told = self.key("Book me a table", ["I'm allergic to nuts"], quick)
        told.state.withLock { $0.said.append("I'm allergic to nuts") }
        #expect(await told.matched(["I'm allergic to nuts"], among: ["people allergic to nuts"], for: "Walnut cake") == [.wrong("people allergic to nuts")])
        #expect(await self.key("Book me a table", [], quick).matched(["I'm allergic to nuts"], among: ["people allergic to nuts"], for: "Walnut cake") == [.wrong("people allergic to nuts")])
    }

    /// Whether the days meet is for code to say, and whether they're away then for the model: asked by itself, and only where they do.
    @Test func daysAreComparedByCode() async throws {
        let quick = Matching(["baby": ["pregnant"]], taken: ["Leeds", "Fridays"]), notes = ["I'm in Leeds from 18 to 20 January", "I work on Fridays", "The rent is due on 19 January", "The baby's due on 19 January"]
        let key = key("Book me a massage", notes, quick), cases = ["pregnant women"]
        #expect(await key.matched(notes, among: cases, for: "Tuesday 19 January, 10:00") == [.wrong("can't come on 19 January"), .none, .none, .wrong(cases[0])])
        #expect(quick.asked.withLock { $0 }.count { $0.contains("on 19 January?") } == 3 && !quick.asked.withLock { $0 }.contains { $0.hasPrefix("I work on Fridays") && $0.hasSuffix("?") })
        #expect(await key.matched(notes, among: cases, for: "22 January, 10:00") == [.none, .wrong("can't come on Friday"), .none, .wrong(cases[0])])
        // What Claude thought of is said before the day.
        #expect(await self.key("Book me a massage", ["The baby's due, and I'm in Leeds on 19 January"], quick).matched(["The baby's due, and I'm in Leeds on 19 January"], among: cases, for: "19 January, 10:00") == [.wrong(cases[0])])
        #expect(await key.matched(notes, among: [], for: "21 January, 10:00") == [.none, .none, .none, .none])
        #expect(await self.key("Book me a massage", notes, Matching(isSilent: true)).matched(notes, among: [], for: "20 January, 10:00") == [.unsure, .none, .none, .none])
    }

    @Test(arguments: [
        ("I'm in Leeds from 18 to 20 January", "Tuesday 19 January, 10:00", "19 January"), ("I'm in Leeds from 18 to 20 January", "21 January", nil), ("I'm on call on 23 March", "Cottage, 22 to 24 March, two nights", "23 March"),
        ("I'm in hospital from 4 to 9 February", "Saturday 6 February, 14:00", "6 February"), ("Away January 18-20", "2027-01-20", "20 January"), ("I'm away from 28 January to 3 February", "2 February", "2 February"),
        ("I'm away until 9 January", "4 January", "4 January"), ("I'm away until 9 January", "10 January", nil), ("From 6 March I'm having my chemo", "10 March", "10 March"), ("I had it done on 19 January 2024", "19 January", nil),
        ("I work Mondays to Fridays", "Thursday 21 January", "Thursday"), ("I work Mondays to Fridays", "Saturday 23 January", nil), ("Never on weekends, please", "23 January", "Saturday"), ("I work on Fridays", "Friday evening class", "Friday"),
        ("The bins", "19 January", nil), ("I'm in Leeds from 18 to 20 January", "A cake", nil), ("Dentist on 28 December", "28 December, 9:00", "28 December"),
    ] as [(String, String, String?)]) func daysThatMeet(_ note: String, _ thing: String, _ day: String?) {
        #expect(Days.met(note, thing, today: today) == day)
    }

    /// Home does the sums, and writes them where they're needed; whose they are and of what is for the model. What's found is the case as Claude wrote it.
    @Test func amountsAreReckonedByCode() async throws {
        let quick = Matching(["108 kg": ["(95 kg)"], "$200": ["$240"]]), key = key("Book me on the course", [], quick), cases = ["people heavier than 210 lb", "people afraid of heights"]
        #expect(await key.matched(["I weigh 17 stone", "I weigh 81 kg"], among: cases, for: "Climbing course") == [.wrong(cases[0]), .none])
        #expect(quick.asked.withLock { $0 } == ["I weigh 17 stone (108 kg) | people heavier than 210 lb (95 kg); \(cases[1])", "I weigh 81 kg | people heavier than 210 lb (95 kg); \(cases[1])"])
        // What stands on the thing too.
        struct Reads: Picking {
            func picks(_ question: Question, from things: [String]) async throws -> Set<Int> { [] }
            func cases(_ question: Question, in notes: [Note]) async throws -> [Case] { notes.map { _ in question.context.contains("up to 16 stone (102 kg)") ? .one(0) : .none } }
        }
        #expect(await Key(Errand(ask: "Book it", site: "", today: today), picker: Reads()).matched(["I weigh 108 kg"], among: cases, for: "Wall, up to 16 stone") == [.wrong(cases[0])])
        // What the thing itself says, where Claude thought of none.
        #expect(await key.matched(["I can't spend more than $200"], among: cases, for: "Coat, $240") == [.wrong("no more than $200, and this is $240")])
        #expect(await key.matched(["I can't spend more than $200"], among: cases, for: "Coat, $182") == [.none])
    }

    @Test(arguments: [
        ("I make $2,600 a month.", "I make $2,600 a month ($31,200 a year)."), ("$540 a week, and no more", "$540 a week ($28,080 a year), and no more"), ("I'm 6 foot 3, she's 1.72 m", "I'm 6 foot 3 (191 cm), she's 1.72 m (172 cm)"),
        ("I was born in 1957.", "I was born in 1957 (68 or 69 years old)."), ("I weigh 81 kg and I'm 41.", "I weigh 81 kg and I'm 41."), ("Coat, $240, 95 cm", "Coat, $240, 95 cm"), ("up to 15 stone 4", "up to 15 stone 4 (97 kg)"),
        ("born in 1990, 12 stone, $700/week", "born in 1990 (35 or 36 years old), 12 stone (76 kg), $700/week ($36,400 a year)"), ("Room 5, 10:30", "Room 5, 10:30"),
    ]) func otherUnitsAreSpelledOut(_ text: String, _ spelled: String) { #expect(Amount.spelled(text, today: today) == spelled) }

    @Test(arguments: [
        ("I weigh 112 kilos.", "more than 100 kg", true), ("I weigh 81 kg these days.", "up to 100 kg", true), ("I weigh 15 stone 2", "up to 100 kg", true), ("I'm 1.93 m tall.", "taller than 185 cm", true), ("I'm 6 foot 5.", "taller than 185 cm", true),
        ("I'm 6'5", "taller than 185 cm", nil), ("I'm 1.72 m tall.", "anybody taller than 185 cm", false), ("She's 104 cm.", "children under 120 cm", true), ("The kids are 131 and 140 cm.", "120 cm and taller", true),
        ("I'm 64 and still cycling.", "people over 60", true), ("I'm 58.", "aged 60 or over", false), ("I'm 60.", "over 60", false), ("I'm 60.", "60 or over", true), ("I turned 17 in June.", "people under 18", true), ("I'm 16.", "under 16", false),
        ("I was born in 1949.", "over 60", true), ("I was born in 1949.", "16 to 60", false), ("My son is 9.", "ages 8 to 12", true), ("She's 14 years old", "a child of 12 or under", false), ("I'll be 63 in May", "younger than 65", true),
        ("We live on $22,500 a year", "households under $30,000 a year", true), ("I bring home $3,400 a month", "$30,000 a year or more", true), ("We make about $41,000 between us.", "earn $30,000 a year or more", true), ("I earn $22k", "income under $30,000", true),
        ("My budget is $50", "$20 a month or more", nil), ("I can't spend more than £200", "£182 or less", nil), ("I can't spend more than £200", "£240 or more", false), ("I've £150 left", "$100 or more", nil),
        ("I take a size 43", "size 42", false), ("I'm a size 42", "size 42", true), ("Our house number is 43.", "size 42", nil), ("I weigh 81 kg", "under 18", nil), ("Call me at 10:30 on 0161 496 0000", "over 60", nil), ("There are 5 of us", "under 18", nil),
        ("I paid £40", "£40", nil), ("Table 12 is ours", "under 16", nil), ("Nobody under 18", "under 21", true), ("at least 3 kg", "up to 5 kg", nil), ("not over 5 kg", "up to 5 kg", true),
    ] as [(String, String, Bool?)]) func amountsThatMeet(_ note: String, _ theirs: String, _ isSo: Bool?) throws {
        let mine = Amount.found(in: note, today: today), its = Amount.found(in: theirs, today: today)
        #expect(mine.first.flatMap { mine in its.first.flatMap { mine.isIn($0) } } == isSo, "\(mine) \(its)")
    }
}
