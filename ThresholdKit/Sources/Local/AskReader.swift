import DecisionFoundationModels
import Foundation
import FoundationModels

// Milestone 9, C3 and B2 (the planner, 2026-12-22 and 23): two things an ask says about itself,
// read from the ask alone before the run's room. Whether the person keeps the pick ("let me
// choose") or asks for the options, so the phone asks them about the site's items; and how the ask
// says who it's with, so one named only by what they are to the person ("my plumber") never goes
// through unseen. Clef scores both, never the ask's words; `threshold-dev local eval asks`
// measures them.

/// What an ask says about itself, as scored.
public struct AskReading: Sendable, Equatable, Codable {
    /// How an ask says who it's with: the business, person or group it's to be done with.
    public enum Counterparty: String, Sendable, Codable, CaseIterable {
        /// By a name.
        case name
        /// Only by what they are to the person.
        case role
        /// It doesn't say, or says only what kind is wanted.
        case unsaid
    }

    /// The probability that the person keeps the pick.
    public var pick: Double
    /// The probability of each way of saying who it's with.
    public var name: Double
    public var role: Double
    public var unsaid: Double

    public init(pick: Double, name: Double, role: Double, unsaid: Double) {
        self.pick = pick
        self.name = name
        self.role = role
        self.unsaid = unsaid
    }

    /// Whether the person keeps the pick for themself.
    public var keepsThePick: Bool { pick > AskSpec.line }

    /// How the ask says who it's with: by a role when that's sure enough (`AskSpec.roleLine`), else
    /// the likelier of the other two.
    public var counterparty: Counterparty {
        if role >= AskSpec.roleLine { return .role }
        return name >= unsaid ? .name : .unsaid
    }
}

/// Reads what an ask says about itself.
public protocol AskReader: Sendable {
    var name: String { get }
    func read(_ ask: String) async throws -> AskReading
}

/// The reader's words. They name no trade, no kind of site and none of an ask's words.
public enum AskSpec {
    /// The probability above which the person keeps the pick.
    public static let line = 0.5
    /// The probability from which an ask names someone only by a role. The likeliest answer isn't
    /// enough: something the person already has, a bill or a booking, with nobody named, leans to a
    /// role (26 of the 490 development asks that name none, on 2026-12-23, 2 of them this surely;
    /// the 12 that must read as one score 0.92 or more).
    public static let roleLine = 0.75

    public static let instructions = """
        A person asks their assistant to do something for them. Answer each question from what the ask itself says, never \
        from what's likely.
        """

    /// Someone who asks for the options keeps the pick too, without saying who picks: the first
    /// wording asked only for the words, and missed 5 of 20 fresh asks (2026-12-23).
    public static let pick = "Does the person keep the final pick for themself, by saying so or by asking for the options?"
    public static let keeps = """
        Yes: they say they'll be the one to pick from what the assistant finds, or they ask to have the options put before \
        them rather than one settled on for them.
        """
    public static let leaves = """
        No: they leave the pick to the assistant, say what to settle it by, say which one they want, ask only to check the \
        one chosen or to know something, or just ask for it to be done.
        """

    public static let with = """
        How does the ask say who the other side is: the business, person or group the assistant has to deal with or write to \
        for this?
        """
    public static func criterion(_ counterparty: AskReading.Counterparty) -> String {
        switch counterparty {
        case .name: "By a name: the ask gives the other side's name."
        case .role: "Only by what they are to the person: the ask means one the person already has or knows, and gives no name for them."
        case .unsaid: "It doesn't say: the ask mentions no other side, or says only what kind is wanted, where it is, or who the thing is for."
        }
    }

    /// Every word the request carries but the ask, and the lines: what a pass's configuration names.
    public static let words = [instructions, pick, keeps, leaves, with] + AskReading.Counterparty.allCases.map { "\($0.rawValue): \(criterion($0))" } + ["\(line)", "\(roleLine)"]
}

/// Clef, through the local layer's wire: both questions in one `/v1/systemone` request.
public struct OMLXAskReader: AskReader {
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

    public func read(_ ask: String) async throws -> AskReading {
        let ways = AskReading.Counterparty.allCases.map { (name: $0.rawValue, criterion: AskSpec.criterion($0)) }
        let schema = try GenerationSchema(root: DynamicGenerationSchema(name: "Ask", properties: [
            .init(name: "pick", description: AskSpec.pick, schema: .probability(named: "pick_kept", whenTrue: AskSpec.keeps, whenFalse: AskSpec.leaves)),
            .init(name: "with", description: AskSpec.with, schema: .choice(named: "with_choice", options: ways)),
        ]), dependencies: [])
        let session = LanguageModelSession(model: clef, instructions: AskSpec.instructions)
        let content = try await session.respond(to: "Ask: \(ask)", schema: schema).content
        let with = try content.value(GeneratedContent.self, forProperty: "with")
        func way(_ counterparty: AskReading.Counterparty) throws -> Double { try with.value(Double.self, forProperty: counterparty.rawValue) }
        return AskReading(pick: try content.value(GeneratedContent.self, forProperty: "pick").value(Double.self, forProperty: "yes"), name: try way(.name), role: try way(.role), unsaid: try way(.unsaid))
    }
}

/// The stand-in, no model: the asks it's told keep the pick or name someone by a role. Told none,
/// it reads every ask as saying neither.
public struct ScriptedAskReader: AskReader {
    public let name = "the stand-in (the asks it's told)"
    private let kept: Set<String>
    private let roles: Set<String>

    public init(kept: Set<String> = [], roles: Set<String> = []) {
        self.kept = kept
        self.roles = roles
    }

    public func read(_ ask: String) async throws -> AskReading {
        let role = roles.contains(ask)
        return AskReading(pick: kept.contains(ask) ? 1 : 0, name: 0, role: role ? 1 : 0, unsaid: role ? 0 : 1)
    }
}
