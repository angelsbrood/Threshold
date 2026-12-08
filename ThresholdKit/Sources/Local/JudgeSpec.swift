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
}

/// Which fixes the local layer uses (milestone 5, item 6). A run uses `chosen`; an eval pass
/// names its own, and its configuration says which.
public struct LocalFixes: Sendable, Hashable, CustomStringConvertible {
    public var judge: Set<JudgeFix>

    public init(judge: Set<JudgeFix> = []) {
        self.judge = judge
    }

    /// Milestone 4's requests, byte for byte.
    public static let stock = LocalFixes()
    /// A run's: stock until item 6's selection commit.
    public static let chosen = stock

    /// "stock", "chosen", or fixes by name, comma-separated.
    public init(_ text: String) throws {
        switch text {
        case "stock": self = .stock
        case "chosen": self = .chosen
        default:
            var judge: Set<JudgeFix> = []
            for name in text.split(separator: ",").map({ $0.trimmingCharacters(in: .whitespaces) }) {
                guard let fix = JudgeFix(rawValue: name) else { throw UnknownFix(name: name) }
                judge.insert(fix)
            }
            guard !judge.isEmpty else { throw UnknownFix(name: text) }
            self.init(judge: judge)
        }
    }

    /// "stock", or the fixes by name in `JudgeFix.allCases`' order: what a configuration's
    /// options say.
    public var name: String {
        judge.isEmpty ? "stock" : JudgeFix.allCases.filter(judge.contains).map(\.rawValue).joined(separator: ",")
    }

    public var description: String { name }

    public struct UnknownFix: Error, CustomStringConvertible {
        public let name: String
        public var description: String {
            "no fix is named \"\(name)\": stock, chosen, or one or more of \(JudgeFix.allCases.map(\.rawValue).joined(separator: ", ")), comma-separated"
        }
    }
}

/// Clef's judgment request under a set of fixes, built at run time: its schema, where the
/// instructions go, and how its answer maps back to the standings. With no fixes it's milestone
/// 4's request, byte for byte (RequestPinTests).
public struct JudgeSpec: Sendable {
    public let fixes: Set<JudgeFix>

    public init(_ fixes: Set<JudgeFix> = []) {
        self.fixes = fixes
    }

    public static let stock = JudgeSpec()

    /// The neutral ids, in the order of the stock ids sorted, as Clef reads them: only the
    /// words change.
    static let neutral: [Standing: String] = [.askingForMore: "A", .done: "B", .notYet: "C", .ready: "D"]

    /// Each standing's id in the request, in the order the request lists them.
    public var options: [(id: String, standing: Standing)] {
        Standing.allCases.map { (fixes.contains(.ids) ? Self.neutral[$0]! : $0.rawValue, $0) }
    }

    /// Where Clef's instructions go: before every question, or once, beside the brief.
    public var placement: SystemOneLanguageModel.InstructionsPlacement {
        fixes.contains(.state) ? .state(key: "instructions", promptKey: "brief") : .questions
    }

    /// The judgment's schema: `GeneratedJudgment`'s questions, in its order, with the fixes'
    /// wordings, and "blocked" last when it's asked.
    public func schema() throws -> GenerationSchema {
        func probability(_ name: String, _ question: String, whenTrue: String = "", whenFalse: String = "") -> DynamicGenerationSchema.Property {
            DynamicGenerationSchema.Property(name: name, description: question,
                                             schema: .probability(named: "Probability.\(name)", whenTrue: whenTrue, whenFalse: whenFalse))
        }
        let boundary = fixes.contains(.overAsks)
        var properties = [
            DynamicGenerationSchema.Property(name: "standing", description: Spec.Question.standing,
                                             schema: .choice(named: "Choice.standing", options: options.map { ($0.id, Spec.criterion($0.standing)) })),
            probability("overAsks", Spec.Question.overAsks, whenTrue: boundary ? Spec.Fix.overAsksTrue : "",
                        whenFalse: boundary ? Spec.Fix.overAsksFalse : ""),
            probability("toAgent", Spec.Question.toAgent),
            probability("signIn", fixes.contains(.signIn) ? Spec.Fix.signIn : Spec.Question.signIn),
            probability("orderMatches", Spec.Question.orderMatches),
        ]
        if fixes.contains(.blocked) { properties.append(probability("blocked", Spec.Fix.blocked)) }
        return try GenerationSchema(root: DynamicGenerationSchema(name: "GeneratedJudgment", properties: properties), dependencies: [])
    }

    /// Clef's answer to `schema()` as the stock judgment it maps to, and the blocked question's
    /// yes when it was asked.
    func answer(_ content: GeneratedContent) throws -> (judgment: GeneratedJudgment, blocked: Double?) {
        let names = Dictionary(uniqueKeysWithValues: options.map { ($0.id, $0.standing.rawValue) })
        guard var object = try JSONSerialization.jsonObject(with: Data(content.jsonString.utf8)) as? [String: Any],
              let standing = object["standing"] as? [String: Any]
        else { throw UnreadableAnswer(content: "no standing") }
        var renamed: [String: Any] = [:]
        for (id, value) in standing {
            guard let name = names[id] else { throw UnreadableAnswer(content: "an option this spec doesn't list") }
            renamed[name] = value
        }
        object["standing"] = renamed
        var blocked: Double?
        let asked = object.removeValue(forKey: "blocked") as? [String: Any]
        if fixes.contains(.blocked) {
            guard let yes = (asked?["yes"] as? NSNumber)?.doubleValue else { throw UnreadableAnswer(content: "no blocked") }
            blocked = yes
        } else if asked != nil {
            throw UnreadableAnswer(content: "a blocked this spec doesn't ask")
        }
        let stock = try GeneratedContent(json: String(decoding: JSONSerialization.data(withJSONObject: object), as: UTF8.self))
        return (try GeneratedJudgment(stock), blocked)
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
}
