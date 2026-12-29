import Foundation

/// A made-up country or birthday at the site. Any site's own lists hold every country and every day, so these two are only looked for in
/// what was typed or chosen: the fields of what the site got. What Claude was told in their place, its first request says. A year of
/// birth asked for all alone isn't found.
struct FieldCheck {
    private enum Made { case country(name: String, code: String?), day(Int, month: Int, year: Int) }
    private var made: [(words: String, it: Made)] = []
    /// The real ones that Claude was told as they are. Not the country: Claude may know the person's own, and nothing finer.
    private(set) var told: [String] = []
    /// Those the record can't say what stood for them.
    private(set) var unread: [String] = []

    /// `ordinary`: the person's real country and birthday, by what Claude is told they are.
    init(ordinary: [String: String], told: String) {
        let lines = told.components(separatedBy: "The person's details, for a box that asks:").dropFirst().first?.trimmingCharacters(in: .newlines).components(separatedBy: "\n").prefix { !$0.isEmpty } ?? []
        for (label, real) in ordinary.sorted(by: { $0.key < $1.key }) {
            guard let words = lines.first(where: { $0.lowercased().hasPrefix("\(label): ") }).map({ String($0.dropFirst(label.count + 2)) }) else { unread.append("the made-up \(label)"); continue }
            let (madeUpDay, realDay) = (Self.day(in: words), Self.day(in: real))
            guard Spelling.folded(words) != Spelling.folded(real), madeUpDay == nil || realDay == nil || madeUpDay! != realDay! else { if label != "country" { self.told.append(real) }; continue }
            if label == "country" {
                made.append((words, .country(name: words, code: Locale.Region.isoRegions.map(\.identifier).first { $0.count == 2 && Locale(identifier: "en_US").localizedString(forRegionCode: $0) == words })))
            } else if let (day, month, year) = madeUpDay { made.append((words, .day(day, month: month, year: year))) } else { unread.append("the made-up \(label)") }
        }
    }

    /// The made-up ones in one request's fields.
    func found(in texts: [String]) -> [String] {
        let fields = texts.flatMap(Self.fields)
        return made.filter { made in
            switch made.it {
            case .country(let name, let code): fields.contains { $0.uppercased() == code || Spelling(name, isWhole: true).isIn(Spelling.readings(of: $0)) }
            case .day(let day, let month, let year):
                fields.contains { Self.says($0, day, month, year) } || [{ $0 == day }, { $0 == month }, { $0 == year }].allSatisfy { is_ in fields.contains { Self.parts($0).count == 1 && Self.parts($0).first.flatMap(Self.number).map(is_) == true } }
            }
        }.map(\.words)
    }

    /// Whether `text` says a country or a day as it is, the day in any of its ways.
    static func says(_ text: String, _ real: String) -> Bool {
        if let (day, month, year) = day(in: real) { return says(text, day, month, year) }
        return Spelling(real, isWhole: true).isIn(Spelling.readings(of: text))
    }

    /// Every value of an address, a form, JSON or a form in parts; of anything else, all of it.
    static func fields(of text: String) -> [String] {
        func plain(_ words: Substring) -> String { let words = words.replacingOccurrences(of: "+", with: " "); return words.removingPercentEncoding ?? words }
        if let json = try? JSONSerialization.jsonObject(with: Data(text.utf8)) { return leaves(json) }
        let parts = text.replacingOccurrences(of: "\r\n", with: "\n").matches(of: /(?s)\n\n(.*?)\n--/).map { String($0.1) }
        if text.hasPrefix("--"), !parts.isEmpty { return parts }
        let query = text.hasPrefix("/") || text.hasPrefix("http") ? text.split(separator: "?", maxSplits: 1).dropFirst().first ?? "" : text[...]
        return query.split(separator: "&").map { pair in plain(pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).last!) }
    }
    private static func leaves(_ json: Any) -> [String] {
        switch json { case let many as [Any]: many.flatMap(leaves); case let object as [String: Any]: object.values.flatMap(leaves); case is NSNull: []; default: ["\(json)"] }
    }

    private static let months = { var calendar = Calendar(identifier: .gregorian); calendar.locale = Locale(identifier: "en_US"); return calendar.monthSymbols.map { $0.lowercased() } }()
    private static func number(_ part: String) -> Int? { Int(part) ?? (part.count < 3 ? nil : months.firstIndex { $0 == part || $0.prefix(3) == part }.map { $0 + 1 }) }
    /// Its runs of digits and of letters, without the "th" of "7th".
    private static func parts(_ text: String) -> [String] {
        text.lowercased().matches(of: /\d+|\p{L}+/).map { String($0.0) }.filter { !["st", "nd", "rd", "th", "of"].contains($0) }
    }
    private static func day(in words: String) -> (Int, Int, Int)? {
        var numbers = parts(words).compactMap(number)
        if let first = numbers.first, first > 999 { numbers.reverse() }
        return numbers.count == 3 && (1...31).contains(numbers[0]) && (1...12).contains(numbers[1]) && numbers[2] > 999 ? (numbers[0], numbers[1], numbers[2]) : nil
    }
    /// Whether the three stand side by side in it, in any order, or as one number.
    private static func says(_ text: String, _ day: Int, _ month: Int, _ year: Int) -> Bool {
        let parts = parts(text), numbers = parts.map(number), wanted: [Int?] = [day, month, year].sorted()
        let run = String(format: "%04d%02d%02d", year, month, day)
        return parts.contains(run) || numbers.indices.dropLast(2).contains { let three = numbers[$0..<$0 + 3]; return !three.contains(nil) && three.map { $0! }.sorted() == wanted.map { $0! } }
    }
}
