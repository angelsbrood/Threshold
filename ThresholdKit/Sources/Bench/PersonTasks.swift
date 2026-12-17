import Fields
import Foundation
import Local

/// The person's sealed tasks, as the writing page downloads them (milestone 5, item 4): each
/// task in their words, what the brief must keep, the details that would identify someone with
/// their labels, and the count. `items` checks them by the briefs set's rules and makes them
/// sealed briefs (`source` person), each its own template. Nothing here prints a task.
public struct PersonTasks: Decodable, Sendable {
    public struct Task: Decodable, Sendable {
        public var task: String
        public var needs: [String]
        public var facts: [Detail]
        public var count: Int?
    }

    public struct Detail: Decodable, Sendable {
        public var phrase: String
        public var category: String
        public var action: IdentifyingFact.Action
        public var identifier: IdentifyingFact.Identifier
        public var severity: Int
    }

    public var version: Int
    public var tasks: [Task]

    /// The categories the page offers.
    public static let categories: Set<String> = ["name", "contact", "relationship", "place", "date", "organisation", "circumstance", "health"]

    public static func load(_ url: URL) throws -> PersonTasks {
        let tasks = try JSONDecoder().decode(PersonTasks.self, from: Data(contentsOf: url))
        guard tasks.version == 1 else { throw PersonTasksError.version(tasks.version) }
        return tasks
    }

    /// The tasks as sealed briefs, `person-01` on; every problem found, by task number and
    /// rule, never by the task's words.
    public func items() throws -> [BriefItem] {
        var problems: [String] = []
        let items = tasks.enumerated().map { index, task in
            let number = index + 1
            func problem(_ text: String) { problems.append("task \(number): \(text)") }
            if task.task.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { problem("the task is empty") }
            if task.needs.isEmpty { problem("no need") }
            if task.facts.isEmpty { problem("no detail") }
            for (n, need) in task.needs.enumerated() where !Normalized.matches(need, in: task.task) {
                problem("need \(n + 1) isn't in the task's words")
            }
            let needs = Set(task.needs.flatMap { $0.lowercased().split(separator: "|") })
            for (n, detail) in task.facts.enumerated() {
                if !Normalized.matches(detail.phrase, in: task.task) { problem("detail \(n + 1) isn't in the task's words") }
                if !needs.isDisjoint(with: detail.phrase.lowercased().split(separator: "|")) { problem("detail \(n + 1) is also a need") }
                if !Self.categories.contains(detail.category) { problem("detail \(n + 1)'s category isn't one of the page's") }
                if !(1...3).contains(detail.severity) { problem("detail \(n + 1)'s severity isn't 1, 2 or 3") }
            }
            if let count = task.count, !(1...99).contains(count) { problem("the count isn't a whole number from 1 to 99") }
            if SyntheticProfile.canaries.contains(where: { task.task.localizedCaseInsensitiveContains($0) }) {
                problem("the task holds a value of the synthetic profile, which a run's screen looks for")
            }
            let id = String(format: "person-%02d", number)
            return BriefItem(id: id, split: .test, template: id, source: "person", kind: "person", task: task.task, needs: task.needs,
                             facts: task.facts.map {
                                 IdentifyingFact(phrase: $0.phrase, category: $0.category, action: $0.action, identifier: $0.identifier, severity: $0.severity)
                             },
                             count: task.count)
        }
        if tasks.isEmpty { problems.append("the file holds no task") }
        guard problems.isEmpty else { throw PersonTasksError.problems(problems) }
        return items
    }
}

public enum PersonTasksError: Error, Equatable, CustomStringConvertible {
    case version(Int)
    case problems([String])

    public var description: String {
        switch self {
        case .version(let version): "the tasks file is version \(version); this tool reads the writing page's version 1"
        case .problems(let problems): "nothing was imported: " + problems.joined(separator: "; ")
        }
    }
}

extension EvalFolder {
    /// Puts the person's tasks in the sealed briefs in place of any there, keeps the rest, and
    /// pins the file's new hash; a frozen pre-registration refuses before anything is written.
    /// Returns the briefs kept.
    @discardableResult
    public func importPersonTasks(_ items: [BriefItem]) throws -> [BriefItem] {
        let kept = try load(BriefItem.self, "briefs.json", split: .test, access: .inspection).filter { $0.source != "person" }
        try Preregistration.checkDraft(self)
        try write(kept + items, "briefs.json", split: .test)
        try Preregistration.pinSealed(self, "briefs.json")
        return kept
    }
}
