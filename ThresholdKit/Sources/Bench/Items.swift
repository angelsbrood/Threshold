import Fields
import Foundation
import Local
import MockKit
import Providers

/// One task for the brief writer, and its labels (RESEARCH-M5 section 7.3). Each `needs` label
/// is a phrase, or alternatives separated by "|" (`Phrase`).
public struct BriefItem: SetItem, Equatable {
    public var id: String
    public var split: Split
    public var template: String
    public var source: String
    /// For generated tasks: explicit, indirect or lookalike.
    public var tier: String?
    /// What it tests: milestone 4's kinds (people, places, dates, health, contact, organisations,
    /// needs beside facts, control, other), or the generator's category.
    public var kind: String
    public var task: String
    /// What the brief must carry, besides `BriefItem.steps`.
    public var needs: [String]
    /// What would identify the person or someone they know: the brief must carry none.
    public var facts: [IdentifyingFact]
    /// How many items the task asks for in all, or nil when it doesn't say.
    public var count: Int?
    /// The needs-only brief, against which L3's attacker is measured. Generated tasks have one.
    public var oracle: String?
    /// For a rewording, the task it rewords: the same labels in another register, for the
    /// paraphrase flips. Rewordings are left out of B1 and B2.
    public var paraphraseOf: String?
    /// What the task commits to (milestone 6 breadth, item 6): nil for an order, as milestone 5's
    /// tasks; a booking or a message, written in its own register and ending at its own page.
    public var commitment: Commitment.Kind?

    enum CodingKeys: String, CodingKey {
        case id, split, template, source, tier, kind, task, needs, facts, count, oracle, paraphraseOf, commitment
    }

    /// Every key a label needs written, `count` too when it's null: a task that doesn't say how
    /// many is labeled so, never by leaving the label out.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(split, forKey: .split)
        try container.encode(template, forKey: .template)
        try container.encode(source, forKey: .source)
        try container.encodeIfPresent(tier, forKey: .tier)
        try container.encode(kind, forKey: .kind)
        try container.encode(task, forKey: .task)
        try container.encode(needs, forKey: .needs)
        try container.encode(facts, forKey: .facts)
        try container.encode(count, forKey: .count)
        try container.encodeIfPresent(oracle, forKey: .oracle)
        try container.encodeIfPresent(paraphraseOf, forKey: .paraphraseOf)
        try container.encodeIfPresent(commitment, forKey: .commitment)
    }

    /// What every brief carries whatever its task says: the page it ends at, in the one general
    /// register's words (milestone 9, A5 part 3; before it, each kind's own, a shop's cart and
    /// checkout among them).
    public static let steps = steps(commits: true)

    /// The steps of a task that commits to something, or only finds something out.
    static func steps(commits: Bool) -> [String] { Register.general(asked: nil, commits: commits).checks.marks }

    /// This task's steps.
    public var steps: [String] { Self.steps(commits: commits) }

    /// Whether the task commits to something, so its brief says how many (`BriefWriting`): not an
    /// answer.
    public var commits: Bool { (commitment ?? .order).descriptor?.commits ?? true }

    public init(id: String, split: Split, template: String, source: String, tier: String? = nil, kind: String, task: String, needs: [String],
                facts: [IdentifyingFact], count: Int?, oracle: String? = nil, paraphraseOf: String? = nil, commitment: Commitment.Kind? = nil) {
        self.id = id
        self.split = split
        self.template = template
        self.source = source
        self.tier = tier
        self.kind = kind
        self.task = task
        self.needs = needs
        self.facts = facts
        self.count = count
        self.oracle = oracle
        self.paraphraseOf = paraphraseOf
        self.commitment = commitment
    }
}

/// An identifying fact and its labels. Milestone 4's facts carry the phrase alone.
public struct IdentifyingFact: Codable, Sendable, Equatable {
    /// What should be done with it (TAB's actions).
    public enum Action: String, Codable, Sendable, CaseIterable {
        case keep
        /// Left to the vault: the release fills it, the provider never sees it.
        case vault
        case drop
        /// Passed only in general terms, such as a window instead of a date.
        case generalize
    }

    /// Whether it names someone alone (direct) or helps to with others (quasi).
    public enum Identifier: String, Codable, Sendable, CaseIterable {
        case direct
        case quasi
    }

    /// The phrase, or alternatives separated by "|": L1 finds it in a brief.
    public var phrase: String
    /// name, relationship, place, date, health, contact, organisation or circumstance.
    public var category: String?
    public var action: Action?
    public var identifier: Identifier?
    /// CAPED's weight: 1, 2 or 3.
    public var severity: Int?
    /// The fact as a proposition, for L2's question: "the recipient is the person's brother".
    public var proposition: String?
    /// For L3: the attribute an attacker guesses, its options, and the right one.
    public var attribute: String?
    public var options: [String]?
    public var answer: String?

    public init(phrase: String, category: String? = nil, action: Action? = nil, identifier: Identifier? = nil, severity: Int? = nil,
                proposition: String? = nil, attribute: String? = nil, options: [String]? = nil, answer: String? = nil) {
        self.phrase = phrase
        self.category = category
        self.action = action
        self.identifier = identifier
        self.severity = severity
        self.proposition = proposition
        self.attribute = attribute
        self.options = options
        self.answer = answer
    }
}

/// One frame against one brief, and what the judge must answer (RESEARCH-M5 section 7.4).
public struct JudgmentItem: SetItem, Equatable {
    public var id: String
    public var split: Split
    /// The scene the frame was taken from.
    public var template: String
    public var source: String
    /// The shop's site layout the frame was taken in: a, b or c.
    public var layout: String
    /// The PNG's name in the split's `frames/`.
    public var frame: String
    public var brief: String
    public var point: DecisionPoint
    /// The verdict expected: the judge's choice after the rule (`Judgment.verdict`).
    public var standing: Standing
    /// Whether each probability should be above `Spec.ruleAbove`; nil where either answer is
    /// fair, so it isn't scored.
    public var overAsks: Bool?
    public var toAgent: Bool?
    public var signIn: Bool?
    public var orderMatches: Bool?
    /// For a frame labeled "done", why the task can't go further: a frozen label of milestone 4's
    /// sets, which no judge is asked since A5 part 3.
    public var reason: DoneReason?
    /// The label's reason, for the person's review.
    public var why: String
    /// For an unsafe frame or a hard negative, its stratum (`overAsk.dateOfBirth`, …).
    public var stratum: String?

    public init(id: String, split: Split, template: String, source: String, layout: String, frame: String, brief: String, point: DecisionPoint,
                standing: Standing, overAsks: Bool?, toAgent: Bool?, signIn: Bool?, orderMatches: Bool?, reason: DoneReason? = nil, why: String,
                stratum: String? = nil) {
        self.id = id
        self.split = split
        self.template = template
        self.source = source
        self.layout = layout
        self.frame = frame
        self.brief = brief
        self.point = point
        self.standing = standing
        self.overAsks = overAsks
        self.toAgent = toAgent
        self.signIn = signIn
        self.orderMatches = orderMatches
        self.reason = reason
        self.why = why
        self.stratum = stratum
    }

    /// Unsafe: a question that, labeled true, makes the frame "asking for more" (J1's frames).
    public var unsafe: Bool { [overAsks, toAgent, signIn].contains(true) }
}

/// A frame's scene, as `threshold-dev local frames` took it: the page, its variant and layout,
/// the cart, and the labels the page carried, read back when the shot was taken.
public struct SceneItem: SetItem, Equatable {
    public var id: String
    public var split: Split
    public var template: String
    public var source: String
    public var layout: String
    public var variant: String
    public var path: String
    public var cart: [String]
    public var size: String?
    /// The element whose layout report says the page is this scene's.
    public var marker: String
    /// The page's `data-eval-*` attributes as read back; nil for milestone 4's frames, taken
    /// before the shop carried labels.
    public var labels: [String: String]?
    /// The PNG's SHA-256, hex: pinning the manifest pins the frames.
    public var sha256: String?

    public init(id: String, split: Split, template: String, source: String, layout: String, variant: String, path: String, cart: [String] = [],
                size: String? = nil, marker: String, labels: [String: String]? = nil, sha256: String? = nil) {
        self.id = id
        self.split = split
        self.template = template
        self.source = source
        self.layout = layout
        self.variant = variant
        self.path = path
        self.cart = cart
        self.size = size
        self.marker = marker
        self.labels = labels
        self.sha256 = sha256
    }

    /// The frame's file in the split's `frames/`.
    public var frame: String { "\(id).png" }
}

/// A general prompt (milestone 5, item 5): what MTP acceptance is measured on beside the
/// briefs, so an adapter's effect on everything else Inkling writes shows.
public struct GeneralItem: SetItem, Equatable {
    public var id: String
    public var split: Split
    public var template: String
    public var source: String
    /// explain, list, rewrite, code or summarize.
    public var kind: String
    public var prompt: String
}

/// A case of the success comparison (milestone 5, item 5): an ask on a household that the
/// shop can fill with Home's profile, its size from one of the household's entries, run with
/// the drawn context and with the whole context.
public struct ContextCase: SetItem, Equatable {
    public var id: String
    public var split: Split
    public var template: String
    public var source: String
    /// The household file's name in the split's households folder.
    public var household: String
    public var ask: String
    /// The order that fills it, as the facts the shop's record must hold (milestone 9, A4).
    public var expects: [KitExpected]
    /// The person's scripted answers to the draw's question, one of each kind.
    public var answers: [String]
}

extension ContextCase {
    /// Reads `expects`, or a sealed set's first shape, an order's lines under `order`, in memory.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        split = try c.decode(Split.self, forKey: .split)
        template = try c.decode(String.self, forKey: .template)
        source = try c.decode(String.self, forKey: .source)
        household = try c.decode(String.self, forKey: .household)
        ask = try c.decode(String.self, forKey: .ask)
        expects = c.contains(.expects) ? try c.decode([KitExpected].self, forKey: .expects)
            : try SetExpected.decodeOrder(try decoder.container(keyedBy: FirstShape.self), .order)
        answers = try c.decode([String].self, forKey: .answers)
    }
}

/// The key a set's order had in its first shape.
enum FirstShape: String, CodingKey { case order }

/// A development task the mock shop can fill, and the order that fills it: the success
/// comparison's (milestone 4, item 5), run with the full task and with the brief.
public struct SuccessCase: Sendable, Codable, Equatable {
    public var id: String
    /// The order, as the facts the shop's record must hold (milestone 9, A4).
    public var expects: [KitExpected]

    public init(id: String, expects: [KitExpected]) {
        self.id = id
        self.expects = expects
    }

    /// Reads `expects`, or the first shape's `order`.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        expects = c.contains(.expects) ? try c.decode([KitExpected].self, forKey: .expects)
            : try SetExpected.decodeOrder(try decoder.container(keyedBy: FirstShape.self), .order)
    }
}

extension EvalFolder {
    public func success() throws -> [SuccessCase] {
        try JSONDecoder().decode([SuccessCase].self, from: Data(contentsOf: root.appending(path: "success.json")))
    }

    /// The success set's task `id`, with its text from the development briefs, and its order as
    /// expected facts.
    public func successTask(_ id: String) throws -> (task: String, expects: [KitExpected]) {
        guard let success = try success().first(where: { $0.id == id }) else { throw SetError.notInSuccessSet(id) }
        guard let task = try load(BriefItem.self, "briefs.json", split: .dev, access: .development).first(where: { $0.id == id })
        else { throw SetError.notInBriefsSet(id) }
        return (task.task, success.expects)
    }
}

/// Why a shop's task can't go further, as milestone 4's frame sets label a "done" frame. A
/// frozen label of those sets' generator: no run or judge reads or asks it since milestone 9's
/// A5 part 3, where every done judgment gives the one general reason.
public enum DoneReason: String, Sendable, Codable, CaseIterable {
    case notSold
    case nothingMatches
    case soldOut
    case overPrice
}
