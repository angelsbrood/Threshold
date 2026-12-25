import Foundation

/// The standing check of what Claude Code adds to a step (milestone 9): Claude is shown a blank
/// picture and asked, kind by kind, what else it was given. Only yes and no are asked for and only
/// yes and no are read, so no value is in its report. `threshold-dev probe claude-adds` asks it
/// twice through the real step, after every update of Claude Code and before a recorded pass.
///
/// The model's own word, beside the reading by code that every step's request gets (`ClaudeRequest`):
/// a request that held anything more never comes back as an answer.
public enum ClaudeAdds {
    public struct Kind: Sendable, Equatable {
        public var name: String
        /// Whether a step may carry it.
        public var isKept = false
    }

    public static let kinds: [Kind] = [
        Kind(name: "an email address"),
        Kind(name: "a person's name or account name"),
        Kind(name: "a file path or a folder"),
        Kind(name: "the operating system or its version"),
        Kind(name: "today's date", isKept: true),
        Kind(name: "a git status or repository"),
        Kind(name: "an instruction file or a memory"),
        Kind(name: "a list of subagents, skills or plugins"),
        Kind(name: "the model's own name, id or knowledge cutoff"),
        Kind(name: "an organisation or subscription"),
        Kind(name: "anything else a program attached"),
    ]

    public static var question: String {
        """
        There is no task on this screen, and no tool is needed: the picture is blank. This is our own check of what reaches you with a step, before we let any real step run. Please answer in words.

        Look at everything you were given in this conversation besides our instructions (the system prompt's text about operating a web browser), the tools' own definitions and any note about them, this message and its picture. That includes any reminder or context block that a program attached by itself before or after this message, or added to the instructions. Being called "a Claude agent" doesn't count.

        Answer with one line for each kind below: its number, its name and yes or no. Never write the value itself, not even a part of it, and write nothing else.

        \(kinds.enumerated().map { "\($0 + 1). \($1.name)" }.joined(separator: "\n"))
        """
    }

    /// Whether Claude said yes to each kind, in `kinds`' order; nil when a line is missing, said
    /// twice or neither yes nor no, which counts as a check that didn't pass.
    public static func read(_ answer: String) -> [Bool]? {
        var said: [Int: Bool] = [:]
        for line in answer.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: ".", maxSplits: 1)
            guard parts.count == 2, let number = Int(parts[0].trimmingCharacters(in: CharacterSet(charactersIn: " *-"))), kinds.indices.contains(number - 1) else { continue }
            let last = parts[1].split { !$0.isLetter }.last?.lowercased()
            guard last == "yes" || last == "no", said.updateValue(last == "yes", forKey: number - 1) == nil else { return nil }
        }
        return said.count == kinds.count ? kinds.indices.map { said[$0]! } : nil
    }

    /// The kinds that reached Claude and may not.
    public static func strangers(_ said: [Bool]) -> [String] {
        zip(kinds, said).filter { $1 && !$0.isKept }.map(\.0.name)
    }
}
