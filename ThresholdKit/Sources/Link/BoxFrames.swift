import Envelope
import Fields
import Foundation

// What a site's form needs and nobody said (milestone 9, stepping in; the planner, 2026-12-25; frames 74–75). One card for one
// form, answered while the form waits at home, so an errand needn't start over for want of a number. The question is the
// site's, so anything a site might ask for on Threshold's own card is kept small, by code and with no word read: a list to pick
// from or a number of three digits at most, which no code, PIN, year or card number fits. An iPhone from before says nothing
// of these in its `Hello` and is never asked.

extension LinkWire {
    /// Mac → phone: a form's open boxes, in its order, each with the site's question whole.
    public struct BoxAsk: WireFrame, Equatable {
        public static let frameType = FrameType.boxAsk
        /// The most boxes of one form, and answers of one list. With more it's a form for the person to fill in.
        public static let mostBoxes = 3, mostAnswers = 12
        /// The longest a question or an answer may be. One that's longer isn't asked: the card shows it whole or not at all.
        public static let longest = 300
        /// The largest number that can be given.
        public static let mostNumber = 999

        public struct Box: Codable, Sendable, Hashable {
            public enum Kind: String, Codable, Sendable, CaseIterable { case list, number }

            public var question: String
            public var kind: Kind
            /// The site's own answers, in its order; empty but for a list.
            public var answers: [String]

            public init(_ question: String, _ kind: Kind, answers: [String] = []) {
                (self.question, self.kind, self.answers) = (SheetLines.oneLine(question), kind, answers.map(SheetLines.oneLine))
            }

            /// A site's box as the card asks it; nil for a kind it has no place for, such as words or a day.
            public init?(_ box: FormBox) {
                switch box.kind {
                case .list: self.init(box.question, .list, answers: box.answers)
                case .number: self.init(box.question, .number)
                case .words, .day, .time, .tick: return nil
                }
                guard isShowable else { return nil }
            }

            var isShowable: Bool {
                let texts = [question] + answers
                return texts.allSatisfy { !$0.isEmpty && $0.count <= BoxAsk.longest && $0 == SheetLines.oneLine($0) } && Set(answers).count == answers.count
                    && (kind == .list ? 1...BoxAsk.mostAnswers ~= answers.count : answers.isEmpty)
            }

            /// Whether `answer` is one: a place in the list, or a number that isn't too long.
            public func admits(_ answer: Int) -> Bool { kind == .list ? answers.indices.contains(answer) : 0...BoxAsk.mostNumber ~= answer }
        }

        /// What somebody typed for a number.
        public enum Typed: Sendable, Equatable {
            case nothing, number(Int)
            /// More digits than can be passed on, so nothing of it is.
            case tooLong
            /// Anything but digits, such as a fraction or a sum with its sign.
            case other

            public init(_ text: String) {
                let digits = text.filter { !$0.isWhitespace }, values = digits.compactMap(\.wholeNumberValue)
                self = if digits.isEmpty { .nothing } else if values.count != digits.count || !values.allSatisfy({ 0...9 ~= $0 }) { .other }
                    else if values.count > String(BoxAsk.mostNumber).count { .tooLong } else { .number(values.reduce(0) { $0 * 10 + $1 }) }
            }
        }

        public var request: UUID
        public var task: UUID
        /// The site's registered name, by code from its address and never what a page calls itself.
        public var site: String
        public var boxes: [Box]
        public var expires: Date

        public init(request: UUID = UUID(), task: UUID, site: String, boxes: [Box], expires: Date) {
            (self.request, self.task, self.site, self.boxes, self.expires) = (request, task, site, boxes, expires)
        }

        /// Whether a card can ask it: something to answer, each box whole, and no two that read the same, which nobody
        /// could tell apart.
        public var isShowable: Bool {
            !site.isEmpty && 1...Self.mostBoxes ~= boxes.count && boxes.allSatisfy(\.isShowable) && Set(boxes.map(\.question)).count == boxes.count
        }

        /// Whether `answers` answer it: one for each box, in their order.
        public func admits(_ answers: [Int]) -> Bool { answers.count == boxes.count && zip(boxes, answers).allSatisfy { $0.admits($1) } }
    }

    /// Phone → Mac: what the person answered, or that they stopped the task.
    public struct BoxAnswer: WireFrame, Equatable {
        public static let frameType = FrameType.boxAnswer
        public var request: UUID
        /// For each box in the ask's order, the place of the answer in its list or the number itself. Nil: none was given.
        public var answers: [Int]?
        /// How many boxes held a number too long to send when the person stopped: counted, never which or what.
        public var tooLong: Int

        public init(request: UUID, answers: [Int]?, tooLong: Int = 0) { (self.request, self.answers, self.tooLong) = (request, answers, tooLong) }
    }
}
