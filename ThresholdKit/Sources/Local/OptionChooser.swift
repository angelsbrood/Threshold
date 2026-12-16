import DecisionFoundationModels
import Foundation
import FoundationModels

// Milestone 8, C3: a choice on a page behind a sign-in that the agent can't read (its options
// aren't all listed words) is the local layer's to make, inside the trust domain, from the
// person's ask: the reason for a visit, a doctor by their focus, a ticket type. The page's words
// reach Clef over its own wire on loopback, before any handoff, and never a released value
// (row 14). When nothing clearly fits, the person picks on the phone.

/// What a chooser picked: the probability of each option, in order, and of none.
public struct OptionChoice: Sendable, Equatable, Codable {
    public var options: [Double]
    public var none: Double

    public init(options: [Double], none: Double) {
        self.options = options
        self.none = none
    }

    /// The least probability a pick needs, above none's: below it the person picks.
    public static let least = 0.5

    /// The option picked: the likeliest, when it's at least `least` and above none; else nil.
    public var picked: Int? {
        guard let best = options.indices.max(by: { options[$0] < options[$1] }), options[best] >= Self.least, options[best] > none else { return nil }
        return best
    }
}

public protocol OptionChooser: Sendable {
    var name: String { get }
    /// `question` is the heading above the options on the page, or empty.
    func choose(ask: String, question: String, options: [String]) async throws -> OptionChoice
}

/// The chooser's words to Clef (a new configuration: nothing pinned changes).
public enum OptionSpec {
    public static let instructions = """
        You choose for a person on a website they asked you to use. The site offers options. Choose the one option that \
        fits what the person asked for, or none when no option fits or when the ask doesn't say enough to tell the \
        options apart.
        """
    public static let question = "Which option fits what the person asked for?"
    public static let none = "None: no option fits, or the ask doesn't tell them apart."
}

/// Clef, through the local layer's wire.
public struct OMLXOptionChooser: OptionChooser {
    public let name: String
    private let clef: SystemOneLanguageModel
    /// Held for as long as the chooser is.
    private let wire: LocalWire

    public init(models: OMLXModels, key: String, wire: LocalWire) {
        self.wire = wire
        name = models.decision
        clef = SystemOneLanguageModel(name: models.decision, url: models.endpoint, apiKey: key, server: .omlx,
                                      instructionsPlacement: .state(key: "instructions"), additionalHeaders: wire.headers,
                                      urlSessionConfiguration: LocalWire.configuration)
    }

    public func choose(ask: String, question: String, options: [String]) async throws -> OptionChoice {
        let ids = options.indices.map { String(format: "o%02d", $0 + 1) }
        let text = (["Ask: \(ask)"] + (question.isEmpty ? [] : ["On the page: \(question)"]) + ["Options:"]
            + zip(ids, options).map { "\($0) \($1)" }).joined(separator: "\n")
        let choices = ids.map { (name: $0, criterion: "") } + [(name: "none", criterion: OptionSpec.none)]
        let schema = try GenerationSchema(root: DynamicGenerationSchema(name: "Option", properties: [
            .init(name: "option", description: OptionSpec.question, schema: .choice(named: "option_choice", options: choices)),
        ]), dependencies: [])
        let session = LanguageModelSession(model: clef, instructions: OptionSpec.instructions)
        let content = try await session.respond(to: text, schema: schema).content
        let choice = try content.value(GeneratedContent.self, forProperty: "option")
        return OptionChoice(options: try ids.map { try choice.value(Double.self, forProperty: $0) }, none: try choice.value(Double.self, forProperty: "none"))
    }
}

/// The stand-in chooser, no model: the option sharing the most words with the ask, when one
/// alone shares the most; else none. Threshold's own code, for the stand-ins' runs.
public struct ScriptedOptionChooser: OptionChooser {
    public let name = "the stand-in (the option sharing the most of the ask's words)"

    public init() {}

    public func choose(ask: String, question: String, options: [String]) async throws -> OptionChoice {
        let asked = Self.words(ask)
        let shared = options.map { Self.words($0).intersection(asked).count }
        guard let most = shared.max(), most > 0, shared.filter({ $0 == most }).count == 1 else {
            return OptionChoice(options: options.map { _ in 0 }, none: 1)
        }
        return OptionChoice(options: shared.map { $0 == most ? 1 : 0 }, none: 0)
    }

    /// Lower-case words of three letters or more, a plural's s taken off.
    static func words(_ text: String) -> Set<String> {
        var words = Set<String>()
        for piece in text.lowercased().split(whereSeparator: { !$0.isLetter }) where piece.count >= 3 {
            let word = String(piece)
            words.insert(word.count > 3 && word.hasSuffix("s") ? String(word.dropLast()) : word)
        }
        return words
    }
}
