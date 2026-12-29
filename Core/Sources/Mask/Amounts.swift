import Foundation

/// An amount or a size in a text, "£40", "104 cm", "under 16", "size 42". A small model can hold 95 kg against 100 and can't do sums, so
/// home does those: "15 stone (95 kg)".
struct Amount: Equatable {
    enum Kind: Equatable { case money(String, per: String), length, weight, age, size }
    let kind: Kind, range: ClosedRange<Double>
    /// As the text has it, and the same in kilos, centimetres, a year's money or years of age where it's in something else.
    let said: String, plain: String?
    var isExact: Bool { range.lowerBound == range.upperBound }

    /// Whether this one is what `other` says, 112 kg "more than 100 kg"; nil where they can't be held against each other.
    func isIn(_ other: Amount) -> Bool? {
        guard kind.isLike(other.kind), !isExact || !other.isExact || kind == .size else { return nil }
        let isIn = other.range.contains(range.lowerBound) && other.range.contains(range.upperBound)
        return isIn || !range.overlaps(other.range) ? isIn : nil
    }

    private static let below = "under|below|less than|fewer than|younger than|shorter than|smaller than|lighter than|cheaper than", above = "over|above|more than|older than|taller than|larger than|bigger than|heavier than"
    private static let most = "up to|at most|no more than|maximum(?: of)?|max(?: of)?|within", least = "at least|minimum(?: of)?|min(?: of)?|from"
    private static let units: [String: (Kind, Double)] = [
        "mm": (.length, 0.1), "cm": (.length, 1), "centimetre": (.length, 1), "centimeter": (.length, 1), "m": (.length, 100), "metre": (.length, 100), "meter": (.length, 100),
        "ft": (.length, 30.48), "foot": (.length, 30.48), "feet": (.length, 30.48), "in": (.length, 2.54), "inch": (.length, 2.54), "inche": (.length, 2.54),
        "kg": (.weight, 1), "kilo": (.weight, 1), "lb": (.weight, 0.4536), "stone": (.weight, 6.35),
    ]
    private static let number = #"\d{1,3}(?:,\d{3})+(?:\.\d+)?|\d+(?:\.\d+)?"#
    private static let any = Pattern(#"(?i)(?<![\p{L}\d.,:/])([£$€])?\s?("# + number + #")(k\b)?(?:[\s\-]?(mm|cm|centimet(?:re|er)s?|met(?:re|er)s?|m|ft|foot|feet|inches|inch|in(?=\s+tall)|kg|kilos?|lbs?|stone)(?!\p{L})(?:\s?(\d{1,2})(?![\d:]|[.,]\d))?)?(?![\d:]|/\d|[.,]\d)"#)
    private static let per = Pattern(#"(?i)^\s*(?:/|(?:a|an|per|each|every)\s+)(year|month|week|night|day|hour)"#), born = Pattern(#"(?i)\bborn in ((?:19|20)\d{2})(?!\d)"#)
    private static let lead = Pattern(#"(?i)(?<!\p{L})("# + [below, above, most, least].map { "(\($0))" }.joined(separator: "|") + #")\s*$"#), isNot = Pattern(#"(?i)(?:\bnot?|\bcannot|\bnever|n['’]t)\b[^.;:]{0,30}$"#)
    private static let after = Pattern(#"(?i)^(?:\s*\+|\s*(?:or|and)\s+(?:(over|above|more|older|taller|up|upwards)|(under|below|less|younger|shorter))(?!\p{L}))"#), joint = Pattern(#"(?i)^\s*(?:to|and|-|–|—)\s*$"#), span = Pattern(#"^\s*(?:to|-|–|—)\s*\d{2,3}(?!\d)"#)
    private static let size = Pattern(#"(?i)\bsizes?(?: is| of|:)?\s*$"#), isAge = Pattern(#"(?i)(?:['’]m|\bam|\bis|['’]s|\bbe|\bturn(?:ed|s|ing)?|\baged?|\bages)\s*$"#)
    private static let years = Pattern(#"(?i)^(?:\s*(?:years?\b|yrs?\b|-year)|\s*(?:$|[.,;:)!?])|\s+(?:or|and|to|in|this|next|last|on|but|now)\b)"#), old = Pattern(#"(?i)^\s*(?:years?[ \-]old|-year-old|yrs? old|years of age)"#)

    static func found(in text: String, today: Date) -> [Amount] { places(in: text, today: today).map(\.amount) }

    /// `text` with what's in other units in plain ones too: "I make $2,600 a month ($31,200 a year)".
    static func spelled(_ text: String, today: Date) -> String {
        var text = text
        for one in places(in: text, today: today).sorted(by: { $0.range.upperBound > $1.range.upperBound }) { if let plain = one.amount.plain { text.insert(contentsOf: " (\(plain))", at: one.range.upperBound) } }
        return text
    }

    private static func places(in text: String, today: Date) -> [(range: Range<String.Index>, amount: Amount)] {
        var all: [(range: Range<String.Index>, amount: Amount)] = [], end = text.startIndex
        for match in any.matches(in: text) {
            var value = Double(match[2]!.replacing(",", with: ""))! * (match[3] == nil ? 1 : 1000)
            let before = String(text[end..<match.range.lowerBound]); var rest = String(text[match.range.upperBound...])
            let lead = lead.matches(in: before).first, isSpan = !joint.matches(in: before).isEmpty && !all.isEmpty, kind: Kind
            var plain: String?, whole = match.range
            var said = String(text[match.range]).trimmingCharacters(in: .whitespaces)
            if let currency = match[1] {
                let its = per.matches(in: rest).first, often = its?[1]?.lowercased() ?? ""
                kind = .money(currency, per: often); value *= often == "month" ? 12 : often == "week" ? 52 : 1
                if ["month", "week"].contains(often) { plain = currency + Int(value).formatted(.number.locale(Locale(identifier: "en_US"))) + " a year" }
                if let its { said += rest[its.range]; whole = whole.lowerBound..<text.index(whole.upperBound, offsetBy: rest[its.range].count); rest = String(rest[its.range.upperBound...]) }
            }
            else if let word = match[4]?.lowercased(), let (its, factor) = units[word] ?? units[String(word.dropLast())] {
                (kind, value) = (its, value * factor)
                if let small = match[5].flatMap(Double.init) { value += small * (its == .length ? word.hasPrefix("f") ? 2.54 : 1 : 0.4536) }
                if factor != 1 { plain = "\(Int(value.rounded())) \(its == .length ? "cm" : "kg")" }
            }
            else if !size.matches(in: before).isEmpty { kind = .size; said = "size " + said }
            else if value < 120, !old.matches(in: rest).isEmpty || !years.matches(in: rest).isEmpty && (lead != nil || isSpan || !isAge.matches(in: before).isEmpty || !after.matches(in: rest).isEmpty || !span.matches(in: rest).isEmpty) { kind = .age }
            else { continue }
            defer { end = match.range.upperBound }
            // "16 to 60", "between £10 and £20".
            if isSpan, let first = all.last, first.amount.isExact || first.amount.said.lowercased().hasPrefix("from"), first.amount.range.lowerBound <= value, first.amount.kind.isLike(kind) || first.amount.kind == .age {
                let both = first.range.lowerBound..<whole.upperBound
                all[all.count - 1] = (both, Amount(kind: kind, range: first.amount.range.lowerBound...value, said: String(text[both]), plain: nil)); continue
            }
            var range = value...value
            if let lead {
                let isLess = lead[2] != nil || lead[4] != nil, isMore = !isLess, isNo = isMore && lead[3] != nil && !isNot.matches(in: String(before[..<lead.range.lowerBound])).isEmpty
                // "Under 16" isn't 16, and "I can't spend more than £40" is up to it.
                range = isLess || isNo ? 0...(lead[2] == nil ? value : value.nextDown) : (lead[3] == nil ? value : value.nextUp)...Double.greatestFiniteMagnitude
                said = (isNo ? "no " : "") + lead[1]! + " " + said
            } else if let its = after.matches(in: rest).first {
                range = its[2] == nil ? value...Double.greatestFiniteMagnitude : 0...value
                said += String(rest[its.range])
            }
            all.append((whole, Amount(kind: kind, range: range, said: said, plain: plain)))
        }
        let year = Calendar(identifier: .gregorian).component(.year, from: today)
        return all + born.matches(in: text).compactMap { match in
            guard let age = Int(match[1]!).map({ year - $0 }), age > 0 else { return nil }
            return (match.range, Amount(kind: .age, range: Double(age - 1)...Double(age), said: "\(age)", plain: "\(age - 1) or \(age) years old"))
        }
    }
}
extension Amount.Kind {
    /// A month's and a week's are held against a year's as a year's, and "£41,000" may well be one.
    func isLike(_ other: Self) -> Bool {
        guard case let (.money(mine, per), .money(its, others)) = (self, other) else { return self == other }
        let long: Set = ["year", "month", "week"]
        return mine == its && (per == others || long.contains(per) && long.contains(others) || Set([per, others]) == ["", "year"])
    }
}
