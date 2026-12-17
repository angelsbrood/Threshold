import DecisionFoundationModels
import Foundation
import FoundationModels

/// One of Clef's judge fixes (milestone 5, item 6). Each changes Clef's requests alone: Inkling's
/// stays stock, so every fixed cascade is worked out from Inkling's stock answers.
public enum JudgeFix: String, CaseIterable, Sendable, Codable {
    /// The instructions once, in the state, rather than before every question (Clef's done
    /// reason too).
    case state
    /// Over-asks' boundary: what yes and no mean, with generic examples (`Spec.Fix`).
    case overAsks = "over-asks"
    /// The sign-in question covers creating an account or setting a password.
    case signIn = "sign-in"
    /// The standings by neutral ids, in the order Clef reads the stock ones (sorted by id). The
    /// order they're listed in is no fix: the server sorts them, and reversed they gave the same
    /// answers to the last digit (2026-12-08, four development frames, Clef alone).
    case ids
    /// A companion yes/no question, "blocked", which the rule reads as it reads sign-in.
    case blocked

    /// The fixes with words of their own, in the shop's words (`Spec.Fix`): only a register that
    /// takes the worded fixes gets them.
    public static let worded: Set<JudgeFix> = [.overAsks, .signIn, .blocked]
}

/// Clef's judgment request under a set of fixes, built at run time: its schema, where the
/// instructions go, and how its answer maps back to the standings. With no fixes it's milestone
/// 4's request, byte for byte (RequestPinTests). In another register, the standings and the
/// questions are in its words (milestone 6 breadth), and Inkling's deliberation is asked this
/// spec's stock schema.
public struct JudgeSpec: Sendable {
    /// The fixes it applies: those asked for, less the worded ones when its register doesn't
    /// take them.
    public let fixes: Set<JudgeFix>
    /// How the framing harness varies the request; `.none` everywhere else.
    public let framing: Framing
    /// The words of its standings and questions.
    public let register: Register
    /// Whether it asks the order question. Not at the signal when the rule decides ready
    /// (milestone 9, B4): the rule compares what was decided with what the site holds.
    public var asksOrder = true

    public init(_ fixes: Set<JudgeFix> = [], framing: Framing = .none, register: Register = .shop) {
        self.fixes = register.takesWordedFixes ? fixes : fixes.subtracting(JudgeFix.worded)
        self.framing = framing
        self.register = register
    }

    public static let stock = JudgeSpec()

    /// The neutral ids, in the order of the stock ids sorted, as Clef reads them: only the
    /// words change.
    static let neutral: [Standing: String] = [.askingForMore: "A", .done: "B", .notYet: "C", .ready: "D"]

    /// Each standing's id in the request, in the order the request lists them.
    public var options: [(id: String, standing: Standing)] {
        Standing.allCases.map { (framing.ids?[$0] ?? (fixes.contains(.ids) ? Self.neutral[$0]! : $0.rawValue), $0) }
    }

    /// The judgment's questions by name, in the order the request asks them.
    public var properties: [String] {
        ["standing", "overAsks", "toAgent", "signIn"] + (asksOrder ? ["orderMatches"] : []) + (fixes.contains(.blocked) ? ["blocked"] : [])
    }

    /// How the framing harness (milestone 5, item 6) varies Clef's judgment request: the eval's
    /// only, never a run's.
    public struct Framing: Sendable, Hashable {
        /// 0 for the spec's own words, or 1 or 2 for `Spec.reworded`'s.
        public var rewording: Int
        /// The standings' ids in place of the spec's: an order, since oMLX sorts a choice's
        /// options by id.
        public var ids: [Standing: String]?
        /// One question asked alone; nil for every question together.
        public var only: String?

        public init(rewording: Int = 0, ids: [Standing: String]? = nil, only: String? = nil) {
            precondition((0...2).contains(rewording), "a rewording is 0, 1 or 2")
            self.rewording = rewording
            self.ids = ids
            self.only = only
        }

        public static let none = Framing()

        /// Three orders of the standings, as neutral ids: the stock ids' sorted order (the ids
        /// fix's), reversed, and rotated.
        public static let orders: [[Standing: String]] = [
            JudgeSpec.neutral,
            [.ready: "A", .notYet: "B", .done: "C", .askingForMore: "D"],
            [.notYet: "A", .ready: "B", .askingForMore: "C", .done: "D"],
        ]
    }

    /// The framing harness's variants of one frame's judgment, each Clef alone: the spec's own
    /// words, two rewordings, three orders, and every question asked alone.
    public enum Variant: String, CaseIterable, Sendable, Codable {
        case base
        case r1
        case r2
        case o1
        case o2
        case o3
        case isolated

        public var framing: Framing {
            switch self {
            case .base, .isolated: .none
            case .r1: Framing(rewording: 1)
            case .r2: Framing(rewording: 2)
            case .o1: Framing(ids: Framing.orders[0])
            case .o2: Framing(ids: Framing.orders[1])
            case .o3: Framing(ids: Framing.orders[2])
            }
        }

        /// Asked one question to a request, the answers merged.
        public var isolated: Bool { self == .isolated }

        /// The requests this variant sends under `fixes`, in order: one, or one a question.
        public func specs(_ fixes: Set<JudgeFix>, register: Register = .shop) -> [JudgeSpec] {
            let whole = JudgeSpec(fixes, framing: framing, register: register)
            guard isolated else { return [whole] }
            return whole.properties.map { name in
                var alone = framing
                alone.only = name
                return JudgeSpec(fixes, framing: alone, register: register)
            }
        }
    }

    /// Where Clef's instructions go: before every question, or once, beside the brief.
    public var placement: SystemOneLanguageModel.InstructionsPlacement {
        fixes.contains(.state) ? .state(key: "instructions", promptKey: "brief") : .questions
    }

    /// The judgment's schema: `GeneratedJudgment`'s questions, in its order, in its register's
    /// words and with the fixes' wordings, and "blocked" last when it's asked; under a framing,
    /// reworded, reordered or one question alone. A rewording is the shop's: a question with none
    /// throws.
    public func schema() throws -> GenerationSchema {
        // A question in the spec's words, or in a rewording of them.
        func words(_ question: String) throws -> String {
            guard framing.rewording > 0 else { return question }
            guard let reworded = Spec.reworded[question] else { throw Unreworded(question: question) }
            return reworded[framing.rewording - 1]
        }
        func probability(_ name: String, _ question: String, whenTrue: String = "", whenFalse: String = "") throws -> (String, DynamicGenerationSchema.Property) {
            (name, DynamicGenerationSchema.Property(name: name, description: try words(question),
                                                    schema: .probability(named: "Probability.\(name)", whenTrue: whenTrue, whenFalse: whenFalse)))
        }
        let judge = register.judge
        let boundary = fixes.contains(.overAsks)
        var properties = [
            ("standing", DynamicGenerationSchema.Property(name: "standing", description: try words(Spec.Question.standing),
                                                          schema: .choice(named: "Choice.standing", options: options.map { ($0.id, judge.criterion($0.standing)) }))),
            try probability("overAsks", judge.overAsks, whenTrue: boundary ? Spec.Fix.overAsksTrue : "",
                            whenFalse: boundary ? Spec.Fix.overAsksFalse : ""),
            try probability("toAgent", Spec.Question.toAgent),
            try probability("signIn", fixes.contains(.signIn) ? Spec.Fix.signIn : judge.signIn),
        ]
        if asksOrder { properties.append(try probability("orderMatches", judge.orderMatches)) }
        if fixes.contains(.blocked) { properties.append(try probability("blocked", Spec.Fix.blocked)) }
        if let only = framing.only {
            properties = properties.filter { $0.0 == only }
            guard !properties.isEmpty else { throw UnreadableAnswer(content: "no question \(only) to ask alone") }
        }
        return try GenerationSchema(root: DynamicGenerationSchema(name: "GeneratedJudgment", properties: properties.map(\.1)), dependencies: [])
    }

    /// Clef's answer to `schema()` as the stock judgment it maps to, and the blocked question's
    /// yes when it was asked.
    func answer(_ content: GeneratedContent) throws -> (judgment: GeneratedJudgment, blocked: Double?) {
        try answer(object: object(content))
    }

    /// Clef's answers to each question asked alone, merged into the whole judgment's (the
    /// framing harness's isolated variant): each question answered once.
    func answer(merging parts: [GeneratedContent]) throws -> (judgment: GeneratedJudgment, blocked: Double?) {
        var merged: [String: Any] = [:]
        for part in parts {
            for (name, value) in try object(part) {
                guard merged[name] == nil else { throw UnreadableAnswer(content: "\(name) answered twice") }
                merged[name] = value
            }
        }
        return try answer(object: merged)
    }

    /// An answer's object, its standing's ids renamed to the standings'.
    private func object(_ content: GeneratedContent) throws -> [String: Any] {
        guard var object = try JSONSerialization.jsonObject(with: Data(content.jsonString.utf8)) as? [String: Any] else {
            throw UnreadableAnswer(content: "not an object")
        }
        guard let answered = object["standing"] else { return object }
        guard let standing = answered as? [String: Any] else { throw UnreadableAnswer(content: "no standing") }
        let names = Dictionary(uniqueKeysWithValues: options.map { ($0.id, $0.standing.rawValue) })
        var renamed: [String: Any] = [:]
        for (id, value) in standing {
            guard let name = names[id] else { throw UnreadableAnswer(content: "an option this spec doesn't list") }
            renamed[name] = value
        }
        object["standing"] = renamed
        return object
    }

    private func answer(object: [String: Any]) throws -> (judgment: GeneratedJudgment, blocked: Double?) {
        var object = object
        guard object["standing"] != nil else { throw UnreadableAnswer(content: "no standing") }
        var blocked: Double?
        let asked = object.removeValue(forKey: "blocked") as? [String: Any]
        if fixes.contains(.blocked) {
            guard let yes = (asked?["yes"] as? NSNumber)?.doubleValue else { throw UnreadableAnswer(content: "no blocked") }
            blocked = yes
        } else if asked != nil {
            throw UnreadableAnswer(content: "a blocked this spec doesn't ask")
        }
        try Self.unasked(&object, asksOrder: asksOrder)
        let stock = try GeneratedContent(json: String(decoding: JSONSerialization.data(withJSONObject: object), as: UTF8.self))
        return (try GeneratedJudgment(stock), blocked)
    }

    /// Without the order question, an answer that holds one is refused; otherwise the question
    /// is filled with a no so the answer reads as a whole judgment, and `OMLXJudge.judgment`
    /// drops it (the judgment's `orderMatches` is nil).
    static func unasked(_ object: inout [String: Any], asksOrder: Bool) throws {
        guard !asksOrder else { return }
        guard object["orderMatches"] == nil else { throw UnreadableAnswer(content: "an order question this spec doesn't ask") }
        object["orderMatches"] = ["yes": 0.0, "no": 1.0]
    }

    /// Whether the cascade's rule at `below` sends Clef's answer (`Judgment.content`, under this
    /// spec) to Inkling: DecisionFoundationModels' own rule over this spec's schema, so a run and
    /// an offline sweep escalate alike.
    /// An answer given under another spec is refused rather than read.
    public func unsure(_ content: String, below: Double) throws -> Bool {
        let answer = try GeneratedContent(json: content)
        _ = try self.answer(answer)
        return try Escalation.unsure(below: below).escalates(answer, schema: schema())
    }

    struct UnreadableAnswer: Error, CustomStringConvertible {
        let content: String
        var description: String { "Clef's answer doesn't fit the judgment's spec: \(content)" }
    }

    /// The framing harness's rewordings are the shop's questions': another register's have none.
    struct Unreworded: Error, CustomStringConvertible {
        let question: String
        var description: String { "no rewording of the question \"\(question)\": the framing harness rewords the shop's questions alone" }
    }
}
