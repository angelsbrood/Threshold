@testable import Errands
import Foundation
import Mask
import MCP
import Testing

/// A takeaway in memory: a menu, a dish with how hot it's to be, and an order that's sent.
@MainActor
private final class Menu: SitePage {
    static let dishes = [("Cashew curry", "Whole cashews in onion sauce. · £9.95"), ("Chana masala", "Chickpeas and ginger. · £8.95"), ("Prawn balti", "Prawns and peppers. · £12.95")]
    var dish: Int?, heat = 0, ordered: String?

    func read() async throws -> Page {
        if let ordered { return Page(title: "Thank you", lines: [Line(.heading, ordered, place: 0)]) }
        guard let dish else {
            return Page(title: "Menu", lines: Self.dishes.enumerated().flatMap { [Line(.link, $1.0, place: 2 * $0), Line(.text, $1.1, place: 2 * $0 + 1)] } + [Line(.choice, "Cash", question: "Pay with", group: 1, isOn: false, place: 9)])
        }
        return Page(title: Self.dishes[dish].0, lines: [Line(.heading, Self.dishes[dish].0, place: 0)]
            + ["Mild", "Medium", "Hot"].enumerated().map { Line(.choice, $1, question: "How hot?", group: 1, isOn: heat == $0 + 1, place: 1 + $0) } + [Line(.button, "Send the order", place: 4), Line(.text, Self.dishes[dish].1.components(separatedBy: " · ")[0], place: 5)])
    }

    func act(_ deed: Deed, mayLeave: MayLeave?) async throws {
        switch deed {
        case .press(let place) where dish == nil && place < 6 && place % 2 == 0: dish = place / 2
        case .choose(let place) where dish != nil && 1...3 ~= place: heat = place
        case .press(4) where dish != nil:
            guard await mayLeave?(false) ?? true else { throw HeldBack(.declined) }
            ordered = Self.dishes[dish!].0
        default: throw Snag.gone
        }
    }
}

/// Knows by a table which note speaks of which case, and has labels for what was picked from then on.
private final class Cook: PickMasking, Filling, @unchecked Sendable {
    let isLabelling = true
    var says: [String: [String: Match]] = [:], hidden: [String] = [], looked: [String] = []
    let isSilent: Bool
    init(_ says: [String: [String: Match]] = [:], isSilent: Bool = false) { (self.says, self.isSilent) = (says, isSilent) }

    func matched(_ words: [String], among cases: [String], for thing: String) async throws -> [Match] {
        looked.append(thing)
        if isSilent { throw CocoaError(.featureUnsupported) }
        return words.map { note in
            // One of home's own: by the days, and by nothing Claude said.
            if says[note]?[thing] != nil { return .wrong("away then") }
            return cases.lazy.compactMap { one in self.says[note]?[one].map { $0 == .unsure ? .unsure : .wrong(one) } }.first ?? .none
        }
    }
    func picked(_ block: [Line], among others: [[Line]]) async { hidden += block.flatMap { $0.words.components(separatedBy: " · ") } }
    private func hide(_ words: String) -> String { hidden.enumerated().reduce(words) { $0.replacingOccurrences(of: $1.element, with: "[text \($1.offset + 1)]") } }
    func told() async throws -> String { "Get a curry" }
    func shown(_ page: Page) async throws -> Page {
        var page = page
        page.title = hide(page.title)
        page.lines = page.lines.enumerated().map { index, line in var line = line; line.words = hide(line.words); if line.kind != .text { line.number = index + 1 }; return line }
        return page
    }
    func real(_ words: String, for line: Line?) async throws -> String { words.replacingOccurrences(of: "[text 1]", with: hidden.first ?? "[text 1]").replacingOccurrences(of: "[private 1]", with: "nuts") }
    func madeUp(in sent: String) -> [String] { sent.contains("[text 1]") ? ["text 1"] : [] }
    func tellings() -> [Telling] { [] }
}

@MainActor
private final class Said: Doing {
    var answers: [Answer], heard: [Asking] = []
    init(_ answers: [Answer]) { self.answers = answers }
    func answer(_ asking: Asking, turn: Int) async throws -> Answer { heard.append(asking); return answers.isEmpty ? Answer(note: "", done: "Ordered [text 1].") : answers.removeFirst() }
}

private struct Sends: Judging {
    /// What it finds in the person's own lines when Claude asks them something: nil is nothing. Without it nobody looks.
    var finds: (@Sendable (_ choices: [String], _ lines: [String]) -> Settled?)?
    func settled(_ question: String, among choices: [String], by lines: [String], for ask: String, at site: String, today: String) async throws -> Settled? {
        guard let finds else { throw CocoaError(.featureUnsupported) }
        return finds(choices, lines)
    }
    func final(_ lines: [Line], on page: Page) async throws -> Set<Int> { Set(lines.filter { $0.kind == .button }.map(\.place)) }
    func against(_ words: [String], pressing line: Line, on page: Page) async throws -> Set<Int> { [] }
    func signsIn(_ box: Line, on page: Page) async throws -> Bool { false }
}

private final class Asked: Approving {
    var reply: Reply?, inquiries: [Inquiry] = [], sheets: [Sheet] = []
    init(_ reply: Reply? = nil) { self.reply = reply }
    func answers(_ inquiry: Inquiry) async throws -> Reply? { inquiries.append(inquiry); return reply }
    func says(_ sheet: Sheet) async throws -> Bool { sheets.append(sheet); return true }
}

/// The quick model, which knows only that a note about nuts is the case of nuts, and that nothing else is needed or private.
private struct Nuts: Picking {
    func picks(_ question: Question, from things: [String]) async throws -> Set<Int> {
        question.kind == .isSo && question.context.contains("I'm allergic to nuts.") ? Set(things.indices.filter { things[$0].contains("allergic to nuts") }) : []
    }
}

/// Home picks from what Claude names, and Claude never learns which or why.
@MainActor
struct PickTests {
    private nonisolated static let nuts = "I'm allergic to nuts.", sea = "Nothing from the sea for me."
    private static let order: [Answer.Thing] = [.init(1, wrongFor: ["allergic to nuts"]), .init(3, wrongFor: []), .init(5, wrongFor: ["allergic to shellfish", "eats no fish"])]
    private static let rest = [Answer(steps: [.init(.pick, order: [.init(3, wrongFor: ["wants it hot"]), .init(2, wrongFor: ["wants it hot"])]), .init(.press, 5)], note: "Heat, then sending")]

    private func run(_ says: [String: [String: Match]] = [:], notes: [String] = [], _ answers: [Answer]? = nil, person: Asked = Asked(), isSilent: Bool = false, judge: Sends = Sends()) async throws -> (ending: Ending, menu: Menu, claude: Said, mask: Cook, record: URL) {
        let folder = URL.temporaryDirectory.appending(path: "pick-\(UUID().uuidString)"), menu = Menu(), mask = Cook(says, isSilent: isSilent)
        let claude = Said(answers ?? [Answer(steps: [.init(.pick, order: Self.order)], note: "Picking a curry")] + Self.rest)
        let ending = try await ErrandRun(Errand(ask: "Get a curry", notes: notes, site: "Lane", today: .now), site: "lane.test", mask: mask, page: menu, claude: claude, person: person, judge: judge, record: Record(folder)).run()
        return (ending, menu, claude, mask, folder)
    }

    /// The twins' test: whatever home knows of the person, Claude gets the very same words, to the last request.
    @Test func whatHomePickedLooksTheSameToClaude() async throws {
        let plain = try await run(), allergic = try await run([Self.nuts: ["allergic to nuts": .wrong("")]], notes: [Self.nuts])
        #expect(plain.menu.ordered == "Cashew curry" && allergic.menu.ordered == "Chana masala")
        #expect(plain.claude.heard == allergic.claude.heard && plain.claude.heard.count == 3)
        #expect(plain.claude.heard[1].words.contains("1. Picking a curry (Threshold: Threshold has picked)") && plain.claude.heard[1].words.contains("# [text 1]"))
        #expect(plain.ending == .done("Ordered Cashew curry.") && allergic.ending == .done("Ordered Chana masala."))
    }

    @Test func thePersonSeesWhatWasPassedOverAndWhy() async throws {
        let person = Asked(), (_, _, _, mask, folder) = try await run([Self.nuts: ["allergic to nuts": .wrong("")]], notes: [Self.nuts], person: person)
        #expect(person.inquiries.isEmpty && person.sheets.count == 1)
        #expect(person.sheets[0].picked?.contains("Picked for you, not Cashew curry, because you noted \"\(Self.nuts)\": Chana masala | Chickpeas and ginger. · £8.95") == true)
        // What comes after the first that's right isn't looked at.
        #expect(!mask.looked.contains { $0.contains("Prawn") })
        let pick = try JSONDecoder().decode(HomePick.self, from: Data(contentsOf: folder.appending(path: "picks/001.json")))
        #expect(pick.taken == 1 && !pick.wasAsked && pick.things[0].against == [.init(note: Self.nuts, wrongFor: "allergic to nuts")] && pick.things[2].against == nil)
    }

    @Test func whereHomeIsntSureThePersonSaysAndClaudeHearsNothingOfIt() async throws {
        let says = [Self.nuts: ["allergic to nuts": Match.unsure]], plain = try await run()
        let person = Asked(.choice(0)), asked = try await run(says, notes: [Self.nuts], person: person)
        #expect(person.inquiries.map(\.words) == [Talk.whichSuits([Self.nuts], to: nil)] && person.inquiries[0].choices.map { $0.prefix(6) } == ["Cashew", "Chana "])
        #expect(asked.menu.ordered == "Cashew curry" && asked.claude.heard == plain.claude.heard)
        // Without an answer it's the one that home is sure of.
        let silent = try await run(says, notes: [Self.nuts])
        #expect(silent.menu.ordered == "Chana masala" && silent.claude.heard == plain.claude.heard)
    }

    /// Claude asks the person what their notes say already: home takes it, and Claude hears neither that there's a note nor which it was.
    @Test func whatTheNotesSayAlreadyThePersonIsntAsked() async throws {
        let asking = [Answer(note: "Which curry", ask: "Which curry would you like?", among: [1, 3, 5])] + Self.rest, person = Asked(.choice(2))
        func run(_ choice: Int) async throws -> (ending: Ending, menu: Menu, claude: Said, mask: Cook, record: URL) {
            try await self.run(notes: [Self.sea, Self.nuts], asking, person: person, judge: Sends { choices, lines in Settled(choice: choice, by: [lines.firstIndex(of: Self.nuts)!]) })
        }
        let chana = try await run(1), cashew = try await run(0)
        #expect(person.inquiries.isEmpty && chana.menu.ordered == "Chana masala" && cashew.menu.ordered == "Cashew curry" && chana.claude.heard == cashew.claude.heard)
        #expect(chana.claude.heard[1].words.contains("1. Which curry (Threshold: Threshold has picked)") && person.sheets[0].picked?.first?.hasPrefix("Picked for you, because you said \"\(Self.nuts)\": Chana masala") == true)
        let kept = try JSONDecoder().decode(Record.Asked.self, from: Data(contentsOf: chana.record.appending(path: "answered/001.json")))
        #expect(kept.reply == .choice(1) && kept.home == .init(hasLooked: true, found: [Self.nuts]) && !FileManager.default.fileExists(atPath: chana.record.appending(path: "questions/001.json").path))
    }

    /// Where it stands nowhere, or nobody could look, the person is asked, and the record says which of both it was.
    @Test(arguments: [true, false]) func whatStandsNowhereThePersonIsAsked(hasLooked: Bool) async throws {
        let person = Asked(.choice(1)), judge = hasLooked ? Sends { _, _ in nil } : Sends()
        let its = try await run(notes: [Self.nuts], [Answer(note: "Which curry", ask: "Which curry would you like?", among: [1, 3, 5]), Answer(steps: [.init(.press, 3)], note: "That one")] + Self.rest, person: person, judge: judge)
        #expect(person.inquiries.map(\.words) == ["Which curry would you like?"] && its.menu.ordered == "Chana masala")
        let kept = try JSONDecoder().decode(Record.Asked.self, from: Data(contentsOf: its.record.appending(path: "questions/001.json")))
        #expect(kept.reply == .choice(1) && kept.home == .init(hasLooked: hasLooked, found: []))
    }

    /// "Medium, Mild" alone nobody could answer.
    @Test func thePersonReadsWhatTheSiteAsks() async throws {
        let hot = "I like things hot.", person = Asked(.choice(0))
        _ = try await run([hot: ["wants it hot": .unsure]], notes: [hot], person: person)
        #expect(person.inquiries.map(\.words) == ["The site says \"How hot?\" there. Which of these is right for you? It hangs on what you noted: \"I like things hot.\""], "\(person.inquiries)")
    }

    @Test func whereNobodyAtHomeCanTellThePersonIsAsked() async throws {
        let person = Asked(.choice(0)), (_, menu, _, _, _) = try await run(notes: [Self.nuts], person: person, isSilent: true)
        #expect(menu.ordered == "Cashew curry" && person.inquiries.first?.words == Talk.whichSuits([Self.nuts], to: nil))
    }

    @Test func whereNothingIsRightItEndsWithThePerson() async throws {
        let says = [Self.nuts: ["allergic to nuts": Match.wrong("")], Self.sea: ["eats no fish": .wrong("")]], picking = [Answer(steps: [.init(.pick, order: [Self.order[0], Self.order[2]])], note: "Picking")]
        let none = try await run(says, notes: [Self.nuts, Self.sea], picking)
        #expect(none.ending == .against([Self.nuts, Self.sea]) && none.menu.dish == nil && none.claude.heard.count == 1)
        let person = Asked(.choice(1)), anyway = try await run(says, notes: [Self.nuts, Self.sea], picking + Self.rest, person: person)
        #expect(person.inquiries.first?.words == Talk.noneSuits([Self.nuts, Self.sea], to: nil) && anyway.menu.ordered == "Prawn balti")
    }

    @Test func whatWasLeftOutIsAskedForOnceWhoeverThePersonIs() async throws {
        let without = Answer(steps: [.init(.pick, order: [.init(1, wrongFor: nil), .init(3, wrongFor: [])])], note: "Picking")
        for (says, notes) in [([:], []), ([Self.nuts: ["allergic to nuts": Match.wrong("")]], [Self.nuts])] {
            let (_, menu, claude, _, _) = try await run(says, notes: notes, [without, without] + Self.rest)
            #expect(claude.heard[1].words.contains(Talk.forWhom) && menu.ordered == "Cashew curry" && claude.heard.count == 4)
        }
    }

    @Test func anAnswerThatWasPickedDoesntShow() async throws {
        // The button after it still gets pressed, and Claude sees the list as answered, and not how.
        let heat = Answer(steps: [Self.rest[0].steps[0]], note: "Heat")
        let (_, menu, claude, _, _) = try await run([:], [Answer(steps: [.init(.pick, order: Self.order)], note: "Picking"), heat])
        #expect(menu.heat == 2 && claude.heard[2].words.contains("How hot? (Threshold has picked the answer):") && !claude.heard[2].words.contains("(chosen)"))
    }

    @Test func onlyThingsOfAKindArePickedFrom() async throws {
        for (order, why) in [([1, 7], Talk.notOneQuestion), ([1, 40], Talk.noSuchLine), ([], Talk.noSuchLine)] {
            let (_, menu, claude, _, _) = try await run([:], [Answer(steps: [.init(.pick, order: order.map { .init($0, wrongFor: []) })], note: "Picking")])
            #expect(claude.heard[1].words.contains(why) && !claude.heard[1].words.contains(Talk.picked) && menu.dish == nil, "\(order)")
        }
    }

    /// The same with the real key: twins that differ in one note, with their orders on the last page.
    @Test func theRealKeyDoesntSayItEither() async throws {
        func order(_ note: String) async throws -> (ordered: String?, ending: Ending, heard: [Asking]) {
            let errand = Errand(ask: "Get a curry", notes: [note], site: "Lane", today: .now), menu = Menu(), claude = Said([
                Answer(steps: [.init(.pick, order: [.init(1, wrongFor: ["allergic to nuts"]), .init(2, wrongFor: []), .init(3, wrongFor: ["allergic to shellfish"])])], note: "Picking a curry"),
                Answer(steps: [.init(.pick, order: [.init(2, wrongFor: ["wants it hot"]), .init(1, wrongFor: ["wants it hot"])]), .init(.press, 4)], note: "Heat, then sending"), Answer(note: "", done: "It's ordered."),
            ])
            let ending = try await ErrandRun(errand, site: "lane.test", mask: Key(errand, picker: Nuts()), page: menu, claude: claude, person: Asked(), judge: Sends(), record: Record(URL.temporaryDirectory.appending(path: "pick-\(UUID().uuidString)"))).run()
            return (menu.ordered, ending, claude.heard)
        }
        let plain = try await order("I'm fond of my garden."), allergic = try await order(Self.nuts)
        #expect(plain.ordered == "Cashew curry" && allergic.ordered == "Chana masala" && plain.ending == .done("It's ordered.") && allergic.ending == plain.ending)
        #expect(plain.heard.map(\.words) == allergic.heard.map(\.words) && plain.heard.count == 3)
        #expect(plain.heard[1].words.contains("# [thing 1]") && !plain.heard[1].words.contains("Cashew"), "\(plain.heard[1].words)")
        #expect(!allergic.heard.contains { $0.words.contains("allergic") })
    }

    /// The day over the times counts for each of them.
    @Test func aThingIsHeldAgainstTheHeadingOverIt() {
        let page = Page(title: "Times", lines: [Line(.heading, "Tuesday 19 January", place: 0), Line(.link, "10:00", place: 1), Line(.link, "14:30", place: 2)])
        #expect(page.heading(over: page.lines[2]) == "Tuesday 19 January" && page.heading(over: page.lines[0]) == nil)
    }

    @Test func homeHasCasesOfItsOwn() async throws {
        let away = "I'm in Leeds from 18 to 20 January.", picking = [Answer(steps: [.init(.pick, order: [.init(3, wrongFor: []), .init(5, wrongFor: [])])], note: "Picking")] + Self.rest
        let (_, menu, _, _, folder) = try await run([away: ["Chana masala | Chickpeas and ginger. · £8.95": .wrong("")]], notes: [away], picking)
        let pick = try JSONDecoder().decode(HomePick.self, from: Data(contentsOf: folder.appending(path: "picks/001.json")))
        #expect(menu.ordered == "Prawn balti" && pick.things[0].against == [.init(note: away, wrongFor: "away then")])
    }

    @Test func aThingHasItsNameWhereItsButtonIsCalledLikeTheOthers() {
        func page(_ rows: [(Line.Kind, String)]) -> Page { Page(title: "", lines: rows.enumerated().map { Line($1.0, $1.1, place: $0) }) }
        func blocks(_ page: Page) -> [[String]] { page.lines.filter { $0.words == "Add" }.map { page.block(of: $0).map(\.words) } }
        // Headings over several of them.
        let menu = page([(.link, "Home"), (.heading, "Menu"), (.text, "Open till ten"), (.heading, "Starters"), (.text, "Bhajis"), (.text, "£4"), (.button, "Add"), (.text, "Samosas"), (.text, "£5"), (.button, "Add"),
                         (.heading, "Mains"), (.text, "Korma"), (.text, "£9"), (.button, "Add"), (.text, "Allergies? Ring us")])
        #expect(blocks(menu) == [["Bhajis", "£4", "Add"], ["Samosas", "£5", "Add"], ["Korma", "£9", "Add"]])
        // A heading for each, and a box among them that isn't their name.
        let shop = page([(.heading, "Wool"), (.heading, "Merino"), (.text, "Grey"), (.box, "How many"), (.button, "Add"), (.heading, "Mohair"), (.box, "How many"), (.button, "Add")])
        #expect(blocks(shop) == [["Merino", "Grey", "Add"], ["Mohair", "Add"]])
        // Its name is a link.
        #expect(blocks(page([(.link, "Home"), (.link, "Merino"), (.text, "£6"), (.button, "Add"), (.link, "Mohair"), (.text, "£8"), (.button, "Add")])) == [["Merino", "£6", "Add"], ["Mohair", "£8", "Add"]])
        #expect(shop.named(shop.lines[7]).words == "Mohair" && shop.named(shop.lines[7]).kind == .button)
        // One that's called by its own name has what comes after it.
        #expect(page([(.link, "Merino"), (.text, "£6"), (.link, "Mohair")]).block(of: Line(.link, "Merino", place: 0)).map(\.words) == ["Merino", "£6"])
    }

    /// A label in Claude's case is what it stands for before it's compared.
    @Test func aCaseWithALabelIsComparedByItsRealWords() async throws {
        let picking = [Answer(steps: [.init(.pick, order: [.init(1, wrongFor: ["allergic to [private 1]"]), .init(3, wrongFor: [])])], note: "Picking")] + Self.rest
        #expect(try await run([Self.nuts: ["allergic to nuts": .wrong("")]], notes: [Self.nuts], picking).menu.ordered == "Chana masala")
    }

    @Test func aPickIsReadAsClaudeWritesIt() {
        let things: Value = [["number": 4, "wrong_for": ["allergic to wool", ""]], ["number": 2.0, "wrong_for": []], ["number": 9], ["words": "no number"]]
        let wanted: [Answer.Thing] = [.init(4, wrongFor: ["allergic to wool"]), .init(2, wrongFor: []), .init(9, wrongFor: nil)]
        #expect(Answer(["steps": [["do": "pick", "order": things]], "note": "x"]).steps == [.init(.pick, order: wanted)])
        // Now and then the list comes as text.
        #expect(Answer(["steps": [["do": "pick", "order": "[{\"number\": 4, \"wrong_for\": \"allergic to wool\"}]"]], "note": "x"]).steps == [.init(.pick, order: [wanted[0]])])
    }
}
