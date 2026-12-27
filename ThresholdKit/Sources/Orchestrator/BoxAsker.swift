import Facts
import Fields
import Foundation
import Handoff
import Link

/// Who's asked what a site's form needs and nobody said (milestone 9, stepping in; the planner, 2026-12-25): the paired iPhone,
/// or a test's stand-in.
@MainActor
public protocol BoxAsker: AnyObject {
    /// Whether anybody can be asked now: an iPhone from before shows no such card.
    var canAsk: Bool { get }
    /// The person's answers to `boxes` of `site`'s form, in their order; none where they stopped or didn't answer in time.
    func answers(to boxes: [LinkWire.BoxAsk.Box], of site: String) async throws -> LinkDesk.BoxReply
}

/// The person on the paired iPhone, for the task `run`.
@MainActor
public final class LinkBoxAsker: BoxAsker {
    private let run: LinkDesk.Run
    public init(run: LinkDesk.Run) { self.run = run }
    public var canAsk: Bool { run.asksBoxes }
    public func answers(to boxes: [LinkWire.BoxAsk.Box], of site: String) async throws -> LinkDesk.BoxReply { try await run.answers(to: boxes, of: site) }
}

/// What became of the boxes a form needed and nobody had answered, as a run's log keeps it: never which or what.
enum BoxCard: String, Codable, Equatable {
    case answered
    /// They stopped the task, or no answer came in time.
    case unanswered = "not answered"
    /// Nobody's there to ask, or their iPhone is from before.
    case nobody = "nobody to ask"
    /// One is of a kind the card has no place for: words, a day, a time, or a box to tick, which is a Face ID's to agree to.
    case kind = "of a kind that isn't asked"
    case tooMany = "too many"
    /// Two of the form's questions read the same, or one can't be shown whole.
    case unclear = "a question that isn't clear by itself"
    /// The form asks for a code, or for a card's details.
    case code = "beside a code or a card"
}

extension BoxCard {
    /// Asks `person` for `open`, all that a form of `site`'s still needs, on one card. What a card can ask is code's: a list's answers or a short
    /// number, each by a question that reads like no other of `questions`, the form's own, and never beside a box for a code or a card. Their
    /// answers in order come with `.answered` alone.
    @MainActor
    static func ask(_ person: (any BoxAsker)?, for open: [FormBox?], among questions: [String], besideACode: Bool, of site: String?) async throws -> (card: BoxCard, answers: [Int], tooLong: Int?) {
        guard let person, person.canAsk, let site else { return (.nobody, [], nil) }
        guard !besideACode else { return (.code, [], nil) }
        guard open.count <= LinkWire.BoxAsk.mostBoxes else { return (.tooMany, [], nil) }
        guard open.allSatisfy({ [.list, .number].contains($0?.kind) }) else { return (.kind, [], nil) }
        let boxes = open.compactMap { $0.flatMap(LinkWire.BoxAsk.Box.init) }, all = questions.map(SheetLines.oneLine)
        guard boxes.count == open.count, boxes.allSatisfy({ box in all.count { $0 == box.question } == 1 }) else { return (.unclear, [], nil) }
        let reply = try await person.answers(to: boxes, of: site)
        guard let answers = reply.answers, answers.count == boxes.count, zip(boxes, answers).allSatisfy({ $0.admits($1) }) else { return (.unanswered, [], reply.tooLong) }
        return (.answered, answers, reply.tooLong)
    }
}

/// What one box of a form went with, for the approval sheet: the site's question and the answer, in the words the person
/// knows them by. At home alone, never written.
struct HandLine: Equatable {
    var line: SheetLines.Entered
    /// What the last page would say of it: the site's question with the answer as the form holds it, and the same with the words of its row.
    private var bare: Said, whole: Said
    private struct Said: Equatable {
        var question: String, held: String
        /// The ways a page may say it, each words beside others.
        var ways: [[String]]
        /// How many figures it has: a price has some.
        var figures: Int { (question + held).count(where: \.isNumber) }
    }

    /// `row` is the box with the words the site has beside it, where there are any (`HeldBox.onSheet`), and `heading` its group's.
    init(_ box: FormBox, row: FormBox? = nil, under heading: String = "", on page: String, _ value: BoxValue, _ source: SheetLines.Entered.Source) {
        func said(_ box: FormBox) -> Said {
            let held = switch value {
            case .text(let text): text
            case .answer(let place): box.answers.indices.contains(place) ? box.answers[place] : ""
            case .tick: "yes"
            }
            let own = SheetLines.oneLine(box.question), answer = SheetLines.oneLine(held), question = own.isEmpty ? SheetLines.oneLine(page) : own
            var ways = [[question, answer]]
            // A choice under no heading says it alone; a box of a group can stand without its heading, or beside it as what was chosen there.
            if own.isEmpty, case .answer = value { ways.append([answer, "yes"]) }
            let start = SheetLines.oneLine(heading) + ": "
            if heading.hasWords, own.hasPrefix(start) {
                let alone = String(own.dropFirst(start.count))
                ways.append([alone, answer])
                if value == .tick { ways.append([SheetLines.oneLine(heading), alone]) }
            }
            return Said(question: question, held: held, ways: ways)
        }
        (bare, whole) = (said(box), said(row ?? box))
        let held = whole.held
        // A day as people write it, and not as a form holds it.
        let day = box.kind == .day ? CalendarDay(held).flatMap { Calendar(identifier: .gregorian).date(from: DateComponents(year: $0.year, month: $0.month, day: $0.day)) } : nil
        let answer = day.map { $0.formatted(date: .abbreviated, time: .omitted) } ?? (value == .tick ? "Yes" : held)
        line = SheetLines.Entered(whole.question, answer, source)
    }

    /// Whether the last page says it itself: the same words beside the same answer, and every figure its row has. Where that isn't plain it's
    /// a line of its own.
    func isSaid(by last: Commitment?) -> Bool { says(whole, last) || (whole.figures == bare.figures && says(bare, last)) }

    private func says(_ said: Said, _ last: Commitment?) -> Bool {
        last?.facts.contains { fact in
            let value: String? = switch fact.value {
            case .number(let number): "\(number)"
            case .count(let count): "\(count)"
            // The box holds the number alone; the page writes what it counts beside it.
            case .quantity(let number, _): "\(number)"
            case .date(let day): day.description
            case .yesNo(let yes): yes ? "yes" : nil
            default: fact.value.words.map(SheetLines.oneLine)
            }
            return value.map { said.ways.contains([SheetLines.oneLine(fact.label), $0]) } ?? false
        } ?? false
    }
}
