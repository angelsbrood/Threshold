import Foundation

/// The judge's rounds: a calendar with more candidates than one call holds is judged in rounds
/// of `perRound`, and each round's pick goes to a final round. `round` returns a candidate's own
/// number, or nil. Apart from the model, so it's tested without one.
public enum JudgeRounds {
    public static func pick(among candidates: [JudgeCandidate], perRound: Int,
                            round: ([JudgeCandidate]) async throws -> Int?) async throws -> Int? {
        guard !candidates.isEmpty, perRound > 1 else { return nil }
        if candidates.count <= perRound {
            let number = try await round(candidates)
            return candidates.contains { $0.number == number } ? number : nil
        }
        var finalists: [JudgeCandidate] = []
        for start in stride(from: 0, to: candidates.count, by: perRound) {
            let chunk = Array(candidates[start..<min(start + perRound, candidates.count)])
            if let number = try await round(chunk), let pick = chunk.first(where: { $0.number == number }) {
                finalists.append(pick)
            }
        }
        guard finalists.count > 1 else { return finalists.first?.number }
        return try await pick(among: finalists, perRound: perRound, round: round)
    }
}

/// The names the "about" words hold, and the candidates whose titles hold every one of them:
/// a structural narrowing before the model, so "the dinner with Wren" never reaches a dinner
/// with Ash. A name is a capitalised word after the first, or a first word with "'s" ("Wren's
/// birthday dinner"). Words with no name narrow nothing.
public enum JudgeNames {
    public static func names(in about: String) -> [String] {
        let words = about.split(whereSeparator: { $0.isWhitespace || ",;:()".contains($0) }).map(String.init)
        var names: [String] = []
        for (index, word) in words.enumerated() {
            var name = word.replacingOccurrences(of: "’", with: "'")
            let possessive = name.hasSuffix("'s")
            if possessive { name.removeLast(2) }
            name = name.trimmingCharacters(in: .punctuationCharacters)
            guard let first = name.first, first.isUppercase, index > 0 || possessive else { continue }
            names.append(name)
        }
        return names
    }

    /// `candidates` whose titles hold each of `about`'s names, case and accents aside.
    public static func narrow(_ candidates: [JudgeCandidate], about: String) -> [JudgeCandidate] {
        let names = names(in: about)
        guard !names.isEmpty else { return candidates }
        return candidates.filter { candidate in
            names.allSatisfy { candidate.title.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        }
    }
}

#if canImport(FoundationModels)
import FoundationModels

/// The judged step on Apple's on-device model (milestone 6 grants, item 4): a
/// `LanguageModelSession` with guided generation picks one candidate's number, or none. It sees
/// only the candidates' titles and dates and the grant's "about" words, and it can only answer
/// with a number, so a title that reads like an instruction can at worst cost a wrong pick, which
/// is one date, never a word of the calendar's. Measured with `threshold-dev grants eval`.
public struct ModelJudge: AboutJudge {
    /// Candidates per call: a month of a busy calendar fits the model's context in rounds.
    public static let perRound = 40

    @Generable
    struct Pick {
        @Guide(description: "The number of the one event the description is about, or 0 if none of them is.")
        var number: Int
    }

    /// Kinds of occasion, for the check after a pick: the model names the description's and the
    /// event's, and code compares them. Meals are told apart: a lunch isn't the dinner asked about.
    @Generable
    enum Occasion: String {
        case dinner, lunch, breakfast, coffee, drinks, party, housewarming, wedding, performance, travel, appointment, meeting, lesson, sport, school, other
    }

    /// The check after a pick: the occasion the description names, then the event's.
    @Generable
    struct Kinds {
        @Guide(description: "The kind of occasion the description names. A birthday dinner is a dinner; leaving or farewell drinks are drinks; a play, concert or show is a performance; a flight or trip is travel; a dentist, doctor or haircut is an appointment.")
        var described: Occasion
        @Guide(description: "The kind of occasion the event's title names, by the same rules. A title may be short or use abbreviations, such as \"w/\" for \"with\" or \"bday\" for \"birthday\".")
        var event: Occasion
    }

    static let checking = """
        You name the kind of occasion a short description names, and the kind a calendar event's \
        title names, each from the list given.
        """

    static let instructions = """
        You match a short description to one calendar event, by the events' titles and dates. \
        Answer with the number of the event the description is about. If none of the events is \
        that event, answer 0. An event for another person, or another occasion with the same \
        person, is not the event described.
        """

    private let calendar: Calendar
    private let locale: Locale
    /// Whether a pick is checked before it's answered (`Check`). The eval measures both.
    private let checks: Bool

    /// `calendar` and `locale` word the dates the model reads, in the phone's time zone.
    public init(calendar: Calendar = .current, locale: Locale = Locale(identifier: "en_GB"), checks: Bool = true) {
        self.calendar = calendar
        self.locale = locale
        self.checks = checks
    }

    public func availability() async -> JudgeAvailability {
        switch SystemLanguageModel.default.availability {
        case .available: .available
        case .unavailable(let reason): .unavailable("\(reason)")
        }
    }

    public func pick(about: String, among candidates: [JudgeCandidate]) async throws -> Int? {
        // The names first, by code: an event that doesn't name the people asked about isn't it.
        let candidates = checks ? JudgeNames.narrow(candidates, about: about) : candidates
        let picked = try await JudgeRounds.pick(among: candidates, perRound: Self.perRound) { chunk in
            try await round(about: about, among: chunk)
        }
        guard checks, let picked, let candidate = candidates.first(where: { $0.number == picked }) else { return picked }
        // A near miss is the common wrong pick: the same person on another occasion, or the
        // same occasion for someone else. The names went first; the check compares the kinds.
        return try await check(about: about, candidate) ? picked : nil
    }

    /// Whether `candidate` is the kind of occasion `about` names: the model names both kinds in
    /// its own call, with the one event, and code compares them. "Other" matches nothing.
    func check(about: String, _ candidate: JudgeCandidate) async throws -> Bool {
        let session = LanguageModelSession(model: .default, instructions: Self.checking)
        let prompt = "Description: \(about)\nEvent: \(candidate.title)"
        let kinds = try await session.respond(to: prompt, generating: Kinds.self, options: GenerationOptions(samplingMode: .greedy)).content
        return kinds.described == kinds.event && kinds.described != .other
    }

    /// One call: the candidates numbered 1 to n in the prompt, mapped back to their own numbers.
    private func round(about: String, among candidates: [JudgeCandidate]) async throws -> Int? {
        let session = LanguageModelSession(model: .default, instructions: Self.instructions)
        let response = try await session.respond(to: prompt(about: about, among: candidates), generating: Pick.self,
                                                 options: GenerationOptions(samplingMode: .greedy))
        let number = response.content.number
        guard (1...candidates.count).contains(number) else { return nil }
        return candidates[number - 1].number
    }

    func prompt(about: String, among candidates: [JudgeCandidate]) -> String {
        var lines = ["Description: \(about)", "Events:"]
        for (index, candidate) in candidates.enumerated() {
            lines.append("\(index + 1). \(candidate.title) — \(when(candidate.interval))")
        }
        return lines.joined(separator: "\n")
    }

    /// "Friday 11 December, 19:00 to 22:00", or "Friday 11 December, all day".
    func when(_ interval: DateInterval) -> String {
        let day = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
            .weekday(.wide).day().month(.wide)
        let time = Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, calendar: calendar, timeZone: calendar.timeZone)
        let startOfDay = calendar.startOfDay(for: interval.start)
        if interval.start == startOfDay, interval.duration >= 86_400 - 1, interval.duration.truncatingRemainder(dividingBy: 86_400) < 60 {
            return "\(interval.start.formatted(day)), all day"
        }
        return "\(interval.start.formatted(day)), \(interval.start.formatted(time)) to \(interval.end.formatted(time))"
    }
}
#endif
