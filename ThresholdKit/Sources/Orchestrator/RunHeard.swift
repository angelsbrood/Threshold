import Fields
import Local
import Loop
import Providers

// The web agent is heard (milestone 9; the planner, 2026-12-25), behind `Options.hearsAgent`. When the agent
// ends its turn in words and the judgment sends the loop on, those words stay in its own history with a fixed
// reply beside them (`Saying`), where before they were gone at the next step and the brief changed instead.
// An answer is replied to as an answer. The replies are fixed: none holds a word of a page, of a note or of the
// agent's, and none says why home doesn't take an answer when that rests on something the agent wasn't told.
@MainActor
final class RunHeard {
    /// The replies to an answer home didn't take.
    enum Reply: String, CaseIterable {
        /// The last page it opened about one thing is about the right one and doesn't state what was asked. That
        /// page isn't always the one on the screen, so neither this nor the next speaks of the screen.
        case notOnThePage = "You gave an answer. The last page you opened about one thing doesn't say it. Go on to the page that does, or say in one sentence that it can't be found here."
        /// That page is about another thing.
        case anotherThing = "You gave an answer. The last page you opened is about another thing than you were asked. Go on to the page about that one, or say in one sentence that it can't be found here."
        /// Home can't say which, or could only by telling what the agent wasn't.
        case notFinished = "You gave an answer. The task isn't finished yet. Go on from the screen as it is now, or say in one sentence why it can't be done here."
    }

    /// Threshold's own words this adds to a request, which no screen looks for a detail in.
    static let own = ([Saying.intro] + Reply.allCases.map(\.rawValue) + [RunJudgment.nothingMoved, Rounds.line]).joined(separator: "\n")

    private let reader: any WordsReader
    /// What the agent was asked, as it was told it.
    private let asked: String
    /// The run's judgment, whose wire the readings go through and whose row 14 counts them.
    private let judgment: RunJudgment
    /// The reading of the words at a step: at most one each.
    private var read: [Int: WordsReading?] = [:]

    /// With the reader of `judgment`'s layer; without the facts layer nobody reads the words, and none is an answer.
    init(_ judgment: RunJudgment, asked: String) {
        reader = judgment.layer.facts?.words ?? ScriptedWordsReader()
        self.asked = asked
        self.judgment = judgment
    }

    /// Whether the words that ended `outcome` give an answer, asked only if the judgment needs to know.
    func answers(_ run: RoomCheck, _ outcome: TaskLoop.Outcome) -> @MainActor () async -> Bool {
        { await self.words(run, outcome) == .answer }
    }

    /// What the words that ended `outcome` are; nil when they aren't clear, or couldn't be read.
    func words(_ run: RoomCheck, _ outcome: TaskLoop.Outcome) async -> AgentsWords? {
        guard case .modelEnded(let text) = outcome.endState else { return nil }
        let step = outcome.lastStep
        if let reading = read[step] { return reading?.words }
        let wire = judgment.layer.wire, before = wire?.records.count ?? 0
        defer { judgment.wordsRequests += (wire?.records.count ?? 0) - before }
        do {
            let reading = try await reader.read(Saying.shown(text, limit: Saying.whole), asked: asked)
            read[step] = reading
            run.note("     the agent's words at step \(step), read by \(reader.name): \(reading.words?.rawValue ?? "not clear") ("
                     + AgentsWords.allCases.map { "\($0.rawValue) \(reading.score($0).formatted(.number.precision(.fractionLength(2)).locale(.init(identifier: "en_US_POSIX"))))" }.joined(separator: ", ") + ")")
            return reading.words
        } catch {
            // What the words are only picks a reply: unread, it's the one every end of turn gets.
            read[step] = .some(nil)
            run.note("     the agent's words at step \(step) weren't read: \(type(of: error))")
            return nil
        }
    }

    /// The screens on which the agent was told to leave a box as it is: once each.
    private var toldToLeave: Set<String> = []

    /// `outcome` with the agent's question about a box replied to, before anyone at home looked at anything (milestone 9,
    /// stepping in): leave it and press on. Nil where its words are no question, the page asks nothing in a form of its
    /// own, or it was told so on this screen already.
    func leavingIt(_ run: RoomCheck, _ outcome: TaskLoop.Outcome, on held: HeldForms) async -> TaskLoop.Outcome? {
        guard case .modelEnded(let text) = outcome.endState, let screen = outcome.history.last?.screenshot.sha256, !toldToLeave.contains(screen),
              await words(run, outcome) == .question, await held.asksSomething() else { return nil }
        toldToLeave.insert(screen)
        var outcome = outcome
        outcome.said.append(Saying(step: outcome.lastStep, words: text, reply: RunHold.fromTheStart))
        run.note("     → a question about a box: told to leave it as it is and press on")
        return outcome
    }

    /// `outcome` with the agent's words and the reply to them, for the loop to go on from.
    func replied(_ run: RoomCheck, _ outcome: TaskLoop.Outcome, brief: RunBrief) async -> TaskLoop.Outcome {
        guard case .modelEnded(let text) = outcome.endState else { return outcome }
        let reply: String
        if await words(run, outcome) == .answer {
            let told = judgment.answerCheck.map { check in check.noted.allSatisfy(judgment.inBrief.contains) } ?? false
            let kind = Self.reply(to: judgment.lines.last.flatMap { $0.answer ?? $0.given }?.page, told: told)
            reply = judgment.stayed ? kind.rawValue + " " + RunJudgment.nothingMoved : kind.rawValue
            run.note("     → its words stay in its history, replied to as an answer (\(kind))")
        } else {
            reply = Self.sentence(judgment.goBackText(brief), after: brief.providerText)
            run.note("     → its words stay in its history, with the sentence the loop goes back with")
        }
        var outcome = outcome
        outcome.said.append(Saying(step: outcome.lastStep, words: text, reply: reply))
        return outcome
    }

    /// The reply to an answer, by what the page's own reader made of the page, nil where it wasn't asked.
    /// `told`: whether every fact of a note that reader had is one the agent was told too.
    nonisolated static func reply(to page: AnswerReading.Page?, told: Bool) -> Reply {
        switch page {
        case .silent? where told: .notOnThePage
        case .another? where told: .anotherThing
        case .silent?, .another?, .answers?, nil: .notFinished
        }
    }

    /// The sentence `text` adds to `brief`, which the agent has already.
    nonisolated static func sentence(_ text: String, after brief: String) -> String {
        guard text.hasPrefix(brief) else { return Reply.notFinished.rawValue }
        return text.dropFirst(brief.count).split(whereSeparator: \.isNewline).joined(separator: " ")
    }
}
