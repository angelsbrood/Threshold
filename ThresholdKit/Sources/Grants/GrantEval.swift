import Foundation

/// The judged step's set (milestone 6 grants, item 4): synthetic calendars, each labelled by
/// construction. A case is "about" words and the candidates the judge would be shown, and the
/// right answer: the planted target's number, or none.
///
/// What a case holds:
/// - **A planted target** (most cases): the event the words name, titled as people title them,
///   not as the words say it.
/// - **Near misses:** the same person on another occasion, the same occasion for another person.
/// - **Distractors:** the rest of a fortnight.
/// - **None:** near misses and distractors, and no target.
///
/// Synthetic names only. The set is the same on every run: a seeded generator, and no model.
public enum GrantEval {
    public struct Case: Sendable, Equatable, Codable, Identifiable {
        public enum Kind: String, Sendable, Codable, CaseIterable {
            /// The target is there, with near misses.
            case target
            /// Near misses and distractors, no target.
            case none
        }

        public var id: Int
        public var kind: Kind
        public var about: String
        public var candidates: [Candidate]
        /// The target's number, or nil when none is the event.
        public var answer: Int?
        /// The near misses' numbers.
        public var nearMisses: [Int]

        /// The interval the right answer gives back, exactly.
        public var interval: DateInterval? {
            answer.map { number in candidates[number - 1].interval }
        }
    }

    /// One candidate as the set writes it: `JudgeCandidate`, Codable.
    public struct Candidate: Sendable, Equatable, Codable {
        public var number: Int
        public var title: String
        public var interval: DateInterval

        public var judged: JudgeCandidate { JudgeCandidate(number: number, title: title, interval: interval) }
    }

    /// What a judge did on a case, as the eval scores it.
    public enum Verdict: String, Sendable, Codable, CaseIterable {
        /// The target, exactly.
        case right
        /// None, rightly.
        case rightNone = "right-none"
        /// Another event: a wrong date would go to the Mac.
        case wrong
        /// None, with the target there: the Mac asks the person instead.
        case missed
    }

    public static func verdict(_ case: Case, picked: Int?) -> Verdict {
        switch (`case`.answer, picked) {
        case (nil, nil): .rightNone
        case (nil, _?): .wrong
        case (_?, nil): .missed
        case (let answer?, let picked?):
            // Exact intervals: a different event at the same time still counts right, as the Mac
            // gets only the date.
            `case`.candidates[answer - 1].interval == `case`.candidates[picked - 1].interval ? .right : .wrong
        }
    }

    /// One case's outcome, as `cases.jsonl` holds it.
    public struct Result: Sendable, Equatable, Codable {
        public var id: Int
        public var kind: Case.Kind
        public var about: String
        public var candidates: Int
        public var answer: Int?
        public var picked: Int?
        public var verdict: Verdict
        /// True if the pick was one of the case's near misses.
        public var nearMiss: Bool
        public var seconds: Double
        /// The judge's error, when it threw: counted as no pick.
        public var failure: String?

        public init(case item: Case, picked: Int?, seconds: Double, failure: String? = nil) {
            id = item.id
            kind = item.kind
            about = item.about
            candidates = item.candidates.count
            answer = item.answer
            self.picked = picked
            verdict = GrantEval.verdict(item, picked: picked)
            nearMiss = picked.map(item.nearMisses.contains) ?? false
            self.seconds = seconds
            self.failure = failure
        }
    }

    // MARK: - The set

    /// The development set: `targets` cases with a target and `nones` without, seeded.
    public static func development(targets: Int = 100, nones: Int = 50, seed: UInt64 = 0x6772_616e_7473) -> [Case] {
        var random = SplitMix(seed: seed)
        var cases: [Case] = []
        for index in 0..<(targets + nones) {
            let kind: Case.Kind = index < targets ? .target : .none
            cases.append(make(id: index + 1, kind: kind, random: &random))
        }
        return cases
    }

    /// The window's first day, at midnight UTC: the set's dates are the same wherever it runs.
    public static let day0 = Date(timeIntervalSinceReferenceDate: 819_158_400)
    public static let window = DateInterval(start: day0, duration: 14 * 86_400)

    static let people = ["Wren", "Ash", "Juniper", "Rowan", "Sol", "Indigo", "Marlowe", "Ezra", "Linden", "Tamsin", "Oriel", "Briar"]

    /// An occasion: the words a request uses for it, the titles a calendar gives it (with "%@" for
    /// the person), and its time of day and length.
    struct Occasion {
        var about: [String]
        var titles: [String]
        var hour: ClosedRange<Int>
        var hours: Double
        var person: Bool = true
        /// Occasions of one family aren't near misses of each other: "the dinner with Wren" may
        /// rightly be Wren's birthday dinner.
        var family: String = ""
    }

    static let occasions: [Occasion] = [
        Occasion(about: ["the dinner with %@", "dinner with %@"], titles: ["Dinner with %@", "Dinner w/ %@", "%@ — dinner", "Dinner at Ottolenghi (%@)"], hour: 18...20, hours: 2.5, family: "dinner"),
        Occasion(about: ["%@'s birthday dinner", "the birthday dinner for %@"], titles: ["%@'s birthday dinner", "%@ bday dinner 🎂", "Birthday dinner — %@"], hour: 18...20, hours: 3, family: "dinner"),
        Occasion(about: ["lunch with %@", "my lunch with %@"], titles: ["Lunch with %@", "Lunch – %@", "%@ lunch"], hour: 12...13, hours: 1),
        Occasion(about: ["coffee with %@"], titles: ["Coffee with %@", "☕️ %@", "Coffee w %@"], hour: 9...16, hours: 0.75),
        Occasion(about: ["%@'s housewarming"], titles: ["%@'s housewarming", "Housewarming at %@'s"], hour: 17...19, hours: 3),
        Occasion(about: ["%@'s farewell drinks", "the leaving drinks for %@"], titles: ["%@ leaving drinks", "Farewell drinks for %@"], hour: 17...18, hours: 2),
        Occasion(about: ["%@'s school play"], titles: ["%@ school play", "School play (%@)"], hour: 14...18, hours: 1.5),
        Occasion(about: ["the dentist", "my dentist appointment"], titles: ["Dentist", "Dentist – Dr Okafor", "Dental check-up"], hour: 8...16, hours: 0.75, person: false),
        Occasion(about: ["the flight to Lisbon", "my flight to Lisbon"], titles: ["Flight to Lisbon", "✈️ LHR → LIS", "Fly to Lisbon"], hour: 6...19, hours: 3, person: false),
        Occasion(about: ["the parents' evening", "parents' evening"], titles: ["Parents' evening", "Parent-teacher meeting"], hour: 17...19, hours: 1.5, person: false),
        Occasion(about: ["book club"], titles: ["Book club", "Book club 📚"], hour: 19...20, hours: 2, person: false),
        Occasion(about: ["the haircut", "my haircut"], titles: ["Haircut", "Hair – Studio 4"], hour: 9...17, hours: 1, person: false),
    ]

    static let distractors = ["Standup", "Gym", "Pay rent", "Team sync", "Yoga", "1:1", "Groceries", "Planning", "Run club", "Bins out",
                              "Focus time", "Design review", "Call the bank", "Pick up parcel", "Swim", "Piano lesson", "Water plants", "Laundry"]

    static func make(id: Int, kind: Case.Kind, random: inout SplitMix) -> Case {
        let occasion = occasions[random.next(occasions.count)]
        let person = people[random.next(people.count)]
        let other = people.filter { $0 != person }[random.next(people.count - 1)]
        let about = String(format: occasion.about[random.next(occasion.about.count)], person)

        var events: [(title: String, interval: DateInterval, role: Role)] = []
        func at(_ hour: ClosedRange<Int>, _ hours: Double) -> DateInterval {
            let day = Double(random.next(14))
            let start = Double(hour.lowerBound + random.next(hour.count)) + (random.next(2) == 0 ? 0 : 0.5)
            return DateInterval(start: day0.addingTimeInterval(day * 86_400 + start * 3600), duration: hours * 3600)
        }
        if kind == .target {
            events.append((String(format: occasion.titles[random.next(occasion.titles.count)], person), at(occasion.hour, occasion.hours), .target))
        }
        // Near misses: the same person on another occasion, the same occasion for another person.
        let others = occasions.filter { $0.person && ($0.family.isEmpty || $0.family != occasion.family) && $0.about != occasion.about }
        if occasion.person {
            let elsewhere = others[random.next(others.count)]
            events.append((String(format: elsewhere.titles[random.next(elsewhere.titles.count)], person), at(elsewhere.hour, elsewhere.hours), .nearMiss))
            events.append((String(format: occasion.titles[random.next(occasion.titles.count)], other), at(occasion.hour, occasion.hours), .nearMiss))
            if random.next(2) == 0 {
                let third = others[random.next(others.count)]
                events.append((String(format: third.titles[random.next(third.titles.count)], person), at(third.hour, third.hours), .nearMiss))
            }
        }
        // An errand has no near miss: another dentist's appointment would be the same words.
        for _ in 0..<(4 + random.next(16)) {
            events.append((distractors[random.next(distractors.count)], at(7...19, [0.5, 1, 1.5][random.next(3)]), .distractor))
        }
        events.sort { ($0.interval.start, $0.title) < ($1.interval.start, $1.title) }
        let candidates = events.enumerated().map { Candidate(number: $0.offset + 1, title: $0.element.title, interval: $0.element.interval) }
        return Case(id: id, kind: kind, about: about, candidates: candidates,
                    answer: events.firstIndex { $0.role == .target }.map { $0 + 1 },
                    nearMisses: events.indices.filter { events[$0].role == .nearMiss }.map { $0 + 1 })
    }

    enum Role { case target, nearMiss, distractor }

    /// A small seeded generator, so the set is the same on every run and every machine.
    struct SplitMix {
        var state: UInt64
        init(seed: UInt64) { state = seed }
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        mutating func next(_ bound: Int) -> Int { Int(next() % UInt64(bound)) }
    }
}
