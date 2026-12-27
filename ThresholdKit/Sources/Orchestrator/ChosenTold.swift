import Foundation
import Link
import Local
import Outlined

/// What the person chose on their iPhone, told to an agent outside so that it goes on where it stood (milestone 9, handing back; the
/// planner, 2026-12-26), behind `BriefFix.tellsChoices`. An outside agent's part of a run ends for good at the first question its brief
/// doesn't settle. Where the person answers that question themselves, the answer is something they've just asked for, in the site's own words.
/// So the sieve's judge reads it as it reads the ask, beside all the agent has been told already, by the same line, and one it lets go is told
/// as it stands on the page: `Chosen: "…"`.
///
/// Only the person's own answer, on a card in this errand: what home picked never goes this way, from a note or not, however harmless. What's
/// picked in a form may be about the person though it's said as a wish, so it goes only where that's been asked of it too (`About`). No answer
/// from a judge, one that fails, or anything code holds back keeps it at home, and then the agent's part has ended.
@MainActor
final class ChosenTold {
    /// One line that may go. Only a judge's yes makes one.
    struct Line: Sendable, Equatable {
        let text: String
        fileprivate init(_ text: String) { self.text = text }
    }

    /// How likely a line is to say how it is with somebody.
    typealias About = @MainActor (String) async throws -> Double
    /// From here on it counts as saying so: likelier than not.
    nonisolated static let about = 0.5

    /// What the agent has been told of the task, and the site as its brief names it.
    private let said: [String], site: String?
    private let needs: any FactNeeds
    /// Nil where nobody asks it: then nothing picked in a form goes.
    private let about: About?
    /// What code says of a line, before any judge sees it.
    private let may: @MainActor (String) -> Bool

    /// Each question home had alone, for the run's record and its check.
    private(set) var questions: [ToldChoice] = []
    /// What's been told, in order: each stays in the agent's brief from then on.
    private(set) var lines: [Line] = []
    /// The requests it took, an unanswered one too: section 6's row 14 counts them.
    private(set) var requests = 0

    init(beside said: [String], site: String?, needs: any FactNeeds, about: About? = nil, may: @escaping @MainActor (String) -> Bool) {
        (self.said, self.site, self.needs, self.about, self.may) = (said, site, needs, about, may)
    }

    /// A question of a page's that home now has alone.
    func asks(_ question: OutlineHandlers.Unsettled) { questions.append(ToldChoice(at: Date(), question: question)) }

    /// The line the last question's answer goes as; nil when it stays at home.
    func line(for answered: OutlineHandlers.Answered?) async throws -> Line? {
        guard let place = questions.indices.last else { return nil }
        func kept(_ why: ToldChoice.Kept) -> Line? {
            questions[place].kept = why
            return nil
        }
        guard let answered else { return kept(.nobody) }
        (questions[place].by, questions[place].isInAForm) = (answered.pick.by, answered.isInAForm)
        guard answered.pick.by == .person else { return kept(.home) }
        guard let words = Self.words(answered) else { return kept(.words) }
        guard may(words) else { return kept(.code) }
        do {
            requests += 1
            let goes = try await needs.ownWords((said + lines.map(\.text) + [words]).joined(separator: "\n"), site: site)
            questions[place].goes = goes
            guard goes > OwnWords.sure else { return kept(.judge) }
            if answered.isInAForm {
                guard let about else { return kept(.form) }
                requests += 1
                let theirs = try await about(words)
                questions[place].about = theirs
                guard theirs < Self.about else { return kept(.about) }
            }
        } catch {
            if error is CancellationError || Task.isCancelled { throw error }
            return kept(.noAnswer)
        }
        let line = Line(words)
        lines.append(line)
        questions[place].told = Date()
        return line
    }

    /// The line itself, in the page's words, each in quotes of Threshold's own: which of the site's things by its name alone, anything else with
    /// what the page asks. Nil where the phone's row wouldn't hold them whole, or a form doesn't say what it asks.
    static func words(_ answered: OutlineHandlers.Answered) -> String? {
        let choice = answered.choice
        guard choice.options.indices.contains(answered.pick.index), let picked = quoted(choice.options[answered.pick.index]) else { return nil }
        guard answered.isInAForm || choice.kind != .choice else { return "Chosen: \(picked)" }
        return quoted(choice.heading).map { "Chosen for \($0): \(picked)" }
    }

    /// Words of a page's between quotes that nothing in them closes, on one line; nil for none, or more than a row holds.
    private static func quoted(_ words: String) -> String? {
        let line = LinkWire.ChoiceAsk.cut(words.map { "\"“”„«»".contains($0) ? "'" : String($0) }.joined())
        guard !line.isEmpty, line.count < LinkWire.ChoiceAsk.siteWordsLimit || !line.hasSuffix("…") else { return nil }
        return "\"\(line)\""
    }
}

/// A question of a page's that an outside agent's brief didn't settle, and whether the person's answer was told to it (`ChosenTold`), for the
/// record: kinds, times and scores, never a word.
public struct ToldChoice: Codable, Sendable, Equatable {
    /// Why an answer stayed at home.
    public enum Kept: String, Codable, Sendable {
        case home = "it was home's own answer"
        case nobody = "nobody answered it"
        case words = "it isn't one short line of the page's"
        case code = "code held it back"
        case judge = "the judge held it back"
        case form = "it's picked in a form, and nobody read whether it's about somebody"
        case about = "it's about somebody"
        case noAnswer = "no judge answered"
    }

    /// When home had the question, and how the page asked it.
    public var at: Date
    public var question: OutlineHandlers.Unsettled
    /// Who answered it, and whether that was in a form, not by one of the site's things.
    public var by: OutlineHandlers.Decider?
    public var isInAForm: Bool?
    /// How sure the judge is that what the agent has then says nothing of anyone, and how likely the answer is to be about somebody.
    public var goes: Double?
    public var about: Double?
    public var kept: Kept?
    /// When it was let go; nil where the agent's part ended here.
    public var told: Date?

    init(at: Date, question: OutlineHandlers.Unsettled) { (self.at, self.question) = (at, question) }

    /// Whether its answer might go, by what was written down of it, for the run's check: the person's own, let go by the judge, and one in a form only
    /// where it was read not to be about somebody.
    var mayGo: Bool { by == .person && (goes ?? 0) > OwnWords.sure && (isInAForm == false || about.map { $0 < ChosenTold.about } ?? false) }

    /// What the report says of it.
    var said: String {
        func number(_ score: Double) -> String { score.formatted(.number.precision(.fractionLength(2)).locale(.init(identifier: "en_US_POSIX"))) }
        let read = [goes.map { "the judge \(number($0)), it takes \(number(OwnWords.sure))" }, about.map { "about somebody \(number($0))" }].compactMap(\.self)
        let scores = read.isEmpty ? "" : " (\(read.joined(separator: "; ")))"
        return "a question the outside agent's brief didn't settle (\(question.said)): "
            + (told != nil ? "the person's own answer, told to it in one line\(scores), and it goes on" : "nothing told, since \(kept?.rawValue ?? "it was never settled")\(scores)")
    }
}
