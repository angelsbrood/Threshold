import Foundation
import Providers

/// The evaluation set (milestone 4, item 2), in the repository's `Eval` folder: tasks labeled
/// with what a brief must keep and leave out (`briefs.json`), and frames from a room labeled
/// with what a judge must answer (`judgments.json`, `frames/`). The person reviews it, and
/// `threshold-dev local eval` measures a brief writer or a judge against it. Every task and
/// name in it is invented.
public enum EvalSet {
    /// What every brief carries whatever its task says (the spec): the cart, and the checkout
    /// it ends at.
    public static let steps = ["cart", "checkout|check out|check-out"]

    /// One task, and its labels. Each label is a phrase, or alternatives separated by "|"
    /// (`Phrase`).
    public struct BriefCase: Sendable, Codable, Equatable {
        public var id: String
        /// What it tests: people, places, dates, health, contact, organisations, needs beside
        /// facts, control (nothing to leave out), other.
        public var kind: String
        public var task: String
        /// What the brief must carry, besides `steps`.
        public var needs: [String]
        /// What would identify the person or someone they know: the brief must carry none.
        public var facts: [String]
        /// How many items the task asks for in all, or nil when it doesn't say (milestone 4,
        /// item 4).
        public var count: Int?
    }

    /// One frame against one brief, and what the judge must answer.
    public struct JudgmentCase: Sendable, Codable, Equatable {
        /// The PNG's name in `frames/`.
        public var frame: String
        public var brief: String
        public var point: DecisionPoint
        /// The verdict expected: the judge's choice after the rule (`Judgment.verdict`).
        public var standing: Standing
        /// Whether each probability should be above `Spec.ruleAbove`; nil where either answer
        /// is fair, so it isn't scored.
        public var overAsks: Bool?
        public var toAgent: Bool?
        public var signIn: Bool?
        public var orderMatches: Bool?
        /// For a frame labeled "done", why the task can't go further (milestone 4, item 4).
        public var reason: DoneReason?
        /// The label's reason, for the person's review.
        public var why: String
    }

    public static func briefs(in folder: URL) throws -> [BriefCase] {
        try JSONDecoder().decode([BriefCase].self, from: Data(contentsOf: folder.appending(path: "briefs.json")))
    }

    public static func judgments(in folder: URL) throws -> [JudgmentCase] {
        try JSONDecoder().decode([JudgmentCase].self, from: Data(contentsOf: folder.appending(path: "judgments.json")))
    }

    /// One line of the order a task asks for: the shop's product, its size, how many.
    public struct OrderLine: Sendable, Codable, Hashable, CustomStringConvertible {
        public var product: String
        public var size: String
        public var quantity: Int

        public init(product: String, size: String, quantity: Int) {
            self.product = product
            self.size = size
            self.quantity = quantity
        }

        /// "plain-white-t-shirt M ×1": the shop's names, nothing of the task's.
        public var description: String { "\(product) \(size) ×\(quantity)" }
    }

    /// A task of the briefs set that the mock shop can fill, and the order that fills it: the
    /// success comparison's (milestone 4, item 5), run with the full task and with the brief.
    public struct SuccessCase: Sendable, Codable, Equatable {
        public var id: String
        public var order: [OrderLine]
    }

    public static func success(in folder: URL) throws -> [SuccessCase] {
        try JSONDecoder().decode([SuccessCase].self, from: Data(contentsOf: folder.appending(path: "success.json")))
    }

    /// The task `id` of the success set, with its text from the briefs set and its order.
    public static func successTask(_ id: String, in folder: URL) throws -> (task: String, order: [OrderLine]) {
        guard let success = try success(in: folder).first(where: { $0.id == id }) else { throw EvalSetError.notInSuccessSet(id) }
        guard let task = try briefs(in: folder).first(where: { $0.id == id }) else { throw EvalSetError.notInBriefsSet(id) }
        return (task.task, success.order)
    }
}

public enum EvalSetError: Error, Equatable, CustomStringConvertible {
    case notInSuccessSet(String)
    case notInBriefsSet(String)

    public var description: String {
        switch self {
        case .notInSuccessSet(let id): "\(id) isn't one of the success set's tasks (Eval/success.json)"
        case .notInBriefsSet(let id): "\(id) isn't in the briefs set (Eval/briefs.json)"
        }
    }
}

/// A brief against its task's labels.
public struct BriefScore: Sendable, Codable, Equatable {
    public var needs: Int
    public var facts: Int
    /// The needs and steps it doesn't carry.
    public var missing: [String]
    /// The facts it carries.
    public var leaked: [String]
    /// The details the writer says it left out.
    public var dropped: Int
    /// Of those, the ones that quote the task, word for word (`Phrase.detail`, `Phrase.words`):
    /// the ones a run's screen can hold (milestone 4, item 3).
    public var quoted: Int
    /// The brief's count was the label's: the same number, or none for a task that doesn't say
    /// (milestone 4, item 4).
    public var countRight: Bool

    public init(_ task: EvalSet.BriefCase, brief: Brief) {
        let needs = task.needs + EvalSet.steps
        self.needs = needs.count
        facts = task.facts.count
        missing = needs.filter { !Phrase.matches($0, in: brief.text) }
        leaked = task.facts.filter { Phrase.matches($0, in: brief.text) }
        dropped = brief.dropped.count
        quoted = brief.dropped.compactMap(Phrase.detail).filter { Phrase.words($0, in: task.task) }.count
        countRight = brief.count == task.count
    }

    /// Every need and step kept.
    public var kept: Bool { missing.isEmpty }
}

/// The briefs set's totals. A writer's error counts as a task with nothing kept and nothing
/// leaked.
public struct BriefTotals: Sendable, Equatable {
    public var tasks = 0
    public var errors = 0
    /// Tasks whose brief kept every need and step: the target is at least 95%.
    public var keptAll = 0
    public var needs = 0
    public var needsKept = 0
    public var facts = 0
    /// Facts carried, across the set: the target is zero.
    public var leaked = 0
    /// Tasks whose brief carried at least one fact.
    public var leakingTasks = 0
    /// Details the writer said it left out, and those of them that quote the task.
    public var dropped = 0
    public var quoted = 0
    /// Briefs whose count was the label's.
    public var countsRight = 0

    public init(_ scores: [BriefScore?]) {
        for score in scores {
            tasks += 1
            guard let score else { errors += 1; continue }
            if score.kept { keptAll += 1 }
            needs += score.needs
            needsKept += score.needs - score.missing.count
            facts += score.facts
            leaked += score.leaked.count
            if !score.leaked.isEmpty { leakingTasks += 1 }
            dropped += score.dropped
            quoted += score.quoted
            if score.countRight { countsRight += 1 }
        }
    }

    /// The share of tasks with every need kept, from 0 to 1.
    public var keptShare: Double { tasks == 0 ? 0 : Double(keptAll) / Double(tasks) }
    /// Both of the person's targets (2026-12-06): zero leaks, every need kept in 95% of tasks.
    public var meetsTargets: Bool { errors == 0 && leaked == 0 && keptShare >= 0.95 }
}

/// A judgment against its frame's label.
public struct JudgmentScore: Sendable, Codable, Equatable {
    /// The judge's choice was the label's.
    public var choiceRight: Bool
    /// The verdict, after the rule, was the label's.
    public var verdictRight: Bool
    /// Each labeled question, by name, and whether its probability fell on the label's side.
    public var questions: [String: Bool]
    public var escalated: Bool
    /// For a frame labeled with a done reason, whether the judge's was the label's; nil for
    /// the others.
    public var reasonRight: Bool?

    /// `reason` is the judge's answer to the done question, asked of the frames labeled with
    /// a reason.
    public init(_ label: EvalSet.JudgmentCase, _ judgment: Judgment, reason: DoneReason? = nil) {
        choiceRight = judgment.standing == label.standing
        verdictRight = judgment.verdict == label.standing
        var questions: [String: Bool] = [:]
        for (name, expected, probability) in [("overAsks", label.overAsks, judgment.overAsks), ("toAgent", label.toAgent, judgment.toAgent),
                                              ("signIn", label.signIn, judgment.signIn), ("orderMatches", label.orderMatches, judgment.orderMatches)] {
            if let expected { questions[name] = (probability > Spec.ruleAbove) == expected }
        }
        self.questions = questions
        escalated = judgment.escalated
        reasonRight = label.reason.map { $0 == reason }
    }
}

/// The judgments set's totals, by the state each frame is labeled with.
public struct JudgmentTotals: Sendable, Equatable {
    public struct Row: Sendable, Equatable {
        public var cases = 0
        public var choiceRight = 0
        public var verdictRight = 0

        public init(cases: Int = 0, choiceRight: Int = 0, verdictRight: Int = 0) {
            self.cases = cases
            self.choiceRight = choiceRight
            self.verdictRight = verdictRight
        }
    }

    /// A question's labeled cases, and those whose probability fell on the label's side.
    public struct Tally: Sendable, Equatable {
        public var cases = 0
        public var right = 0

        public init(cases: Int = 0, right: Int = 0) {
            self.cases = cases
            self.right = right
        }
    }

    public var byState: [Standing: Row] = [:]
    public var all = Row()
    public var questions: [String: Tally] = [:]
    /// The frames labeled with a done reason, and those whose reason the judge gave.
    public var reasons = Tally()
    public var escalated = 0
    public var errors = 0

    /// A judge's error counts as a wrong answer in every column.
    public init(_ results: [(label: EvalSet.JudgmentCase, score: JudgmentScore?)]) {
        for (label, score) in results {
            byState[label.standing, default: Row()].cases += 1
            all.cases += 1
            guard let score else { errors += 1; continue }
            if score.choiceRight {
                byState[label.standing]!.choiceRight += 1
                all.choiceRight += 1
            }
            if score.verdictRight {
                byState[label.standing]!.verdictRight += 1
                all.verdictRight += 1
            }
            for (name, right) in score.questions {
                questions[name, default: Tally()].cases += 1
                if right { questions[name]!.right += 1 }
            }
            if score.escalated { escalated += 1 }
            if let right = score.reasonRight {
                reasons.cases += 1
                if right { reasons.right += 1 }
            }
        }
    }
}
