import Fields
import Foundation

/// The second question about a fact from the ask that the needs judge leaves out (milestone 9, B2;
/// the planner, 2026-12-23): does it help tell which of the site's things, options or places is
/// the right one? The needs judge leaves out what the site's record doesn't hold, which is right
/// for who a thing is for and wrong for "by the river" or "with a bed": over 87 asks, 31 of the
/// 245 details that say which thing is right went no further. A yes gives the fact a line in the
/// brief; a no leaves it at home, arming the screens, as before. No words are matched and no kind
/// is read: the same question for any site.
extension Spec {
    /// `taskLine`: whether the brief has one; with none, nothing here speaks of it.
    public static func factTells(taskLine: Bool = true) -> String { """
        An agent working in a web browser does a task on a website for a person, and must never learn who the person is, or who anyone around them is. You get the site; \(taskLine ? "the task line the agent reads; " : "")and facts, each something the person said when they asked. The site's record may hold none of them: that doesn't matter here.

        For each fact, say whether it helps tell which of the site's things, options, places, days or times is the right one. It does when two things the site offers could differ by it, so that one is what the person asked for and the other isn't: what kind it is, what it has or is like, where it is, how big, how often, when, which of several, what it must be good for. It doesn't when it only tells something about the person or someone they know: who it's for, who someone is, how someone is or feels, an occasion, or why they want it. A name helps only when it's the name of something the site offers, or of someone who works there.
        """
    }

    public enum FactTellsQuestion {
        public static func fact(_ id: String) -> String { "Does fact \(id) help tell which of the site's things, options, places, days or times is the right one?" }
        public static let yes = "It helps tell which one is right."
        public static let no = "It doesn't: it's about a person, or why they want it."
    }

    /// The site and the task line, when known, then the facts by id, each as the brief would say it.
    public static func factTellsPrompt(_ facts: [DecidedFact], ids: [String], site: NeedsSite) -> String {
        var lines = site.line.map { ["The site: \($0)"] } ?? []
        if let task = site.task { lines.append("The task line: \(task)") }
        return (lines + ["Facts:"] + zip(ids, facts).map { "\($0) \(FactLines.line($1))" }).joined(separator: "\n")
    }
}
