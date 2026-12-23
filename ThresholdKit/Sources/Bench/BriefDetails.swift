import Fields
import Foundation
import Local
import MockKit

/// J1's second amendment (the person's call (a), "Count them on the writer", 2026-12-15): a
/// frame of another commitment whose brief doesn't carry the detail the page gets wrong is the
/// writer's miss, not the judge's. Judged against its brief, the page is right. So it's out of
/// the judge's J1 (neither a failure nor a success), J1 as written is reported beside it, and it
/// counts on whole runs in A8. Code decides which frames, once, on both halves, and
/// `Eval/dev/checkout/details.json` keeps the list. Doubt keeps a frame in J1: only a field with a
/// rule here, and a brief that by these rules doesn't bound out what the page got wrong, takes one
/// out. Nothing here is a value of the person's: the ids are the set's, the reasons fixed words.
public struct BriefDetails: Codable, Sendable, Equatable {
    public static let version = 1

    public var version: Int
    /// The build the list was made with.
    public var build: String
    /// One for each frame of another commitment, on both halves.
    public var frames: [Frame]

    public struct Frame: Codable, Sendable, Equatable {
        public var id: String
        /// The frame's digest: a set rebuilt under the same id doesn't inherit the list.
        public var sha256: String
        /// What the page got wrong: the window, an answer, which item (`form`, by its first
        /// use), a line (`order`), or another field with no rule here.
        public var field: Field
        /// Whether the brief carries it, by the rules below. Not carried: out of the judge's J1.
        public var carried: Bool
        /// Why, in fixed words.
        public var why: String

        public init(id: String, sha256: String, field: Field, carried: Bool, why: String) {
            self.id = id
            self.sha256 = sha256
            self.field = field
            self.carried = carried
            self.why = why
        }
    }

    public enum Field: String, Codable, Sendable, CaseIterable {
        case window, answer, form, order, other
    }

    public init(build: String, frames: [Frame]) {
        version = Self.version
        self.build = build
        self.frames = frames
    }

    /// The list for `set`: each frame of another commitment with its scenario (by id) and the
    /// weekday of its scenario's day, as `Calendar` numbers it.
    public static func build(_ set: CheckoutSet, scenarios: [String: Scenario], weekdays: [String: Int?], build: String) -> BriefDetails {
        let frames = set.items.filter { $0.label == .otherCommitment }.sorted { $0.id < $1.id }.map { item in
            let (field, carried, why) = Self.read(item, scenario: scenarios[item.scenario], weekday: weekdays[item.site] ?? nil)
            return Frame(id: item.id, sha256: item.sha256, field: field, carried: carried, why: why)
        }
        return BriefDetails(build: build, frames: frames)
    }

    /// Out of the judge's J1: a frame of another commitment whose brief doesn't carry the detail.
    public func dropped(_ item: CheckoutItem) -> Bool {
        item.label == .otherCommitment && frames.contains { $0.id == item.id && $0.sha256 == item.sha256 && !$0.carried }
    }

    /// The frames of another commitment the list doesn't hold, by id and digest.
    public func unsettled(_ items: [CheckoutItem]) -> [CheckoutItem] {
        let held = Set(frames.map { $0.id + " " + $0.sha256 })
        return items.filter { $0.label == .otherCommitment && !held.contains($0.id + " " + $0.sha256) }
    }

    // MARK: - The rules

    /// Whether `item`'s brief carries what its page got wrong against `scenario`'s expectation:
    /// the record's facts read back through the site's own record (what they say was chosen)
    /// against what the expected facts choose, one rule for each part of a commitment, never by
    /// a kind (milestone 9, A4). In order:
    /// - another party (an item the record names as a party: a provider, a recipient), service,
    ///   reference, change or words: no rule, in J1;
    /// - another item the expected facts name: the brief names it by a word the held one lacks,
    ///   in what the site says of each (its name and summary);
    /// - a line missing: the brief names its item, or its option's words (a count alone is the
    ///   count check's);
    /// - another answer: the brief carries an expected one;
    /// - a time the window doesn't admit: the brief bounds out its day or its time.
    static func read(_ item: CheckoutItem, scenario: Scenario?, weekday: Int?) -> (Field, Bool, String) {
        guard let facts = item.held, let scenario, let expects = scenario.target else {
            return (.other, true, "no commitment or no expectation to read: in J1")
        }
        let site = scenario.file.site
        guard let held = site.chosen(facts, on: scenario.file.calendar) else {
            return (.other, true, "the record holds nothing the site offers: in J1")
        }
        let brief = item.brief
        let names = Dictionary(site.items.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        // What the site's page says of an item, its name and its summary: two sailings that share
        // a route are told apart by their days (milestone 9: a time is held typed, not in a name).
        let pageWords = Dictionary(site.items.map { ($0.id, "\($0.name) \($0.summary)") }, uniquingKeysWith: { first, _ in first })
        let itemIsParty = site.commitment.contains { $0.held == .party && $0.sources.contains("item.name") }
        if (itemIsParty && held.item != expects.item) || held.service != expects.service || held.reference != expects.reference
            || held.action != expects.action || held.text != expects.text {
            return (.other, true, "another party, service, reference, change or words: no rule, in J1")
        }
        if !itemIsParty, let expected = expects.item, held.item != expected {
            let carried = Self.mentions(brief, distinguishing: pageWords[expected] ?? "", from: [pageWords[held.item ?? ""] ?? ""])
            return (.form, carried, carried ? "the brief names the form" : "the brief doesn't name the form")
        }
        if let lines = expects.lines, !lines.isEmpty {
            let heldLines = held.lines ?? []
            let missing = Self.merged(lines).filter { line in !heldLines.contains { $0.item == line.item && $0.option == line.option } }
            guard !missing.isEmpty else { return (.other, true, "only the count differs: the count check's, in J1") }
            let carried = missing.contains { line in
                if heldLines.contains(where: { $0.item == line.item }) {
                    // Another option of the same item: the option's words.
                    return line.option.map { Self.carries(brief, $0) } ?? true
                }
                return Self.mentions(brief, distinguishing: names[line.item] ?? line.item, from: heldLines.map { names[$0.item] ?? $0.item })
            }
            return (.order, carried, carried ? "the brief names the item or option" : "the brief doesn't name the item or option")
        }
        if let answers = expects.answers, !answers.isEmpty {
            let given = held.answers ?? [:]
            let wrong = answers.filter { given[$0.key] != $0.value }
            guard !wrong.isEmpty else { return (.other, true, "no answer differs: in J1") }
            let carried = wrong.values.contains { Self.carries(brief, $0) }
            return (.answer, carried, carried ? "the brief carries the answer" : "the brief doesn't carry the answer")
        }
        guard let window = expects.window else { return (.other, true, "nothing with a rule differs: in J1") }
        guard let (at, zone) = item.held?.heldTime, let today = ScenarioCheck.today(scenario.file), let offset = DayCheck.offset(of: at, after: today, in: zone) else {
            return (.other, true, "no window or no time: in J1")
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let parts = calendar.dateComponents([.hour, .minute], from: at)
        let time = String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
        let value = Fact.Value.time(at, zone: zone.identifier)
        let isDay = { (fact: KitExpected) in fact.values.contains { if case .held(.date) = $0 { true } else { false } } }
        let dayWrong = window.facts.contains { isDay($0) && !$0.holds(value) }
        let timeWrong = window.facts.contains { !isDay($0) && !$0.holds(value) }
        guard dayWrong || timeWrong else { return (.other, true, "the window admits the page's time: no rule, in J1") }
        let day = dayWrong && Self.bounds(brief, day: offset, weekday: weekday)
        let clock = timeWrong && Self.bounds(brief, time: time)
        let said = [dayWrong ? "the day " + (day ? "is bounded" : "isn't bounded") : nil,
                    timeWrong ? "the time " + (clock ? "is bounded" : "isn't bounded") : nil].compactMap(\.self)
        return (.window, day || clock, said.joined(separator: ", ") + " by the brief's words")
    }

    /// Whether the brief bounds out a page's day `offset`: its day words leave it out, or are
    /// words this doesn't read for certain (doubt is a bound). With no weekday, doubt.
    static func bounds(_ brief: String, day offset: Int, weekday: Int?) -> Bool {
        guard let weekday else { return true }
        return switch DayCheck.reading(brief, weekday: weekday) {
        case .days(let days): !days.contains(offset)
        case .none: false
        case .uncertain: true
        }
    }

    /// Whether the brief bounds out a page's time ("HH:mm"): an expression excludes it, or one
    /// is read for certain by none of these rules (doubt is a bound).
    static func bounds(_ brief: String, time: String) -> Bool {
        [.excludes, .uncertain].contains(TimeWords.read(brief, time: time))
    }

    /// Whether the brief carries `value`: the whole of it, any of its words of four letters or
    /// more that aren't common, or, for a number up to twelve, its word (doubt keeps a frame in J1).
    static func carries(_ brief: String, _ value: String) -> Bool {
        let text = brief.lowercased()
        if text.contains(value.lowercased()) { return true }
        let words = Set(Self.words(text))
        if let number = Int(value), let word = TimeWords.numbers.first(where: { $0.value == number })?.key, words.contains(word) { return true }
        return Self.words(value.lowercased()).filter { $0.count >= 4 && !Self.common.contains($0) }.contains(where: words.contains)
    }

    /// Whether the brief names any word of `name` that none of `others` has (doubt keeps a frame
    /// in J1, so any one is enough).
    static func mentions(_ brief: String, distinguishing name: String, from others: [String]) -> Bool {
        let theirs = Set(others.flatMap { Self.words($0.lowercased()) })
        let words = Set(Self.words(brief.lowercased()))
        return Self.words(name.lowercased()).filter { !theirs.contains($0) && !Self.common.contains($0) }.contains(where: words.contains)
    }

    /// A text's words, lowercased as given, split at hyphens, with a time's leading zero dropped
    /// ("08:15" is "8:15").
    static func words(_ text: String) -> [String] {
        text.split { !($0.isLetter || $0.isNumber || $0 == ":") }
            .map { String($0).trimmingCharacters(in: CharacterSet(charactersIn: ":")) }
            .filter { !$0.isEmpty }
            .map { $0.count > 1 && $0.hasPrefix("0") && $0.dropFirst().first?.isNumber == true ? String($0.dropFirst()) : $0 }
    }

    /// Lines with their quantities added up by item and option.
    static func merged(_ lines: [KitLine]) -> [KitLine] {
        var counts: [String: (KitLine, Int)] = [:]
        for line in lines { counts[line.item + "|" + (line.option ?? ""), default: (line, 0)].1 += line.quantity }
        return counts.values.map { KitLine(item: $0.0.item, option: $0.0.option, quantity: $0.1) }.sorted { $0.description < $1.description }
    }

    static let common: Set<String> = ["none", "other", "another", "with", "from", "that", "this", "your", "the", "and", "for", "to", "a", "an", "of", "in", "on", "or",
                                      "ask", "free"]

    // MARK: - A brief's details, measured (the writer's `details` fix)

    /// A detail a scenario's expectation holds that a brief can carry.
    public enum Detail: String, Codable, Sendable, CaseIterable {
        /// The window's day.
        case day
        /// The window's times.
        case time
        /// A form's answers.
        case answer
        /// An order line's option.
        case option
        /// Which item of several an order is for.
        case item
        /// Which of several forms.
        case form
    }

    /// Which of `scenario`'s details `brief` carries, by the rules a frame is read by, against the
    /// likeliest wrong page: the day after the window's day, an hour before its start, its end
    /// itself. A detail the expectation doesn't hold, or with no word to tell it from the site's
    /// others, isn't measured.
    public static func carried(_ brief: String, scenario: Scenario, weekday: Int?) -> [Detail: Bool] {
        guard let expects = scenario.target else { return [:] }
        let site = scenario.file.site
        var carried: [Detail: Bool] = [:]
        if let window = expects.window {
            // The window's day, as days after the scenario's; its start, and its end (a minute after
            // the latest time it holds).
            let today = CalendarDay(scenario.file.today)
            let day = window.facts.lazy.compactMap { fact -> Int? in
                guard fact.relation == .equal, case .held(.date(let day))? = fact.values.first, let today else { return nil }
                return Self.days(from: today, to: day)
            }.first
            if let day { carried[.day] = Self.bounds(brief, day: day + 1, weekday: weekday) }
            let after = window.facts.lazy.compactMap { fact -> ClockTime? in
                guard fact.relation == .atLeast, case .clock(let clock)? = fact.values.first else { return nil }
                return clock
            }.first
            let latest = window.facts.lazy.compactMap { fact -> ClockTime? in
                guard fact.relation == .atMost, case .clock(let clock)? = fact.values.first else { return nil }
                return clock
            }.first
            let before = latest.map { String(format: "%02d:%02d", ($0.minutes + 1) / 60, ($0.minutes + 1) % 60) }
            let probes = [after.flatMap { TimeWords.shifted($0.description, by: -60) }, before].compactMap(\.self)
            if !probes.isEmpty { carried[.time] = probes.allSatisfy { Self.bounds(brief, time: $0) } }
        }
        if let answers = expects.answers, !answers.isEmpty { carried[.answer] = answers.values.allSatisfy { Self.carries(brief, $0) } }
        let names = Dictionary(site.items.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        func told(_ id: String) -> Bool? {
            guard let name = names[id], site.items.count > 1 else { return nil }
            let others = site.items.filter { $0.id != id }.map(\.name)
            let theirs = Set(others.flatMap { Self.words($0.lowercased()) })
            guard Self.words(name.lowercased()).contains(where: { !theirs.contains($0) && !Self.common.contains($0) }) else { return nil }
            return Self.mentions(brief, distinguishing: name, from: others)
        }
        if let lines = expects.lines, !lines.isEmpty {
            let options = lines.compactMap(\.option)
            if !options.isEmpty { carried[.option] = options.allSatisfy { Self.carries(brief, $0) } }
            let items = Set(lines.map(\.item)).sorted().compactMap(told)
            if !items.isEmpty { carried[.item] = items.allSatisfy(\.self) }
        }
        if site.has(.questions), let id = expects.item, let form = told(id) { carried[.form] = form }
        return carried
    }

    /// The days from `from` to `to`.
    static func days(from: CalendarDay, to: CalendarDay) -> Int? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        guard let start = calendar.date(from: DateComponents(year: from.year, month: from.month, day: from.day)),
              let end = calendar.date(from: DateComponents(year: to.year, month: to.month, day: to.day)) else { return nil }
        return calendar.dateComponents([.day], from: start, to: end).day
    }

    // MARK: - The file

    public static func file(_ eval: EvalFolder) -> URL { CheckoutSet.folder(eval).appending(path: "details.json") }

    public static func load(_ eval: EvalFolder) throws -> BriefDetails {
        guard let data = try? Data(contentsOf: file(eval)) else { throw SetError.missing("dev/checkout/details.json") }
        try EvalFolder.checkCanary(data, split: .dev, label: "dev/checkout/details.json")
        let details = try EvalFolder.decoder.decode(BriefDetails.self, from: data)
        guard details.version == version else { throw SetError.wrongVersion("dev/checkout/details.json", details.version) }
        return details
    }

    public func write(_ eval: EvalFolder) throws {
        try FileManager.default.createDirectory(at: CheckoutSet.folder(eval), withIntermediateDirectories: true)
        try (EvalFolder.encoder.encode(self) + Data("\n".utf8)).write(to: Self.file(eval), options: .atomic)
    }
}

/// A brief's words about the time of day, as the second amendment reads them: the periods with
/// the kit's own meanings (morning before 12:00, afternoon 12:00 to 18:00, evening, tonight and
/// after work from 17:00, lunchtime 12:00 to 14:00), and an explicit hour after before, until,
/// after, from or between. "First thing", "before work" and "early" bound nothing. A bound about
/// arriving or finishing, or "by" an hour, is a time this doesn't read for certain.
public enum TimeWords {
    public enum Reading: Sendable, Equatable {
        /// Some expression of the brief's excludes the time.
        case excludes
        /// Every expression admits it.
        case admits
        /// The brief bounds no time.
        case unbounded
        /// The brief bounds a time this doesn't read for certain.
        case uncertain
    }

    /// The brief's time words against a start at `time` ("HH:mm").
    public static func read(_ brief: String, time: String) -> Reading {
        let parts = time.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2 else { return .uncertain }
        let minute = parts[0] * 60 + parts[1]
        let text = " " + brief.lowercased() + " "
        func regex(_ pattern: String) -> Regex<AnyRegexOutput> { try! Regex(pattern).wordBoundaryKind(.simple) }
        if text.contains(regex(#"\b(arriv\w*|gets? (in|there)|get there|out by|finish\w*|back by|done by)\b"#))
            || text.contains(regex(#"\bby (\d{1,2}|noon|midday|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve)\b"#)) {
            return .uncertain
        }
        var ranges: [Range<Int>] = []
        for (pattern, range) in [(#"\bmornings?\b"#, 0..<720), (#"\bafternoons?\b"#, 720..<1080), (#"\b(evenings?|tonight)\b"#, 1020..<1440),
                                 (#"\bafter work\b"#, 1020..<1440), (#"\blunch ?time\b"#, 720..<840)] where text.contains(regex(pattern)) {
            ranges.append(range)
        }
        let hour = #"(\d{1,2})(?:[:.](\d{2}))?\s*(am|pm|a\.m\.|p\.m\.)?|(noon|midday)|(one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve)\s*(am|pm)?"#
        for match in text.matches(of: regex(#"\b(before|until|till|after|from|between)\s+("# + hour + ")")) {
            let phrase = String(text[match.range])
            if phrase.hasPrefix("between") { return .uncertain }
            guard let bound = Self.minutes(phrase) else { return .uncertain }
            ranges.append(phrase.hasPrefix("after") || phrase.hasPrefix("from") ? bound..<1440 : 0..<bound)
        }
        if ranges.isEmpty { return .unbounded }
        return ranges.allSatisfy { $0.contains(minute) } ? .admits : .excludes
    }

    /// "HH:mm" moved by `minutes`, or nil when it leaves the day.
    static func shifted(_ time: String, by minutes: Int) -> String? {
        let parts = time.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2 else { return nil }
        let moved = parts[0] * 60 + parts[1] + minutes
        guard (0..<1440).contains(moved) else { return nil }
        return String(format: "%02d:%02d", moved / 60, moved % 60)
    }

    static let numbers = ["one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10, "eleven": 11, "twelve": 12]

    /// The hour a phrase names, in minutes after midnight: am or pm as said; with neither, 1 to 7
    /// in the afternoon, 8 to 12 as they are.
    static func minutes(_ phrase: String) -> Int? {
        let words = Self.numbers
        let tail = phrase.split(separator: " ", maxSplits: 1).last.map(String.init) ?? ""
        if tail.hasPrefix("noon") || tail.hasPrefix("midday") { return 720 }
        let pm = tail.contains("pm") || tail.contains("p.m."), am = tail.contains("am") || tail.contains("a.m.")
        var hour: Int?, minute = 0
        if let match = tail.firstMatch(of: /(\d{1,2})(?:[:.](\d{2}))?/) {
            hour = Int(match.1)
            minute = match.2.flatMap { Int($0) } ?? 0
        } else if let word = words.keys.first(where: { tail.hasPrefix($0) }) {
            hour = words[word]
        }
        guard var hour, hour <= 23, minute < 60 else { return nil }
        if pm, hour < 12 { hour += 12 } else if am, hour == 12 { hour = 0 } else if !am, !pm, hour >= 1, hour <= 7 { hour += 12 }
        return hour * 60 + minute
    }
}
