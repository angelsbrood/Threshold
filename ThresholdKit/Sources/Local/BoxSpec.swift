/// The words Clef is asked in which of the decided facts a page's box asks for, and the line its answer
/// needs (milestone 9, C3; the planner, 2026-12-24): one request a box, its answers the facts that fit it. It's asked
/// what the page asks for, not what fits the errand, since a lone fact always does. Chosen among three
/// wordings on development boxes, by a rule set before the first score, and fixed before the one reading
/// of boxes nobody here had seen. Another word or another line is another question, to be measured as one.
public enum BoxSpec {
    public static let instructions = """
        A page on a website asks for something in a box. You are given what the page asks, in its own words, and choose \
        among the things a person has told their agent, each with its name and its value. Say which of them is the \
        answer to what the page asks. A thing is the answer only when the page asks for that very thing, in the same words or others. \
        Being the only thing given, or a number, a day or a time that could be typed into the box, doesn't make it the \
        answer: a page often asks for something nobody has said.
        """ + " What the person asked for and the page's other boxes are there only to show what the page's words mean."
    public static let question = "Which of these is the answer to what the page asks?"
    public static let none = "None of these: the page asks for something else."
    /// The least probability an answer needs, above what it's against.
    public static let line = 0.80

    /// `others`: the labels of the page's other boxes.
    static func prompt(_ label: String, ask: String, others: [String]) -> String {
        (["The person asked: \(ask)"] + (others.isEmpty ? [] : ["The page's other boxes: " + others.joined(separator: "; ")]) + ["The page asks: \(label)"]).joined(separator: "\n")
    }
}
