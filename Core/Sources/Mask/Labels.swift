import Foundation

/// What stands for all that's hidden: "[name 1]", "[private 2]", "[postcode]". Each stands for one text and
/// each text has one, so whatever Claude reads can be turned back word for word.
///
/// Within the key a sign nobody writes stands in the text, and only what Claude is really shown gets its number, in the order it's
/// shown: so a number says nothing of what the key knows, or in which order it knows it.
struct Labels: Sendable {
    private struct Thing {
        let kind: String
        /// Which of its kind it is, once Claude has been shown it. The person's own details have a name and no number.
        var number: Int?
        let isOwn: Bool
        /// Every way it has been written, and what each but one is called.
        var ways: [(text: String, form: String?)] = []
        /// That one, which the label by itself stands for: the first that was shown of those no form is known for. "Swing Mooring 12" is as
        /// good a name as "Swing Mooring", and a label that said it's another way of writing it would say which has a number.
        var plain: Int?
        var name: String? { isOwn ? kind : number.map { "\(kind) \($0)" } }
    }
    private var things: [Thing] = []
    /// By a sign's number: which thing it stands for, and which way it's written there.
    private var signs: [(thing: Int, way: Int)] = []
    private var byText: [String: Int] = [:], byName: [String: Int] = [:], counts: [String: Int] = [:]

    private static let first: UInt32 = 0xF0000
    /// Two capital letters are a thing of their own: "AL" isn't Al, and it may be a state or somebody's.
    private static func key(_ text: String, _ kind: String, _ pick: Int? = nil, _ line: String? = nil) -> String {
        let words = Table.key(text)
        return (pick.map { "pick \($0) " } ?? "") + (line.map { "in \($0) " } ?? "") + (kind.hasPrefix("initial") ? "initial " : "") + (words.isEmpty || text.count == 2 && text.allSatisfy(\.isUppercase) ? text : words.joined(separator: " "))
    }
    private static func sign(_ index: Int) -> String { String(Character(UnicodeScalar(first + UInt32(index))!)) }
    private static func index(_ scalar: UnicodeScalar) -> Int? { scalar.value >= first ? Int(scalar.value - first) : nil }

    static func isSign(_ text: String) -> Bool { text.unicodeScalars.first.flatMap(index) != nil }

    /// Whether `sign` stands for a name, or for something private of no other kind.
    func isName(_ sign: String) -> Bool { ["name", "given name", "family name", "full name"].contains(kind(of: sign)) }
    /// A name, a letter of one, or what somebody calls themselves.
    func isSomebodys(_ sign: String) -> Bool { isName(sign) || ["initial", "other handle"].contains(kind(of: sign)) }
    func isPlace(_ sign: String) -> Bool { kind(of: sign) == "place" }
    func isPrivate(_ sign: String) -> Bool { kind(of: sign) == "private" }
    func isText(_ sign: String) -> Bool { kind(of: sign) == "text" }
    func isPerson(_ sign: String) -> Bool { kind(of: sign) == "person" }
    private func kind(of sign: String) -> String? { sign.unicodeScalars.first.flatMap(Self.index).map { things[signs[$0].thing].kind } }

    /// One of the person's own details, which is called what it is.
    mutating func call(_ text: String, _ name: String) {
        guard byName[name] == nil else { return }
        things.append(Thing(kind: name, isOwn: true))
        byName[name] = things.count - 1
        add(text, to: things.count - 1, as: nil)
    }

    private mutating func add(_ text: String, to thing: Int, as form: String?, after pick: Int? = nil, in line: String? = nil) {
        things[thing].ways.append((text, form))
        signs.append((thing, things[thing].ways.count - 1))
        let key = Self.key(text, things[thing].kind, pick, line)
        if byText[key] == nil { byText[key] = signs.count - 1 }
    }

    /// The sign for `text`. `other`: the same thing written another way, or the name of one of the person's own. `form`: what this
    /// way of writing is called, where that says more than its number. `pick`: after which of home's picks, since the one it had
    /// before would say which thing was picked. `line`: it's the same only in the same line.
    mutating func sign(_ kind: String, _ text: String, sameAs other: String? = nil, as form: String? = nil, after pick: Int? = nil, in line: String? = nil) -> String {
        if let known = byText[Self.key(text, kind, pick, line)] { return Self.sign(known) }
        if let thing = other.flatMap({ byName[$0] ?? byText[Self.key($0, kind, pick)].map { signs[$0].thing } }) { add(text, to: thing, as: form, after: pick) } else {
            things.append(Thing(kind: kind, isOwn: false))
            add(text, to: things.count - 1, as: nil, after: pick, in: line)
        }
        return Self.sign(signs.count - 1)
    }

    /// `sign` stands for `text`, the way the person wrote it: "Mum", though a list of the family has "mum".
    mutating func write(_ text: String, at sign: String) {
        guard let its = sign.unicodeScalars.first.flatMap(Self.index).map({ signs[$0] }), !things[its.thing].isOwn else { return }
        things[its.thing].ways[its.way].text = text
    }

    /// `text` as Claude reads it, with the label in each sign's place. "An" before one would say how it begins.
    mutating func read(_ text: String) -> String {
        guard text.unicodeScalars.contains(where: { Self.index($0) != nil }) else { return text }
        var read = ""
        for scalar in text.unicodeScalars {
            guard let index = Self.index(scalar), signs.indices.contains(index) else { read.unicodeScalars.append(scalar); continue }
            if read.hasSuffix("n "), !Self.an.matches(in: read).isEmpty { read.remove(at: read.index(read.endIndex, offsetBy: -2)) }
            read += "[\(label(signs[index]))]"
        }
        return read
    }
    private static let an = Pattern(#"(?<![\p{L}\p{N}'’])[Aa]n $"#)

    private mutating func label(_ sign: (thing: Int, way: Int)) -> String {
        if !things[sign.thing].isOwn, things[sign.thing].number == nil {
            counts[things[sign.thing].kind, default: 0] += 1
            things[sign.thing].number = counts[things[sign.thing].kind]
            byName[things[sign.thing].name!] = sign.thing
        }
        if things[sign.thing].plain == nil, things[sign.thing].isOwn || things[sign.thing].ways[sign.way].form == nil { things[sign.thing].plain = things[sign.thing].isOwn ? 0 : sign.way }
        guard sign.way != things[sign.thing].plain else { return things[sign.thing].name! }
        if things[sign.thing].ways[sign.way].form == nil {
            things[sign.thing].ways[sign.way].form = "form \(things[sign.thing].ways.count { $0.form?.hasPrefix("form ") == true } + 2)"
        }
        return things[sign.thing].name! + " as " + things[sign.thing].ways[sign.way].form!
    }

    /// `text` with the real words in each sign's place.
    func real(_ text: String) -> String {
        text.unicodeScalars.reduce(into: "") { real, scalar in
            if let index = Self.index(scalar), signs.indices.contains(index) { real += things[signs[index].thing].ways[signs[index].way].text } else { real.unicodeScalars.append(scalar) }
        }
    }

    /// What the thing Claude knows by `name` really is, in the way called `form`. A day can be asked for in any form.
    func real(_ name: String, as form: String?) -> String? {
        guard let thing = byName[name].map({ things[$0] }) else { return nil }
        guard let form else { return thing.ways[thing.plain ?? 0].text }
        return thing.ways.first { $0.form?.folded == form.folded }?.text ?? Day.found(in: thing.ways[0].text).first?.day.written(as: form)
    }

    /// Every label Claude has been shown, and the person's own.
    var names: [String] { byName.keys.sorted() }
    func has(_ name: String) -> Bool { byName[name] != nil }

    private static let kinds: Set<String> = Set(["name", "place", "person", "title", "private", "text", "thing", "number", "date", "initial", "initials", "other email", "other handle", "other phone", "other postcode", "other address"] + State.told.map(\.1))
    private static let bracket = Pattern(#"\[([^\[\]\n]{2,60})\]"#)
    /// What in a text is a label, or, on a page of the site's own, only looks like one.
    static func found(in text: String) -> [Range<String.Index>] {
        guard text.contains("[") else { return [] }
        return bracket.matches(in: text).filter { match in
            let name = match[1]!.folded.components(separatedBy: " as ")[0].trimmingCharacters(in: .whitespaces)
            return kinds.contains(name.replacing(#/\ \d+$/#, with: "").replacing(#/^part\ \d+\ of\ /#, with: ""))
        }.map(\.range)
    }
    static func without(_ text: String) -> String { found(in: text).reversed().reduce(into: text) { $0.replaceSubrange($1, with: "…") } }
    /// `text` for a local model, which knows neither the signs nor the labels.
    static func plain(_ text: String) -> String { String(String.UnicodeScalarView(text.unicodeScalars.flatMap { index($0) == nil ? [$0] : Array(covered.unicodeScalars) })) }
}
