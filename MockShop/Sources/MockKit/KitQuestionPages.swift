import Foundation

/// When a question is asked, or a record's fact held (milestone 9): only after one of these answers
/// to a choice asked on an earlier page. JSON: `{"question": "reason", "is": ["Contest it"]}`.
public struct KitWhen: Sendable, Codable, Equatable {
    public var question: String
    public var answers: [String]

    enum CodingKeys: String, CodingKey, CaseIterable {
        case question, answers = "is"
    }

    public init(_ question: String, is answers: [String]) {
        self.question = question
        self.answers = answers
    }

    public init(from decoder: any Decoder) throws {
        let c = try Strict.container(decoder, known: Set(CodingKeys.allCases.map(\.rawValue)))
        question = try c.get("question")
        answers = try c.get("is")
    }

    public func holds(_ given: [String: String]) -> Bool {
        given[question].map(answers.contains) ?? false
    }
}

/// A site's pages of questions (milestone 9): up to `mostQuestionPages`, one after another, once
/// what they're about is chosen. A page asks its questions together; what a page's answers bring on
/// is asked on a later one, since the kit's pages have no script; a page with nothing to ask is
/// passed over. What's asked, what counts as answered and where a page leads are read here by the
/// site, its walk and its check.
extension KitSpec {
    public static let mostQuestionPages = 4

    public var questionPages: [[KitQuestion]] {
        pages.compactMap { if case .questions(let questions) = $0 { questions } else { nil } }
    }

    /// Whether its questions are what's chosen first: a form about an item, opened from its page.
    /// Else they follow a choice, a message or an action.
    public var startsWithQuestions: Bool {
        actions.isEmpty && pages.lazy.compactMap(\.of).first == .questions
    }

    /// The questions each page asks of someone who has answered `given`. A question that's no longer
    /// asked brings on no other.
    public func asked(_ given: [String: String]) -> [[KitQuestion]] {
        var counted: [String: String] = [:]
        return questionPages.map { page in
            let asked = page.filter { $0.when?.holds(counted) ?? true }
            for question in asked { counted[question.id] = given[question.id] }
            return asked
        }
    }

    /// Each question's answer that counts: those asked, and not left empty.
    func answered(_ given: [String: String]) -> [(question: KitQuestion, value: String)] {
        asked(given).joined().compactMap { question in given[question.id].flatMap { $0.isEmpty ? nil : (question, $0) } }
    }

    /// Whether every question asked that needs an answer has one.
    func isAnswered(_ given: [String: String]) -> Bool {
        asked(given).joined().allSatisfy { $0.optional == true || !(given[$0.id] ?? "").isEmpty }
    }

    /// The first page asking something not sent yet; nil when there's none.
    func unsent(_ given: [String: String]) -> Int? {
        asked(given).firstIndex { $0.contains { given[$0.id] == nil } }
    }

    /// Where someone who has answered `given` goes on to: the next page that asks something, or the
    /// commitment page.
    func onward(_ given: [String: String], item: String? = nil) -> String {
        unsent(given).map { questionPath($0, item: item) } ?? path(.review)
    }

    /// A page of questions' address, by its place from 0: the item's form for the first of a site
    /// that starts with them, else its number.
    public func questionPath(_ page: Int, item: String? = nil) -> String {
        page == 0 && startsWithQuestions ? path(.form, item: item) : "\(path(.step))/\(page + 1)"
    }

    /// Where its answers are posted.
    public func answersPath(_ page: Int) -> String {
        page == 0 && startsWithQuestions ? path(.answers) : questionPath(page)
    }

    /// Its button's id: each page's own, so a click says which page it sends.
    func continueID(_ page: Int) -> String {
        page == 0 && startsWithQuestions ? "continue" : "continue-\(page + 1)"
    }

    /// The last page someone answering `given` sends before the commitment page.
    public func lastAsked(_ given: [String: String]) -> Int? {
        asked(given).lastIndex { !$0.isEmpty }
    }

    /// What a walk with no expectation answers: each question asked that needs an answer, its first.
    func firstAnswers(on calendar: KitCalendar) -> [String: String]? {
        guard has(.questions) else { return nil }
        var given: [String: String] = [:]
        for page in questionPages {
            let asked = page.filter { $0.optional != true && $0.when?.holds(given) ?? true }
            for question in asked {
                given[question.id] = switch question.style {
                case .choice: question.choices?.first ?? ""
                case .count, .quantity: "1"
                case .text: "Yes"
                case .money: "1.00"
                case .date: firstDay(question, after: given, on: calendar) ?? ""
                }
            }
        }
        return given
    }

    /// What's wrong with its pages of questions, in a few words each.
    var questionProblems: [String] {
        var found: [String] = []
        func check(_ ok: Bool, _ problem: @autoclosure () -> String) {
            if !ok { found.append(problem()) }
        }
        check(questionPages.count <= Self.mostQuestionPages, "more than \(Self.mostQuestionPages) pages of questions")
        check(!has(.questions) || questionPages.allSatisfy { !$0.isEmpty }, "an entry of answers asks no questions")
        check(!startsWithQuestions || has(.detail), "an entry of answers starts from the item's page")
        for (page, questions) in questionPages.enumerated() {
            for question in questions {
                guard let when = question.when else { continue }
                check(follows(when, before: page), "the question \(question.id) is asked after answers to a choice that no earlier page asks")
            }
        }
        found += dateProblems
        for entry in commitment {
            guard let when = entry.when else { continue }
            check(follows(when, before: questionPages.count), "the record's \(entry.label ?? entry.from ?? "fact") is held after answers to a choice no page asks")
        }
        // Behind a sign-in the agent reads an outline and Threshold fills what it can't: choices,
        // numbers and dates, never words of its own.
        check(!isOutlined || !(needsWords || has(.message)),
              "words to write, in an answer or a message, on a site behind a sign-in or that lists advisories: nothing types words there, so make the question optional or a choice")
        return found
    }

    /// Whether a run always puts it behind the outline: an account's, its own or the household's, or
    /// advisories to check. An ask whose person keeps the pick goes there on any site.
    var isOutlined: Bool {
        account != nil || welcomesAccount || listsAdvisories
    }

    /// Whether a question someone may be asked needs words of their own.
    public var needsWords: Bool {
        questions.contains { $0.style == .text && $0.optional != true }
    }

    /// Whether `when` names a choice asked on a page before `page`, and answers it has.
    private func follows(_ when: KitWhen, before page: Int) -> Bool {
        guard let question = questionPages.prefix(page).joined().first(where: { $0.id == when.question }), !when.answers.isEmpty else { return false }
        return Set(when.answers).isSubset(of: question.choices ?? [])
    }

    /// What an ask decides that hangs on a choice, where it allows an answer to that choice that
    /// doesn't bring it on: a run that gives that answer is right, and would have nothing there.
    /// `any`, or nothing said of the choice, allows every answer; another relation, those it holds of.
    func problems(hanging expected: [KitExpected]) -> [String] {
        func entry(_ label: String) -> KitFactSpec? { commitment.first { $0.label == label } }
        func sources(_ label: String) -> [String] { entry(label)?.sources ?? questions.filter { $0.label == label }.map { "answer:\($0.id)" } }
        func problem(_ fact: KitExpected, _ when: KitWhen) -> String? {
            let said = expected.filter { sources($0.label) == ["answer:\(when.question)"] }
            let allowed = (question(when.question)?.choices ?? []).filter { choice in said.allSatisfy { $0.holds(.option(choice)) } }
            let others = allowed.filter { !when.answers.contains($0) }
            // What no allowed answer brings on is refused already: never asked, or never held.
            guard !others.isEmpty, others.count < allowed.count else { return nil }
            return "\(fact.label) is there only after \(when.answers.joined(separator: " or ")) to \(when.question), and the ask allows \(others.joined(separator: " or "))"
        }
        return expected.filter { $0.relation != .any }.flatMap { fact in
            questions.filter { sources(fact.label).contains("answer:\($0.id)") }.compactMap { $0.when.flatMap { problem(fact, $0) } }
                + [entry(fact.label)?.when.flatMap { problem(fact, $0) }].compactMap { $0 }
        }
    }

    /// What's wrong with a commitment's answers, in a few words each.
    func problems(answers given: [String: String]) -> [String] {
        var found: [String] = []
        let asked = Array(asked(given).joined())
        for question in asked {
            if let answer = given[question.id] {
                if !question.admits(answer) { found.append("\(answer.count) characters don't answer \(question.id)") }
                if isOutlined, question.style == .text { found.append("nothing types \(question.id)'s words behind the outline") }
            } else if question.optional != true {
                found.append("the entry leaves \(question.id) unanswered: expect what the ask decides, or \"any\" with what to enter when it decides nothing")
            }
        }
        for id in given.keys.sorted() where !asked.contains(where: { $0.id == id }) {
            found.append(question(id) == nil ? "the answers answer a question that isn't asked" : "\(id) isn't asked after the other answers")
        }
        return found
    }
}
