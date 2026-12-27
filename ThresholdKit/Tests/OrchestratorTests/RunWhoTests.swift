import Bench
import Facts
import Fields
import Foundation
import Household
import Link
@testable import Local
import MockKit
@testable import Orchestrator
import Testing

/// Milestone 9, B2 (the planner, 2026-12-22 and 23): an ask that says who it's with only by what
/// they are to the person, on a site that lists several, is asked of the person before the run.
/// A made-up site of three tutors, each with lessons of their own.
@MainActor @Suite("Who it's with, asked before the run")
struct RunWhoTests {
    typealias Phone = RunHomeNotesTests.Phone

    nonisolated static let ask = "Book me an hour with my tutor"
    nonisolated static func tutor(_ name: String, _ lessons: String...) -> KitItem {
        KitItem(id: name.lowercased(), name: name, summary: "", option: KitOption(label: "Lesson", values: lessons))
    }
    nonisolated static let spec = KitSpec(host: "lessons.test", name: "Lessons", tagline: "Tutors by the hour", description: "",
                                          items: [tutor("Ana Pell", "Reading", "Writing"), tutor("Bo Quist", "Sums", "Shapes"), tutor("Cy Marsh", "Reading", "Sums")], pages: [.items],
                                          commitment: [KitFactSpec("Tutor", from: "item.name", origin: .site, as: .party), KitFactSpec(nil, from: "line.option", origin: .chosen, group: .line)],
                                          fields: [])
    nonisolated static let role = WrittenFact(label: "Tutor", relation: .equal, type: .party, value: "my tutor", source: "ask")

    static func note(_ words: String) -> HomeNotes.Note { HomeNotes.Note(id: UUID(), words: words) }

    @MainActor struct Made {
        var brief: RunBrief
        var reader: RunHomeNotesTests.Reading
        var pairer: CountedPairer
        var facts: [DecidedFact] { brief.decided.filter { $0.source != .act } }
        func fact(_ label: String) -> DecidedFact? { facts.first { $0.label == label } }
    }

    /// A brief of an ask that says who it's with by a role, with `phone` (nil: none).
    static func made(_ phone: Phone?, _ written: [WrittenFact] = [role], notes: [HomeNotes.Note] = [], sent: [HomeNotes.Note] = [], spec: KitSpec = spec, ask: String = ask, names: [String] = []) async throws -> Made {
        let reader = RunHomeNotesTests.Reading(), pairer = CountedPairer(ScriptedPairer())
        reader.site = spec
        let layer = FactsLayer(decided: ScriptedDecidedWriter(fixtures: [ask: DecidedTask(action: "book", facts: written)]), chooser: reader, needs: ScriptedFactNeeds(), pairer: pairer)
        let local = LocalLayer(mode: .scripted, briefs: ScriptedBriefWriter(), judge: ScriptedJudge(), wire: nil, fixes: .chosen, facts: layer)
        let home = RunHomeNotesTests.home(HomeNotes(plain: notes), spec: spec)
        let brief = try await RunBrief.fromFacts(local, layer, task: ask, notes: sent.map(\.words), entries: sent.map(\.id), names: names, register: .general(asked: [], commits: true),
                                                 site: "Lessons: Tutors by the hour", choices: spec.choices, home: home, who: WhoQuestion(spec: spec, notes: notes + sent, chooser: phone),
                                                 template: spec.holds, today: RunHomeNotesTests.today)
        return Made(brief: brief, reader: reader, pairer: pairer)
    }

    @Test("The site's own names are the rows, under the record's own label; the one tapped takes the place of \"my tutor\", and the brief always carries it as the person's")
    func askedAndCarried() async throws {
        let phone = Phone(["Tutor": "Bo Quist"]), made = try await Self.made(phone)
        #expect(phone.asked.map(\.question) == ["Tutor"] && phone.asked.map(\.rows) == [["Ana Pell", "Bo Quist", "Cy Marsh"]] && phone.asked.allSatisfy { $0.marks.isEmpty })
        #expect(made.facts.filter { $0.label == "Tutor" } == [DecidedFact("Tutor", .equal, [.party("Bo Quist")], source: .person)])
        let place = try #require(made.brief.decided.firstIndex { $0.source == .person })
        #expect(made.brief.needed.contains(place))
        #expect(made.brief.brief.text.contains("Tutor: Bo Quist") && !made.brief.brief.text.contains("my tutor") && made.brief.refusal == nil)
        #expect(made.brief.who == WhoAsked(label: "Tutor", listed: 3, how: .person, requests: 1))
        #expect(made.brief.whoSaid?.contains("the person tapped one on the phone, with none marked") == true && made.brief.whoSaid?.contains("Quist") == false)
    }

    @Test("Only the lessons of whoever they tapped are read and open")
    func whatFollows() async throws {
        let first = try await Self.made(Phone(["Tutor": "Bo Quist"]))
        #expect(!first.reader.requests.isEmpty && first.reader.requests.allSatisfy { $0.options == ["Sums", "Shapes"] })
        #expect(first.brief.made?.homeChoices.map(\.options) == [["Sums", "Shapes"]])
        // With nobody asked, every tutor's are.
        let none = try await Self.made(nil)
        #expect(none.reader.requests.first?.options == ["Reading", "Writing", "Sums", "Shapes"])
    }

    @Test("Under the sieve a lesson only another tutor gives is the site's word all the same: its pages say it, so it's row 18's and no screen's")
    func anotherOnesOption() async throws {
        let lesson = WrittenFact(label: "Lesson", relation: .equal, type: .text, value: "reading", source: "ask")
        var made = try await Self.made(Phone(["Tutor": "Bo Quist"]), [Self.role, lesson], ask: "Book me an hour of reading with my tutor").brief
        #expect(made.decided.contains { $0.label == "Lesson" && $0.values.first?.words == "reading" } && made.made?.toldChoices.flatMap(\.options) == ["Sums", "Shapes"], "\(made.decided)")
        #expect(!made.siteWords.contains("reading"))
        made.told = Told(line: "Task: book.", site: nil, closing: "Go on.")
        #expect(made.siteWords == ["reading"], "\(made.siteWords)")
        let screen = RunScreen(brief: made, startURL: nil)
        #expect(!screen.leftOut.contains("reading") && screen.onPages == ["reading"], "\(screen.leftOut), \(screen.onPages)")
    }

    @Test("A note that points to a name marks its row and goes nowhere; tapped or not, the answer is the person's")
    func marked() async throws {
        let person = Self.note("[person] Bo Quist, on Tuesdays, is patient with me."), other = Self.note("[note] The library shuts at six.")
        for (tap, took) in [("Bo Quist", true), ("Cy Marsh", false)] {
            let phone = Phone(["Tutor": tap]), made = try await Self.made(phone, notes: [other, person])
            #expect(phone.asked.first?.marks == [LinkWire.ChoiceAsk.NoteMark(option: OpenChoice.id(1), note: person.id)])
            #expect(made.fact("Tutor")?.source == .person && made.fact("Tutor")?.values == [.held(.party(tap))])
            #expect(made.brief.who == WhoAsked(label: "Tutor", listed: 3, how: .person, marked: person.id, tookTheMark: took, requests: 2))
            #expect(!made.brief.brief.text.contains("Tuesdays") && !made.brief.brief.text.contains("patient"))
            #expect(made.brief.usedFromHome == (took ? [person.id] : []))
            // One read of the names against the notes.
            #expect(made.reader.requests.count { $0.question == "Tutor" } == 1)
        }
    }

    @Test("Every request the question takes is declared, so the wire's log matches the brief's count: a read only with notes, and a pairing only with a party its answer may replace")
    func declared() async throws {
        let note = Self.note("[person] Bo Quist, on Tuesdays, is patient with me.")
        for (notes, written, tap, expected) in [([note], [Self.role], "Bo Quist", 2), ([], [Self.role], "Bo Quist", 1), ([note], [], "Bo Quist", 1), ([], [], "Bo Quist", 0), ([note], [Self.role], nil, 0)] as [([HomeNotes.Note], [WrittenFact], String?, Int)] {
            let made = try await Self.made(tap.map { Phone(["Tutor": $0]) }, written, notes: notes)
            #expect(made.brief.who?.requests == expected)
            // The writer's one, the needs judge's, the reading of the brief, and every call the chooser and the pairer had.
            #expect(made.brief.requests == 1 + made.brief.needsRequests + made.brief.lineRequests + made.reader.requests.count + made.pairer.requests, "\(notes.count), \(written.count)")
        }
    }

    @Test("The name they tapped goes in the brief though a note at home about that person holds it; every other name in the note is still looked for")
    func aNameFromANote() async throws {
        let names = ["Bo", "Quist", "Ros"], note = Self.note("[person] Bo Quist is my tutor, a friend of Ros.")
        let made = try await Self.made(Phone(["Tutor": "Bo Quist"]), notes: [note], names: names)
        #expect(made.brief.refusal == nil && made.brief.names == ["Ros"] && made.brief.brief.text.contains("Tutor: Bo Quist"))
        let other = try await Self.made(Phone(["Tutor": "Ana Pell"]), notes: [note], names: names)
        #expect(other.brief.refusal == nil && other.brief.names == names)
    }

    @Test("Nobody is asked where the ask's own words or a note, whole, give one of the names; notes that give two leave it to the person")
    func alreadySaid() async throws {
        let one = Self.note("[preference] My tutor is Ana Pell."), two = Self.note("[note] Cy Marsh is my tutor.")
        func named(_ name: String, _ source: String) -> WrittenFact { WrittenFact(label: "Tutor", relation: .equal, type: .party, value: name, source: source) }
        let phone = Phone(["Tutor": "Bo Quist"])
        let said = try await Self.made(phone, [named("Ana Pell", "ask")], ask: "Book me an hour with my tutor, Ana Pell")
        #expect(phone.asked.isEmpty && said.brief.who?.how == .said && said.fact("Tutor")?.source == .ask)
        let noted = try await Self.made(phone, [Self.role, named("Ana Pell", "note 1")], sent: [one])
        #expect(phone.asked.isEmpty && noted.brief.who?.how == .noted && noted.facts.contains { $0.source == .entry(one.id) })
        let both = try await Self.made(phone, [Self.role, named("Ana Pell", "note 1"), named("Cy Marsh", "note 2")], sent: [one, two])
        #expect(phone.asked.count == 1 && both.brief.who?.how == .person)
        #expect(both.facts.filter { $0.label == "Tutor" }.map(\.source) == [.person], "their answer takes both notes' place")
    }

    @Test("Another person the ask names stays, and so does what it says of anything else")
    func othersStay() async throws {
        let written = [Self.role, WrittenFact(label: "Student", relation: .equal, type: .party, value: "Mia", source: "ask"), WrittenFact(label: "Length", relation: .equal, type: .text, value: "an hour", source: "ask")]
        let made = try await Self.made(Phone(["Tutor": "Bo Quist"]), written, ask: "Book Mia an hour with my tutor")
        #expect(Set(made.facts.map(\.label)) == ["Tutor", "Student", "Length"] && made.fact("Tutor")?.source == .person && made.fact("Student")?.source == .ask)
        // Alone, with no fact for the tutor: she isn't taken for the role.
        let alone = try await Self.made(Phone(["Tutor": "Bo Quist"]), [written[1]], ask: "Book Mia an hour with my tutor")
        #expect(Set(alone.facts.map(\.label)) == ["Tutor", "Student"])
        // A note's tutor whom the site doesn't list gives way; a note's other person stays.
        let elsewhere = Self.note("[preference] Dee Wolfe is my tutor at home."), child = Self.note("[note] Lessons are for Mia.")
        let noted = try await Self.made(Phone(["Tutor": "Bo Quist"]), [Self.role, WrittenFact(label: "Tutor", relation: .equal, type: .party, value: "Dee Wolfe", source: "note 1"),
                                                                    WrittenFact(label: "Student", relation: .equal, type: .party, value: "Mia", source: "note 2")], sent: [elsewhere, child])
        #expect(noted.facts.map(\.label).sorted() == ["Student", "Tutor"] && noted.fact("Tutor")?.source == .person && noted.fact("Student")?.source == .entry(child.id))
        // Ruling one of them out gives way too, whoever they tapped.
        let out = WrittenFact(label: "Tutor", relation: .noneOf, type: .party, value: "Bo Quist", source: "ask")
        let ruled = try await Self.made(Phone(["Tutor": "Bo Quist"]), [Self.role, out], ask: "Book me an hour with my tutor, not Bo Quist")
        #expect(ruled.facts.map(\.source) == [.person])
    }

    @Test("The person's stop ends the run; with no phone, names it can't show, or a fact already lost, nobody is asked and nothing is changed")
    func notAsked() async throws {
        await #expect(throws: NoAnswer.self) { _ = try await Self.made(Phone([:])) }
        let none = try await Self.made(nil)
        #expect(none.brief.who?.how == .unasked && none.fact("Tutor")?.source == .ask)
        var many = Self.spec
        many.items = (0...LinkWire.ChoiceAsk.most).map { Self.tutor("Tutor number \($0)", "Reading", "Sums") }
        var twice = Self.spec
        twice.items[2].name = twice.items[0].name
        for spec in [many, twice] {
            let phone = Phone(["Tutor": "Bo Quist"]), made = try await Self.made(phone, notes: [Self.note("[note] Bo Quist.")], spec: spec)
            #expect(phone.asked.isEmpty && made.brief.who?.how == .unasked && made.fact("Tutor")?.source == .ask)
            #expect(made.brief.who?.requests == 1, "the read was made all the same")
        }
        let phone = Phone(["Tutor": "Bo Quist"])
        let lost = try await Self.made(phone, [Self.role, WrittenFact(label: "Room", relation: .equal, type: .text, value: "the blue room", source: "ask")])
        #expect(phone.asked.isEmpty && !lost.brief.droppedFacts.isEmpty && lost.brief.who == nil)
        // A site that's one tutor's, or nobody's, has nothing to choose.
        var one = Self.spec, nobody = Self.spec
        one.items = [Self.spec.items[0]]
        nobody.commitment = [KitFactSpec("Lesson with", from: "line.name", origin: .chosen, group: .line)]
        #expect(one.who == nil && nobody.who == nil)
        #expect(try await Self.made(phone, spec: one).brief.who == nil && phone.asked.isEmpty)
    }

    @Test("Notes about people are read for the mark, sent or not; never one the person turned down in this task, nor an address")
    func theNotesRead() throws {
        let kinds: [(ContextEntry.Kind, Bool)] = [(.person, false), (.preference, false), (.health, true), (.place, false), (.delivery, false)]
        let entries = kinds.map { Compartment.Entry(id: UUID(), text: "A \($0.0.rawValue) note.", kind: $0.0, sensitive: $0.1, written: .distantPast, profile: nil) }
        #expect(DrawRules.readsAtHome(.person) == false, "a choice is never read against them")
        let compartment = Compartment(entries: entries, profiles: [], defaultProfile: UUID())
        for refused in [false, true] {
            let draw = Draw(destinations: [:], profile: nil, source: .defaulted, question: DrawQuestion(sensitive: refused ? [entries[2].id] : []))
            #expect(draw.naming(compartment).map(\.id) == (refused ? [entries[0], entries[1]] : Array(entries.prefix(3))).map(\.id))
        }
    }

    @Test("In a suite's run the person's stand-in has a row to tap for every name a development ask's right page holds")
    func theStandInsRows() throws {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        var names = 0
        for path in try FileManager.default.contentsOfDirectory(at: root.appending(path: "Eval/scenarios"), includingPropertiesForKeys: nil) where path.pathExtension == "json" {
            let file = try ScenarioFile.read(Data(contentsOf: path)), site = file.site
            for ask in file.asks {
                guard let who = site.who, let target = ask.expects.flatMap({ try? site.target($0, on: file.calendar) }) else { continue }
                names += 1
                #expect(ScriptedPhoneChooser.answers(target, on: site)[who.label].map(who.options.contains) == true, "\(path.lastPathComponent), \(who.label)")
            }
        }
        #expect(names > 60, "\(names)")
    }

    @Test("Every development site that lists whoever it's with can be asked about on the phone")
    func everySite() throws {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        var listed = 0
        for path in try FileManager.default.contentsOfDirectory(at: root.appending(path: "Eval/scenarios"), includingPropertiesForKeys: nil) where path.pathExtension == "json" {
            let site = try ScenarioFile.read(Data(contentsOf: path)).site
            guard let who = site.who else { continue }
            listed += 1
            #expect(OpenChoice(label: who.label, options: who.options).rows(host: site.host) != nil, "\(path.lastPathComponent)")
            #expect(who.values.allSatisfy { $0.type == .party } && site.routedParty == nil)
        }
        #expect(listed > 10, "\(listed)")
    }
}
