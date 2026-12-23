import DecisionFoundationModels
import Fields
import Foundation
import FoundationModels

// Milestone 9, B4 (the planner, 2026-12-23): on a site that commits to nothing, whether the page
// the agent stopped on answers what was asked. The judge's word alone let a page about another
// product reach the card, and no decided fact need contradict such a page. Clef scores it from the
// site's own record of the page, which is what the card would show; `threshold-dev local eval
// found` measures it.

/// How a page stands to what was asked, as scored.
public struct AnswerReading: Sendable, Equatable, Codable {
    public enum Page: String, Sendable, Codable, CaseIterable {
        /// It states what was asked, for the very thing it was asked about.
        case answers
        /// It's about something else, or another one of the same kind.
        case another
        /// It's about the right thing and doesn't say.
        case silent
    }

    /// The probability of each.
    public var answers: Double
    public var another: Double
    public var silent: Double

    public init(answers: Double, another: Double, silent: Double) {
        self.answers = answers
        self.another = another
        self.silent = silent
    }

    /// The page answers from a score of `AnswerSpec.line`; under it, the likelier of the other two.
    public var page: Page {
        if answers >= AnswerSpec.line { return .answers }
        return another >= silent ? .another : .silent
    }
}

/// What the reader is given: the ask, what the person's notes settled for it, the site as the site
/// book describes it, and the page as the site's records state it, as it would reach the card.
public struct AnswerQuestion: Sendable, Equatable {
    public var ask: String
    /// The decided facts that came from the person's notes: what the ask's own words don't say.
    public var noted: [DecidedFact]
    /// "Name: line".
    public var site: String?
    public var page: Answer
    /// The names of all the site's pages, as its records list them, this one among them. Never what
    /// another page states: that would answer from the site's own data.
    public var pages: [String]

    public init(ask: String, noted: [DecidedFact] = [], site: String? = nil, page: Answer, pages: [String] = []) {
        self.ask = ask
        self.noted = noted
        self.site = site
        self.page = page
        self.pages = pages
    }

    /// The names of the pages beside this one.
    var others: [String] { pages.filter { $0 != page.subject } }

    /// The request's text: a line each, whatever breaks the values hold.
    public var text: String {
        func line(_ words: String) -> String { words.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        return ([line("Ask: \(ask)")] + (noted.isEmpty ? [] : [line("From the person's notes: " + noted.map(FactLines.line).joined(separator: "; "))])
            + (site.map { [line("The site: \($0)")] } ?? [])
            + (others.isEmpty ? [] : [line("The site's other pages: " + others.joined(separator: "; "))]) + [line("The page: \(page.subject)")]
            + page.facts.map { line("\($0.label): \($0.value.shown)") }).joined(separator: "\n")
    }
}

/// Reads whether a page answers what was asked.
public protocol AnswerReader: Sendable {
    var name: String { get }
    func read(_ question: AnswerQuestion) async throws -> AnswerReading
}

/// The reader's words. They name no trade, no kind of site and nothing a page states.
public enum AnswerSpec {
    /// The probability from which the page answers.
    public static let line = 0.59

    public static let instructions = """
        A person asked their assistant to find something out on a website, and the assistant stopped on one of its pages. \
        Go by what the page states, never by what's likely.
        """
    public static let question = "Does the page tell the person what they asked?"
    /// `beside`: whether the case names the site's other pages, so one of them can be the one meant.
    public static func criterion(_ page: AnswerReading.Page, beside: Bool) -> String {
        switch page {
        case .answers: """
            Yes: it states what was asked, or something that settles it, for the very thing the person asked about. No, none \
            or never is an answer too.
            """
        case .another where beside: """
            It's the wrong page: it's about something else, or about another one of the same kind, and another of the \
            site's pages is the one the person asked about.
            """
        case .another: "It's the wrong page: it's about something else, or about another one of the same kind."
        case .silent: "It doesn't say: it's about the right thing, and nothing it states settles what was asked."
        }
    }

    /// Every word the request carries but the case's, and the line: what a pass's configuration names.
    public static let words = [instructions, question] + AnswerReading.Page.allCases.map { "\($0.rawValue): \(criterion($0, beside: true))" }
        + ["another, alone: \(criterion(.another, beside: false))", "\(line)"]
}

/// Clef, through the local layer's wire: one `/v1/systemone` request.
public struct OMLXAnswerReader: AnswerReader {
    public let name: String
    private let clef: SystemOneLanguageModel
    /// Held for as long as the reader is.
    private let wire: LocalWire

    public init(models: OMLXModels, key: String, wire: LocalWire) {
        self.wire = wire
        name = models.decision
        clef = SystemOneLanguageModel(name: models.decision, url: models.endpoint, apiKey: key, server: .omlx,
                                      instructionsPlacement: .state(key: "instructions"), additionalHeaders: wire.headers,
                                      urlSessionConfiguration: LocalWire.configuration)
    }

    public func read(_ question: AnswerQuestion) async throws -> AnswerReading {
        let ways = AnswerReading.Page.allCases.map { (name: $0.rawValue, criterion: AnswerSpec.criterion($0, beside: !question.others.isEmpty)) }
        let schema = try GenerationSchema(root: DynamicGenerationSchema(name: "Page", properties: [
            .init(name: "page", description: AnswerSpec.question, schema: .choice(named: "page_choice", options: ways)),
        ]), dependencies: [])
        let session = LanguageModelSession(model: clef, instructions: AnswerSpec.instructions)
        let page = try await session.respond(to: question.text, schema: schema).content.value(GeneratedContent.self, forProperty: "page")
        func way(_ way: AnswerReading.Page) throws -> Double { try page.value(Double.self, forProperty: way.rawValue) }
        return AnswerReading(answers: try way(.answers), another: try way(.another), silent: try way(.silent))
    }
}

/// The stand-in, no model: every page answers but those it's told, by name, are another or silent.
public struct ScriptedAnswerReader: AnswerReader {
    public let name = "the stand-in (every page but those it's told)"
    private let another: Set<String>
    private let silent: Set<String>

    public init(another: Set<String> = [], silent: Set<String> = []) {
        self.another = another
        self.silent = silent
    }

    public func read(_ question: AnswerQuestion) async throws -> AnswerReading {
        let page: AnswerReading.Page = another.contains(question.page.subject) ? .another : silent.contains(question.page.subject) ? .silent : .answers
        return AnswerReading(answers: page == .answers ? 1 : 0, another: page == .another ? 1 : 0, silent: page == .silent ? 1 : 0)
    }
}
