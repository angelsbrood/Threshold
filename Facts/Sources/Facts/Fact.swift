import Foundation

/// One thing a site's record holds (milestone 9, A1): a label in the site's own words, one typed
/// value, and where the value came from. A commitment is a site's facts in its order, an answer
/// is facts with nothing released, and what the person decided is facts too (`DecidedFact`). No
/// kind: the set of labels is open, and the set of value types is closed on purpose, wide enough
/// for any domain.
///
/// JSON is one object: `label`, `origin`, an optional `group`, and exactly one key naming the
/// value's type (`ValueType.key`). Any other key is refused, at every level, with its path in
/// the error, so a mistyped key never silently drops a fact. `canonicalBytes` is what a release
/// signs (`ReleaseProof`) and what two facts are compared by.
///
/// A fact never holds a character that moves what's around it on a screen, or one nobody could see
/// (`String.settled`): a site's words are settled as the fact is made, in code or from JSON, before
/// anything shows, signs or compares them.
public struct Fact: Sendable, Hashable, Codable, CustomStringConvertible {
    /// The site's own words for it: "Maximum bid", "Lot", "Closes".
    public var label: String
    public var value: Value
    public var origin: Origin
    /// Facts that describe one thing among several, such as one line of a cart, share a number
    /// of 1 or more; a fact about the whole commitment has none.
    public var group: Int?

    public init(_ label: String, _ value: Value, origin: Origin, group: Int? = nil) {
        self.label = label.settled()
        // A text typed into the site can be the person's own, a message with its line breaks.
        self.value = value.settled(breaks: origin == .entered)
        self.origin = origin
        self.group = group
    }

    /// Where a value came from.
    public enum Origin: String, Sendable, Hashable, Codable, CaseIterable {
        /// Set by the site: a price, a reference, when bidding closes.
        case site
        /// Picked on a page by the agent: an item, a slot, an option.
        case chosen
        /// Chosen by the person on the phone, from a choice's rows, then chosen on the page.
        case picked
        /// Typed into the site's form: a bid, a message, an answer.
        case entered
        /// Made on the phone from a grant, such as a note from the person's journal.
        case made
        /// From the person's vault after Face ID. Only ever in a site's record after the
        /// release, never in what's asked for.
        case released

        /// Its byte in the canonical form.
        public var byte: UInt8 {
            switch self {
            case .site: 1
            case .chosen: 2
            case .picked: 3
            case .entered: 4
            case .made: 5
            case .released: 6
            }
        }
    }

    /// The closed set of value types, by the byte the canonical form gives each.
    public enum ValueType: UInt8, Sendable, Hashable, CaseIterable {
        case text = 1
        case number = 2
        case quantity = 3
        case money = 4
        case count = 5
        case time = 6
        case date = 7
        case window = 8
        case duration = 9
        case party = 10
        case reference = 11
        case yesNo = 12
        case option = 13

        /// The JSON key that holds a value of this type.
        public var key: String {
            switch self {
            case .text: "text"
            case .number: "number"
            case .quantity: "quantity"
            case .money: "money"
            case .count: "count"
            case .time: "time"
            case .date: "date"
            case .window: "window"
            case .duration: "duration"
            case .party: "party"
            case .reference: "reference"
            case .yesNo: "yesNo"
            case .option: "option"
            }
        }

        /// Whether its values have an order, so "at most" and "at least" mean something.
        public var isOrdered: Bool {
            switch self {
            case .number, .quantity, .money, .count, .time, .date, .duration: true
            case .text, .window, .party, .reference, .yesNo, .option: false
            }
        }

        init?(key: String) {
            guard let type = Self.allCases.first(where: { $0.key == key }) else { return nil }
            self = type
        }
    }

    /// A typed value.
    public enum Value: Sendable, Hashable, Codable {
        /// Words.
        case text(String)
        /// A plain number, exact: "4.5".
        case number(Decimal)
        /// A number with its unit, as the site writes it: 2.5 kg.
        case quantity(Decimal, unit: String)
        case money(Money)
        /// How many, 0 or more.
        case count(Int)
        /// An instant, in whole seconds, with the site's time zone (an IANA id).
        case time(Date, zone: String)
        /// A calendar day, with no time.
        case date(CalendarDay)
        /// From one instant to another, in whole seconds, with the site's time zone.
        case window(from: Date, to: Date, zone: String)
        /// How long, in whole seconds, 0 or more.
        case duration(seconds: Int)
        /// Who or where: a recipient, a provider, a shop.
        case party(String)
        /// The site's id for something existing, such as a booking's.
        case reference(String)
        case yesNo(Bool)
        /// A choice's label, as the site gives it: "Adult", "M".
        case option(String)

        public var type: ValueType {
            switch self {
            case .text: .text
            case .number: .number
            case .quantity: .quantity
            case .money: .money
            case .count: .count
            case .time: .time
            case .date: .date
            case .window: .window
            case .duration: .duration
            case .party: .party
            case .reference: .reference
            case .yesNo: .yesNo
            case .option: .option
            }
        }

        /// Its words, when it's words: a text, a party, a reference or an option.
        public var words: String? {
            switch self {
            case .text(let words), .party(let words), .reference(let words), .option(let words): words
            default: nil
            }
        }

        /// Its words settled (`String.settled`), a text's line breaks kept with `breaks`; a value
        /// that isn't words as it is.
        func settled(breaks: Bool) -> Value {
            switch self {
            case .text(let words): .text(words.settled(breaks: breaks))
            case .party(let words): .party(words.settled())
            case .reference(let words): .reference(words.settled())
            case .option(let words): .option(words.settled())
            case .quantity(let amount, let unit): .quantity(amount, unit: unit.settled())
            case .number, .money, .count, .time, .date, .window, .duration, .yesNo: self
            }
        }

        /// Why it isn't well formed, or nil: a count or a duration below 0, a time with a part of
        /// a second, an unknown time zone, a window that ends before it starts, a currency that
        /// isn't three capital letters, a blank unit, party, reference or option.
        public var problem: String? {
            switch self {
            case .text, .number, .yesNo, .date:
                return nil
            case .quantity(_, let unit):
                // A sign can be a unit, "%": beside its number, which says something.
                return unit.settled().allSatisfy(\.isWhitespace) ? "a quantity with no unit" : nil
            case .money(let money):
                return money.problem
            case .count(let count):
                return count < 0 ? "a count below 0" : nil
            case .duration(let seconds):
                return seconds < 0 ? "a duration below 0" : nil
            case .time(let at, let zone):
                return Self.problem(at) ?? Self.problem(zone: zone)
            case .window(let from, let to, let zone):
                if let problem = Self.problem(from) ?? Self.problem(to) ?? Self.problem(zone: zone) { return problem }
                return to < from ? "a window that ends before it starts" : nil
            case .party(let words), .reference(let words), .option(let words):
                return words.hasWords ? nil : "a blank \(type.key)"
            }
        }

        static func problem(_ date: Date) -> String? {
            date.timeIntervalSince1970.rounded() == date.timeIntervalSince1970 ? nil : "a time with a part of a second"
        }

        static func problem(zone: String) -> String? {
            TimeZone(identifier: zone) == nil ? "an unknown time zone" : nil
        }

        // MARK: Coding: an object with exactly one key, the type's.

        public init(from decoder: any Decoder) throws {
            let container = try Strict.container(decoder, known: Set(ValueType.allCases.map(\.key)))
            self = try Self.decode(from: container, path: decoder.codingPath)
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: AnyKey.self)
            try encode(into: &container)
        }

        /// The value under its type's key in `container`, which holds exactly one such key.
        static func decode(from container: KeyedDecodingContainer<AnyKey>, path: [any CodingKey]) throws -> Value {
            let types = container.allKeys.compactMap { ValueType(key: $0.stringValue) }
            guard types.count == 1, let type = types.first else {
                throw DecodingError.dataCorrupted(.init(codingPath: path, debugDescription: "a value holds exactly one type's key, of: "
                    + ValueType.allCases.map(\.key).joined(separator: ", ")))
            }
            let key = AnyKey(type.key)
            let value: Value
            switch type {
            case .text: value = .text(try container.decode(String.self, forKey: key))
            case .number: value = .number(try Self.decimal(container, key: key))
            case .quantity:
                let quantity = try container.decode(QuantityJSON.self, forKey: key)
                value = .quantity(quantity.amount, unit: quantity.unit)
            case .money: value = .money(try container.decode(Money.self, forKey: key))
            case .count: value = .count(try container.decode(Int.self, forKey: key))
            case .time:
                let time = try container.decode(TimeJSON.self, forKey: key)
                value = .time(time.at, zone: time.zone)
            case .date: value = .date(try container.decode(CalendarDay.self, forKey: key))
            case .window:
                let window = try container.decode(WindowJSON.self, forKey: key)
                value = .window(from: window.from, to: window.to, zone: window.zone)
            case .duration: value = .duration(seconds: try container.decode(Int.self, forKey: key))
            case .party: value = .party(try container.decode(String.self, forKey: key))
            case .reference: value = .reference(try container.decode(String.self, forKey: key))
            case .yesNo: value = .yesNo(try container.decode(Bool.self, forKey: key))
            case .option: value = .option(try container.decode(String.self, forKey: key))
            }
            if let problem = value.problem {
                throw DecodingError.dataCorrupted(.init(codingPath: path + [key], debugDescription: problem))
            }
            return value
        }

        func encode(into container: inout KeyedEncodingContainer<AnyKey>) throws {
            let key = AnyKey(type.key)
            switch self {
            case .text(let words), .party(let words), .reference(let words), .option(let words):
                try container.encode(words, forKey: key)
            case .number(let number):
                try container.encode(Canonical.decimal(number), forKey: key)
            case .quantity(let amount, let unit):
                try container.encode(QuantityJSON(amount: amount, unit: unit), forKey: key)
            case .money(let money):
                try container.encode(money, forKey: key)
            case .count(let count), .duration(let count):
                try container.encode(count, forKey: key)
            case .time(let at, let zone):
                try container.encode(TimeJSON(at: at, zone: zone), forKey: key)
            case .date(let day):
                try container.encode(day, forKey: key)
            case .window(let from, let to, let zone):
                try container.encode(WindowJSON(from: from, to: to, zone: zone), forKey: key)
            case .yesNo(let yes):
                try container.encode(yes, forKey: key)
            }
        }

        /// A number as a string of a decimal ("4.5"), or as a JSON number.
        static func decimal(_ container: KeyedDecodingContainer<AnyKey>, key: AnyKey) throws -> Decimal {
            if let text = try? container.decode(String.self, forKey: key) {
                guard let number = Canonical.decimal(text) else {
                    throw DecodingError.dataCorruptedError(forKey: key, in: container, debugDescription: "a number is a decimal such as \"4.5\"")
                }
                return number
            }
            return try container.decode(Decimal.self, forKey: key)
        }

        // MARK: Canonical bytes

        /// The value in the canonical form (A1, `threshold-release/7`): words, a number's
        /// shortest decimal and a currency or a zone are length-prefixed UTF-8; integers and
        /// instants (whole milliseconds since 1970) are big-endian `Int64`s; a yes or a no is one
        /// byte.
        public func appendCanonical(to bytes: inout Data) {
            switch self {
            case .text(let words), .party(let words), .reference(let words), .option(let words):
                Canonical.append(words, to: &bytes)
            case .number(let number):
                Canonical.append(Canonical.decimal(number), to: &bytes)
            case .quantity(let amount, let unit):
                Canonical.append(Canonical.decimal(amount), to: &bytes)
                Canonical.append(unit, to: &bytes)
            case .money(let money):
                Canonical.append(Int64(money.minorUnits), to: &bytes)
                Canonical.append(money.currency, to: &bytes)
            case .count(let count), .duration(let count):
                Canonical.append(Int64(count), to: &bytes)
            case .time(let at, let zone):
                Canonical.append(Canonical.milliseconds(at), to: &bytes)
                Canonical.append(zone, to: &bytes)
            case .date(let day):
                Canonical.append(day.description, to: &bytes)
            case .window(let from, let to, let zone):
                Canonical.append(Canonical.milliseconds(from), to: &bytes)
                Canonical.append(Canonical.milliseconds(to), to: &bytes)
                Canonical.append(zone, to: &bytes)
            case .yesNo(let yes):
                bytes.append(yes ? 1 : 0)
            }
        }

        // MARK: A report's words

        /// The value as a report or a log line says it, in fixed English forms, never localised:
        /// "$60.00", "2026-12-18 17:00 Europe/London", "2.5 kg", "1 h 30 min", "yes".
        public var shown: String {
            switch self {
            case .text(let words), .party(let words), .reference(let words), .option(let words): words
            case .number(let number): Canonical.decimal(number)
            case .quantity(let amount, let unit): "\(Canonical.decimal(amount)) \(unit)"
            case .money(let money): money.shown(locale: Locale(identifier: "en_US"))
            case .count(let count): String(count)
            case .time(let at, let zone): "\(Self.shown(at, zone: zone, day: true)) \(zone)"
            case .date(let day): day.description
            case .window(let from, let to, let zone):
                Self.shown(from, zone: zone, day: true) + "–" + Self.shown(to, zone: zone, day: !Self.sameDay(from, to, zone: zone)) + " \(zone)"
            case .duration(let seconds): Self.shown(seconds: seconds)
            case .yesNo(let yes): yes ? "yes" : "no"
            }
        }

        static func shown(_ date: Date, zone: String, day: Bool) -> String {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(identifier: zone) ?? TimeZone(identifier: "UTC")
            formatter.dateFormat = day ? "yyyy-MM-dd HH:mm" : "HH:mm"
            return formatter.string(from: date)
        }

        static func sameDay(_ a: Date, _ b: Date, zone: String) -> Bool {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: zone) ?? TimeZone(identifier: "UTC")!
            return calendar.isDate(a, inSameDayAs: b)
        }

        static func shown(seconds: Int) -> String {
            let hours = seconds / 3600, minutes = seconds % 3600 / 60, rest = seconds % 60
            let parts = [hours > 0 ? "\(hours) h" : nil, minutes > 0 ? "\(minutes) min" : nil, rest > 0 || seconds == 0 ? "\(rest) s" : nil]
            return parts.compactMap(\.self).joined(separator: " ")
        }
    }

    // MARK: - Checks, bytes and words

    /// Why the fact isn't well formed, or nil: a blank label, a group below 1, or its value's
    /// own problem.
    public var problem: String? {
        if !label.hasWords { return "a fact with no label" }
        if let group, group < 1 { return "a group below 1" }
        return value.problem
    }

    /// The fact in the canonical form: its label (length-prefixed), its group (a 0, or a 1 and a
    /// big-endian `UInt32`), its origin's byte, its type's byte, and its value's canonical form.
    public func appendCanonical(to bytes: inout Data) {
        Canonical.append(label, to: &bytes)
        if let group {
            bytes.append(1)
            Canonical.append(UInt32(clamping: group), to: &bytes)
        } else {
            bytes.append(0)
        }
        bytes.append(origin.byte)
        bytes.append(value.type.rawValue)
        value.appendCanonical(to: &bytes)
    }

    public var canonicalBytes: Data {
        var bytes = Data()
        appendCanonical(to: &bytes)
        return bytes
    }

    /// Whether a report may quote its value: not a text the agent typed into the site (a
    /// message, a form's answer), which may be the person's own words.
    public var isQuotable: Bool {
        !(origin == .entered && value.type == .text)
    }

    /// The fact with its label and its words each cut to their first `bytes` UTF-8 bytes, at a
    /// character, so a frame holding many stays under the link's cap.
    public func cut(to bytes: Int) -> Fact {
        func cut(_ text: String) -> String {
            var cut = Substring(text)
            while cut.utf8.count > bytes { cut = cut.dropLast() }
            return String(cut)
        }
        var fact = self
        fact.label = cut(label)
        switch value {
        case .text(let words): fact.value = .text(cut(words))
        case .party(let words): fact.value = .party(cut(words))
        case .reference(let words): fact.value = .reference(cut(words))
        case .option(let words): fact.value = .option(cut(words))
        default: break
        }
        return fact
    }

    /// "Maximum bid: $60.00"; a text typed into the site as its length, "Message: 42 characters".
    public var description: String {
        isQuotable ? "\(label): \(value.shown)" : "\(label): \(value.words?.count ?? 0) characters"
    }

    // MARK: Coding

    private static let ownKeys = ["label", "origin", "group"]

    public init(from decoder: any Decoder) throws {
        let container = try Strict.container(decoder, known: Set(Self.ownKeys + ValueType.allCases.map(\.key)))
        self.init(try container.decode(String.self, forKey: AnyKey("label")), try Value.decode(from: container, path: decoder.codingPath),
                  origin: try container.decode(Origin.self, forKey: AnyKey("origin")), group: try container.decodeIfPresent(Int.self, forKey: AnyKey("group")))
        if let problem {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: problem))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: AnyKey.self)
        try container.encode(label, forKey: AnyKey("label"))
        try container.encode(origin, forKey: AnyKey("origin"))
        try container.encodeIfPresent(group, forKey: AnyKey("group"))
        try value.encode(into: &container)
    }
}

extension StringProtocol {
    /// Whether it says anything: it has a letter or a number (Unicode's `L` and `N`) that a person can
    /// see, so none that draws nothing (`Default_Ignorable_Code_Point`: a Hangul filler is a letter). The
    /// one rule for words of a site's or a model's (milestone 9): a label or a value without any is as if
    /// it weren't there, so nobody is asked to approve it. A row of signs names nothing, and one of them
    /// may draw nothing though Unicode doesn't say so, as the blank braille pattern does.
    public var hasWords: Bool {
        unicodeScalars.contains { !$0.properties.isDefaultIgnorableCodePoint && $0.properties.generalCategory.isLetterOrNumber }
    }
}

extension String {
    /// The words with nothing in them that a person couldn't see or that moves what's around them on
    /// a screen (milestone 9), so a site's words can't add a line to the phone's sheet or card, reorder
    /// one, or hold something nobody was shown: a line break or a tab is a space (a run of them one),
    /// any other control character is gone, and so is every character that draws nothing, a direction
    /// mark or a zero-width space. But one that a letter or an emoji beside it needs stays
    /// (`Unicode.Scalar.isNeeded`). Which characters are which is Unicode's own (`Cc`, `Zl`, `Zp` and
    /// `Default_Ignorable_Code_Point`), with no list here. With `breaks`, line breaks stay: a message's.
    /// Settled words settle to themselves.
    ///
    /// The one place it's done is where the words enter a typed value (`Fact`, `DecidedFact`,
    /// `Commitment`, `Answer`, a choice's question), at each end of the link alike. So the words the
    /// phone draws, the words its release key signs and the words the Mac checks the signature over
    /// are the same, and no view changes them. Settling them where they're drawn would sign marks
    /// nobody saw.
    public func settled(breaks: Bool = false) -> String {
        var settled = UnicodeScalarView(), next = startIndex, isDropping = false
        for index in unicodeScalars.indices {
            let scalar = unicodeScalars[index]
            if scalar.properties.isDefaultIgnorableCodePoint {
                // Of a run of these, the first that isn't needed goes, and the rest with it.
                guard !isDropping else { continue }
                if next <= index { next = unicodeScalars[index...].firstIndex { !$0.properties.isDefaultIgnorableCodePoint } ?? endIndex }
                isDropping = !scalar.isNeeded(after: settled, before: next < endIndex ? unicodeScalars[next] : nil)
                if !isDropping { settled.append(scalar) }
                continue
            }
            isDropping = false
            switch scalar.properties.generalCategory {
            case .control, .lineSeparator, .paragraphSeparator:
                if breaks, Character(scalar).isNewline {
                    settled.append(scalar)
                } else if scalar.properties.isWhitespace, settled.last != " " {
                    settled.append(" ")
                }
            default:
                settled.append(scalar)
            }
        }
        return String(settled)
    }
}

extension Unicode.GeneralCategory {
    fileprivate var isLetterOrNumber: Bool {
        switch self {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter, .decimalNumber, .letterNumber, .otherNumber: true
        default: false
        }
    }
}

extension Unicode.Scalar {
    /// Whether this character, which draws nothing itself, changes how one beside it is drawn: `words`
    /// is what comes before it, `next` the next character that draws something. By Unicode's
    /// properties alone:
    /// - a joiner or a non-joiner (`Join_Control`) beside a letter that joins its neighbours, as in
    ///   Arabic, Syriac or Mongolian (`Joining_Type`); beside a virama or before a vowel sign, as in the
    ///   Indic scripts and Khmer; or between two emoji, one picture made of several;
    /// - the form of the character before it (`Variation_Selector`): an emoji's, a keycap's, an
    ///   ideograph's in a name, or a joining letter's.
    ///
    /// A flag spelled out in tag characters (England's) isn't kept, and shows as a plain one: any
    /// words could be hidden in such tags.
    fileprivate func isNeeded(after words: String.UnicodeScalarView, before next: Unicode.Scalar?) -> Bool {
        guard let last = words.last else { return false }
        if properties.isVariationSelector {
            return last.isEmoji || last.properties.isIdeographic || last.joins || (last.properties.isEmoji && next?.properties.generalCategory == .enclosingMark)
        }
        guard properties.isJoinControl, !last.properties.isJoinControl else { return false }
        if let next, next.isEmoji, words.last(where: { !$0.properties.isVariationSelector })?.isEmoji == true { return true }
        if last.joins || last.isVirama { return true }
        guard let next else { return false }
        return next.joins || next.isVirama || next.isVowelSign
    }

    /// An emoji by itself: a digit is one only in a keycap.
    private var isEmoji: Bool { properties.isEmoji && !isASCII }

    /// A letter drawn joined to its neighbours, by its `Joining_Type`, which Swift doesn't give but ICU does.
    private var joins: Bool {
        !isASCII && String(self).range(of: #"[\p{Joining_Type=Dual_Joining}\p{Joining_Type=Right_Joining}\p{Joining_Type=Left_Joining}]"#, options: .regularExpression) != nil
    }

    private var isVirama: Bool { properties.canonicalCombiningClass == .virama }

    private var isVowelSign: Bool {
        let category = properties.generalCategory
        return properties.isAlphabetic && (category == .nonspacingMark || category == .spacingMark)
    }
}

/// An amount in the currency's minor units (cents for USD), and the currency's ISO 4217 code.
public struct Money: Sendable, Hashable, Codable {
    public var minorUnits: Int
    public var currency: String

    public init(minorUnits: Int, currency: String) {
        self.minorUnits = minorUnits
        self.currency = currency
    }

    /// Why it isn't well formed, or nil: a currency that isn't three capital letters.
    public var problem: String? {
        currency.count == 3 && currency.allSatisfy({ $0.isASCII && $0.isUppercase }) ? nil : "a currency that isn't three capital letters"
    }

    /// The amount in `locale`'s currency format: "$38.00".
    public func shown(locale: Locale = .current) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.locale = locale
        formatter.currencyCode = currency
        let amount = Decimal(minorUnits) / pow(Decimal(10), formatter.maximumFractionDigits)
        return formatter.string(from: amount as NSDecimalNumber) ?? "\(currency) \(amount)"
    }

    private enum CodingKeys: String, CodingKey, CaseIterable { case minorUnits, currency }

    public init(from decoder: any Decoder) throws {
        let container = try Strict.container(decoder, known: Set(CodingKeys.allCases.map(\.rawValue)))
        minorUnits = try container.decode(Int.self, forKey: AnyKey("minorUnits"))
        currency = try container.decode(String.self, forKey: AnyKey("currency"))
        if let problem {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: problem))
        }
    }
}

/// A day on the calendar, with no time and no zone: "2026-12-17" in JSON and in the canonical
/// form.
public struct CalendarDay: Sendable, Hashable, Comparable, Codable, CustomStringConvertible {
    public let year: Int
    public let month: Int
    public let day: Int

    /// Nil unless it's a day the Gregorian calendar has, with a year of four digits.
    public init?(year: Int, month: Int, day: Int) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        guard (1...9999).contains(year), let date = calendar.date(from: DateComponents(year: year, month: month, day: day)),
              calendar.dateComponents([.year, .month, .day], from: date) == DateComponents(year: year, month: month, day: day)
        else { return nil }
        self.year = year
        self.month = month
        self.day = day
    }

    /// From "2026-12-17", or nil.
    public init?(_ text: String) {
        let parts = text.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              parts.allSatisfy({ $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) }),
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2])
        else { return nil }
        self.init(year: year, month: month, day: day)
    }

    public var description: String {
        String(format: "%04d-%02d-%02d", year, month, day)
    }

    public static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.year, lhs.month, lhs.day) < (rhs.year, rhs.month, rhs.day)
    }

    public init(from decoder: any Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self)
        guard let day = CalendarDay(text) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "a date is a day such as \"2026-12-17\""))
        }
        self = day
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(description)
    }
}

// MARK: - The JSON of the values with more than one part

/// `{"amount": "2.5", "unit": "kg"}`.
struct QuantityJSON: Codable {
    var amount: Decimal
    var unit: String

    init(amount: Decimal, unit: String) {
        self.amount = amount
        self.unit = unit
    }

    init(from decoder: any Decoder) throws {
        let container = try Strict.container(decoder, known: ["amount", "unit"])
        amount = try Fact.Value.decimal(container, key: AnyKey("amount"))
        unit = try container.decode(String.self, forKey: AnyKey("unit"))
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: AnyKey.self)
        try container.encode(Canonical.decimal(amount), forKey: AnyKey("amount"))
        try container.encode(unit, forKey: AnyKey("unit"))
    }
}

/// `{"at": "2026-12-18T17:00:00Z", "zone": "Europe/London"}`.
struct TimeJSON: Codable {
    var at: Date
    var zone: String

    init(at: Date, zone: String) {
        self.at = at
        self.zone = zone
    }

    init(from decoder: any Decoder) throws {
        let container = try Strict.container(decoder, known: ["at", "zone"])
        at = try Canonical.instant(container, key: AnyKey("at"))
        zone = try container.decode(String.self, forKey: AnyKey("zone"))
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: AnyKey.self)
        try container.encode(Canonical.instant(at), forKey: AnyKey("at"))
        try container.encode(zone, forKey: AnyKey("zone"))
    }
}

/// `{"from": "2026-12-18T09:00:00Z", "to": "2026-12-18T09:30:00Z", "zone": "Europe/London"}`.
struct WindowJSON: Codable {
    var from: Date
    var to: Date
    var zone: String

    init(from: Date, to: Date, zone: String) {
        self.from = from
        self.to = to
        self.zone = zone
    }

    init(from decoder: any Decoder) throws {
        let container = try Strict.container(decoder, known: ["from", "to", "zone"])
        from = try Canonical.instant(container, key: AnyKey("from"))
        to = try Canonical.instant(container, key: AnyKey("to"))
        zone = try container.decode(String.self, forKey: AnyKey("zone"))
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: AnyKey.self)
        try container.encode(Canonical.instant(from), forKey: AnyKey("from"))
        try container.encode(Canonical.instant(to), forKey: AnyKey("to"))
        try container.encode(zone, forKey: AnyKey("zone"))
    }
}

// MARK: - Strict keys, and the canonical form's pieces

/// A key by its name, for objects whose keys are checked against a known set.
public struct AnyKey: CodingKey {
    public var stringValue: String
    public var intValue: Int? { nil }

    public init(_ name: String) { stringValue = name }
    public init(stringValue: String) { self.stringValue = stringValue }
    public init?(intValue: Int) { nil }
}

extension KeyedDecodingContainer where K == AnyKey {
    /// The value at `key`.
    public func get<T: Decodable>(_ key: String) throws -> T {
        try decode(T.self, forKey: AnyKey(key))
    }

    /// The value at `key`, or nil when it's absent.
    public func maybe<T: Decodable>(_ key: String) throws -> T? {
        try decodeIfPresent(T.self, forKey: AnyKey(key))
    }
}

/// Decoding that refuses a key it doesn't know (milestone 9: unknown keys are refused, at every
/// level, with the key's path in the error). Every dialect 5 object that carries facts decodes
/// through it: in Fields, on the link and in the kit's site files.
public enum Strict {
    public static func container(_ decoder: any Decoder, known: Set<String>) throws -> KeyedDecodingContainer<AnyKey> {
        let container = try decoder.container(keyedBy: AnyKey.self)
        if let unknown = container.allKeys.map(\.stringValue).sorted().first(where: { !known.contains($0) }) {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath + [AnyKey(unknown)],
                                                    debugDescription: "an unknown key, \"\(unknown)\", at \(path(decoder.codingPath + [AnyKey(unknown)]))"))
        }
        return container
    }

    /// Why a decode failed, in one line with the key's path: "site.items[2].name is missing",
    /// "site.colour: an unknown key…". Never a value: a decoding error names keys and types.
    public static func why(_ error: any Error) -> String {
        guard let error = error as? DecodingError else { return "\(error)" }
        let context: DecodingError.Context
        switch error {
        case .keyNotFound(let key, let found):
            return "\(path(found.codingPath + [key])) is missing"
        case .typeMismatch(_, let found), .valueNotFound(_, let found), .dataCorrupted(let found):
            context = found
        @unknown default:
            return "\(error)"
        }
        let at = path(context.codingPath)
        // The underlying error is left out: a parser's can quote the data.
        let what = context.debugDescription
        return at.isEmpty || what.contains(at) ? what : "\(at): \(what)"
    }

    /// "facts[2].money.currency".
    public static func path(_ keys: [any CodingKey]) -> String {
        keys.reduce(into: "") { path, key in
            if let index = key.intValue {
                path += "[\(index)]"
            } else {
                path += (path.isEmpty ? "" : ".") + key.stringValue
            }
        }
    }
}

/// The canonical form's pieces, shared by a fact, a decided fact and the release's proof.
enum Canonical {
    /// A string as its UTF-8, after its length as a big-endian `UInt32`.
    static func append(_ text: String, to bytes: inout Data) {
        let utf8 = Data(text.utf8)
        append(UInt32(utf8.count), to: &bytes)
        bytes.append(utf8)
    }

    static func append<T: FixedWidthInteger>(_ value: T, to bytes: inout Data) {
        withUnsafeBytes(of: value.bigEndian) { bytes.append(contentsOf: $0) }
    }

    static func milliseconds(_ date: Date) -> Int64 {
        Int64((date.timeIntervalSince1970 * 1000).rounded())
    }

    private static let posix = Locale(identifier: "en_US_POSIX")

    /// The shortest decimal: no exponent, no trailing zeros, "-" for a negative, "0" for zero.
    static func decimal(_ number: Decimal) -> String {
        NSDecimalNumber(decimal: number).description(withLocale: posix)
    }

    /// A string of a decimal, "-4.50", or nil: digits, at most one point with digits after it,
    /// and an optional leading "-".
    static func decimal(_ text: String) -> Decimal? {
        let digits = text.hasPrefix("-") ? text.dropFirst() : Substring(text)
        let halves = digits.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...2).contains(halves.count), halves.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isASCII && $0.isNumber } }) else { return nil }
        return Decimal(string: text, locale: posix)
    }

    /// An instant as ISO 8601 in UTC, whole seconds: "2026-12-18T17:00:00Z".
    static func instant(_ date: Date) -> String {
        date.formatted(.iso8601)
    }

    /// An instant from ISO 8601 with an offset or a `Z`, in whole seconds.
    static func instant(_ container: KeyedDecodingContainer<AnyKey>, key: AnyKey) throws -> Date {
        let text = try container.decode(String.self, forKey: key)
        guard let date = try? Date(text, strategy: .iso8601) else {
            throw DecodingError.dataCorruptedError(forKey: key, in: container, debugDescription: "a time is ISO 8601 with an offset, such as \"2026-12-18T17:00:00Z\"")
        }
        return date
    }
}
