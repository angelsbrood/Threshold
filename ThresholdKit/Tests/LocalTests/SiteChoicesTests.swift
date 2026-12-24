import Fields
import Foundation
@testable import Local
import Testing

/// Milestone 9, B1: a choice the routed site offers, the ask may name in other words; its value is
/// a scored choice among the site's own options plus none, from the ask, the notes and the site's
/// facts read in one call, the pick naming what it follows from.
struct SiteChoicesTests {
    /// Picks by the words it's given: the scores for the first option whose words the text holds;
    /// in the one call, the ask's words first, then each note's, the first that holds one its source.
    struct Reading: OptionChooser {
        var name: String { "reading" }
        func answer(to label: String, ask: String, others: [String], facts: [String]) async throws -> OptionChoice { Self.said(ask, facts) }
        private static func said(_ ask: String, _ options: [String]) -> OptionChoice {
            let index = options.firstIndex { ask.lowercased().contains($0.lowercased()) }
            return OptionChoice(options: options.indices.map { $0 == index ? 0.9 : 0.05 }, none: index == nil ? 0.9 : 0.05)
        }
        func choose(_ request: OptionRequest) async throws -> SourcedChoice {
            let count = 1 + request.notes.count + request.facts.count
            for (source, words) in ([request.ask] + request.notes).enumerated() {
                let scores = Self.said(words, request.options)
                if scores.picked != nil { return SourcedChoice(scores: scores, sources: (0..<count).map { $0 == source ? 0.9 : 0.01 }, unsourced: 0.05) }
            }
            return SourcedChoice(scores: OptionChoice(options: request.options.map { _ in 0.05 }, none: 0.9), sources: Array(repeating: 0.01, count: count), unsourced: 0.9)
        }
    }

    /// Answers what it's set to, and keeps the request it was given.
    final class Fixed: OptionChooser, @unchecked Sendable {
        let answer: SourcedChoice
        var request: OptionRequest?
        init(_ answer: SourcedChoice) { self.answer = answer }
        var name: String { "fixed" }
        func answer(to label: String, ask: String, others: [String], facts: [String]) async throws -> OptionChoice { answer.scores }
        func choose(_ request: OptionRequest) async throws -> SourcedChoice {
            self.request = request
            return answer
        }
    }

    static let access = SiteChoice(label: "Access needs", options: ["Step-free entrance", "Hearing loop", "None"])
    static let size = SiteChoice(label: "Size", options: ["60 capsules", "120 capsules"])

    @Test("The ask's own words pick an option: an = decided fact holding the site's value, sourced to the ask, its scores recorded")
    func fromTheAsk() async throws {
        let made = try await SiteChoices.decide([Self.size], ask: "Reorder the vitamin D, 120 capsules", notes: [], entries: [], decided: [], chooser: Reading())
        #expect(made.facts == [DecidedFact("Size", .equal, values: [.held(.option("120 capsules"))], source: .ask)])
        #expect(made.chosen == [SiteChoices.Chosen(label: "Size", note: nil, picked: 1, scores: OptionChoice(options: [0.05, 0.9], none: 0.05), requests: 1,
                                                   sources: [0.9], unsourced: 0.05)])
        #expect(made.chosen.first?.from == "ask" && made.chosen.first?.path == nil)
    }

    @Test("A size written as a number is the site's own option, one fact and no question; another choice's, another relation's and one the site hasn't stay as written")
    func heldAsOffered() async throws {
        let shoe = SiteChoice(label: "Size", options: ["41", "42"]), entry = UUID()
        let written = DecidedFact("size", .equal, [.number(42)], source: .entry(entry))
        let held = SiteChoices.asOffered([written], by: [Self.access, shoe])
        #expect(held == [DecidedFact("size", .equal, [.option("42")], source: .entry(entry))])
        // As it was written nothing sees it names an option, so the choice was read and decided again.
        let twice = try await SiteChoices.decide([shoe], ask: "Get me the trail shoes in 42", notes: [], entries: [], decided: [written], chooser: Reading())
        #expect(twice.facts.count == 1)
        let once = try await SiteChoices.decide([shoe], ask: "Get me the trail shoes in 42", notes: [], entries: [], decided: held, chooser: Reading())
        #expect(once.facts.isEmpty && once.chosen.isEmpty)
        let others = [DecidedFact("Quantity", .equal, [.number(42)], source: .ask), DecidedFact("Size", .atMost, [.number(42)], source: .ask),
                      DecidedFact("Size", .equal, [.number(43)], source: .ask)]
        #expect(SiteChoices.asOffered(others, by: [Self.access, shoe]) == others)
        // Words stay as the writer typed them: they name the option as they are.
        let words = DecidedFact("Size", .equal, [.text("42")], source: .ask)
        #expect(SiteChoices.asOffered([words], by: [shoe]) == [words])
        // Held as the record holds it, whatever that is: a yes as an answer in words, a number as a count.
        let bus = SiteChoice(label: "Bus after", options: ["No", "Yes"]), seats = SiteChoice(label: "Seats", options: ["1", "2"], values: [.count(1), .count(2)])
        let typed = SiteChoices.asOffered([DecidedFact("Bus after", .equal, [.yesNo(true)], source: .ask), DecidedFact("Seats", .equal, [.number(2)], source: .ask)], by: [bus, seats])
        #expect(typed.map(\.values) == [[.held(.option("Yes"))], [.held(.count(2))]])
    }

    @Test("A note the pick follows from, in the same one call: its vault entry is the source, or the pick is dropped with no entry")
    func fromANote() async throws {
        let entry = UUID()
        let notes = ["Ada's swimming is on Saturdays.", "Ada needs a step-free entrance."]
        let made = try await SiteChoices.decide([Self.access], ask: "Book Ada into the Saturday class", notes: notes, entries: [UUID(), entry], decided: [],
                                                chooser: Reading())
        #expect(made.facts == [DecidedFact("Access needs", .equal, values: [.held(.option("Step-free entrance"))], source: .entry(entry))])
        #expect(made.chosen.first?.note == 1 && made.chosen.first?.requests == 1 && made.chosen.first?.from == "note")
        let unplaced = try await SiteChoices.decide([Self.access], ask: "Book Ada in", notes: notes, entries: [], decided: [], chooser: Reading())
        #expect(unplaced.facts.isEmpty && unplaced.unplaced == 1)
    }

    @Test("The site's facts reach the chooser with the ask and the notes; a pick from one is sourced to the ask and records the fact's label")
    func fromASiteFact() async throws {
        let feeds = SiteChoice.SiteFact(label: "Feeds", of: "Weekly veg box", words: "Small 1, Medium 2, Large 4")
        let box = SiteChoice(label: "Size", options: ["Small", "Medium", "Large"], facts: [feeds])
        let chooser = Fixed(SourcedChoice(scores: OptionChoice(options: [0.05, 0.85, 0.05], none: 0.05), sources: [0.3, 0.05, 0.6], unsourced: 0.05))
        let made = try await SiteChoices.decide([box], ask: "Start a weekly veg box that feeds the two of us", notes: ["Ada is vegetarian."],
                                                entries: [UUID()], decided: [], chooser: chooser)
        #expect(chooser.request == OptionRequest(ask: "Start a weekly veg box that feeds the two of us", question: "Size", options: ["Small", "Medium", "Large"],
                                                 notes: ["Ada is vegetarian."], facts: ["Weekly veg box, Feeds: Small 1, Medium 2, Large 4"]))
        #expect(made.facts == [DecidedFact("Size", .equal, values: [.held(.option("Medium"))], source: .ask)])
        #expect(made.chosen.first?.fact == "Feeds" && made.chosen.first?.note == nil && made.chosen.first?.from == "site fact")
    }

    @Test("A pick that names no source is none, and goes down the choice path as silence; options split short of a pick are a tie")
    func unsourcedAndTie() async throws {
        // The ask's silence picking the option that says no need (P5): no source, so none.
        let silent = Fixed(SourcedChoice(scores: OptionChoice(options: [0.05, 0.05, 0.58], none: 0.32), sources: [0.2], unsourced: 0.8))
        let none = try await SiteChoices.decide([Self.access], ask: "Book the watercolour course", notes: [], entries: [], decided: [], chooser: silent)
        #expect(none.facts.isEmpty && none.chosen.first?.picked == nil && none.chosen.first?.path == "silence" && none.chosen.first?.from == nil)
        let split = Fixed(SourcedChoice(scores: OptionChoice(options: [0.45, 0.45, 0.02], none: 0.08), sources: [0.9], unsourced: 0.1))
        let tie = try await SiteChoices.decide([Self.access], ask: "Book the watercolour course", notes: [], entries: [], decided: [], chooser: split)
        #expect(tie.facts.isEmpty && tie.chosen.first?.path == "tie")
        // A source the chooser names that wasn't given (more sources than given): no pick.
        let stray = Fixed(SourcedChoice(scores: OptionChoice(options: [0.9, 0.05, 0.05], none: 0.0), sources: [0.1, 0.9], unsourced: 0.0))
        let unchecked = try await SiteChoices.decide([Self.access], ask: "Book it", notes: [], entries: [], decided: [], chooser: stray)
        #expect(unchecked.facts.isEmpty && unchecked.chosen.first?.picked == nil)
    }

    @Test("None leaves it undecided; a choice a decided fact already names by an option's words isn't asked")
    func noneAndNamed() async throws {
        let none = try await SiteChoices.decide([Self.size], ask: "Reorder the vitamin D", notes: ["Ada likes the lemon one."], entries: [UUID()], decided: [],
                                                chooser: Reading())
        #expect(none.facts.isEmpty && none.chosen.map(\.picked) == [nil] && none.requests == 1)
        let named = [DecidedFact("Pack", .equal, [.text("120 Capsules")], source: .ask)]
        let skipped = try await SiteChoices.decide([Self.size], ask: "Reorder the vitamin D, 120 capsules", notes: [], entries: [], decided: named, chooser: Reading())
        #expect(skipped.facts.isEmpty && skipped.chosen.isEmpty)
    }

    /// Yes to a question whose label the ask names, else none.
    struct ByQuestion: OptionChooser {
        var name: String { "by question" }
        func answer(to label: String, ask: String, others: [String], facts: [String]) async throws -> OptionChoice {
            let says = ask.lowercased().contains(label.lowercased())
            return OptionChoice(options: facts.map { says && $0 == "Yes" ? 0.9 : 0.05 }, none: says ? 0.05 : 0.9)
        }
        func choose(_ request: OptionRequest) async throws -> SourcedChoice {
            SourcedChoice(scores: try await answer(to: request.question, ask: request.ask, others: [], facts: request.options), sources: [0.9], unsourced: 0.05)
        }
    }

    @Test("A yes to one question never answers another with the same choices: the ask is read for each the fact's label doesn't name, whichever order the site asks them in", arguments: [false, true])
    func sameChoices(_ turned: Bool) async throws {
        let photos = SiteChoice(label: "Photos", options: ["Yes", "No"]), lunch = SiteChoice(label: "Packed lunch", options: ["Yes", "No"])
        let choices = turned ? [lunch, photos] : [photos, lunch], ask = "Sign the form: yes to photos, and a packed lunch"
        func asked(_ decided: [DecidedFact], _ choices: [SiteChoice]) async throws -> [String] {
            let made = try await SiteChoices.decide(choices, ask: ask, notes: [], entries: [], decided: decided, chooser: ByQuestion())
            #expect(made.facts.map(\.label) == made.chosen.filter { $0.picked != nil }.map(\.label) && made.facts.allSatisfy { $0.values == [.held(.option("Yes"))] })
            return made.chosen.map(\.label)
        }
        #expect(try await asked([DecidedFact("photos", .equal, [.option("yes")], source: .ask)], choices) == ["Packed lunch"])
        #expect(try await asked([DecidedFact("Packed Lunch", .equal, [.text("Yes")], source: .ask)], choices) == ["Photos"])
        #expect(try await asked([DecidedFact("Consent", .equal, [.option("Yes")], source: .ask)], choices) == choices.map(\.label), "named by neither label, it answers neither")
        #expect(try await asked([DecidedFact("Consent", .equal, [.option("Yes")], source: .ask)], [photos]).isEmpty, "alone with its words, it's named by them, whatever the label")
        #expect(try await asked([DecidedFact("Consent", .equal, [.option("Yes")], source: .ask)], [photos, Self.access]) == ["Access needs"], "and only another with its words needs the label")
    }

    @Test("The stand-in chooser decides as C3's outlined runs do: the option alone in sharing the most of the ask's words")
    func standIn() async throws {
        let made = try await SiteChoices.decide([Self.access], ask: "Book a class with a hearing loop", notes: [], entries: [], decided: [],
                                                chooser: ScriptedOptionChooser())
        #expect(made.facts.map(\.values) == [[.held(.option("Hearing loop"))]])
    }
}
