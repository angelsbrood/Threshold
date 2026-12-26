import Foundation
import Synchronization

/// Every request sent to a provider: which provider, which step, when, how many bytes,
/// and hashes of the bytes and of each frame carried. Never the content, and never a
/// token. It's how a run shows one request per step and none after the checkout signal.
///
/// It also stops requests before they're sent. Its tripwire looks for the synthetic profile's
/// values in the request's bytes, screenshot included. Its screen (milestone 4, item 3) looks
/// for the details the local layer's brief left out in the request's text, the brief and the
/// history, as whole words ignoring case (`Phrase.words`): in a screenshot's base64, a short
/// word like a name turns up by chance.
public final class RequestLog: Sendable {
    public struct Record: Codable, Sendable, Equatable {
        public var provider: String
        public var step: Int
        public var time: Date
        /// The size of the exact bytes sent.
        public var bytes: Int
        /// SHA-256 of those bytes.
        public var sha256: String
        /// SHA-256 of each frame the request carried, in order.
        public var frames: [String]
        /// Whether the request's brief was the one the log expected then (the local layer's, or
        /// the sharper one after the loop went back). Nil when it was given none.
        public var carriesBrief: Bool?
        /// True for a step's request sent again (milestone 7, A3: the local executor's one retry);
        /// absent for every first request, so older logs read and write as they did.
        public var retry: Bool? = nil
    }

    /// A request the log stopped: it held one of the tripwire's values or the screen's details,
    /// and wasn't sent.
    public struct Trip: Sendable, Equatable {
        public enum Kind: String, Sendable {
            /// The tripwire: one of its values, in the request's bytes.
            case tripwire
            /// The screen: a detail the brief left out, in the request's text.
            case screen
        }

        public var provider: String
        public var step: Int
        public var time: Date
        public var kind: Kind
    }

    /// The error a stopped request throws. It never says which value or detail was found.
    public struct Tripped: Error, Equatable, CustomStringConvertible {
        public var trip: Trip
        public var description: String {
            switch trip.kind {
            case .tripwire: "the request for step \(trip.step) held a value from the request log's tripwire, so it wasn't sent"
            case .screen: "the request for step \(trip.step) held a detail the brief left out, so it wasn't sent"
            }
        }
    }

    private let lines: JSONLines<Record>
    private let needles: [Data]
    private let screen: [String]
    private let expected: Mutex<String?>
    private let tripped = Mutex<[Trip]>([])
    private let watch: (@Sendable (String) -> [String])?
    private let watched = Mutex<[String]>([])
    private let heardIn = Mutex(0)

    public var url: URL { lines.url }
    public var records: [Record] { lines.records }
    /// How many values the tripwire looks for.
    public var tripwireSize: Int { needles.count }
    /// How many details the screen looks for.
    public var screenSize: Int { screen.count }
    /// Requests the tripwire or the screen stopped.
    public var trips: [Trip] { tripped.withLock { $0 } }
    /// The brief each request should carry from now on.
    public var brief: String? { expected.withLock { $0 } }
    /// What the watch found in the requests sent, each once, in the order found.
    public var heard: [String] { watched.withLock { $0 } }
    /// How many of the requests sent held something the watch listens for (milestone 7, B7).
    public var heardRequests: Int { heardIn.withLock { $0 } }

    /// Starts a new log at `url`, replacing any file there. The folder must exist. A request is
    /// refused, never logged and never sent, when its bytes hold any of `tripwire` (UTF-8, such
    /// as the synthetic profile's canaries), or its text (`StepRequest.screened`) holds any of
    /// `screen` (the details a brief left out, trimmed by `Phrase.detail`). `brief` is the brief every request should
    /// carry, which each record says it did or didn't.
    ///
    /// `watch` (milestone 6 breadth, item 6) gets each sent request's brief and history, and
    /// returns what it finds there: an evaluation's `never` phrases, by the evaluation's own
    /// matcher. It stops nothing; `heard` collects what it found, so a run can say what reached
    /// the provider.
    ///
    /// `screenStops` false (milestone 7, A4: decision 3's one extra arrangement, an inside planner
    /// that reads the draw for an inside executor) keeps the screen armed but stopping nothing:
    /// `screenPassed` counts the requests it would have stopped, and the pages are scored instead.
    /// The tripwire always stops.
    ///
    /// `letsGuesses` (milestone 9, the mask; the planner, 2026-12-25): a detail the agent itself said in an earlier step is its own
    /// guess, which the screen counts (`guessed`) and doesn't stop: an agent stopped for one word and not for another learns by it which
    /// is at home. For an agent that's told nothing of home; row 18 still judges what it sends a site.
    ///
    /// `noting` (milestone 9, the mask): words it stops nothing for, and only remembers from when the requests that were
    /// sent told of each, in whatever form and order (`noted`). In memory, never in the file.
    ///
    /// `asksOwn` (row 18; the planner, 2026-12-26): the lines the agent is told that are the ask's own, as they're sent: what of
    /// `noting` was told by those, and what by anything else, is remembered apart (`whose`).
    public init(url: URL, tripwire: [String] = [], screen: [String] = [], brief: String? = nil,
                watch: (@Sendable (String) -> [String])? = nil, screenStops: Bool = true, letsGuesses: Bool = false, noting: [String] = [], asksOwn: [String] = []) throws {
        lines = try JSONLines(url: url)
        needles = tripwire.map { Data($0.utf8) }.filter { !$0.isEmpty }
        self.screen = screen.compactMap(Phrase.detail)
        expected = Mutex(brief)
        self.watch = watch
        self.screenStops = screenStops
        self.letsGuesses = letsGuesses
        self.asksOwn = asksOwn
        self.noting = Dictionary(noting.compactMap(Phrase.detail).map { ($0, ToldText.telling($0)) }) { first, _ in first }
    }

    /// Each detail it notes, with the words that tell of it wherever they stand (`ToldText.telling`).
    private let noting: [String: [String]]
    /// What a request can tell of: a detail in its own words, or one of the words that tell of it.
    public enum Told: Hashable, Sendable {
        case detail(String), word(String)
    }
    /// When a request first told of each.
    private let noted = Mutex<[Told: Date]>([:])
    /// Of what it notes, all that the requests sent by `time` told of: what the agent had been told by then, or had said itself.
    public func noted(by time: Date) -> Set<Told> { Set(noted.withLock { $0.filter { $0.value <= time }.keys }) }
    /// Of what it notes, all that `text` tells of, but for what's `known`. Threshold's own sentences that are in every run the same
    /// (`StepRequest.fixed`) tell of nothing, each taken out whole: a word of theirs that's elsewhere too is noted. It records
    /// nothing: a report's control asks it.
    public func notes(in text: String, but known: Set<Told> = []) -> Set<Told> {
        let its = Set(noting.keys.map(Told.detail) + noting.values.joined().map(Told.word)).subtracting(known)
        guard !its.isEmpty else { return [] }
        let text = ToldText(Self.withoutFixed(text))
        return its.filter { its in
            switch its {
            case .detail(let detail): text.says(detail)
            case .word(let word): text.tells(word)
            }
        }
    }
    /// The details it notes that count as told where agents were told `its`, over any number of requests: a detail in its own
    /// words, or ONE of the words that tell of it.
    public func told(_ its: Set<Told>) -> Set<String> {
        Set(noting.filter { detail, words in its.contains(.detail(detail)) || words.contains { its.contains(.word($0)) } }.keys)
    }

    /// The lines of what the agent is told that are the ask's own.
    private let asksOwn: [String]
    /// What requests told of, by whose words it was, each with when they first did: the ask's own lines, or anything else they held.
    public struct Whose: Sendable, Equatable {
        public private(set) var asks: [Told: Date] = [:]
        public private(set) var others: [Told: Date] = [:]

        /// With what one more request told of at `time`.
        public mutating func tell(asks: Set<Told>, others: Set<Told>, at time: Date) {
            for its in asks { self.asks[its] = min(self.asks[its] ?? time, time) }
            for its in others { self.others[its] = min(self.others[its] ?? time, time) }
        }
    }
    private let toldBy = Mutex(Whose())
    /// Of what it notes, what the requests sent told of, by whose words.
    public var whose: Whose { toldBy.withLock { $0 } }
    /// What a request holding `texts` would tell of, by whose words: of `lines`, each one that stands there whole, and all the rest. It
    /// records nothing: a report's control asks it.
    public func reads(_ texts: [String], lines: [String]) -> (asks: Set<Told>, others: Set<Told>) {
        let its = Set(texts.flatMap { $0.components(separatedBy: "\n") }), own = lines.filter(its.contains)
        return (notes(in: own.joined(separator: "\n")), notes(in: texts.map { Self.without(own, $0) }.joined(separator: "\n")))
    }
    /// Whether the requests sent by `time` told of `details` in the ask's own words (row 18; the planner, 2026-12-26): each word of theirs
    /// that a request held stood in the ask's own lines, no later than anywhere else, and none of them stood whole anywhere else. Nil
    /// where no request told of them at all.
    public func isInTheAsksWords(_ details: [String], by time: Date, of whose: Whose) -> Bool? {
        func first(_ its: Told, _ told: [Told: Date]) -> Date? { told[its].flatMap { $0 <= time ? $0 : nil } }
        let whole = details.map(Told.detail), words = Set(details.flatMap { noting[$0] ?? [] }).map(Told.word)
        guard (whole + words).contains(where: { first($0, whose.asks) != nil || first($0, whose.others) != nil }) else { return nil }
        return whole.allSatisfy { first($0, whose.others) == nil } && words.allSatisfy { word in
            guard let other = first(word, whose.others) else { return true }
            return first(word, whose.asks).map { $0 <= other } ?? false
        }
    }

    /// Notes `words` an agent said or typed itself at `time`, where no further request of its will hold them.
    public func hears(_ words: String, at time: Date) { note([words], sent: Data(), aside: [], at: time) }
    /// Notes what `texts` tell of at `time`, of what no request has told of yet, and each detail that's in the words of what was sent,
    /// `body`, whatever was said to be in it: but for those in `aside`, bodies that tell an agent nothing.
    private func note(_ texts: [String], sent body: Data, aside: [Data], at time: Date) {
        guard !noting.isEmpty else { return }
        let sent = Self.words(of: body), its = told(in: texts, sent: sent, aside: aside, but: noted(by: time))
        noted.withLock { noted in for its in its { noted[its] = min(noted[its] ?? time, time) } }
        guard !asksOwn.isEmpty else { return toldBy.withLock { $0.tell(asks: [], others: its, at: time) } }
        // The ask's own lines are those that stand in what was sent, not in what was said to be.
        let lines = Set(sent.components(separatedBy: "\n")), own = asksOwn.filter(lines.contains)
        let rest = told(in: texts.map { Self.without(own, $0) }, sent: Self.without(own, sent), aside: aside, but: Set(whose.others.keys))
        let asks = notes(in: own.joined(separator: "\n"))
        toldBy.withLock { $0.tell(asks: asks, others: rest, at: time) }
    }

    /// What `texts` tell of but for what's `known`, and each detail that's in `sent`, the words of what was sent.
    private func told(in texts: [String], sent: String, aside: [Data], but known: Set<Told>) -> Set<Told> {
        var its = notes(in: texts.joined(separator: "\n"), but: known)
        let rest = noting.keys.filter { !known.union(its).contains(.detail($0)) }
        guard !rest.isEmpty else { return its }
        let words = SentText(Self.withoutFixed(sent)), found = rest.filter(words.says)
        if !found.isEmpty { its.formUnion(found.filter { detail in !aside.contains { SentText(Self.words(of: $0)).says(detail) } }.map(Told.detail)) }
        return its
    }

    /// `text` without, for each of `lines`, the first line equal to it.
    private static func without(_ lines: [String], _ text: String) -> String {
        guard !lines.isEmpty else { return text }
        var its = text.components(separatedBy: "\n")
        for line in lines { if let place = its.firstIndex(of: line) { its.remove(at: place) } }
        return its.joined(separator: "\n")
    }

    /// `text` with Threshold's own sentences that are in every run the same taken out, each whole.
    private static func withoutFixed(_ text: String) -> String { StepRequest.fixed.reduce(text) { $0.replacingOccurrences(of: $1, with: "\n") } }

    /// The words of a request's bytes: each text its JSON holds, but for a picture's; the bytes themselves where they're none.
    private static func words(of body: Data) -> String {
        guard let object = try? JSONSerialization.jsonObject(with: body) else { return String(decoding: body, as: UTF8.self) }
        func texts(_ value: Any) -> [String] {
            switch value {
            case let text as String: text.utf8.count > 2000 && !text.utf8.contains(UInt8(ascii: " ")) ? [] : [text]
            case let list as [Any]: list.flatMap(texts)
            case let its as [String: Any]: its.sorted { $0.key < $1.key }.flatMap { texts($0.value) }
            default: []
            }
        }
        return texts(object).joined(separator: "\n")
    }

    private let letsGuesses: Bool
    private let guesses = Mutex<Set<String>>([])
    /// How many of the details it looks for the agent had said itself, with nobody having told it.
    public var guessed: Int { guesses.withLock { $0.count } }

    private let screenStops: Bool
    private let passed = Mutex(0)
    /// The requests the screen would have stopped, had it been stopping (decision 3's arrangement).
    public var screenPassed: Int { passed.withLock { $0 } }

    /// From now on, each request should carry `brief`: the sharper brief, when the loop goes
    /// back once (milestone 4, item 4). The screen stays as it was.
    public func expect(brief: String) {
        expected.withLock { $0 = brief }
    }

    /// Records `request` as it's sent: `body` is exactly what goes to the provider, rendered from
    /// it. Call it before sending, because it throws `Tripped` if the tripwire finds a value in
    /// `body`, or the screen a detail in the request's brief or history.
    @discardableResult
    public func record(provider: String, request: StepRequest, body: Data, aside: [Data] = []) throws -> Record {
        try record(provider: provider, step: request.step, brief: request.brief, text: request.screened,
                   frames: [request.screenshot.sha256], body: body, own: request.agentsOwn, aside: aside + [request.calls])
    }

    /// Records any request as it's sent (milestone 7, A2: a planner's too): `brief` is the brief it
    /// carries, `text` everything the screen reads (the brief and anything else in words), `frames`
    /// the hashes of the frames it carries, and `body` exactly what goes to the agent. It throws
    /// `Tripped` as a step's record does. `retry` marks the step's request sent again, and `own` is what of `text` is the
    /// agent's own words. `aside` (milestone 9, the mask): what `body` holds that tells the agent nothing, as bodies of their
    /// own: Threshold's own words, those of a request that has nothing to tell (`StepRequest.blank`), and the agent's own.
    @discardableResult
    public func record(provider: String, step: Int, brief carried: String, text: String, frames: [String], body: Data, retry: Bool = false, own: String = "", aside: [Data] = []) throws -> Record {
        if needles.contains(where: { body.range(of: $0) != nil }) {
            throw trip(provider, step, .tripwire)
        }
        let found = screen.filter { Phrase.words($0, in: text) }, said = letsGuesses ? found.filter { Phrase.words($0, in: own) } : []
        if !said.isEmpty { guesses.withLock { $0.formUnion(said) } }
        if found.count > said.count {
            guard !screenStops else { throw trip(provider, step, .screen) }
            passed.withLock { $0 += 1 }
        }
        let record = Record(provider: provider, step: step, time: Date(), bytes: body.count, sha256: body.sha256,
                            frames: frames, carriesBrief: brief.map { carried == $0 }, retry: retry ? true : nil)
        // A request recorded concurrently with `expect(brief:)` is judged against either; the
        // loop changes the brief only between its passes.
        lines.append(record)
        note([carried, text], sent: body, aside: aside, at: record.time)
        if let heard = watch?(text), !heard.isEmpty {
            watched.withLock { all in all += heard.filter { !all.contains($0) } }
            heardIn.withLock { $0 += 1 }
        }
        return record
    }

    /// Whether the screen would stop a request holding `text`. It records nothing: a report uses
    /// it for its control.
    public func wouldStop(_ text: String) -> Bool {
        screen.contains { Phrase.words($0, in: text) }
    }

    private func trip(_ provider: String, _ step: Int, _ kind: Trip.Kind) -> Tripped {
        let trip = Trip(provider: provider, step: step, time: Date(), kind: kind)
        tripped.withLock { $0.append(trip) }
        return Tripped(trip: trip)
    }

    public static func read(_ url: URL) throws -> [Record] {
        try JSONLines<Record>.read(url)
    }
}

/// A log file of JSON lines with sorted keys, written one record at a time, and kept in
/// memory too. Times are ISO 8601 with milliseconds.
public final class JSONLines<Record: Codable & Sendable>: Sendable {
    public let url: URL
    private let state: Mutex<(handle: FileHandle, records: [Record])>

    /// Starts a new file at `url`, replacing any file there. The folder must exist.
    public init(url: URL) throws {
        self.url = url
        guard FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: url.path])
        }
        state = Mutex((try FileHandle(forWritingTo: url), []))
    }

    deinit {
        state.withLock { try? $0.handle.close() }
    }

    public func append(_ record: Record) {
        // A record that can't be encoded or written is a bug in Threshold; say so loudly.
        let line = try! Self.encoder.encode(record) + Data("\n".utf8)
        state.withLock { state in
            try! state.handle.write(contentsOf: line)
            state.records.append(record)
        }
    }

    public var records: [Record] {
        state.withLock { $0.records }
    }

    public static func read(_ url: URL) throws -> [Record] {
        try String(contentsOf: url, encoding: .utf8).split(separator: "\n").map {
            try decoder.decode(Record.self, from: Data($0.utf8))
        }
    }

    /// `date` as these lines keep it: written the way a record's time is written and read back.
    /// The written time is cut to the millisecond, and not as a plain floor: about half of the
    /// times that fall on a millisecond are written a millisecond low, and a time read back drifts
    /// lower if written again. So a time in memory is compared with one read from a log through
    /// this, exactly, never by a window and never by writing the read time again (milestone 8,
    /// B5). Nil only if the time won't read back, which no written time does.
    public static func kept(_ date: Date) -> Date? {
        try? timeFormat.parse(date.formatted(timeFormat))
    }

    /// How a line is written, for a log that more than one hand adds to.
    public static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(date.formatted(timeFormat))
        }
        return encoder
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            try timeFormat.parse(try decoder.singleValueContainer().decode(String.self))
        }
        return decoder
    }
}

private let timeFormat = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
