import Envelope
import Foundation

// The choice mid-task (milestone 7, A5; frames 72–73, new in dialect 3). The options are typed
// rows read from the endpoint's records of the pages a researcher put forward (decision 4):
// never a model's words or a page's text. Each end's tripwire screens each row before the
// person can see it: a row that trips is dropped and counted, and the session goes on, where a
// whole frame that trips would be withheld. Not Now is an answer with no pick.

extension LinkWire {
    /// Mac → phone: "Which one?", with up to twelve options (three until milestone 8, C6: a
    /// cinema's showtimes).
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

        /// Options past the first `most` are left out.
        public init(request: UUID = UUID(), task: UUID, options: [ChoiceOption], dropped: Int = 0, expires: Date) {
            self.request = request
            self.task = task
            let kept = Array(options.prefix(Self.most))
            self.options = kept.count > 3 ? kept.map { $0.cut(to: Self.manyTextLimit) } : kept
            self.dropped = dropped
            self.expires = expires
        }

        private enum CodingKeys: String, CodingKey { case request, task, options, dropped, expires }

        /// A choice with more than `most` options, or the same option twice, doesn't decode.
        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            request = try container.decode(UUID.self, forKey: .request)
            task = try container.decode(UUID.self, forKey: .task)
            options = try container.decode([ChoiceOption].self, forKey: .options)
            dropped = try container.decodeIfPresent(Int.self, forKey: .dropped) ?? 0
            expires = try container.decode(Date.self, forKey: .expires)
            guard options.count <= Self.most, Set(options.map(\.id)).count == options.count, dropped >= 0 else {
                throw DecodingError.dataCorruptedError(forKey: .options, in: container,
                                                       debugDescription: "a choice holds at most \(Self.most) options, each once")
            }
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(request, forKey: .request)
            try container.encode(task, forKey: .task)
            try container.encode(options, forKey: .options)
            if dropped > 0 { try container.encode(dropped, forKey: .dropped) }
            try container.encode(expires, forKey: .expires)
        }

        /// Whether `answer` is one this choice admits: no pick, or one of the options it showed,
        /// and no more dropped on the phone than it was sent.
        public func admits(_ answer: ChoiceAnswer) -> Bool {
            (answer.pick.map { pick in options.contains { $0.id == pick } } ?? true) && (0...options.count).contains(answer.dropped)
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
    /// each end does before the person can see it.
    public func screened(_ ask: LinkWire.ChoiceAsk) -> LinkWire.ChoiceAsk {
        var screened = ask
        screened.options = ask.options.filter { option in
            (try? JSONEncoder().encode(option)).map(admits) ?? false
        }
        screened.dropped += ask.options.count - screened.options.count
        return screened
    }
}
