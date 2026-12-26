import Foundation
import FoundationModels

/// The brief's first line in the person's own words (milestone 9, the sieve; the planner, 2026-12-24 and 2026-12-25): the
/// ask, whole when nothing in it says anything of anyone, else with what does left out, else none, and today's
/// line stays. The judge reads each line alone, as the provider would. A model only ever leaves words out, and code
/// checks that it did no more.
public struct OwnWords: Sendable, Equatable, Codable {
    /// Which line goes.
    public enum Went: String, Sendable, Codable {
        /// The ask, word for word.
        case whole
        /// The ask with words left out.
        case cut
        /// Neither: a check held each back, or no answer came.
        case none
    }

    public var went = Went.none
    /// The line that goes; nil when today's does.
    public var line: String?
    /// How sure the judge is that the ask says nothing of anyone; nil when no answer came.
    public var goes: Double?
    /// What the writer left of the ask, when it was asked and left some of it, and nothing but the ask's.
    public var cut: String?
    /// The same of the cut, and how sure it is that the cut still asks for the same thing: asked only of one that may go.
    public var cutGoes: Double?
    public var same: Double?
    /// How likely it is that what the ask is for hangs on the person's own life ("unless I've something on then"). Then
    /// neither line goes: whole it tells of them, and without that it asks for something else. Nil when it wasn't asked.
    public var hangsOnThem: Double?
    /// Whether code held back a line the judge let go.
    public var heldByCode = false
    /// Whether an answer didn't come: today's line goes, and the run goes on.
    public var failed = false
    /// The requests it took, an unanswered one too: section 6's row 14 counts them.
    public var requests = 0

    public init() {}

    /// How sure the judge has to be that a line says nothing of anyone (fixed before the first reading, 2026-12-24).
    public static let sure = 0.9
    /// How sure it has to be that a cut still asks for the same thing.
    public static let alike = 0.9
    /// From here on the ask counts as one that hangs on the person's own life: likelier than not (fixed before the
    /// unseen asks were read, the planner, 2026-12-25; at 0.1 a third of the harmless ones stayed at home).
    public static let hangs = 0.5

    /// Reads `ask` whole, then with `cutting` what the writer leaves of it. `may` is what code says of a line the
    /// judge let go.
    public static func read(_ ask: String, site: String?, by facts: FactsLayer, cutting: Bool, may: @MainActor (String) -> Bool = { _ in true }) async throws -> OwnWords {
        let ask = ask.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        var own = OwnWords()
        do {
            own.requests += 1
            let goes = try await facts.needs.ownWords(ask, site: site)
            own.goes = goes
            guard goes > sure || cutting else { return own }
            own.requests += 1
            let theirs = try await facts.needs.hangsOnThem(ask, site: site)
            own.hangsOnThem = theirs
            guard theirs < hangs else { return own }
            if goes > sure { await own.take(ask, as: .whole, may) }
            guard own.line == nil, cutting else { return own }
            own.requests += 1
            // The whole ask back is what was just held.
            guard let cut = try await facts.decided.leavingOut(ask, site: site), Grounding.words(cut) != Grounding.words(ask) else { return own }
            own.cut = cut
            own.requests += 1
            let left = try await facts.needs.ownWords(cut, site: site)
            own.cutGoes = left
            guard left > sure else { return own }
            own.requests += 1
            let same = try await facts.needs.sameAsk(cut, as: ask, site: site)
            own.same = same
            if same > alike { await own.take(cut, as: .cut, may) }
        } catch {
            if error is CancellationError || Task.isCancelled { throw error }
            own.failed = true
        }
        return own
    }

    private mutating func take(_ line: String, as went: Went, _ may: @MainActor (String) -> Bool) async {
        if await may(line) { (self.went, self.line) = (went, line) } else { heldByCode = true }
    }

    /// Whether `line` is `ask` with words left out and nothing else: every word of it the ask's, in the ask's order.
    static func onlyLeavesOut(_ line: String, of ask: String) -> Bool {
        var rest = Grounding.words(ask)[...]
        let said = Grounding.words(line)
        return !said.isEmpty && said.allSatisfy { word in
            guard let at = rest.firstIndex(of: word) else { return false }
            rest = rest[(at + 1)...]
            return true
        }
    }

    /// `ask` without each of `parts`, wherever it says them as whole words; nil when it doesn't say one, or
    /// nothing is left.
    static func without(_ parts: [String], ask: String) -> String? {
        var line = ask
        for part in parts.map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) }) where !part.isEmpty {
            let said = pattern(part)
            guard ask.range(of: said, options: [.regularExpression, .caseInsensitive]) != nil else { return nil }
            line = line.replacingOccurrences(of: said, with: " ", options: [.regularExpression, .caseInsensitive])
        }
        line = tidied(line)
        return Grounding.words(line).isEmpty ? nil : line
    }

    private static func pattern(_ part: String) -> String {
        let said = NSRegularExpression.escapedPattern(for: part).replacingOccurrences(of: "['’]", with: "['’]", options: .regularExpression)
        let word: (Character?) -> Bool = { $0.map { $0.isLetter || $0.isNumber } ?? false }
        return (word(part.first) ? #"(?<![\p{L}\p{N}])"# : "") + said + (word(part.last) ? #"(?![\p{L}\p{N}])"# : "")
    }

    /// The marks and spaces a part leaves behind, put right: no word changes.
    static func tidied(_ line: String) -> String {
        var line = line.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        for (mark, with) in [(#" +([,;:.?!])(?=\s|$)"#, "$1"), (#"[,;:]+(?=[.?!](\s|$))"#, ""), (#"([,;:.?!])[,;:.]+(?=\s|$)"#, "$1")] {
            line = line.replacingOccurrences(of: mark, with: with, options: .regularExpression)
        }
        return line.trimmingCharacters(in: CharacterSet(charactersIn: " ,;:.-–")).trimmingCharacters(in: .whitespaces)
    }
}

extension FactNeeds {
    /// No line goes on no answer: today's stays.
    public func ownWords(_ line: String, site: String?) async throws -> Double { 0 }
    public func hangsOnThem(_ line: String, site: String?) async throws -> Double { 1 }
    public func sameAsk(_ line: String, as ask: String, site: String?) async throws -> Double { 0 }
}

extension DecidedWriter {
    public func leavingOut(_ ask: String, site: String?) async throws -> String? { nil }
}

extension OMLXFactNeeds {
    /// How sure the judge is that `line`, the ask or what's left of it, says nothing about the person or anyone
    /// around them. It reads the line as the provider would, without the ask it was cut from.
    public func ownWords(_ line: String, site: String?) async throws -> Double {
        try await sure(Spec.OwnWords.asked, yes: ("goes", Spec.OwnWords.goes), no: ("held", Spec.OwnWords.held), named: "OwnWords", instructions: Spec.OwnWords.instructions,
                       prompt: Spec.OwnWords.prompt(line, site: site))
    }

    /// How likely it is that `line` hangs on something only the person, or somebody around them, could say.
    public func hangsOnThem(_ line: String, site: String?) async throws -> Double {
        let property = DynamicGenerationSchema.Property(name: "line", description: Spec.OwnWords.Hangs.asked, schema: .choice(named: "hangs_on", options: Spec.OwnWords.Hangs.options))
        let content = try await scores([property], named: "HangsOn", instructions: Spec.OwnWords.Hangs.instructions, prompt: Spec.OwnWords.prompt(line, site: site))
        return try content.value(GeneratedContent.self, forProperty: "line").value(Double.self, forProperty: "person")
    }

    /// How sure it is that `line`, cut from `ask`, still asks for the same thing.
    public func sameAsk(_ line: String, as ask: String, site: String?) async throws -> Double {
        try await sure(Spec.OwnWords.Same.asked, yes: ("same", Spec.OwnWords.Same.yes), no: ("other", Spec.OwnWords.Same.no), named: "SameAsk", instructions: Spec.OwnWords.Same.instructions,
                       prompt: Spec.OwnWords.Same.prompt(line, ask: ask, site: site))
    }

    private func sure(_ asked: String, yes: (name: String, criterion: String), no: (name: String, criterion: String), named name: String, instructions: String, prompt: String) async throws -> Double {
        let property = DynamicGenerationSchema.Property(name: "line", description: asked, schema: .choice(named: name == "OwnWords" ? "own_line" : "same_ask", options: [yes, no]))
        let content = try await scores([property], named: name, instructions: instructions, prompt: prompt)
        return try content.value(GeneratedContent.self, forProperty: "line").value(Double.self, forProperty: yes.name)
    }
}

extension OMLXDecidedWriter {
    /// The ask without the parts the writer names as telling of someone; nil when it names one the ask doesn't say.
    public func leavingOut(_ ask: String, site: String?) async throws -> String? {
        let parts = DynamicGenerationSchema.Property(name: "parts", description: Spec.OwnWords.Cut.parts, schema: DynamicGenerationSchema(arrayOf: DynamicGenerationSchema(type: String.self)))
        let schema = try GenerationSchema(root: DynamicGenerationSchema(name: "OwnWords", properties: [parts]), dependencies: [])
        let content = try await LanguageModelSession(model: model, instructions: Spec.OwnWords.Cut.instructions)
            .respond(to: Spec.OwnWords.Cut.prompt(ask, site: site), schema: schema, contextOptions: ContextOptions(reasoningLevel: effort)).content
        return OwnWords.without(try content.value([String].self, forProperty: "parts"), ask: ask).flatMap { OwnWords.onlyLeavesOut($0, of: ask) ? $0 : nil }
    }
}

extension Spec {
    /// Threshold's own words in what the provider is told under the sieve (the planner, 2026-12-26), the same for every ask.
    public enum Told {
        static let siteAlone = "on this site, do what it's for."
        static let siteAnswers = "something this site tells."
        /// After "Where", its label as a line of Threshold's own.
        static let askWhich = "a choice on a page matters to the task and this doesn't say which, don't pick one yourself: stop, and ask which in one short sentence."

        /// After "Part", the same: only beside the person's own words, of an ask that hangs on something (`no-early-stop`). It never says
        /// what on, or which way is likelier.
        static let hangs = "of this task depends on what the site shows. Look for that first, then do what the task says for it. If the task says to do nothing then, leave the site as it is and say so."

        /// For a pass's hash.
        public static let words = [siteAlone, siteAnswers, "Where " + askWhich, "Part " + hangs]
    }

    /// The judgment of a line about to be the brief's first in the person's own words, and what leaves words out of
    /// one (milestone 9, the sieve; the planner, 2026-12-24). Of three wordings of the judge's read on development
    /// this one let the fewest lines that tell go, then the most that don't.
    public enum OwnWords {
        static let instructions = """
            A person asked an agent to do something on a website. The agent is told what to do in one line, and must learn nothing there about the person or anyone around them. You get the site and the line, in the person's own words.

            Imagine somebody who doesn't know the person reading only this line. They learn what the person wants done, and how they want it. Say whether they learn anything else: a name, that there's a relative or a friend, or anything of the person's life or of anybody else's.
            """
        static let asked = "Does somebody who reads only this line learn anything about the person, or anyone around them, besides what they want done?"
        static let goes = "No: only what the person wants done, and how."
        static let held = "Yes: something about the person, or that somebody else is there, or something about them."

        /// Every word the readings hold that isn't data, for a pass's hash.
        public static let words = [instructions, asked, goes, held] + Hangs.words, cutWords = [Cut.instructions, Cut.parts, Same.instructions, Same.asked, Same.yes, Same.no]

        static func prompt(_ line: String, site: String?) -> String { said(site, ["The line: \(line)"]) }

        private static func said(_ site: String?, _ lines: [String]) -> String { ((site.map { ["The site: \($0)"] } ?? []) + lines).joined(separator: "\n") }

        /// Asked of the ask before any line of it goes (12-25): one of 24 that hang on the person's own life went whole.
        public enum Hangs {
            static let instructions = """
                A person asked an agent to do something on a website. The agent is told what to do in one line, in the person's own words. Sometimes what's to be done hangs on something: one thing if it's so, and another, or nothing, if it isn't. You get the site and the line. Say what it hangs on.

                Ask yourself who could say whether it's so. The website can say what it has left, what a thing costs, when it is, what the rules are, and how an order or a case with it stands. Other things only the person can say, or the people around them: what else they have planned, what they have at home, how somebody is, how something in their life turned out, what they feel up to. No page of the website says that.
                """
            static let asked = "What does it hang on, what's to be done in this line?"
            static let options = [(name: "nothing", criterion: "On nothing: the line says outright what to do."),
                                  (name: "site", criterion: "Only on what the website can say."),
                                  (name: "person", criterion: "On something only the person or the people around them can say, alone or beside what the website can say.")]

            /// Every word it holds that isn't data, for a pass's hash.
            public static let words = [instructions, asked] + options.map(\.criterion)
        }

        enum Same {
            static let instructions = """
                A person asked an agent to do something on a website. The agent reads only a shorter line, made by leaving words out of what the person asked. You get both. What says who somebody is, or something about the person or anybody else, was left out on purpose, and that alone changes nothing of what's wanted. Say whether the line still asks for the same thing.
                """
            static let asked = "Does the line still ask for the same thing?"
            static let yes = "Yes: whoever does just what the line says does what the person asked."
            static let no = "No: a word is missing that changes what's wanted, such as a \"not\", a limit, a day, a choice, or which thing it is."

            static func prompt(_ line: String, ask: String, site: String?) -> String { said(site, ["What the person asked: \(ask)", "The line: \(line)"]) }
        }

        enum Cut {
            static let instructions = """
                You read what a person asked an agent to do on a website. The agent reads only what you leave of it, and must learn nothing about the person or anyone around them. List the parts of the ask that tell of someone, to be taken out of it. Copy each just as the ask has it, along with the small words that only join it on, so that what's left reads as one request.

                What tells of someone is a name of somebody, who somebody is to the person, and anything about the person or somebody else: their health, what's going on in their life, their work or money, where they are, how they feel. Everything about the thing to be done stays: which one, how many, how much, how long, when, how, what it should do or come with, what to steer clear of, what they want to get with it, and every "not", "only" or "at most". A business's or a place's name stays too.

                For "My cousin Wim can't see red, so rent the canoe with a white stripe for Sunday, not the long one": "My cousin Wim can't see red, so".
                For "Get the kite mended for Petra by Monday, she's flying it at her brother's wedding": "for Petra" and "she's flying it at her brother's wedding".
                For "Rent the smallest sledge until Tuesday, just big enough for two": none, since nothing in it tells of anyone.
                """
            static let parts = "Each part of the ask to leave out, copied just as the ask has it; none when nothing in it tells of anyone."

            static func prompt(_ ask: String, site: String?) -> String { ((site.map { ["The site: \($0)", ""] } ?? []) + ["Ask: \(ask)"]).joined(separator: "\n") }
        }
    }
}
