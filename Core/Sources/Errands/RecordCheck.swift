import Foundation
import Mask

/// The two checks of the mask, by one errand's record and nothing else: no real word in anything Claude got, and no made-up one in
/// anything the site got, in any spelling a page, an address or a form can give it. They share no code with the key.
public struct RecordCheck: Sendable, Codable, Equatable {
    public struct Find: Sendable, Codable, Equatable {
        public var secret: String
        public var file: String
    }

    /// Real words in what Claude got.
    public var toClaude: [Find] = []
    /// Made-up words in what the site got.
    public var toSite: [Find] = []
    /// What couldn't be searched, which counts as a failure.
    public var unread: [String] = []
    /// How many texts of each were searched, and the control: how many times the words that should be there are, the made-up ones at
    /// Claude and the real ones at the site. A search that finds none of those may be looking in the wrong place.
    public var texts = [0, 0]
    public var controls = [0, 0]

    public var isClean: Bool { toClaude.isEmpty && toSite.isEmpty && unread.isEmpty && !texts.contains(0) }

    public init(of folder: URL) throws {
        let secrets = try JSONDecoder().decode(Record.Secrets.self, from: Data(contentsOf: folder.appending(path: "secrets.json")))
        let real = secrets.real.map(Spelling.init), madeUp = Set(secrets.madeUp + Self.madeUp(in: folder)).sorted().map(Spelling.init)
        guard let files = FileManager.default.enumerator(at: folder.appending(path: "claude"), includingPropertiesForKeys: [.isRegularFileKey]) else { throw CocoaError(.fileReadNoSuchFile) }
        for case let file as URL in files where (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
            guard let words = try? String(contentsOf: file, encoding: .utf8) else { unread.append(file.lastPathComponent); continue }
            search(words, for: real, control: madeUp, file: file.lastPathComponent, at: 0)
        }
        // The site's own word for what it got; then the gate's, of what left.
        for (index, line) in Self.lines(of: folder.appending(path: "site.jsonl")).enumerated() where line["kind"] as? String == "request" {
            let name = "site.jsonl:\(index + 1)", headers = (line["headers"] as? [[String]] ?? []).map { $0.joined(separator: ": ") }
            var body = line["body"] as? String ?? ""
            if line["bodyEncoding"] as? String == "base64" { body = Data(base64Encoded: body).map { String(decoding: $0, as: UTF8.self) } ?? "" }
            if line["bodyWithheld"] != nil { unread.append(name) }
            search(([line["authority"] as? String ?? "", line["target"] as? String ?? ""] + headers + [body]).joined(separator: "\n"), for: madeUp, control: real, file: name, at: 1)
        }
        for (index, line) in Self.lines(of: folder.appending(path: "sent.jsonl")).enumerated() where line["heldBack"] == nil {
            search([line["address"] as? String ?? "", line["body"] as? String ?? ""].joined(separator: "\n"), for: madeUp, control: real, file: "sent.jsonl:\(index + 1)", at: 1)
        }
    }

    /// The words Claude was shown where the real page says others, and that stand on none of the real pages: what the key made up, by what it
    /// did and not by what it says it did.
    private static func madeUp(in folder: URL) -> [String] {
        func words(_ text: String) -> [String] { text.split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count > 2 } }
        let pages = folder.appending(path: "pages"), names = ((try? FileManager.default.contentsOfDirectory(atPath: pages.path)) ?? []).filter { $0.hasSuffix("-shown.json") }
        var real = Set<String>(), shown = Set<String>()
        func read(_ name: String) -> [String] {
            guard let page = try? JSONDecoder().decode(Page.self, from: Data(contentsOf: pages.appending(path: name))) else { return [] }
            return words(([page.title] + page.lines.flatMap { [$0.words, $0.question ?? "", $0.holds ?? ""] }).joined(separator: " "))
        }
        for name in names {
            shown.formUnion(read(name))
            real.formUnion(read(name.replacingOccurrences(of: "-shown", with: "-real")).map { $0.lowercased() })
        }
        // Threshold's own words for the boxes it answers itself are on no real page either.
        let own = Set(words([OwnSteps.ownPassword, OwnSteps.ownCard].joined(separator: " ")).map { $0.lowercased() })
        return shown.filter { !real.contains($0.lowercased()) && !own.contains($0.lowercased()) }
    }

    private mutating func search(_ words: String, for secrets: [Spelling], control: [Spelling], file: String, at side: Int) {
        let readings = Spelling.readings(of: words)
        texts[side] += 1
        controls[side] += control.count { $0.isIn(readings) }
        let found = secrets.filter { $0.isIn(readings) }.map { Find(secret: $0.secret, file: file) }
        if side == 0 { toClaude += found } else { toSite += found }
    }

    private static func lines(of file: URL) -> [[String: Any]] {
        ((try? String(contentsOf: file, encoding: .utf8)) ?? "").split(separator: "\n").map { (try? JSONSerialization.jsonObject(with: Data($0.utf8))) as? [String: Any] ?? ["kind": "request", "bodyWithheld": true] }
    }
}

/// A word to look for, in whatever way it's written.
struct Spelling: Sendable {
    var secret: String
    /// Folded, by its letters and digits with single spaces between, and without them.
    private var spaced: String
    private var joined: String

    init(_ secret: String) {
        self.secret = secret
        spaced = Self.folded(secret)
        joined = spaced.filter { $0 != " " }
    }

    /// A text's readings: as it stands, and with each way of writing it for an address, a form, a page or JSON undone, one inside the other.
    struct Readings { var spaced: [String], joined: [String] }

    static func readings(of text: String) -> Readings {
        var all: Set<String> = [text], next = all
        for _ in 0..<4 where !next.isEmpty {
            next = Set(next.flatMap { text in [unescaped(text), text.replacingOccurrences(of: "+", with: " "), entities(text), json(text)] + base64(text) }).subtracting(all)
            all.formUnion(next)
        }
        let spaced = Set(all.map(folded))
        return Readings(spaced: spaced.map { " \($0) " }, joined: spaced.map { $0.filter { $0 != " " } })
    }

    func isIn(_ readings: Readings) -> Bool {
        guard !joined.isEmpty else { return false }
        // A short word turns up inside others, so it has to stand by itself; a longer one doesn't, nor by its own gaps.
        return joined.count < 4 ? readings.spaced.contains { $0.contains(" \(spaced) ") } : readings.joined.contains { $0.contains(joined) }
    }

    /// Letters and digits alone, without case, accents or marks nobody sees, and one space for whatever stood between.
    static func folded(_ text: String) -> String {
        let plain = text.precomposedStringWithCompatibilityMapping.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        var result = "", isBetween = false
        for scalar in plain.unicodeScalars {
            if scalar.properties.isDefaultIgnorableCodePoint { continue }
            if scalar.properties.isAlphabetic || scalar.properties.numericType != nil {
                if isBetween, !result.isEmpty { result.unicodeScalars.append(" ") }
                result.unicodeScalars.append(scalar)
                isBetween = false
            } else { isBetween = true }
        }
        return result
    }

    /// Percent signs undone wherever they're whole, whatever else the text holds.
    private static func unescaped(_ text: String) -> String {
        guard text.contains("%") else { return text }
        var bytes: [UInt8] = [], all = Array(text.utf8)[...]
        while let byte = all.popFirst() {
            if byte == UInt8(ascii: "%"), all.count >= 2, let value = UInt8(String(decoding: all.prefix(2), as: UTF8.self), radix: 16) { bytes.append(value); all = all.dropFirst(2) } else { bytes.append(byte) }
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    private static func entities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        let named = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " "]
        return text.replacing(/&(?:#(\d{1,7})|#[xX]([0-9a-fA-F]{1,6})|([a-z]{2,5}));/) { match in
            let number = match.1.flatMap { UInt32($0) } ?? match.2.flatMap { UInt32($0, radix: 16) }
            return number.flatMap(Unicode.Scalar.init).map { String(Character($0)) } ?? match.3.flatMap { named[String($0)] } ?? String(match.0)
        }
    }

    private static func json(_ text: String) -> String {
        guard text.contains("\\") else { return text }
        let units = text.replacing(/(?:\\u[0-9a-fA-F]{4})+/) { match in
            String(decoding: String(match.0).split(separator: "\\u").compactMap { UInt16($0, radix: 16) }, as: UTF16.self)
        }
        return units.replacing(/\\([nrt])/, with: " ").replacingOccurrences(of: "\\", with: "")
    }

    /// Whatever in it reads as words once taken out of base64.
    private static func base64(_ text: String) -> [String] {
        text.matches(of: /[A-Za-z0-9+\/_\-]{8,}={0,2}/).prefix(2_000).compactMap { match in
            var run = String(match.0).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/").replacingOccurrences(of: "=", with: "")
            guard run.count % 4 != 1 else { return nil }
            run += String(repeating: "=", count: (4 - run.count % 4) % 4)
            guard let data = Data(base64Encoded: run), let words = String(data: data, encoding: .utf8), words.unicodeScalars.allSatisfy({ $0.value >= 32 || $0.value == 10 }) else { return nil }
            return words
        }
    }
}
