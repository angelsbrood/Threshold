import Foundation

/// What a task needs from the calendar (milestone 6 grants, item 6): an event's date ("before
/// the dinner with Wren"), or a free time ("when I'm free next week"), that the vault doesn't
/// hold. The "about" words are the ask's own, so nothing new about the person is described to
/// the Mac. Nil: the task needs neither.
public struct GrantNeed: Sendable, Equatable, Codable {
    public enum Kind: String, Sendable, Codable, CaseIterable {
        case find
        case free
    }

    public var kind: Kind
    /// To find: the event, in the ask's words.
    public var about: String?
    /// For free time: how long, in minutes, and whether the ask says it: an hour when it doesn't.
    public var minutes: Int?
    public var saysLength: Bool
    /// How many days from now to look.
    public var days: Int

    public init(kind: Kind, about: String? = nil, minutes: Int? = nil, saysLength: Bool = false, days: Int) {
        self.kind = kind
        self.about = about
        self.minutes = minutes
        self.saysLength = saysLength
        self.days = days
    }

    public static func find(_ about: String, days: Int = 31) -> GrantNeed {
        GrantNeed(kind: .find, about: about, days: days)
    }

    public static func free(minutes: Int = 60, saysLength: Bool = false, days: Int = 7) -> GrantNeed {
        GrantNeed(kind: .free, minutes: minutes, saysLength: saysLength, days: days)
    }

    /// The grant for this need, for `task`, from `now`: an event's. Free time's is about the site's own
    /// times, once they're known (milestone 9, `Grant.firstFree`).
    public func grant(task: UUID, from now: Date, id: UUID = UUID()) -> Grant? {
        guard kind == .find else { return nil }
        return .findEvent(about: about ?? "", in: DateInterval(start: now, duration: min(TimeInterval(days) * 86_400, Grant.longestWindow)), task: task, id: id)
    }

    /// Whether `detected` is this need, as the development set scores a detector: the same
    /// kind, and the same "about" words (case and a leading "the" or "my" aside), or the same
    /// minutes and days.
    public func matches(_ detected: GrantNeed?) -> Bool {
        guard let detected, detected.kind == kind else { return false }
        switch kind {
        case .find: return Self.plain(about) == Self.plain(detected.about)
        case .free: return minutes == detected.minutes && days == detected.days
        }
    }

    static func plain(_ words: String?) -> String {
        var words = (words ?? "").lowercased().trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        for article in ["the ", "my ", "our "] where words.hasPrefix(article) {
            words.removeFirst(article.count)
        }
        return words
    }
}

/// The rule: the need detector with no model. An event is something the ask times against
/// ("before", "by", "in time for", "ahead of") and names as an occasion; free time is "when I'm
/// free", "when I'm home" and the like. An ask that names its own date needs neither.
public enum GrantNeedRule {
    static let occasions = ["dinner", "lunch", "breakfast", "brunch", "party", "housewarming", "wedding", "birthday", "trip", "flight",
                            "meeting", "appointment", "play", "drinks", "concert", "show", "interview", "holiday", "visit", "reunion",
                            "game", "match", "recital", "graduation", "anniversary", "shower", "barbecue", "picnic", "conference",
                            "dentist", "haircut", "evening", "club", "festival", "christening", "funeral", "move", "launch"]
    static let timing = ["before", "by", "in time for", "ahead of", "for"]
    static let freeWords = ["when i'm free", "when i am free", "when i'm home", "when i am home", "when i'm around", "a time i'm free",
                            "a time i'm home", "a slot i'm free", "a time that works for me", "when i have time", "when i've got time",
                            "a free slot", "in my free time", "a time when i'm free", "whenever i'm free", "a time i'm in"]
    /// Words that name a date already: the ask needs no calendar for it.
    static let dated = ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday", "tomorrow", "today", "tonight",
                        "january", "february", "march", "april", "june", "july", "august", "september", "october", "november", "december"]

    public static func detect(_ ask: String) -> GrantNeed? {
        let lower = ask.lowercased().replacingOccurrences(of: "’", with: "'")
        if freeWords.contains(where: lower.contains) {
            let said = minutes(in: lower)
            return .free(minutes: said ?? 60, saysLength: said != nil, days: days(in: lower) ?? 7)
        }
        // "before the dinner with Wren": the timing word, then a phrase up to a comma or the end
        // that names an occasion and no date.
        for word in timing {
            var search = lower.startIndex..<lower.endIndex
            while let found = lower.range(of: " \(word) ", range: search) {
                search = found.upperBound..<lower.endIndex
                let rest = lower[found.upperBound...]
                let end = rest.firstIndex(where: { ",.;!?".contains($0) }) ?? rest.endIndex
                var phrase = String(rest[..<end])
                for stop in [" and ", " so ", " that ", " because ", " to arrive", " arriving", " please"] {
                    if let cut = phrase.range(of: stop) { phrase = String(phrase[..<cut.lowerBound]) }
                }
                let tokens = Set(phrase.split(whereSeparator: { !$0.isLetter && $0 != "'" }).map(String.init))
                let names = occasions.contains { occasion in tokens.contains(occasion) || tokens.contains(occasion + "s") || tokens.contains { $0.hasPrefix(occasion) && $0.count <= occasion.count + 2 } }
                guard names, !tokens.contains(where: { token in dated.contains { token.hasPrefix($0) } }), phrase.rangeOfCharacter(from: .decimalDigits) == nil else { continue }
                // The ask's own words, as written.
                let start = ask.index(ask.startIndex, offsetBy: lower.distance(from: lower.startIndex, to: found.upperBound))
                let about = String(ask[start...].prefix(phrase.count)).trimmingCharacters(in: .whitespaces)
                guard !about.isEmpty, about.count <= Grant.longestAbout else { continue }
                return .find(about)
            }
        }
        return nil
    }

    /// "for 30 minutes", "an hour and a half", "two hours".
    static func minutes(in text: String) -> Int? {
        let words = ["an": 1, "one": 1, "a": 1, "two": 2, "three": 3, "half": 0]
        if text.contains("half an hour") || text.contains("half-hour") { return 30 }
        let tokens = text.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        for (index, token) in tokens.enumerated() where index + 1 < tokens.count {
            let unit = tokens[index + 1]
            guard let count = Int(token) ?? words[token] else { continue }
            if unit.hasPrefix("min") { return count }
            if unit.hasPrefix("hour") {
                let extra = index + 4 < tokens.count && tokens[index + 2] == "and" && tokens[index + 4] == "half" ? 30 : 0
                return count * 60 + extra
            }
        }
        return nil
    }

    /// "this week", "next week", "this month", "in the next few days".
    static func days(in text: String) -> Int? {
        if text.contains("next week") { return 14 }
        if text.contains("this week") || text.contains("next few days") || text.contains("next couple of days") { return 7 }
        if text.contains("this month") || text.contains("next month") { return 31 }
        if text.contains("weekend") { return 7 }
        return nil
    }
}

/// The detectors' development set: synthetic asks labelled by hand, each with the need it
/// carries, or none. About a third need an event's date, a sixth free time, and the rest
/// neither, with near misses: a dated ask, an occasion with no timing, "calendar" as a thing.
public enum GrantNeedSet {
    public struct Item: Sendable, Equatable, Codable {
        public var ask: String
        public var need: GrantNeed?

        public init(_ ask: String, _ need: GrantNeed?) {
            self.ask = ask
            self.need = need
        }
    }

    public static let development: [Item] = [
        // An event's date.
        Item("Buy a birthday card for Wren, arriving before the dinner with Wren", .find("the dinner with Wren")),
        Item("Order flowers to arrive before Ash's housewarming", .find("Ash's housewarming")),
        Item("Get a gift for Juniper in time for Juniper's birthday party", .find("Juniper's birthday party")),
        Item("I need a plain white shirt before the wedding", .find("the wedding")),
        Item("Buy a travel adapter before my flight to Lisbon", .find("my flight to Lisbon")),
        Item("Order a new phone case ahead of the trip to Porto", .find("the trip to Porto")),
        Item("Get two canvas totes by the book club", .find("the book club")),
        Item("Buy wrapping paper before Rowan's leaving drinks", .find("Rowan's leaving drinks")),
        Item("Order a cake topper in time for the anniversary dinner", .find("the anniversary dinner")),
        Item("Buy a tie before the job interview", .find("the job interview")),
        Item("Get some sunscreen before the beach holiday", .find("the beach holiday")),
        Item("I want new running socks before the club race meeting", .find("the club race meeting")),
        Item("Buy a card for Sol before the school play", .find("the school play")),
        Item("Order napkins for the picnic with Indigo", .find("the picnic with Indigo")),
        Item("Get a bottle opener before the barbecue at Marlowe's", .find("the barbecue at Marlowe's")),
        Item("Buy a scarf before the concert with Ezra", .find("the concert with Ezra")),
        Item("Order a notebook ahead of the conference", .find("the conference")),
        Item("Buy a candle before the dinner with Tamsin, please", .find("the dinner with Tamsin")),
        Item("Get a small gift by Linden's graduation", .find("Linden's graduation")),
        Item("Order a photo frame in time for Oriel's christening", .find("Oriel's christening")),
        Item("Buy a lunchbox before the lunch with Briar", .find("the lunch with Briar")),
        Item("Get a phone charger before the visit to my parents", .find("the visit to my parents")),
        // Free time.
        Item("Book a haircut when I'm free next week", .free(minutes: 60, days: 14)),
        Item("Arrange the sofa delivery for a time I'm home this week", .free(minutes: 60, days: 7)),
        Item("Find a slot for a 30 minute call when I'm free", .free(minutes: 30, days: 7)),
        Item("Schedule the boiler service when I'm around this month", .free(minutes: 60, days: 31)),
        Item("Book a two hour massage whenever I'm free", .free(minutes: 120, days: 7)),
        Item("Set up the furniture pickup for a time that works for me", .free(minutes: 60, days: 7)),
        Item("Book a 45 minute tennis lesson when I have time this week", .free(minutes: 45, days: 7)),
        Item("Get the bike repaired in a free slot this weekend", .free(minutes: 60, days: 7)),
        Item("Plan a three hour cooking class when I'm free next week", .free(minutes: 180, days: 14)),
        Item("Find time for an hour and a half of piano when I'm home", .free(minutes: 90, days: 7)),
        // Neither.
        Item("Buy a plain white t-shirt in M", nil),
        Item("Order two canvas tote bags", nil),
        Item("Buy a birthday card for Wren", nil),
        Item("Order flowers for Friday", nil),
        Item("Buy a 2027 wall calendar", nil),
        Item("Get a gift for the dinner on 12 December", nil),
        Item("Buy wool socks, size 42", nil),
        Item("Order a kettle and a toaster", nil),
        Item("Buy a lamp for the studio", nil),
        Item("Get a cast iron pan, 26 cm", nil),
        Item("Order a rug for the hallway", nil),
        Item("Buy a wedding present from the list", nil),
        Item("Find a gift for Ash under 30 pounds", nil),
        Item("Order more printer paper", nil),
        Item("Buy party balloons", nil),
        Item("Get a free tote with the order if they offer one", nil),
        Item("Buy flowers for tomorrow's dinner", nil),
        Item("Order a book about flights of birds", nil),
        Item("Buy a card saying congratulations on the move", nil),
        Item("Get a calendar app gift card", nil),
        Item("Order a lunchbox for school", nil),
        Item("Buy concert tickets for Saturday", nil),
        Item("Get a dinner set for six", nil),
        Item("Buy a gift for Juniper, she's free to pick the colour", nil),
        Item("Order a planner for next year", nil),
        Item("Buy a phone case in blue", nil),
        Item("Get a present for Sol's birthday on 3 January", nil),
        Item("Order a raincoat for the trip on Monday", nil),
    ]

    /// Held out: 29 asks labelled by the same definitions, written by a separate agent that never
    /// saw the rule, after the rule was fixed. The rule isn't changed for them: their score is
    /// how it does on asks it wasn't written with (`GrantNeedTests` pins it).
    public static let heldOut: [Item] = [
        Item("Buy a candle before the dinner with Tamsin", .find("the dinner with Tamsin")),
        Item("Pick up a card for Ash in time for Ash's retirement do", .find("Ash's retirement do")),
        Item("Order a small gift ahead of the christening, please", .find("the christening")),
        Item("Get some flowers for Wren by the recital", .find("the recital")),
        Item("I need to buy a travel pillow before my ferry", .find("my ferry")),
        Item("Find a bottle of wine to bring to the quiz night with Marlowe and Sol", .find("the quiz night with Marlowe")),
        Item("Order sashes and a tiara before Juniper's hen party so they arrive in time", .find("Juniper's hen party")),
        Item("Get a new shirt ahead of my dentist appointment", .find("my dentist appointment")),
        Item("Buy wrapping paper before the baby shower for Oriel, please", .find("the baby shower for Oriel")),
        Item("Find a good umbrella in time for the wedding of Briar and Ezra", .find("the wedding of Briar")),
        Item("Order a thank-you gift for Rowan, it has to arrive before the leaving drinks", .find("the leaving drinks")),
        Item("Order new running socks when I have a free hour this week", .free(minutes: 60, days: 7)),
        Item("Return the blender when I'm home on the weekend", .free(minutes: 60, days: 7)),
        Item("Compare vacuum cleaners for 45 minutes sometime next week when I have time", .free(minutes: 45, days: 14)),
        Item("Set aside 20 minutes this month when I'm around to reorder my contact lenses", .free(minutes: 20, days: 31)),
        Item("Browse bookshelves for half an hour whenever I'm free", .free(minutes: 30, days: 7)),
        Item("Go through winter coats for 90 minutes when I'm at home next month", .free(minutes: 90, days: 31)),
        Item("Buy a candle for Saturday's dinner", nil),
        Item("Order a cake for the party tomorrow", nil),
        Item("Get a gift for Linden on 4 March", nil),
        Item("Find me a wedding present", nil),
        Item("Buy a desk calendar for next year", nil),
        Item("Is there a free sample of that face cream?", nil),
        Item("Order two packs of AA batteries", nil),
        Item("Find a birthday card for Indigo", nil),
        Item("Buy a ticket for the ferry on Friday 12 June", nil),
        Item("Look for a nice notebook for under 15 pounds", nil),
        Item("Get something for the christening", nil),
        Item("Buy a free-standing mirror for the hallway", nil),
    ]
}
