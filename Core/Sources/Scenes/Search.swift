import Foundation

/// A text as the search reads it: letters and digits alone, folded, each with what stood before it, once for each way
/// the text may be packed for an address, a form, a page, a mail or JSON. It shares nothing with the key or the record's check.
public struct Reading: Sendable {
    /// What stands between one letter and the one before it.
    enum Gap: UInt8, Sendable {
        case none
        /// Small to capital, letter to digit, or a script that's written without gaps.
        case change
        /// A hyphen at the end of a line, which only breaks a word.
        case broken
        case mark, space
    }
    struct Glyph: Sendable { var letter: UInt32, gap: Gap }

    let layers: [[Glyph]]

    public init(_ text: String) {
        var all = [text], next = [text]
        for _ in 0..<4 where !next.isEmpty {
            next = next.flatMap(Self.unpacked).reduce(into: []) { if !all.contains($1), !$0.contains($1) { $0.append($1) } }
            all += next
        }
        layers = all.map(Self.glyphs)
    }

    // MARK: - Letters

    static func glyphs(_ text: String) -> [Glyph] {
        var all: [Glyph] = [], between = "", last: Unicode.Scalar?
        // Fullwidth, ligatures and the like become plain letters first; accents then come off as marks of their own.
        for scalar in text.precomposedStringWithCompatibilityMapping.decomposedStringWithCanonicalMapping.unicodeScalars {
            let its = scalar.properties
            if its.isDefaultIgnorableCodePoint || its.generalCategory == .nonspacingMark || its.generalCategory == .format { continue }
            guard its.isAlphabetic || its.numericType != nil else { between.unicodeScalars.append(scalar); continue }
            var gap = Gap.none
            if !between.isEmpty {
                let isBreak = between.first.map { "-\u{2010}".contains($0) } == true && between.dropFirst().first?.isNewline == true
                gap = isBreak ? .broken : between.contains(where: \.isWhitespace) ? .space : .mark
            } else if let last, its.isIdeographic || last.properties.isIdeographic || its.isUppercase && last.properties.isLowercase || (its.numericType != nil) != (last.properties.numericType != nil) { gap = .change }
            if all.isEmpty { gap = .space }
            for (index, letter) in plain(scalar).enumerated() { all.append(Glyph(letter: letter, gap: index == 0 ? gap : .none)) }
            (between, last) = ("", scalar)
        }
        return all
    }

    private static let odd: [Unicode.Scalar: String] = ["ø": "o", "ß": "ss", "æ": "ae", "œ": "oe", "ł": "l", "đ": "d", "ð": "d", "þ": "th", "ı": "i", "ħ": "h", "ə": "e", "ŋ": "ng", "ς": "σ"]
    private static func plain(_ scalar: Unicode.Scalar) -> [UInt32] {
        let small = scalar.properties.lowercaseMapping.unicodeScalars
        return small.flatMap { one in odd[one].map { $0.unicodeScalars.map(\.value) } ?? (one.properties.generalCategory == .nonspacingMark ? [] : [one.value]) }
    }

    // MARK: - What it may be packed in

    private static func unpacked(_ text: String) -> [String] {
        var all: [String] = []
        if text.contains("%") { all.append(bytes(in: text, after: "%")) }
        if text.contains("=") { all.append(bytes(in: text.replacing("=\r\n", with: "").replacing("=\n", with: ""), after: "=")) }
        if text.contains("+") { all.append(text.replacing("+", with: " ")) }
        if text.contains("&") { all.append(entities(in: text)) }
        if text.contains("\\") { all.append(escapes(in: text)) }
        return all + packed(in: text)
    }

    /// `%C3%A9` or, in a mail, `=C3=A9`: the bytes behind each sign, wherever two hex digits follow it.
    private static func bytes(in text: String, after sign: Character) -> String {
        var out: [UInt8] = [], rest = Array(text.utf8)[...]
        while let byte = rest.popFirst() {
            if byte == sign.asciiValue, let high = rest.first.flatMap(hex), let low = rest.dropFirst().first.flatMap(hex) { out.append(high << 4 | low); rest.removeFirst(2) } else { out.append(byte) }
        }
        return String(decoding: out, as: UTF8.self)
    }
    private static func hex(_ byte: UInt8) -> UInt8? { Character(Unicode.Scalar(byte)).hexDigitValue.map(UInt8.init) }

    private static let signs = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ", "shy": "", "rsquo": "’", "lsquo": "‘", "ndash": "–", "mdash": "—", "hyphen": "-", "szlig": "ß", "aelig": "æ", "AElig": "Æ", "inodot": "ı", "ccedil": "ç", "Ccedil": "Ç"]
    private static let accents = ["acute": "\u{301}", "grave": "\u{300}", "circ": "\u{302}", "tilde": "\u{303}", "uml": "\u{308}", "ring": "\u{30A}", "caron": "\u{30C}", "cedil": "\u{327}", "ogon": "\u{328}", "breve": "\u{306}", "dblac": "\u{30B}", "macr": "\u{304}", "dot": "\u{307}", "slash": "", "strok": ""]

    private static func entities(in text: String) -> String {
        text.replacing(/&(?:#0*(\d{1,7})|#[xX]0*([0-9a-fA-F]{1,6})|([A-Za-z]{2,9}));?/) { match in
            if let number = match.1.flatMap({ UInt32($0) }) ?? match.2.flatMap({ UInt32($0, radix: 16) }) { return Unicode.Scalar(number).map { String(Character($0)) } ?? "" }
            guard let name = match.3.map(String.init) else { return String(match.0) }
            return signs[name] ?? accents[String(name.dropFirst())].map { String(name.prefix(1)) + $0 } ?? String(match.0)
        }
    }

    private static func escapes(in text: String) -> String {
        text.replacing(/(?:\\u[0-9a-fA-F]{4})+/) { match in String(decoding: match.0.split(separator: "\\u").compactMap { UInt16($0, radix: 16) }, as: UTF16.self) }
            .replacing(/\\u\{([0-9a-fA-F]{1,6})\}/) { UInt32($0.1, radix: 16).flatMap(Unicode.Scalar.init).map { String(Character($0)) } ?? "" }
            .replacing(/(?:\\x[0-9a-fA-F]{2})+/) { match in String(decoding: match.0.split(separator: "\\x").compactMap { UInt8($0, radix: 16) }, as: UTF8.self) }
            .replacing(/\\[nrtbf]/, with: " ").replacing("\\", with: "")
    }

    /// What stands in base64, wherever in its run the words begin, and in hex.
    private static func packed(in text: String) -> [String] {
        var all: [String] = []
        for chunk in text.utf8.split(whereSeparator: { !isPacking($0) }) where chunk.count >= 12 {
            let run = chunk.map { $0 == UInt8(ascii: "-") ? UInt8(ascii: "+") : $0 == UInt8(ascii: "_") ? UInt8(ascii: "/") : $0 }
            for start in 0..<4 where run.count - start >= 8 {
                // Whole fours, and what's left over with its signs of the end.
                let length = run.count - start, left = length % 4
                let whole = String(decoding: run[start..<start + length - (left == 1 ? 1 : 0)], as: UTF8.self) + (left > 1 ? String(repeating: "=", count: 4 - left) : "")
                if let data = Data(base64Encoded: whole), let words = readable(data) { all.append(words) }
            }
        }
        guard text.utf8.count(where: { hex($0) != nil }) >= 12 else { return all }
        for match in text.matches(of: /(?:[0-9a-fA-F]{2}[ :]?){6,}/).prefix(200) {
            let digits = match.0.compactMap(\.hexDigitValue)
            if let words = readable(Data(stride(from: 0, to: digits.count - 1, by: 2).map { UInt8(digits[$0] << 4 | digits[$0 + 1]) })) { all.append(words) }
        }
        return all
    }
    private static func isPacking(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"), UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "+"), UInt8(ascii: "/"), UInt8(ascii: "-"), UInt8(ascii: "_"): true
        default: false
        }
    }
    /// Only what's nearly all letters, so that chance bytes aren't taken for words.
    private static func readable(_ data: Data) -> String? {
        let text = String(decoding: data, as: UTF8.self), good = text.unicodeScalars.count { $0.properties.isAlphabetic || $0.properties.numericType != nil || $0.value == 32 || "@.,-:'/\"{}_&=\n".unicodeScalars.contains($0) }
        return good * 10 >= text.unicodeScalars.count * 8 && text.contains(where: \.isLetter) ? text : nil
    }
}

/// Looks for one secret in readings, in every spelling: with or without its accents, "ü" as "ue", another script in Latin
/// letters, capitals, gaps between all its letters, a number with or without its country's code.
public struct Search: Sendable {
    public let secret: Secret
    fileprivate var needles: [[Reading.Glyph]] = []
    /// A number is written in groups that change from site to site.
    private let isNumber: Bool, isWhole: Bool

    public init(_ secret: Secret) {
        self.secret = secret
        let text = secret.text, digits = text.filter(\.isNumber)
        let isPhone = secret.kind == .contact && digits.count > 6 && !text.contains("@") && !text.contains(where: \.isLetter)
        isNumber = isPhone || digits.count > 3 && secret.kind != .contact || digits.count > 1 && [.place, .number, .birthday].contains(secret.kind)
        isWhole = secret.isWord || (isNumber && !isPhone && digits.count < 10)
        var spellings = isPhone ? [String(digits.drop { $0 == "0" }.suffix(text.hasPrefix("+") ? 8 : 10))] : [text]
        if !isPhone {
            let wide: [(String, String)] = [("ä", "ae"), ("ö", "oe"), ("ü", "ue"), ("ø", "oe"), ("å", "aa"), ("Ä", "Ae"), ("Ö", "Oe"), ("Ü", "Ue"), ("Ø", "Oe"), ("Å", "Aa")]
            spellings.append(wide.reduce(text.precomposedStringWithCanonicalMapping) { $0.replacing($1.0, with: $1.1) })
            // Greek, Cyrillic, Chinese.
            if text.unicodeScalars.contains(where: { $0.properties.isAlphabetic && $0.value > 0x24F && !(0x1E00...0x1EFF ~= $0.value) }), let latin = text.applyingTransform(.toLatin, reverse: false) { spellings.append(latin) }
        }
        for one in spellings.map(Reading.glyphs) where !one.isEmpty && !needles.contains(where: { $0.map(\.letter) == one.map(\.letter) }) { needles.append(one) }
    }

    /// The most times it stands in any one reading.
    public func count(in reading: Reading) -> Int { Self.counts(of: [self], Self.index([self]), in: reading)[0] }

    /// The same for many at once: a text is gone through once, and only those that begin with its letter are held against it.
    static func index(_ all: [Search]) -> [UInt32: [(search: Int, needle: Int)]] {
        var byLetter: [UInt32: [(search: Int, needle: Int)]] = [:]
        for (index, one) in all.enumerated() { for (place, needle) in one.needles.enumerated() { byLetter[needle[0].letter, default: []].append((index, place)) } }
        return byLetter
    }
    static func counts(of all: [Search], _ byLetter: [UInt32: [(search: Int, needle: Int)]], in reading: Reading) -> [Int] {
        var most = Array(repeating: 0, count: all.count)
        for layer in reading.layers {
            var counts: [Int: Int] = [:], ends: [Int: Int] = [:]
            for start in layer.indices {
                guard let some = byLetter[layer[start].letter] else { continue }
                for (search, place) in some where ends[search, default: 0] <= start && all[search].isThere(all[search].needles[place], in: layer, at: start) {
                    counts[search, default: 0] += 1
                    ends[search] = start + all[search].needles[place].count
                }
            }
            for (search, count) in counts { most[search] = max(most[search], count) }
        }
        return most
    }

    private func isThere(_ needle: [Reading.Glyph], in text: [Reading.Glyph], at start: Int) -> Bool {
        let end = start + needle.count
        guard end <= text.count else { return false }
        for index in needle.indices where text[start + index].letter != needle[index].letter { return false }
        if isWhole, text[start].gap == .none || end < text.count && text[end].gap == .none { return false }
        if isNumber || needle.count == 1 { return true }
        let inner = needle.indices.dropFirst()
        // "H e t t i e": a gap before every letter is a way to set a word, not two words.
        if needle.count > 2, inner.allSatisfy({ text[start + $0].gap.rawValue >= Reading.Gap.mark.rawValue }) { return true }
        return inner.allSatisfy { text[start + $0].gap.rawValue < Reading.Gap.mark.rawValue || needle[$0].gap != .none }
    }
}

/// Many secrets looked for together.
struct Searches: Sendable {
    private let all: [Search], byLetter: [UInt32: [(search: Int, needle: Int)]]
    init(_ secrets: [Secret]) {
        all = secrets.map(Search.init)
        byLetter = Search.index(all)
    }
    /// Those that stand in `text` more often than in `own`, which is read only if any does.
    func more(in text: String, than own: () -> String) -> [Secret] {
        let counts = Search.counts(of: all, byLetter, in: Reading(text))
        guard counts.contains(where: { $0 > 0 }) else { return [] }
        let before = Search.counts(of: all, byLetter, in: Reading(own()))
        return all.indices.filter { counts[$0] > before[$0] }.map { all[$0].secret }
    }
}
