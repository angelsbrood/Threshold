import Envelope
import Foundation

// The choice mid-task (milestone 7, A5; frames 72–73, new in dialect 3). The options are typed
// rows read from the endpoint's records of the pages a researcher put forward (decision 4):
// never a model's words or a page's text. Each end's tripwire screens each row before the
// person can see it: a row that trips is dropped and counted, and the session goes on, where a
// whole frame that trips would be withheld. Not Now is an answer with no pick.

extension LinkWire {
    /// Mac → phone: "Which one?", with up to twelve options (three until milestone 8, C6).
    public struct ChoiceAsk: WireFrame, Equatable {
        public static let frameType = FrameType.choiceAsk
        /// The most options a choice holds.
        public static let most = 12
        /// Past three options, each text an option shows keeps this many bytes (its id keeps
        /// `ChoiceOption.textLimit`), so twelve fit a frame; three or fewer are as before.
        public static let manyTextLimit = 80

        public var request: UUID
        public var task: UUID
        public var options: [ChoiceOption]
        /// Options a tripwire dropped before the person could see them. Written only when some
        /// were.
        public var dropped: Int
        public var expires: Date
        /// The page's own question for the choice, when the options are the site's own words too
        /// (the person's review, question 5, 2026-12-18): a choice nothing the person said decides
        /// and no record types. The phone shows the question and the options as plain text under
        /// Threshold's fixed words, "[site] offers these choices, in its own words". Empty when the
        /// page names no question; nil for rows typed from records, and then not sent.
        public var question: String?
        /// The answers the person's own notes point to (milestone 9, the question before the run):
        /// ids alone, never a note's words, which the phone shows from its own vault. Nothing is
        /// picked by one. Written only when there are some.
        public var marks: [NoteMark]
        /// The most marks a choice holds: the note that decided it, and one that says otherwise.
        public static let mostMarks = 2
        /// How many more options the choice has than the ones here (milestone 9, C3; the planner,
        /// 2026-12-23): it's asked in parts, and the phone says how many others there are. Written
        /// only when there are some.
        public var more: Int
        /// What the answer names for the others, no option's own id: it brings on the next part.
        public static let others: ChoiceOption.ID = "…"
        /// The most characters a question or an option in the site's own words keeps (`cut`).
        public static let siteWordsLimit = 60

        /// Options past the first `most` are left out.
        public init(request: UUID = UUID(), task: UUID, options: [ChoiceOption], dropped: Int = 0, expires: Date, question: String? = nil, marks: [NoteMark] = [], more: Int = 0) {
            self.request = request
            self.task = task
            let kept = Array(options.prefix(Self.most))
            self.options = kept.count > 3 ? kept.map { $0.cut(to: Self.manyTextLimit) } : kept
            self.dropped = dropped
            self.expires = expires
            self.question = question.map(Self.cut)
            self.marks = marks
            self.more = more
        }

        /// A note that points to an option, by the option's id and the note's in the vault.
        public struct NoteMark: Codable, Sendable, Equatable {
            public var option: ChoiceOption.ID
            public var note: UUID

            public init(option: ChoiceOption.ID, note: UUID) {
                self.option = option
                self.note = note
            }
        }

        /// Words of the site's as the phone shows them: on one line, its spaces runs of one, no mark
        /// that reorders it (`String.settled`), and past `siteWordsLimit` characters cut, ending in "…".
        public static func cut(_ words: String) -> String {
            let line = oneLine(words)
            return line.count > siteWordsLimit ? String(line.prefix(siteWordsLimit - 1)) + "…" : line
        }

        /// A choice's options as its rows, each cut as `cut` does; but those that would then read the
        /// same keep the words where they part (milestone 9, C3, 2026-12-23): the start they share is
        /// cut to a third of the row, and the rest follows from there ("Standard return, Ea…09:00").
        /// Two rows read the same only when their options' words are the same.
        public static func cut(apart options: [String]) -> [String] {
            let lines = options.map { Substring(oneLine($0)) }
            return zip(lines, apart(lines, in: 1)).map { line, row in row == short(line, in: 1) ? cut(String(line)) : row }
        }

        private static func oneLine(_ words: String) -> String { words.settled().split(whereSeparator: \.isWhitespace).joined(separator: " ") }

        /// How much of a row `text` takes: of its characters, or of the bytes a frame of many options
        /// keeps, whichever is more.
        private static func share(_ text: some StringProtocol) -> Double {
            max(Double(text.count) / Double(siteWordsLimit), Double(text.utf8.count) / Double(manyTextLimit))
        }

        /// `line` in `room`, a part of a row: whole, or its start and "…".
        private static func short(_ line: Substring, in room: Double) -> String {
            guard share(line) > room else { return String(line) }
            var start = line
            while !start.isEmpty, share(start + "…") > room { start = start.dropLast() }
            return start + "…"
        }

        /// `lines` in `room`, told apart: of those that start the same, when two would read the same,
        /// the start they share is cut to a third, and each goes on from where they part, from the
        /// start of its word where that's near.
        private static func apart(_ lines: [Substring], in room: Double) -> [String] {
            var rows = lines.map { short($0, in: room) }
            for places in Dictionary(grouping: lines.indices, by: { short(lines[$0], in: room / 3) }).values
            where Set(places.map { rows[$0] }).count < Set(places.map { lines[$0] }).count {
                let shared = places.reduce(lines[places[0]]) { shared, place in shared.prefix(zip(shared, lines[place]).prefix { $0 == $1 }.count) }
                let head = short(shared, in: room / 3), rest = room - share(head)
                guard !shared.isEmpty, rest >= share("…") else { continue }
                let word = shared.reversed().prefix { $0 != " " }.count
                let start = head == shared || share(shared.suffix(word)) > rest / 3 ? shared.count : shared.count - word
                for (place, words) in zip(places, apart(places.map { lines[$0].dropFirst(start) }, in: rest)) { rows[place] = head + words }
            }
            return rows
        }

        private enum CodingKeys: String, CodingKey { case request, task, options, dropped, expires, question, marks, more }

        /// A choice with more than `most` options, the same option twice, one that takes the others'
        /// name, more than `mostMarks` marks, or a mark on an option it doesn't hold, doesn't decode.
        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            request = try container.decode(UUID.self, forKey: .request)
            task = try container.decode(UUID.self, forKey: .task)
            options = try container.decode([ChoiceOption].self, forKey: .options)
            dropped = try container.decodeIfPresent(Int.self, forKey: .dropped) ?? 0
            expires = try container.decode(Date.self, forKey: .expires)
            question = try container.decodeIfPresent(String.self, forKey: .question).map(Self.cut)
            more = try container.decodeIfPresent(Int.self, forKey: .more) ?? 0
            guard options.count <= Self.most, Set(options.map(\.id)).count == options.count, dropped >= 0, more >= 0, !options.contains(where: { $0.id == Self.others }) else {
                throw DecodingError.dataCorruptedError(forKey: .options, in: container,
                                                       debugDescription: "a choice holds at most \(Self.most) options, each once")
            }
            marks = try container.decodeIfPresent([NoteMark].self, forKey: .marks) ?? []
            guard marks.count <= Self.mostMarks, marks.allSatisfy({ mark in options.contains { $0.id == mark.option } }) else {
                throw DecodingError.dataCorruptedError(forKey: .marks, in: container,
                                                       debugDescription: "a choice holds at most \(Self.mostMarks) marks, each on an option it shows")
            }
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(request, forKey: .request)
            try container.encode(task, forKey: .task)
            try container.encode(options, forKey: .options)
            if dropped > 0 { try container.encode(dropped, forKey: .dropped) }
            try container.encode(expires, forKey: .expires)
            try container.encodeIfPresent(question, forKey: .question)
            if !marks.isEmpty { try container.encode(marks, forKey: .marks) }
            if more > 0 { try container.encode(more, forKey: .more) }
        }

        /// Whether `pick` is one of the options it shows, or the others where it has some.
        public func offers(_ pick: ChoiceOption.ID) -> Bool {
            options.contains { $0.id == pick } || (more > 0 && pick == Self.others)
        }

        /// Whether `answer` is one this choice admits: no pick, or one it offers, and no more dropped
        /// on the phone than it was sent.
        public func admits(_ answer: ChoiceAnswer) -> Bool {
            (answer.pick.map(offers) ?? true) && (0...options.count).contains(answer.dropped)
        }
    }

    /// Phone → Mac: the person's pick, by the option's id, or none (Not Now).
    public struct ChoiceAnswer: WireFrame, Equatable {
        public static let frameType = FrameType.choiceAnswer
        public var request: UUID
        /// The option picked; nil for Not Now. Written only when there is one.
        public var pick: ChoiceOption.ID?
        /// Options the phone's own tripwire dropped. Written only when some were.
        public var dropped: Int

        public init(request: UUID, pick: ChoiceOption.ID?, dropped: Int = 0) {
            self.request = request
            self.pick = pick
            self.dropped = dropped
        }

        private enum CodingKeys: String, CodingKey, CaseIterable { case request, pick, dropped }

        /// Any key, to find one that isn't the answer's.
        private struct AnyKey: CodingKey {
            var stringValue: String
            var intValue: Int? { nil }
            init(stringValue: String) { self.stringValue = stringValue }
            init?(intValue: Int) { nil }
        }

        /// An answer with any key but its three doesn't decode: the pick goes back alone, so a
        /// mark or anything else planted beside it is refused (milestone 8, C6).
        public init(from decoder: any Decoder) throws {
            let known = Set(CodingKeys.allCases.map(\.rawValue))
            if let extra = try decoder.container(keyedBy: AnyKey.self).allKeys.first(where: { !known.contains($0.stringValue) }) {
                throw DecodingError.dataCorrupted(.init(codingPath: [extra], debugDescription: "an answer carries its pick alone"))
            }
            let container = try decoder.container(keyedBy: CodingKeys.self)
            request = try container.decode(UUID.self, forKey: .request)
            pick = try container.decodeIfPresent(String.self, forKey: .pick)
            dropped = try container.decodeIfPresent(Int.self, forKey: .dropped) ?? 0
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(request, forKey: .request)
            try container.encodeIfPresent(pick, forKey: .pick)
            if dropped > 0 { try container.encode(dropped, forKey: .dropped) }
        }
    }
}

extension LinkTripwire {
    /// `ask` with each option whose row holds a value taken out and counted in `dropped`: what
    /// each end does before the person can see it. A mark on one of them goes with it.
    public func screened(_ ask: LinkWire.ChoiceAsk) -> LinkWire.ChoiceAsk {
        var screened = ask
        screened.options = ask.options.filter { option in
            (try? JSONEncoder().encode(option)).map(admits) ?? false
        }
        screened.dropped += ask.options.count - screened.options.count
        screened.marks = ask.marks.filter { mark in screened.options.contains { $0.id == mark.option } }
        return screened
    }
}
