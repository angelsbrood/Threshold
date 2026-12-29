import Foundation

/// A detail that shows by its form what it is, wherever it stands: an email, a phone number, an account's.
struct Detail: Hashable, Sendable {
    enum Kind: Sendable, CaseIterable { case email, handle, phone, number, ending, postcode, street, day }
    let kind: Kind
    /// What two writings of the same one share: a phone number's last nine digits, a day as "1991-04-07".
    let key: String
}

/// The details with a form of their own, and what stands for each. Every made-up one of a kind looks the
/// same whoever it's for, as in the made-up home's country, so it tells neither a length nor a country. Emails are at
/// example addresses, and phone numbers are kept for fiction.
struct Details: Sendable {
    struct Entry: Sendable {
        let real: String, made: String
        /// What of the made-up one is looked for in what goes to the site.
        let marks: [String]
    }
    struct Found { let range: Range<String.Index>; var could: [Detail]; var day: (Day, Day.Form)? }

    /// This month. A made-up birthday isn't in it or the seven after it, or it could be a day there's to choose.
    let month: Int
    let home: Home
    private(set) var entries: [Entry] = []
    private var byReal: [Detail: Int] = [:]
    private var byMade: [Detail: Int] = [:]
    /// What the vault's own are, where Claude is only told that.
    private var names: [Detail: String] = [:]
    private(set) var birthdays: Set<Day> = []

    // MARK: - Where they stand in a text

    private static let email = Pattern(#"[\p{L}\p{N}._%+\-]+@[\p{L}\p{N}\-]+(?:\.[\p{L}\p{N}\-]+)+"#)
    private static let handle = Pattern(#"@[\p{L}\p{N}_][\p{L}\p{N}._]+"#)
    private static let ending = Pattern(#"(?i)(?:[•*·x]{2,}[\s\-]*(?=\d{2,4}(?!\d))|\bend(?:ing|s)(?:\s(?:in|with))?\s(?=\d{4}(?!\d)))(\d{2,4})"#)
    private static let streets = "road rd street st lane ln avenue ave drive dr close crescent cres court ct place pl way terrace square sq hill grove gardens row mews walk boulevard blvd parkway pkwy highway hwy circle cir".replacing(" ", with: "|")
    private static let street = Pattern(#"(?i)(?<![\w.,£$€])\d{1,5}[a-z]?(?:-\d+)?,?\s(?-i:\p{Lu}[\p{L}'’.\-]*\s){1,4}("# + streets + #")\b\.?"#)
    /// "PO Box 179".
    private static let box = Pattern(#"(?i)(?<!\w)P\.?\s?O\.?\s?Box\s\d{1,6}(?!\w)"#)
    /// "LS6 2AB", and Canada's "K7L 3N6"; before a town "8021 KB" and "352 22", and "NY 11023".
    private static let postcode = Pattern(#"(?i)(?<!\w)(?:[A-Z]{1,2}\d[A-Z\d]?\s?\d[A-Z]{2}|[A-Z]\d[A-Z]\s?\d[A-Z]\d|(?-i:(?:\d{4}\s[A-Z]{2}|\d{3}\s\d{2}|(?<=[A-Z]{2}\s)\d{5})(?=\s\p{Lu}|\s*$)))(?!\w)"#)
    /// Digits in groups or in one: "+44 7700 900123", "(202) 555-0147", "4000 1234 5678 9010".
    private static let digits = Pattern(#"(?<![\w.,£$€\-/:])(?:\+|\()?\d(?:[ .()\-]{0,2}\d){6,18}(?![\w:%]|[.,\-/]\d)"#)
    /// Letters and digits, or digits alone: "FW-2024-01934", "GB29 NWBK 6016", "#40213".
    private static let code = Pattern(#"(?<![\p{L}\p{N}.,£$€\-/:])(?:[A-Z\d]+(?:[\-/][A-Z\d]+)*|[A-Z]{2}\d{2}(?: [A-Z\d]{2,4}){3,8})(?![\p{L}\p{N}%]|[.,:\-/]\p{N})"#)
    private static let four = Pattern(#"(?<![\p{L}\p{N}.,£$€\-/:])\d{4}(?![\p{L}\p{N}%]|[.,:\-/]\d)"#)
    /// "2026/2027".
    private static let years = Pattern(#"^(?:19|20)\d{2}[\-/](?:19|20)?\d{2}$"#)

    /// The details in `text`, the first form that fits taking its place.
    static func found(in text: String) -> [Found] {
        var found: [Found] = []
        func take(_ range: Range<String.Index>, _ could: [Detail], day: (Day, Day.Form)? = nil) {
            if !could.isEmpty, !found.contains(where: { $0.range.overlaps(range) }) { found.append(Found(range: range, could: could, day: day)) }
        }
        for match in email.matches(in: text) { take(match.range, [Detail(kind: .email, key: match[0]!.lowercased())]) }
        for match in handle.matches(in: text) { take(match.range, [Detail(kind: .handle, key: match[0]!.lowercased())]) }
        for (range, day, form) in Day.found(in: text) { take(range, [Detail(kind: .day, key: day.key)], day: (day, form)) }
        for match in ending.matches(in: text) { take(match.ranges[1]!, [Detail(kind: .ending, key: match[1]!)]) }
        for match in street.matches(in: text) { take(match.range, [Detail(kind: .street, key: street(match[0]!))]) }
        for match in box.matches(in: text) { take(match.range, [Detail(kind: .street, key: letters(match[0]!))]) }
        for match in postcode.matches(in: text) { take(match.range, [Detail(kind: .postcode, key: letters(match[0]!))]) }
        for match in digits.matches(in: text) {
            let digits = match[0]!.filter(\.isNumber), isPhone = 9...15 ~= digits.count
            if digits == match[0]!, isCount(digits, before: text[match.range.upperBound...]) { continue }
            let phone = Detail(kind: .phone, key: String(digits.suffix(9))), number = Detail(kind: .number, key: digits)
            // Without anything between its digits it may be either.
            take(match.range, !isPhone ? [number] : digits != match[0]! || digits.first == "0" ? [phone, number] : [number, phone])
        }
        for match in code.matches(in: text) {
            let key = letters(match[0]!), digits = key.filter(\.isNumber)
            guard digits.count >= 5 || digits.count == 4 && key.count >= 5, years.matches(in: match[0]!).isEmpty, !(digits == key && isCount(digits, before: text[match.range.upperBound...])) else { continue }
            take(match.range, [Detail(kind: .number, key: key)] + (digits.count == 5 && key.count == 5 ? [Detail(kind: .postcode, key: key)] : []))
        }
        // A made-up ending may be typed alone, so four digits by themselves are looked up, and only looked up.
        for match in four.matches(in: text) { take(match.range, [Detail(kind: .ending, key: "?" + match[0]!)]) }
        return found.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }

    /// "10000 steps": a round number of something is a count.
    private static func isCount(_ digits: String, before rest: Substring) -> Bool {
        digits.count <= 6 && digits.hasSuffix("00") && digits.first != "0" && rest.first == " " && rest.dropFirst().first?.isLowercase == true
    }

    private static func letters(_ text: String) -> String { text.uppercased().filter { $0.isLetter || $0.isNumber } }

    private static func street(_ text: String) -> String {
        let short = ["rd": "road", "st": "street", "ln": "lane", "ave": "avenue", "dr": "drive", "cres": "crescent", "ct": "court", "pl": "place", "sq": "square", "blvd": "boulevard", "pkwy": "parkway", "hwy": "highway", "cir": "circle"]
        var words = text.words.map(\.folded)
        words[words.count - 1] = short[words.last!] ?? words.last!
        return words.joined(separator: " ")
    }

    // MARK: - Its entries

    /// The person's birthday is a secret wherever it stands, without its year too.
    mutating func addBirthday(_ text: String) { if let day = Day.found(in: text).first?.day { birthdays.insert(day) } }

    /// Whether a day is somebody's birthday and not one the errand is about: it's the person's, or so many
    /// years ago that nobody books it.
    func isBirthday(_ day: Day, today: Int, asked: Set<String>) -> Bool {
        if day.year == nil { return birthdays.contains { $0.month == day.month && $0.day == day.day } && !asked.contains(day.key) }
        return birthdays.contains(day) || birthdays.contains(day.turned) || day.year! <= today - 14
    }

    mutating func call(_ found: Found, _ name: String) { for one in found.could where names[one] == nil { names[one] = name } }
    func name(of found: Found) -> String? { found.could.lazy.compactMap { names[$0] }.first }

    /// What stands for what's found, if there's anything yet.
    func made(for found: Found) -> String? { found.could.lazy.compactMap { byReal[$0] }.first.map { entries[$0].made } }

    /// Makes what stands for it from here on. `real`: as it's written here; `names`: a made-up given name
    /// and surname to make it of; `isSeen`: whether a number stands on a page.
    mutating func make(for found: Found, real: String, names: (given: String, family: String), by draw: inout some RandomNumberGenerator, isSeen: (String) -> Bool = { _ in false }) -> String {
        let detail = found.could[0]
        for more in 0... {
            func digits(_ count: Int) -> String { (0..<count).map { "\(Int.random(in: ($0 == 0 ? 1 : 0)...9, using: &draw))" }.joined() }
            let made: String, marks: [String]
            switch detail.kind {
            case .email: let local = (names.given + names.family).lowercased() + digits(more); (made, marks) = (local + "@example." + ["com", "org", "net"].randomElement(using: &draw)!, [local])
            case .handle: let word = (names.given + names.family).lowercased() + digits(more); (made, marks) = ("@" + word, [word])
            case .phone, .postcode: made = detail.kind == .phone ? home.phone(after: more, by: &draw) : home.postcode(after: more, by: &draw); marks = [made]
            case .number: made = digits(8); marks = [made]
            case .ending: made = digits(4); marks = [made]
            case .street: (made, marks) = ("\(Int.random(in: 2...189, using: &draw)) \(names.family) \(["Road", "Street", "Lane", "Avenue"].randomElement(using: &draw)!)", [names.family])
            case .day:
                // A child's stays a child's of about its age.
                let its = Day(key: real), year = its?.year.flatMap { $0 > 2004 ? $0 - Int.random(in: 0...1, using: &draw) : nil }
                let months = (7...10).map { (month + $0) % 12 + 1 }.filter { $0 != its?.month }
                // A day past the twelfth reads one way only, however it's written.
                let day = Day(year: year ?? Int.random(in: 1952...2004, using: &draw), month: months.randomElement(using: &draw)!, day: Int.random(in: 13...28, using: &draw))
                made = day.key; marks = []
            }
            let itself = Self.found(in: detail.kind == .ending ? "ending " + made : made).flatMap(\.could)
            guard itself.allSatisfy({ byMade[$0] == nil && byReal[$0] == nil && !found.could.contains($0) }) else { continue }
            // "© 2026" is the year, whatever a card ends in.
            if detail.kind == .ending && ["19", "20"].contains(made.prefix(2)) || [.ending, .number].contains(detail.kind) && isSeen(made) { continue }
            entries.append(Entry(real: real, made: made, marks: marks))
            for one in found.could { byReal[one] = entries.count - 1 }
            for one in itself { byMade[one] = entries.count - 1 }
            return made
        }
        fatalError("There's always another.")
    }

    /// What `found` stands for, in a text Claude wrote.
    func real(for found: Found) -> String? {
        if let (day, form) = found.day {
            let entry = byMade[found.could[0]] ?? entries.firstIndex { day.year == nil && Day(key: $0.made).map { $0.month == day.month && $0.day == day.day } == true }
            guard let entry, var real = Day(key: entries[entry].real) else { return nil }
            if day.year == nil { real.year = nil }
            return real.written(form)
        }
        return found.could.lazy.compactMap { byMade[$0] ?? ($0.key.hasPrefix("?") ? byMade[Detail(kind: .ending, key: String($0.key.dropFirst()))] : nil) }.first.map { entries[$0].real }
    }
}

/// A day as a page or a person writes it, and written again the same way for another day.
struct Day: Hashable, Sendable {
    var year: Int?
    let month: Int, day: Int
    var key: String { "\(year.map(String.init) ?? "")-\(month)-\(day)" }
    /// The two read the other way round, where they can be.
    var turned: Day { day <= 12 ? Day(year: year, month: day, day: month) : self }

    struct Form: Sendable {
        /// The parts in their order, "d", "m" and "y", and what stands between them.
        var parts: [Character], between: [String]
        var isPadded = false, month: Int?, ordinal = false
    }

    static let long = "January February March April May June July August September October November December".split(separator: " ").map(String.init)

    private static let names = "(" + long.map { "\($0.prefix(3))(?:\($0.dropFirst(3)))?" }.joined(separator: "|") + ")"
    private static let yearFirst = Pattern(#"(?<![\w\-/])(\d{4})([\-/])(\d{1,2})[\-/](\d{1,2})(?![\w\-/])"#)
    private static let yearLast = Pattern(#"(?<![\w\-/.])(\d{1,2})([\-/. ])(\d{1,2})[\-/. ](\d{4})(?![\w\-/])"#)
    private static let dayFirst = Pattern(#"(?i)(?<!\w)(\d{1,2})(st|nd|rd|th)? "# + names + #"\b(?:(,? )(\d{4}))?(?!\d)"#)
    /// "25-Oct-2001".
    private static let dashed = Pattern(#"(?i)(?<![\w\-/])(\d{1,2})([\-/.])"# + names + #"[\-/.](\d{4})(?![\w\-/])"#)
    private static let monthFirst = Pattern(#"(?i)(?<!\w)"# + names + #"\.? (\d{1,2})(st|nd|rd|th)?(?:(,? )(\d{4}))?(?![\d:])"#)

    static func found(in text: String) -> [(range: Range<String.Index>, day: Day, form: Form)] {
        var found: [(Range<String.Index>, Day, Form)] = []
        func take(_ match: Pattern.Match, _ year: Int?, _ month: Int, _ day: Int, _ form: Form) {
            if 1...12 ~= month, 1...31 ~= day, year == nil || 1900...2100 ~= year!, !found.contains(where: { $0.0.overlaps(match.range) }) { found.append((match.range, Day(year: year, month: month, day: day), form)) }
        }
        for match in yearFirst.matches(in: text) {
            take(match, Int(match[1]!), Int(match[3]!)!, Int(match[4]!)!, Form(parts: ["y", "m", "d"], between: [match[2]!, match[2]!], isPadded: match[3]!.count == 2))
        }
        for match in yearLast.matches(in: text) {
            let one = Int(match[1]!)!, two = Int(match[3]!)!, isDayFirst = one > 12
            take(match, Int(match[4]!), isDayFirst ? two : one, isDayFirst ? one : two,
                 Form(parts: isDayFirst ? ["d", "m", "y"] : ["m", "d", "y"], between: [match[2]!, match[2]!], isPadded: match[1]!.count == 2 && match[3]!.count == 2))
        }
        for match in dashed.matches(in: text) {
            let name = match[3]!, month = long.firstIndex { $0.lowercased().hasPrefix(name.prefix(3).lowercased()) }! + 1
            take(match, Int(match[4]!), month, Int(match[1]!)!, Form(parts: ["d", "m", "y"], between: [match[2]!, match[2]!], isPadded: match[1]!.count == 2, month: name.count == 3 ? 3 : 99))
        }
        for (pattern, isDayFirst) in [(dayFirst, true), (monthFirst, false)] {
            for match in pattern.matches(in: text) {
                let name = match[isDayFirst ? 3 : 1]!, month = long.firstIndex { $0.lowercased().hasPrefix(name.prefix(3).lowercased()) }! + 1, parts: [Character] = isDayFirst ? ["d", "m"] : ["m", "d"]
                take(match, match[5].flatMap { Int($0) }, month, Int(match[isDayFirst ? 1 : 2]!)!,
                     Form(parts: match[5] == nil ? parts : parts + ["y"], between: [" "] + [match[4]].compactMap(\.self), month: name.count == 3 && month != 5 ? 3 : 99, ordinal: match[isDayFirst ? 2 : 3] != nil))
            }
        }
        return found
    }

    /// Whether a line says it's somebody's birthday, "Tom, born 25 October 2014".
    static func isBirthday(in line: String) -> Bool { line.words.contains { ["birthday", "birthdays", "born", "birth", "dob"].contains($0.folded) } }

    func written(_ form: Form) -> String {
        func two(_ number: Int) -> String { form.isPadded && number < 10 ? "0\(number)" : "\(number)" }
        let suffix = !form.ordinal ? "" : (11...13).contains(day) ? "th" : [1: "st", 2: "nd", 3: "rd"][day % 10] ?? "th"
        let parts = form.parts.map { $0 == "y" ? "\(year ?? 0)" : $0 == "d" ? two(day) + suffix : form.month.map { String(Self.long[month - 1].prefix($0)) } ?? two(month) }
        return zip(parts, form.between + [""]).map { $0 + $1 }.joined()
    }

    /// The day written as `sample` writes the last one of 1999: "12/31/1999", "31.12.99", "Dec 31, 1999", "DD-MM-YYYY", or only a part of it, "December".
    func written(as sample: String) -> String? {
        if let its = Self.found(in: sample).first, its.range == sample.startIndex..<sample.endIndex, its.day.day > 12 || its.form.month != nil { return written(its.form) }
        func two(_ number: Int) -> String { number < 10 ? "0\(number)" : "\(number)" }
        let hasName = sample.lowercased().contains("dec"), name = Self.long[month - 1], year = "\(year ?? 0)"
        let parts = ["31": hasName ? "\(day)" : two(day), "dd": two(day), "d": "\(day)", "12": two(month), "mm": two(month), "m": "\(month)", "december": name, "dec": String(name.prefix(3)), "1999": year, "yyyy": year, "99": String(year.suffix(2)), "yy": String(year.suffix(2))]
        let words = sample.matches(of: /\d+|\p{L}+/).map { String($0.0).lowercased() }
        guard !words.isEmpty, words.allSatisfy({ parts[$0] != nil }) else { return nil }
        return sample.replacing(/\d+|\p{L}+/) { parts[String($0.0).lowercased()]! }
    }

    /// How the last day of 1999 is written like this one in `text`, where its form is `form` or that with the month and the day the other way round.
    func sample(of text: String, _ form: Form) -> String? {
        var turned = form
        turned.parts = form.parts.map { ["d": "m", "m": "d"][$0] ?? $0 }
        return [form, turned].flatMap { form in
            // "7/4/1991" has no noughts, and neither has "d/m/yyyy".
            [Day(year: 1999, month: 12, day: 31).written(form), zip(form.parts, form.between + [""]).map { ($0 == "y" ? "yyyy" : "\($0)") + $1 }.joined()]
        }.first { written(as: $0) == text }
    }

    init(year: Int?, month: Int, day: Int) { (self.year, self.month, self.day) = (year, month, day) }
    init?(key: String) {
        let parts = key.split(separator: "-", omittingEmptySubsequences: false).map { Int($0) }
        guard parts.count == 3, let month = parts[1], let day = parts[2] else { return nil }
        self.init(year: parts[0], month: month, day: day)
    }
}

/// A regular expression, as `Regex` can't look behind it.
struct Pattern: Sendable {
    struct Match {
        let text: String, ranges: [Range<String.Index>?]
        var range: Range<String.Index> { ranges[0]! }
        subscript(group: Int) -> String? { ranges[group].map { String(text[$0]) } }
    }

    private let expression: NSRegularExpression
    init(_ pattern: String) { expression = try! NSRegularExpression(pattern: pattern) }

    func matches(in text: String) -> [Match] {
        expression.matches(in: text, range: NSRange(text.startIndex..., in: text)).map { match in
            Match(text: text, ranges: (0..<match.numberOfRanges).map { Range(match.range(at: $0), in: text) })
        }
    }
}
