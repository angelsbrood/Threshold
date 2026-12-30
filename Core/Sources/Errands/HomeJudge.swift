import Foundation
import Mask

/// Who says at home, on the real page, what can't be undone. Claude has no say in it.
public protocol Judging: Sendable {
    /// The places of those `lines` of `page` whose press can't be undone, or may not be. Throws where it can't say, and then the person is
    /// asked before anything is sent. A line that's no link is one that sends something.
    func final(_ lines: [Line], on page: Page) async throws -> Set<Int>
    /// Which of the person's own words, their ask first and then their notes, the press of `line` may go against, by what the real page says.
    /// The person reads them beside the page before they say yes or no, and that nobody could say where this throws.
    func against(_ words: [String], pressing line: Line, on page: Page) async throws -> Set<Int>
    /// Which of the `notes` say how something on `page` should be answered, where it leaves that open or
    /// says otherwise. It names some that have nothing to do there, so it never decides alone. `asked`: what the person wants, with what they've answered since. Where it can't say, the person sees the page and decides.
    func missed(_ notes: [String], asked: String, pressing line: Line, on page: Page) async throws -> Set<Int>
    /// The places on `page` that should say what `note` says and don't.
    func places(for note: String, on page: Page) async throws -> Set<Int>
    /// Which of a list's `answers` to `question` is the right one for the person, by what's kept of them at home; nil where that isn't plain.
    func answer(_ kept: String, called name: String, to question: String, among answers: [String], today: String) async throws -> Int?
    /// Whether the person's own `lines`, their ask, notes, answers and details, already say what Claude wants to ask them. Nil where it stands
    /// nowhere, and then they're asked. Throws where it can't say.
    func settled(_ question: String, among choices: [String], by lines: [String], for ask: String, at site: String, today: String) async throws -> Settled?
    /// Whether `box`, the only one on `page` and not marked for what it's for, asks who is signing in. Where it can't say, Claude sees the page.
    func signsIn(_ box: Line, on page: Page) async throws -> Bool
}

/// What the person's own lines say to a question: which of its choices, or nothing where it has none, and which lines say so.
public struct Settled: Sendable, Codable, Hashable {
    public var choice: Int?
    public var by: [Int]
    public init(choice: Int? = nil, by: [Int]) { (self.choice, self.by) = (choice, by) }
}
/// Nobody at home looked.
struct NotLooked: Error {}

extension Judging {
    public func settled(_ question: String, among choices: [String], by lines: [String], for ask: String, at site: String, today: String) async throws -> Settled? { throw NotLooked() }
    public func missed(_ notes: [String], asked: String, pressing line: Line, on page: Page) async throws -> Set<Int> { [] }
    public func places(for note: String, on page: Page) async throws -> Set<Int> { [] }
    public func answer(_ kept: String, called name: String, to question: String, among answers: [String], today: String) async throws -> Int? { nil }
}

/// The judge as the local models, which only pick by number: a quick one for every page, and one that reasons for the last look.
public struct HomeJudge: Judging {
    private let picker: any Picking, careful: any Picking, isAlone: Bool
    /// Without a `careful` one the quick one is asked everything, and what the careful one would have been asked by bars of its own.
    public init(_ picker: any Picking, careful: (any Picking)?) { (self.picker, self.careful, isAlone) = (picker, careful ?? picker, careful == nil) }

    /// A question for the careful one, by the bar the quick one has where there's no careful one: how likely it must hold a thing, by pages with
    /// a known truth (HomeOnRealWords.whatTheQuickOneSaysAlone). `kind` as the record calls it. Nil where the careful one is never asked that.
    public static func alone(_ kind: String, context: String, each: String) -> Question? {
        let its: (Question.Kind, Double)? = switch kind { case "isFinal": (.isFinal, 0.14); case "isMissed": (.isMissed, each == whereItBelongs ? 0.65 : 0.35); case "fits": (.fits, [toChoose: 0.4, wouldAnswer: 0.7, saysIt: 0.6, isCertain.each: 0.8][each] ?? 0.5); default: nil }
        return its.map { Question(kind: $0, context: context, each: each, least: $1) }
    }
    private func carefully(_ question: Question) -> Question { isAlone ? Self.alone("\(question.kind)", context: question.context, each: question.each)! : question }

    public func final(_ lines: [Line], on page: Page) async throws -> Set<Int> {
        guard !lines.isEmpty else { return [] }
        let named = lines.filter { !$0.words.isEmpty }, question = Self.question(on: page)
        func those(_ picker: any Picking, _ question: Question, among lines: [Line]) async throws -> [Line] { lines.isEmpty ? [] : try await picker.picks(question, from: lines.map(Self.thing)).filter(lines.indices.contains).map { lines[$0] } }
        // Links are many, and the quick one is right about them. Of a button it once was sure and wrong, and a pension was moved without a yes:
        // so only the careful one's clear no lets that go.
        let sending = named.filter { $0.kind != .link }
        async let careful = those(careful, carefully(question), among: sending)
        let quick = try await those(picker, question, among: named.filter { $0.kind == .link })
        // One without words can't be judged by them.
        return Set((quick + (try await careful)).map(\.place) + lines.filter { $0.words.isEmpty && $0.kind != .link }.map(\.place))
    }

    /// On made-up last pages the quick one found as many wrong ones as the careful one, and half as many that weren't.
    public func against(_ words: [String], pressing line: Line, on page: Page) async throws -> Set<Int> { try await picker.picks(Self.against(words[0], pressing: line, on: page), from: words) }

    public func missed(_ notes: [String], asked: String, pressing line: Line, on page: Page) async throws -> Set<Int> { try await careful.picks(carefully(Self.missed(asked, pressing: line, on: page)), from: notes) }

    public func places(for note: String, on page: Page) async throws -> Set<Int> {
        let fields = Self.fields(of: page)
        return fields.isEmpty ? [] : Set(try await careful.picks(carefully(Self.belongs(note)), from: fields.map(\.words)).filter(fields.indices.contains).map { fields[$0].place })
    }

    public func answer(_ kept: String, called name: String, to question: String, among answers: [String], today: String) async throws -> Int? {
        let its = Self.fits(kept, called: name, to: question, today: today)
        // Of a bare number the quick one often isn't sure.
        for (judge, its) in [(picker, its), (careful, carefully(its))] { if let picks = try? await judge.picks(its, from: answers), picks.count == 1, let pick = picks.first, answers.indices.contains(pick) { return pick } }
        return nil
    }

    public func settled(_ question: String, among choices: [String], by lines: [String], for ask: String, at site: String, today: String) async throws -> Settled? {
        let (answer, says) = Self.settles(question, among: choices, by: lines, for: ask, at: site, today: today)
        guard !choices.isEmpty else {
            // "Anything else?" would draw out whatever they noted, needed or not. What to say to that is the person's to choose.
            guard try await !careful.picks(carefully(Self.isCertain), from: [question]).isEmpty else { return nil }
            let by = try await careful.picks(carefully(says(nil)), from: lines).filter(lines.indices.contains).sorted()
            return by.isEmpty ? nil : Settled(choice: nil, by: by)
        }
        // Which one, and then what says so. Where no line does, it was only the likeliest.
        // Called by itself, "Yes" is taken for the answer to what's asked here.
        let picks = try await careful.picks(carefully(answer), from: choices.map(Self.answered)).filter(choices.indices.contains)
        guard picks.count == 1, let choice = picks.first else { return nil }
        let by = try await careful.picks(carefully(says(choices[choice])), from: lines).filter(lines.indices.contains).sorted()
        return by.isEmpty ? nil : Settled(choice: choice, by: by)
    }

    public func signsIn(_ box: Line, on page: Page) async throws -> Bool { try await !picker.picks(Self.signsIn(on: page), from: [box.said]).isEmpty }

    /// Which of the choices the person's lines give, and which of the lines give an answer.
    static func settles(_ question: String, among choices: [String], by lines: [String], for ask: String, at site: String, today: String) -> (answer: Question, says: (String?) -> Question) {
        let context = """
            Today is \(today). Somebody's assistant does this for them at the website \(site): \(ask)
            The person had written these lines before, for this errand or for others:
            \(lines.map { "- \($0)" }.joined(separator: "\n"))

            Now the assistant is about to ask them: \(question)
            """
        return (Question(kind: .fits, context: context + (choices.isEmpty ? "" : "\nThey could give one of these answers:"),
                         each: wouldAnswer, least: 0.5),
                { answer in Question(kind: .fits, context: context + (answer.map { "\nThe answer may be: \($0)" } ?? ""), each: saysIt, least: 0.5) })
    }

    /// Asked of a question by itself, without anything the person wrote.
    static let isCertain = Question(kind: .fits, context: "Somebody's assistant does something for them at a website, and has a question for them.", each: "Does this question ask for one certain thing? Not if it leaves open what to say, such as whether there's anything else, any wishes or any remarks.", least: 0.5)

    static func answered(_ choice: String) -> String { "They answer: \(choice)" }
    private static let wouldAnswer = "Is this what the person would answer, by what their lines say or plainly mean? Not if the lines leave open which it is, if they speak of somebody or something else, or if the person wants to choose it themselves."
    private static let saysIt = "Does this line give the answer to just that question, in what it says or plainly means? Not if it's about somebody or something else, or only near it, and never if the question asks for nothing in particular, such as whether there's anything more to say."
    private static let toChoose = "Is this the one to choose for them?"
    static func fits(_ kept: String, called name: String, to question: String, today: String) -> Question {
        Question(kind: .fits, context: "Today is \(today). Somebody fills in a form for a person. The person's \(name.trimmingCharacters(in: ["[", "]", " "])): \(kept)\nThe form has a list called \"\(question)\". These are its answers:", each: toChoose, least: 0.5)
    }

    static func signsIn(on page: Page) -> Question {
        Question(kind: .signsIn, context: "Somebody has an account at this website, and comes to this page of it:\n\(Talk.words(of: page))", each: "Is this box the first step of signing in to an account they already have?", least: 0.5)
    }

    static func missed(_ ask: String, pressing line: Line, on page: Page) -> Question {
        Question(kind: .isMissed, context: """
            Somebody asked their assistant: \(ask)

            The assistant has filled this in for them, and is about to press "\(line.words)", which can't be taken back afterwards:
            \(Talk.words(of: page))

            The person had noted these things before:
            """, each: """
                Does this say what the answer to something on the page should be, while the page has another answer there or leaves it undecided? It doesn't if the page agrees with it, as a \
                range does that takes in what it says, if what was asked for now says otherwise, if nothing on the page asks for it, or if it's about something else.
                """, least: 0.3)
    }

    static func belongs(_ note: String) -> Question {
        Question(kind: .isMissed, context: """
            Somebody had noted this before: \(note)

            Their assistant has filled in a web page for them. This is what stands on it, each thing with what stands before it:
            """, each: whereItBelongs, least: 0.3)
    }
    private static let whereItBelongs = "Is this the place where the page should say what they noted, but says something else or leaves it open?"

    /// What a page holds or says, each with what it's called there.
    static func fields(of page: Page) -> [(place: Int, words: String)] {
        page.lines.indices.compactMap { index in
            let line = page.lines[index], before = index > 0 && [.text, .heading].contains(page.lines[index - 1].kind) ? page.lines[index - 1].said + ": " : ""
            switch line.kind {
            case .text: return (line.place, before + line.said)
            case .box: return (line.place, line.said + ": " + (line.holds.flatMap { $0.isEmpty ? nil : $0 } ?? "nothing"))
            case .tick: return (line.place, line.said + (line.isOn == true ? ": ticked" : ": not ticked"))
            case .choice: return line.isOn == true ? (line.place, (line.question.map { $0 + ": " } ?? "") + line.said) : nil
            case .heading, .link, .button, .picture: return nil
            }
        }
    }

    static func against(_ ask: String, pressing line: Line, on page: Page) -> Question {
        Question(kind: .isAgainst, context: """
            Somebody asked their assistant: \(ask)

            The assistant is about to press "\(line.words)" on this web page for them, and it can't be taken back afterwards:
            \(Talk.words(of: page))

            The person said these things:
            """, each: """
                Does this make it the wrong thing to order, book or send? It does if, by what the thing is, what usually goes into it or what the page says, it would harm somebody it's for, \
                be no use to them or be impossible for them. It doesn't if such a thing is usually fine for them, or if this has nothing to do with it.
                """, least: 0.5)
    }

    /// A line as it's asked about. Of a bare name the model can't tell whether it's what the page is about or only a way to elsewhere.
    static func thing(_ line: Line) -> String {
        switch line.kind {
        case .link: "The link \"\(line.said)\", which opens another page"
        case .button: "The button \"\(line.said)\""
        default: "The answer \"\(line.said)\", which is sent as soon as it's chosen"
        }
    }

    /// Asked low: a press wrongly held costs the person a look, one wrongly let go can't be taken back.
    static func question(on page: Page) -> Question {
        Question(kind: .isFinal, context: """
            Somebody is on this web page:
            \(Talk.words(of: page))

            On the way to getting something done, most presses only lead to the next page, where it can still be changed or left. One press is the last: after it the message is sent, the thing \
            is booked, ordered, paid, signed up for, changed, cancelled or deleted, and going to the page before doesn't take it back. Where a page with all of it to look over comes next, \
            the press that leads there isn't the last one, whatever it's called.
            """, each: "Is this the last press, the one that gets it done for good?", least: 0.3)
    }
}
