import Foundation

/// Something on its way to the site, a URL, a form's body or JSON, read in every way it may be written.
struct Sent {
    private var texts: Set<String> = []

    init(_ sent: String) {
        var open = [sent], seen: Set<String> = []
        // Four times over is more than any page does: a link in a link in a script.
        for _ in 0..<4 {
            let next = open.flatMap { text in seen.insert(text).inserted ? [Self.percent(text), Self.escapes(text), Self.entities(text)] + Self.packed(text) : [] }
            open = next.filter { !seen.contains($0) }
        }
        texts = seen.union(open)
    }

    /// Which of `names` were left over in it, "[email]", which "user[email]=" isn't: there it's how a site calls a box.
    func held(of names: [String]) -> [String] {
        let left = texts.flatMap { Self.bracket.matches(in: $0) }.map { $0[1]!.folded.replacing("+", with: " ") }
        guard !left.isEmpty else { return [] }
        return names.filter { name in left.contains { $0 == name || $0.hasPrefix(name + " as ") } }
    }
    private static let bracket = Pattern(#"(?<![\p{L}\p{N}_\]])\[([^\[\]\n]{2,120})\]"#)

    /// "%48" read as what it stands for, and "%zz" left alone.
    private static func percent(_ text: String) -> String {
        guard text.contains("%") else { return text }
        var bytes: [UInt8] = [], rest = Array(text.utf8)[...]
        while let byte = rest.popFirst() {
            if byte == UInt8(ascii: "%"), rest.count >= 2, let value = UInt8(String(decoding: rest.prefix(2), as: UTF8.self), radix: 16) { bytes.append(value); rest = rest.dropFirst(2) } else { bytes.append(byte) }
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    /// JSON's and a script's "\u0048" and "\x48".
    private static func escapes(_ text: String) -> String {
        guard text.contains("\\") else { return text }
        return text.replacing(#/\\(?:u([0-9a-fA-F]{4})|x([0-9a-fA-F]{2}))/#) { match in
            UInt32(match.1 ?? match.2 ?? "", radix: 16).flatMap(UnicodeScalar.init).map { String(Character($0)) } ?? ""
        }.replacing(#/\\[nrt"\\\/]/#, with: " ")
    }

    /// HTML's "&#72;" and "&#x48;".
    private static func entities(_ text: String) -> String {
        guard text.contains("&#") else { return text }
        return text.replacing(#/&#(?:[xX]([0-9a-fA-F]{1,6})|([0-9]{1,7}));?/#) { match in
            (match.1.flatMap { UInt32($0, radix: 16) } ?? match.2.flatMap { UInt32($0) }).flatMap(UnicodeScalar.init).map { String(Character($0)) } ?? ""
        }
    }

    /// What's packed as base64, where it unpacks to text.
    private static func packed(_ text: String) -> [String] {
        text.matches(of: #/[A-Za-z0-9+\/_\-]{8,}={0,2}/#).compactMap { match in
            var token = match.0.replacing("-", with: "+").replacing("_", with: "/").replacing("=", with: "")
            token += String(repeating: "=", count: (4 - token.count % 4) % 4)
            return Data(base64Encoded: String(token)).flatMap { String(data: $0, encoding: .utf8) }
        }
    }
}
