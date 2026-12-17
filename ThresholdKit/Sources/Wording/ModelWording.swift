#if canImport(FoundationModels)
import Foundation
import FoundationModels

/// The phone's text written by Apple's on-device model (milestone 9, C1; PLAN-M9 decision 7):
/// on the iPhone, from the facts it already holds, so no model text crosses the link. Guided
/// generation gives a title and one to four lines; `PhoneWords` checks them against the facts
/// and falls back when they don't pass. Measured on the Mac through the same framework with
/// `threshold-dev phone words`.
public struct ModelWording: WordingWriter {
    @Generable
    struct Written {
        @Guide(description: "The title: what's done and the site, in a few words, with none of the other values.")
        var title: String
        @Guide(description: "One to four short lines holding every other value once, each a plain sentence or phrase.", .count(1...4))
        var lines: [String]
    }

    static let rules = """
        You write the words an iPhone shows a person about something done for them on a website. You get the site and the facts, \
        each a label and a value. Write a title and one to four short lines, in plain, specific words a person reads at a glance.
        The title says what's done and names the site, and holds no other value.
        The lines hold every other value exactly once, copied character for character, with its capitals and punctuation.
        Write sentences or phrases, not "label: value" pairs, except a yes or no value, which is copied with its label.
        If two values are of one sort, such as two amounts or two times, keep them in the order given.
        Add no other number, amount, time, date, name or place, not even in words.
        Never mention Face ID, the iPhone, the Mac, an assistant or an agent.

        Example:
        Site: Fernleaf Garden Centre
        What it does: Reserve
        Facts:
        - Plant: Olive tree
        - Pick up: Saturday, January 9
        - Deposit: £10.00
        Title: Reserve a plant at Fernleaf Garden Centre?
        Lines: ["Olive tree, picked up Saturday, January 9.", "A deposit of £10.00."]

        Example:
        Site: Marlow Rowing Club
        Facts:
        - Session: Beginners' sculling
        - Places: 2
        - Starts: Sunday, March 7 at 8:00 AM
        - Kit provided: yes
        Title: Sign up at Marlow Rowing Club?
        Lines: ["Beginners' sculling, 2 places.", "Starts Sunday, March 7 at 8:00 AM.", "Kit provided: yes"]
        """

    static func moment(_ request: WordingRequest) -> String {
        switch request.moment {
        case .approve: return "The person approves this before it happens. The title asks whether to do it, as a question."
        case .done: return "This has happened. The title says what was done, in the past tense, as a statement, not a question."
        case .found: return "This was found out on the site; nothing was bought, booked or sent. The title says what was looked up, as a statement, not a question."
        case .stopped:
            let why = request.reason.map { " Why: \($0)" } ?? ""
            return "This stopped before anything was done, and nothing was sent. The title starts with \"Stopped\" and names the site.\(why)"
        }
    }

    public init() {}

    public func unavailable() async -> String? {
        switch SystemLanguageModel.default.availability {
        case .available: nil
        case .unavailable(let reason): "\(reason)"
        }
    }

    public func write(_ request: WordingRequest, locale: Locale) async throws -> Wording {
        let session = LanguageModelSession(model: .default, instructions: Self.rules + "\n\n" + Self.moment(request))
        let response = try await session.respond(to: Self.prompt(request), generating: Written.self, options: GenerationOptions(samplingMode: .greedy))
        return Wording(title: response.content.title, lines: response.content.lines)
    }

    /// The facts as the model reads them: the site, the action when the site names one, then
    /// each fact's label and canonical rendering, a line each, or a line for each group's facts
    /// (one line of a cart).
    static func prompt(_ request: WordingRequest) -> String {
        var lines: [String] = []
        if let site = request.site { lines.append("Site: \(site)") }
        if let action = request.action { lines.append("What it does: \(action)") }
        lines.append("Facts:")
        var index = 0
        let facts = request.facts
        while index < facts.count {
            var end = index + 1
            if let group = facts[index].group {
                while end < facts.count, facts[end].group == group { end += 1 }
            }
            lines.append("- " + facts[index..<end].map { $0.kind == .yesNo || $0.label.isEmpty ? $0.shown : "\($0.label): \($0.shown)" }.joined(separator: "; "))
            index = end
        }
        return lines.joined(separator: "\n")
    }
}
#endif
