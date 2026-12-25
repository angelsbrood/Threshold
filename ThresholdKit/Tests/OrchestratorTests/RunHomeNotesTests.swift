import Bench
import Facts
import Fields
import Foundation
import Link
@testable import Local
import MockKit
@testable import Orchestrator
import Testing

/// Milestone 9, B2 (notes first; the planner, 2026-12-22): a choice the first read leaves open is
/// read in a run against the plain notes left at home, for the settled item's own options alone.
/// A made-up site of two walking tours, each with its own seats, and one question of its form's.
@MainActor @Suite("Notes left at home, read in a run")
struct RunHomeNotesTests {
    /// Picks the option a note's or the ask's words hold, naming the source; keeps its requests.
    final class Reading: OptionChooser, @unchecked Sendable {
        let pairer = CountedPairer(ScriptedPairer())
        /// What the reads and the pairings asked of the local models.
        var asked: Int { requests.count + pairer.requests }
        var requests: [OptionRequest] = []
        /// Whether it picks an item when it's asked which one the ask is for.
        var settles = true
        /// The site whose choices it knows from the question which item.
        var site = RunHomeNotesTests.spec
        var name: String { "reading" }
        func answer(to label: String, ask: String, others: [String], facts: [String]) async throws -> OptionChoice { OptionChoice(options: facts.map { _ in 0 }, none: 1) }
        func choose(_ request: OptionRequest) async throws -> SourcedChoice {
            requests.append(request)
            let count = 1 + request.notes.count + request.facts.count
            let isAChoice = site.choices.contains { $0.label == request.question }
            for (source, words) in ([request.ask] + request.notes).enumerated() where settles || isAChoice {
                // By its whole name, or by what comes before its comma: "this summer" is "Summer, 14 June to 3 July".
                guard let option = request.options.firstIndex(where: { words.localizedCaseInsensitiveContains($0.prefix { $0 != "," }) }) else { continue }
                return SourcedChoice(scores: OptionChoice(options: request.options.indices.map { $0 == option ? 0.9 : 0.02 }, none: 0.05),
                                     sources: (0..<count).map { $0 == source ? 0.9 : 0.01 }, unsourced: 0.02)
            }
            return SourcedChoice(scores: OptionChoice(options: request.options.map { _ in 0.02 }, none: 0.9), sources: Array(repeating: 0.01, count: count), unsourced: 0.9)
        }
    }

    nonisolated static let ask = "Book me on the ridge walk"
    nonisolated static let questions = [KitQuestion(id: "start", label: "Start from", style: .choice, choices: ["Keswick", "Grange"])]
    nonisolated static let spec = KitSpec(host: "walks.test", name: "Walks", tagline: "Guided walks", description: "",
                              items: [KitItem(id: "ridge", name: "Ridge walk", summary: "", option: KitOption(label: "Group", values: ["Slow", "Steady"])),
                                      KitItem(id: "shore", name: "Shore walk", summary: "", option: KitOption(label: "Boat", values: ["Open", "Covered"]))],
                              pages: [.items, .questions(questions)],
                              commitment: [KitFactSpec("Walk", from: "line.name", origin: .chosen, group: .line), KitFactSpec(nil, from: "line.option", origin: .chosen, group: .line),
                                           KitFactSpec(nil, from: "answers", origin: .entered)], fields: [])
    static let plain = [HomeNotes.Note(id: UUID(), words: "[preference] A slow pace, always."), HomeNotes.Note(id: UUID(), words: "[note] We set off from Keswick, near Ros.")]

    static func brief(_ facts: [WrittenFact], home: HomeRead?, needs: any FactNeeds = ScriptedFactNeeds(), names: [String] = [], settles: Bool = true, spec: KitSpec = spec, ask: String = ask, sent: [HomeNotes.Note] = [], routed: String? = nil) async throws -> (brief: RunBrief, chooser: Reading) {
        let chooser = Reading()
        (chooser.settles, chooser.site) = (settles, spec)
        let layer = FactsLayer(decided: ScriptedDecidedWriter(fixtures: [ask: DecidedTask(action: "book", facts: facts)]), chooser: chooser, needs: needs, pairer: chooser.pairer)
        let local = LocalLayer(mode: .scripted, briefs: ScriptedBriefWriter(), judge: ScriptedJudge(), wire: nil, fixes: .chosen, facts: layer)
        let made = try await RunBrief.fromFacts(local, layer, task: ask, notes: sent.map(\.words), entries: sent.map(\.id), names: names, register: .general(asked: [], commits: true),
                                                site: "Walks: Guided walks", choices: spec.choices, home: home, template: spec.holds, routed: routed, today: today)
        return (made, chooser)
    }

    static let today = Date(timeIntervalSince1970: 1_797_163_200)
    static func home(_ notes: HomeNotes, spec: KitSpec = spec) -> HomeRead { HomeRead(notes: notes, spec: spec, calendar: KitCalendar(today: today, timeZone: .gmt)) }

    /// A needs judge that leaves out the facts with these labels.
    struct Leaving: FactNeeds {
        var labels: Set<String>
        var name: String { "leaving" }
        func needs(_ facts: [DecidedFact], site: NeedsSite) async throws -> [Need] { facts.map { labels.contains($0.label) ? 0 : 1 } }
        func tells(_ facts: [DecidedFact], site: NeedsSite) async throws -> [Double] { facts.map { _ in 0 } }
        func reads(_ facts: [DecidedFact], left: [String], site: NeedsSite) async throws -> BriefRead { BriefRead(task: site.task.map { _ in 1 }, lines: facts.map { _ in LineRead() }) }
        func goesOut(_ question: String, beside: [String], ask: String, site: String?) async throws -> Double { 1 }
    }

    /// The phone's stand-in: taps the row holding each question's words, and keeps what it was shown.
    final class Phone: Chooser {
        var taps: [String: String]
        var asked: [(question: String, rows: [String], marks: [LinkWire.ChoiceAsk.NoteMark])] = []
        var dropped: Int { 0 }
        init(_ taps: [String: String]) { self.taps = taps }
        func choose(_ options: [ChoiceOption], task: String) async throws -> ChoiceOption.ID? { nil }
        func choose(_ options: [ChoiceOption], task: String, question: String) async throws -> ChoiceOption.ID? { nil }
        func choose(_ options: [ChoiceOption], task: String, question: String, marks: [LinkWire.ChoiceAsk.NoteMark]) async throws -> ChoiceOption.ID? {
            let rows = options.map { $0.facts.first?.value.words ?? "" }
            asked.append((question, rows, marks))
            return taps[question].flatMap { rows.firstIndex(of: $0) }.map { options[$0].id }
        }
    }

    /// A brief with its reads, then the question, with `phone` (nil: none).
    static func asked(_ facts: [WrittenFact], _ notes: HomeNotes, phone: Phone?, needs: any FactNeeds = ScriptedFactNeeds(), spec: KitSpec = spec, ask: String = ask, sent: [HomeNotes.Note] = [], routed: String? = nil) async throws -> (brief: RunBrief, chooser: Reading) {
        let home = home(notes, spec: spec)
        var (made, chooser) = try await brief(facts, home: home, needs: needs, spec: spec, ask: ask, sent: sent, routed: routed)
        let layer = FactsLayer(decided: ScriptedDecidedWriter(fixtures: [:]), chooser: chooser, needs: needs, pairer: chooser.pairer)
        try await made.askOpen(home, facts: layer, chooser: phone)
        return (made, chooser)
    }

    /// A form whose second page depends on the first's answer, with a question that may be left empty.
    nonisolated static let steps = KitSpec(host: "rota.test", name: "Rota", tagline: "Guides' shifts", description: "", items: [KitItem(id: "ridge", name: "Ridge walk", summary: "")],
                               pages: [.items, .questions([KitQuestion(id: "what", label: "What you're doing", style: .choice, choices: ["Swap", "Take over"])]),
                                       .questions([KitQuestion(id: "give", label: "You give", style: .choice, choices: ["Thursday", "Sunday"], when: KitWhen("what", is: ["Swap"])),
                                                   KitQuestion(id: "tell", label: "Manager told", style: .choice, choices: ["Yes", "Never"], optional: true, when: KitWhen("what", is: ["Swap"])),
                                                   KitQuestion(id: "bus", label: "Bus after", style: .choice, choices: ["Yes", "Never"], when: KitWhen("what", is: ["Take over"]))]),
                                       .questions([KitQuestion(id: "who", label: "Which manager", style: .choice, choices: ["Early", "Late"], when: KitWhen("tell", is: ["Yes"]))])],
                               commitment: [KitFactSpec("Walk", from: "line.name", origin: .chosen, group: .line), KitFactSpec(nil, from: "answers", origin: .entered)], fields: [])

    /// One item with sizes, and no question.
    nonisolated static let sizes = KitSpec(host: "boots.test", name: "Boots", tagline: "Walking boots", description: "",
                                          items: [KitItem(id: "fell", name: "Fell boot", summary: "", option: KitOption(label: "Size", values: ["41", "42"]))], pages: [.items],
                                          commitment: [KitFactSpec("Item", from: "line.name", origin: .chosen, group: .line), KitFactSpec(nil, from: "line.option", origin: .chosen, group: .line)], fields: [])

    @Test("The run's report says what each pick among the site's options follows from, by the site's label and the source's kind")
    func picksSayWhereTheyCameFrom() async throws {
        var made = try await Self.brief([], home: nil).brief
        func chosen(_ label: String, picked: Int?, note: Int? = nil, fact: String? = nil) -> SiteChoices.Chosen {
            SiteChoices.Chosen(label: label, note: note, picked: picked, scores: OptionChoice(options: [0.9, 0], none: 0.1), requests: 1, fact: fact)
        }
        made.chosen = [chosen("Group", picked: 1, note: 0), chosen("Start from", picked: 0), chosen("Boat", picked: 0, fact: "Weather"), chosen("Lunch", picked: nil)]
        #expect(made.picksSaid == "; of the site's 4 choices, the first read picked 3 among its own options (Group, from a note; Start from, from the ask; Boat, from a site fact)")
        made.chosen = []
        #expect(made.picksSaid.isEmpty)
    }

    @Test("The item is settled for this question alone: the ask's size against a note's, on a site with nothing else open")
    func theAskSaysOtherwiseAlone() async throws {
        let note = HomeNotes.Note(id: UUID(), words: "[size] 41 in boots."), size = WrittenFact(label: "Size", relation: .equal, type: .option, value: "41", source: "note 1")
        let phone = Phone(["Size": "42"])
        let made = try await Self.asked([size], HomeNotes(), phone: phone, spec: Self.sizes, ask: "Order me the fell boot in 42", sent: [note])
        #expect(phone.asked.map(\.question) == ["Size"] && phone.asked.first?.marks.map(\.option) == [OpenChoice.id(0)])
        #expect(made.brief.decided == [DecidedFact("Size", .equal, [.option("42")], source: .person)])
        #expect(made.brief.home?.requests == 1 && made.chooser.requests.count == 1, "the one read of the ask, and the record counts it")
    }

    @Test("A size the writer wrote as a number is decided once, as the site's own option, in a run with notes first or without")
    func writtenAsANumber() async throws {
        let ask = "Order me the fell boot in 42", size = WrittenFact(label: "Size", relation: .equal, type: .number, value: "42", source: "ask")
        for home in [nil, Self.home(HomeNotes(), spec: Self.sizes)] {
            let made = try await Self.brief([size], home: home, spec: Self.sizes, ask: ask)
            #expect(made.brief.decided.filter { $0.label == "Size" } == [DecidedFact("Size", .equal, [.option("42")], source: .ask)])
            #expect(made.chooser.requests.isEmpty && made.brief.refusal == nil)
        }
    }

    @Test("A question that follows an answer is asked only once that answer is given, and one that may be left empty isn't asked")
    func following() async throws {
        let swap = Phone(["What you're doing": "Swap", "You give": "Sunday"])
        let made = try await Self.asked([Self.walk], HomeNotes(), phone: swap, spec: Self.steps)
        #expect(swap.asked.map(\.question) == ["What you're doing", "You give"])
        let home = try #require(made.brief.home)
        #expect(home.open == ["What you're doing", "You give"] && home.answered == home.open && home.left == ["Manager told"])
        #expect(made.brief.homeSaid?.contains("1 (Manager told) the site lets be left empty") == true)
        #expect(made.brief.brief.text.contains("You give: Sunday") && !made.brief.brief.text.contains("Bus after"))

        let over = Phone(["What you're doing": "Take over", "Bus after": "Yes"])
        let taken = try await Self.asked([Self.walk], HomeNotes(), phone: over, spec: Self.steps)
        #expect(over.asked.map(\.question) == ["What you're doing", "Bus after"] && taken.brief.home?.left == [])
        // With nobody to ask, what would follow isn't open yet.
        #expect(try await Self.asked([Self.walk], HomeNotes(), phone: nil, spec: Self.steps).brief.home?.open == ["What you're doing"])
    }

    @Test("A question an answer brings on is read against the notes in its turn, once the person gives that answer, and one that may be left empty is asked where a plain note has something to say")
    func followingAnAnswer() async throws {
        let notes = [HomeNotes.Note(id: UUID(), words: "[preference] A swap, if I can."), HomeNotes.Note(id: UUID(), words: "[note] Any day but Thursday suits me."),
                     HomeNotes.Note(id: UUID(), words: "[note] Yes, the manager is in on Mondays.")]
        let phone = Phone(["What you're doing": "Swap", "You give": "Sunday", "Manager told": "Yes", "Which manager": "Late"])
        let made = try await Self.asked([Self.walk], HomeNotes(plain: notes), phone: phone, spec: Self.steps)
        #expect(phone.asked.map(\.question) == ["What you're doing", "You give", "Manager told", "Which manager"] && phone.asked.map { $0.marks.map(\.note) } == [[notes[0].id], [notes[1].id], [notes[2].id], []])
        #expect(made.chooser.requests.filter { $0.notes == notes.map(\.words) }.map(\.question) == phone.asked.map(\.question))
        #expect(made.brief.usedFromHome == [notes[0].id, notes[2].id], "the marked rows they tapped")

        let over = Phone(["What you're doing": "Take over", "Bus after": "Never"])
        let changed = try await Self.asked([Self.walk], HomeNotes(plain: notes), phone: over, spec: Self.steps)
        #expect(over.asked.map(\.question) == ["What you're doing", "Bus after"] && !changed.chooser.requests.contains { $0.question == "You give" && $0.notes == notes.map(\.words) })
        #expect(!changed.brief.brief.text.contains("Thursday") && changed.brief.usedFromHome == [])
    }

    @Test("One that may be left empty is asked where an ask-first note has an answer; a choice the ask's written words name is never asked")
    func whatIsOpen() async throws {
        let tell = HomeNotes.Note(id: UUID(), words: "[health] Yes, they should know."), phone = Phone(["What you're doing": "Swap", "You give": "Sunday", "Manager told": "Yes", "Which manager": "Late"])
        let made = try await Self.asked([Self.walk], HomeNotes(askFirst: [tell]), phone: phone, spec: Self.steps)
        #expect(phone.asked.map(\.question) == ["What you're doing", "You give", "Manager told", "Which manager"] && phone.asked[2].marks.map(\.note) == [tell.id])
        #expect(made.brief.home?.left == [] && made.brief.home?.tookTheMark == ["Manager told": tell.id])

        let named = Phone(["Start from": "Grange"])
        let written = try await Self.asked([Self.walk, WrittenFact(label: "Pace", relation: .equal, type: .text, value: "slow", source: "ask")], HomeNotes(), phone: named, ask: "Book me on the ridge walk, slow")
        #expect(named.asked.map(\.question) == ["Start from"] && written.brief.home?.open == ["Start from"])
    }

    @Test("Words two questions offer answer the one whose label the fact has")
    func sharedWords() {
        let home = Self.home(HomeNotes(), spec: Self.steps), choices = Self.steps.choices
        func asked(_ facts: (String, String)...) -> [String] { home.asked(choices, given: facts.map { DecidedFact($0.0, .equal, [.text($0.1)], source: .ask) }).map(\.label) }
        #expect(asked(("Doing", "swap")) == ["What you're doing", "You give", "Manager told"], "words one question alone offers, by any label")
        #expect(asked(("Doing", "Swap"), ("Bus after", "Yes")) == ["What you're doing", "You give", "Manager told"])
        #expect(asked(("Doing", "Swap"), ("Manager told", "Yes")) == ["What you're doing", "You give", "Manager told", "Which manager"])
        #expect(asked(("Manager told", "Yes")) == ["What you're doing"], "an answer to a question that isn't asked brings on nothing")
    }

    static let slowForMyHeart = HomeNotes.Note(id: UUID(), words: "[health] A slow pace, for my heart.")

    @Test("What stays open is asked, the settled item's options alone, the ask-first note's answer marked by id; the answer goes in the brief by code, as the person's")
    func askedAndCarried() async throws {
        let phone = Phone(["Group": "Slow", "Start from": "Grange"])
        // A needs judge that would leave both answers out never reads them.
        let made = try await Self.asked([Self.walk], HomeNotes(askFirst: [Self.slowForMyHeart]), phone: phone, needs: Leaving(labels: ["Group", "Start from"]))
        #expect(phone.asked.map(\.question) == ["Group", "Start from"] && phone.asked.map(\.rows) == [["Slow", "Steady"], ["Keswick", "Grange"]])
        #expect(phone.asked.map { $0.marks.map(\.note) } == [[Self.slowForMyHeart.id], []])
        let answers = made.brief.decided.filter { $0.source == .person }
        #expect(answers.map(\.label) == ["Group", "Start from"] && answers.compactMap { $0.values.first?.words } == ["Slow", "Grange"])
        #expect(made.brief.brief.text.contains("Group: Slow") && made.brief.brief.text.contains("Start from: Grange") && !made.brief.brief.text.contains("heart"))
        #expect(made.brief.refusal == nil && made.brief.needed.count == 3)
        let home = try #require(made.brief.home)
        #expect(home.open == ["Group", "Start from"] && home.answered == home.open && home.marked == ["Group": [Self.slowForMyHeart.id]] && home.tookTheMark == ["Group": Self.slowForMyHeart.id] && home.asked)
        #expect(made.brief.usedFromHome == [Self.slowForMyHeart.id])
        let said = try #require(made.brief.homeSaid)
        #expect(said.contains("answered on the phone: 2 (Group, Start from), the marked answer on 1") && !said.contains("Slow") && !said.contains("Grange"), "labels alone, never a value")
    }

    @Test("Where a plain note and an ask-first one at home point to two answers, both are marked, the plain note's first; where they agree, the plain note's alone")
    func twoMarks() async throws {
        let steady = HomeNotes.Note(id: UUID(), words: "[health] Steady is best, says my nurse."), taps = ["Group": "Steady", "Start from": "Grange"]
        for (askFirst, marks) in [(steady, [Self.plain[0].id, steady.id]), (Self.slowForMyHeart, [Self.plain[0].id])] {
            let phone = Phone(taps), made = try await Self.asked([Self.walk], HomeNotes(plain: Self.plain, askFirst: [askFirst]), phone: phone)
            #expect(phone.asked.map(\.question) == ["Group", "Start from"] && phone.asked.map { $0.marks.map(\.note) } == [marks, [Self.plain[1].id]])
            #expect(made.brief.home?.disagree == [] && made.brief.home?.open == ["Group", "Start from"])
            #expect(made.brief.usedFromHome == (askFirst == steady ? [steady.id] : []), "the tapped row's note alone")
        }
    }

    @Test("Where a sent note decided and an ask-first one at home says otherwise, both answers are marked, and the person's takes the note's place; the same answer asks nothing")
    func disagreeing() async throws {
        let sent = HomeNotes.Note(id: UUID(), words: "[preference] A slow pace, and Keswick to start."), steady = HomeNotes.Note(id: UUID(), words: "[health] Steady is best, says my nurse.")
        let phone = Phone(["Group": "Steady"])
        let made = try await Self.asked([Self.walk], HomeNotes(askFirst: [steady]), phone: phone, sent: [sent])
        #expect(phone.asked.map(\.question) == ["Group"] && phone.asked.first?.marks.map(\.note) == [sent.id, steady.id])
        #expect(made.brief.decided.filter { $0.label == "Group" }.map(\.source) == [.person] && made.brief.home?.disagree == ["Group"])
        #expect(made.brief.brief.text.contains("Group: Steady") && !made.brief.brief.text.contains("Group: Slow") && made.brief.brief.text.contains("Start from: Keswick"))
        #expect(made.brief.usedFromHome == [steady.id])

        let quiet = Phone([:])
        let same = try await Self.asked([Self.walk], HomeNotes(askFirst: [Self.slowForMyHeart]), phone: quiet, sent: [sent])
        #expect(quiet.asked.isEmpty && same.brief.home?.disagree == [] && same.brief.decided.allSatisfy { $0.source != .person })
    }

    @Test("With no phone the choices are counted; the person's stop ends the run; a brief that's already lost asks nothing")
    func whenNothingIsAsked() async throws {
        let alone = try await Self.asked([Self.walk], HomeNotes(askFirst: [Self.slowForMyHeart]), phone: nil)
        #expect(alone.brief.home?.open == ["Group", "Start from"] && alone.brief.home?.asked == false && alone.brief.decided.map(\.label) == ["Walk", "Act"])
        await #expect(throws: NoAnswer.self) { try await Self.asked([Self.walk], HomeNotes(), phone: Phone([:])) }
        #expect(StopReason.beforeTheRoom(NoAnswer(), otherwise: .writerFailed) == .noPick)
        // A written fact the ask and the notes never say is dropped by grounding: the run can't finish well.
        let phone = Phone(["Group": "Slow", "Start from": "Grange"])
        let lost = try await Self.asked([Self.walk, WrittenFact(label: "Lunch", relation: .equal, type: .text, value: "a hot pie", source: "ask")], HomeNotes(askFirst: [Self.slowForMyHeart]), phone: phone)
        #expect(!lost.brief.droppedFacts.isEmpty && phone.asked.isEmpty && !lost.chooser.requests.contains { $0.notes.contains(Self.slowForMyHeart.words) })
    }

    @Test("A window that was lost, which a pick from the same words says too, leaves the questions as they are: the run can still finish well")
    func aLostWindowThatAPickSays() async throws {
        let summer = "Summer, 14 June to 3 July", ask = "Book me on the ridge walk this summer"
        var terms = Self.spec
        terms.pages = [.items, .questions([KitQuestion(id: "term", label: "Term", style: .choice, choices: ["Spring, 8 to 27 March", summer])])]
        for (window, asks) in [("2027-06-01 to 2027-08-31", ["Group"]), ("2027-06-20 to 2027-08-31", [])] {
            let phone = Phone(["Group": "Slow"]), when = WrittenFact(label: "When", relation: .within, type: .window, value: window, source: "ask")
            let made = try await Self.asked([Self.walk, when], HomeNotes(askFirst: [Self.slowForMyHeart]), phone: phone, spec: terms, ask: ask)
            #expect(made.brief.droppedFacts.map(\.label) == ["When"] && made.brief.droppedFacts.allSatisfy { ($0.answer != nil) == !asks.isEmpty })
            #expect(phone.asked.map(\.question) == asks, "\(window)")
        }
    }

    static let walk = WrittenFact(label: "Walk", relation: .equal, type: .text, value: "ridge walk", source: "ask")

    @Test("A plain note at home only marks a row: no fact has it as its source and nothing of it reaches the brief, whether the person taps another row, or there's no phone; no other item's option is read")
    func aPlainNoteOnlyMarks() async throws {
        let off = try await Self.brief([Self.walk], home: nil), ids = Set(Self.plain.map(\.id))
        #expect(off.brief.decided.map(\.label) == ["Walk", "Act"] && Set(off.chooser.requests.map(\.question)) == ["Group", "Boat", "Start from"] && off.chooser.requests.count == 3)

        func fromANote(_ brief: RunBrief) -> [DecidedFact] { brief.decided.filter { if case .entry(let entry) = $0.source { ids.contains(entry) } else { false } } }
        let phone = Phone(["Group": "Steady", "Start from": "Keswick"]), on = try await Self.asked([Self.walk], HomeNotes(plain: Self.plain), phone: phone)
        #expect(phone.asked.map(\.question) == ["Group", "Start from"] && phone.asked.map { $0.marks.map(\.note) } == Self.plain.map { [$0.id] })
        #expect(phone.asked.map { $0.marks.map(\.option) } == [[OpenChoice.id(0)], [OpenChoice.id(0)]], "each its own answer's row")
        #expect(fromANote(on.brief).isEmpty && on.brief.decided.filter { $0.source == .person }.compactMap { $0.values.first?.words } == ["Steady", "Keswick"])
        #expect(on.brief.brief.text.contains("Group: Steady") && !on.brief.brief.text.contains("Slow") && on.brief.refusal == nil)
        #expect(on.brief.usedFromHome == [Self.plain[1].id] && on.brief.home?.tookTheMark == ["Start from": Self.plain[1].id], "the row they tapped, not the one they passed over")
        // One note's marks tapped on two answers: the card lists it once.
        var twice = on.brief
        twice.home?.tookTheMark = ["Group": Self.plain[1].id, "Start from": Self.plain[1].id]
        #expect(twice.usedFromHome == [Self.plain[1].id])
        // The reads and their requests are as they were: one for each choice left open, of the settled item.
        #expect(on.chooser.requests.count == 5 && on.chooser.requests.dropFirst(3).allSatisfy { $0.question != "Boat" && $0.notes == Self.plain.map(\.words) })
        #expect(on.brief.requests - off.brief.requests == on.chooser.asked - off.chooser.asked && on.chooser.asked - off.chooser.asked == 4,
                "the run's own count has the two reads and the two that settled the item: the wire's log is held to it (row 14)")
        #expect(on.brief.homeSaid?.contains("a note at home marked an answer: 2 (Group, Start from)") == true)

        let alone = try await Self.asked([Self.walk], HomeNotes(plain: Self.plain), phone: nil)
        #expect(alone.brief.decided == off.brief.decided && alone.brief.brief == off.brief.brief && alone.brief.usedFromHome == [])
        #expect(alone.brief.home?.open == ["Group", "Start from"] && alone.brief.home?.marked == ["Group": [Self.plain[0].id], "Start from": [Self.plain[1].id]])
    }

    @Test("Where the ask names one answer and a note's fact another, the person is asked, the note's answer marked; theirs replaces every fact naming an answer")
    func theAskSaysOtherwise() async throws {
        let ask = "Book me on the ridge walk, the steady group", note = HomeNotes.Note(id: UUID(), words: "[preference] Slow groups for me, never steady ones.")
        let noted = [Self.walk, WrittenFact(label: "Pace", relation: .equal, type: .option, value: "Slow", source: "note 1"),
                     WrittenFact(label: "Pace", relation: .noneOf, type: .option, value: "Steady", source: "note 1")]
        let off = try await Self.brief(noted, home: nil, ask: ask, sent: [note])
        #expect(!off.chooser.requests.contains { $0.question == "Group" } && off.brief.decided.map(\.label) == ["Walk", "Pace", "Pace", "Act"])

        let steady = Phone(["Group": "Steady", "Start from": "Grange"])
        let made = try await Self.asked(noted, HomeNotes(), phone: steady, ask: ask, sent: [note])
        #expect(made.brief.requests - off.brief.requests == made.chooser.asked - off.chooser.asked, "every request of the local models is in the run's own count")
        // Read once, from the ask alone.
        #expect(made.chooser.requests.filter { $0.question == "Group" }.map(\.notes) == [[]])
        #expect(steady.asked.map(\.question) == ["Group", "Start from"] && steady.asked.first?.marks.map(\.note) == [note.id])
        #expect(steady.asked.first?.marks.map(\.option) == [OpenChoice.id(0)])
        #expect(made.brief.home?.otherwise == ["Group"] && made.brief.home?.answered == ["Group", "Start from"] && made.brief.home?.open == ["Start from"])
        #expect(made.brief.decided.map(\.label) == ["Walk", "Group", "Start from", "Act"])
        #expect(made.brief.decided.first { $0.label == "Group" } == DecidedFact("Group", .equal, [.option("Steady")], source: .person))
        #expect(made.brief.brief.text.contains("Group: Steady") && !made.brief.brief.text.contains("Pace") && made.brief.refusal == nil)
        #expect(made.brief.homeSaid?.contains("a note's fact says otherwise than the ask: 1 (Group)") == true)

        // The person may keep the note's; the run stops when they do; with no phone the note's fact stands and it's counted.
        let slow = try await Self.asked(noted, HomeNotes(), phone: Phone(["Group": "Slow", "Start from": "Grange"]), ask: ask, sent: [note])
        #expect(slow.brief.decided.first { $0.label == "Group" }?.source == .person && slow.brief.brief.text.contains("Group: Slow"))
        await #expect(throws: NoAnswer.self) { try await Self.asked(noted, HomeNotes(), phone: Phone([:]), ask: ask, sent: [note]) }
        let alone = try await Self.asked(noted, HomeNotes(), phone: nil, ask: ask, sent: [note])
        #expect(alone.brief.home?.otherwise == ["Group"] && alone.brief.decided.map(\.label) == ["Walk", "Pace", "Pace", "Act"])

        // The routed place stays, whatever it's called.
        let routed = try await Self.asked(noted, HomeNotes(), phone: Phone(["Group": "Steady", "Start from": "Grange"]), ask: ask, sent: [note], routed: "Grange")
        #expect(routed.brief.decided.map(\.label) == ["Walk", "Group", "Start from", "Place", "Act"] && routed.brief.brief.text.contains("Place: Grange"))

        // An ask that says nothing of it, or the same, brings no question about it.
        for same in [Self.ask, "Book me on the ridge walk, the slow group"] {
            let phone = Phone(["Start from": "Grange"])
            let kept = try await Self.asked(noted, HomeNotes(), phone: phone, ask: same, sent: [note])
            #expect(phone.asked.map(\.question) == ["Start from"] && kept.brief.home?.otherwise == [] && kept.brief.decided.contains { $0.label == "Pace" })
        }
    }

    @Test("With no item settled, only the form's own question is read again, and asked")
    func nothingSettled() async throws {
        let home = Self.home(HomeNotes(plain: [Self.plain[1]])), phone = Phone(["Start from": "Grange"])
        var made = try await Self.brief([], home: home, settles: false)
        try await made.brief.askOpen(home, facts: FactsLayer(decided: ScriptedDecidedWriter(fixtures: [:]), chooser: made.chooser, needs: ScriptedFactNeeds(), pairer: ScriptedPairer()), chooser: phone)
        #expect(phone.asked.map(\.question) == ["Start from"] && made.chooser.requests.count == 5)
        #expect(made.brief.home?.settled == nil && made.brief.home?.unsettled == ["Group", "Boat"])
    }

    @Test("The screens look for no name the person's answer holds, and still for every other name in the note that marked it")
    func namesInAnAnswer() async throws {
        let home = Self.home(HomeNotes(plain: Self.plain))
        var (asked, chooser) = try await Self.brief([Self.walk], home: home, names: ["Keswick", "Ros"])
        #expect(asked.names == ["Keswick", "Ros"])
        try await asked.askOpen(home, facts: FactsLayer(decided: ScriptedDecidedWriter(fixtures: [:]), chooser: chooser, needs: ScriptedFactNeeds(), pairer: ScriptedPairer()),
                                chooser: Phone(["Group": "Slow", "Start from": "Keswick"]))
        #expect(asked.names == ["Ros"] && asked.refusal == nil)
    }

    @Test("In a suite's run the person's stand-in has a row to tap for every service a development ask's right page holds")
    func theStandInsRows() throws {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        var services = 0
        for path in try FileManager.default.contentsOfDirectory(at: root.appending(path: "Eval/scenarios"), includingPropertiesForKeys: nil) where path.pathExtension == "json" {
            let file = try ScenarioFile.read(Data(contentsOf: path)), site = file.site
            for ask in file.asks {
                guard let target = ask.expects.flatMap({ try? site.target($0, on: file.calendar) }) else { continue }
                let right = ScriptedPhoneChooser.answers(target, on: site)
                for choice in site.choices where site.commitment.contains(where: { $0.from == "service.name" && $0.label == choice.label }) {
                    services += 1
                    #expect(right[choice.label].map(choice.options.contains) == true, "\(path.lastPathComponent), \(choice.label)")
                }
            }
        }
        #expect(services > 40, "\(services)")
    }

    @Test("In a suite's run the person's stand-in taps the right page's answer, never the marked row for its mark, and counts a first row nothing expects as its own")
    func theStandIn() async throws {
        let target = KitTarget(lines: [KitLine(item: "ridge", option: "Steady")], answers: ["start": "Grange"])
        let right = ScriptedPhoneChooser.answers(target, on: Self.spec)
        #expect(right == ["Group": "Steady", "Start from": "Grange"] && ScriptedPhoneChooser.answers(nil, on: Self.spec).isEmpty)
        let reasons = KitSpec(host: "desk.test", name: "Desk", tagline: "", description: "", items: [KitItem(id: "desk", name: "Desk", summary: "", services: [KitService(id: "refund", name: "A refund", minutes: 10)])], pages: [.items],
                              commitment: [KitFactSpec("Reason", from: "service.name", origin: .chosen, group: .service)], fields: [])
        #expect(ScriptedPhoneChooser.answers(KitTarget(item: "desk", service: "refund"), on: reasons) == ["Reason": "A refund"])

        for (right, words, first) in [(right, ["Steady", "Grange"], 0), ([:], ["Slow", "Keswick"], 2)] {
            let phone = ScriptedPhoneChooser(picks: [], now: Self.today, right: right), home = Self.home(HomeNotes(plain: Self.plain))
            var (made, chooser) = try await Self.brief([Self.walk], home: home)
            try await made.askOpen(home, facts: FactsLayer(decided: ScriptedDecidedWriter(fixtures: [:]), chooser: chooser, needs: ScriptedFactNeeds(), pairer: ScriptedPairer()), chooser: phone)
            #expect(made.decided.filter { $0.source == .person }.compactMap { $0.values.first?.words } == words)
            #expect(phone.byFirst == first && phone.before.count == 2 && phone.answers.isEmpty)
        }
    }
}
