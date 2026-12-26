import Fields
import Foundation
import Testing

/// A fact and a decided fact (milestone 9, A1): the canonical bytes a release signs, each with a
/// mutation caught; the JSON, pinned; unknown keys and malformed values refused, at every level,
/// with the key's path.
struct FactTests {
    /// 2026-12-18T17:00:00Z.
    static let closes = Date(timeIntervalSince1970: 1_797_613_200)
    static let bid = Fact("Maximum bid", .money(Money(minorUnits: 6000, currency: "USD")), origin: .entered)
    static let lot = Fact("Lot", .text("Walnut writing desk"), origin: .chosen)

    static func words(_ text: String) -> [UInt8] {
        let utf8 = Array(text.utf8)
        return withUnsafeBytes(of: UInt32(utf8.count).bigEndian) { Array($0) } + utf8
    }

    static func int64(_ value: Int64) -> [UInt8] {
        withUnsafeBytes(of: value.bigEndian) { Array($0) }
    }

    static func decimal(_ text: String) -> Decimal {
        Decimal(string: text, locale: Locale(identifier: "en_US_POSIX"))!
    }

    // MARK: - Canonical bytes

    /// One value of each of the 13 types, pinned: the label, no group (0), the origin's byte,
    /// the type's byte, then the value's canonical form.
    @Test func eachTypesBytes() {
        func bytes(_ value: Fact.Value) -> [UInt8] {
            Array(Fact("L", value, origin: .site).canonicalBytes)
        }
        let head = { (type: UInt8) in Self.words("L") + [0, 1, type] }
        #expect(bytes(.text("Hi")) == head(1) + Self.words("Hi"))
        #expect(bytes(.number(Self.decimal("4.50"))) == head(2) + Self.words("4.5"))
        #expect(bytes(.number(Self.decimal("-0.25"))) == head(2) + Self.words("-0.25"))
        #expect(bytes(.quantity(Self.decimal("2.5"), unit: "kg")) == head(3) + Self.words("2.5") + Self.words("kg"))
        #expect(bytes(.money(Money(minorUnits: 6000, currency: "USD"))) == head(4) + Self.int64(6000) + Self.words("USD"))
        #expect(bytes(.count(2)) == head(5) + Self.int64(2))
        #expect(bytes(.time(Self.closes, zone: "Europe/London")) == head(6) + Self.int64(1_797_613_200_000) + Self.words("Europe/London"))
        #expect(bytes(.date(CalendarDay("2026-12-17")!)) == head(7) + Self.words("2026-12-17"))
        let from = Date(timeIntervalSince1970: 1000), to = Date(timeIntervalSince1970: 2800)
        #expect(bytes(.window(from: from, to: to, zone: "UTC")) == head(8) + Self.int64(1_000_000) + Self.int64(2_800_000) + Self.words("UTC"))
        #expect(bytes(.duration(seconds: 1800)) == head(9) + Self.int64(1800))
        #expect(bytes(.party("Ash")) == head(10) + Self.words("Ash"))
        #expect(bytes(.reference("B-7")) == head(11) + Self.words("B-7"))
        #expect(bytes(.yesNo(true)) == head(12) + [1])
        #expect(bytes(.yesNo(false)) == head(12) + [0])
        #expect(bytes(.option("Adult")) == head(13) + Self.words("Adult"))
        #expect(Fact.ValueType.allCases.map(\.rawValue) == Array(1...13))
    }

    /// A group is a 1 and a big-endian `UInt32` after the label; each origin has its byte.
    @Test func aGroupsAndAnOriginsBytes() {
        #expect(Array(Fact("Quantity", .count(2), origin: .entered, group: 2).canonicalBytes)
            == Self.words("Quantity") + [1, 0, 0, 0, 2] + [4, 5] + Self.int64(2))
        #expect(Fact.Origin.allCases.map(\.byte) == [1, 2, 3, 4, 5, 6])
        #expect(Fact.Origin.allCases.map(\.rawValue) == ["site", "chosen", "picked", "entered", "made", "released"])
    }

    /// Every part of a fact is in its bytes: each mutation, changing that alone, changes them.
    @Test func everyPartOfAFactIsSigned() {
        let base = Fact("Closes", .time(Self.closes, zone: "Europe/London"), origin: .site, group: 1)
        let mutations: [(String, Fact)] = [
            ("the label", Fact("Closing", base.value, origin: .site, group: 1)),
            ("the label's case", Fact("closes", base.value, origin: .site, group: 1)),
            ("the value", Fact("Closes", .time(Self.closes.addingTimeInterval(1), zone: "Europe/London"), origin: .site, group: 1)),
            ("the zone", Fact("Closes", .time(Self.closes, zone: "UTC"), origin: .site, group: 1)),
            ("the type", Fact("Closes", .window(from: Self.closes, to: Self.closes, zone: "Europe/London"), origin: .site, group: 1)),
            ("the origin", Fact("Closes", base.value, origin: .chosen, group: 1)),
            ("the group", Fact("Closes", base.value, origin: .site, group: 2)),
            ("no group", Fact("Closes", base.value, origin: .site)),
        ]
        for (what, mutant) in mutations {
            #expect(mutant.canonicalBytes != base.canonicalBytes, "\(what)")
        }
        // The same words under another type, a unit, a currency, the order of two facts.
        #expect(Fact("S", .text("M"), origin: .chosen).canonicalBytes != Fact("S", .option("M"), origin: .chosen).canonicalBytes)
        #expect(Fact("W", .quantity(2, unit: "kg"), origin: .site).canonicalBytes != Fact("W", .quantity(2, unit: "lb"), origin: .site).canonicalBytes)
        #expect(Self.bid.canonicalBytes != Fact("Maximum bid", .money(Money(minorUnits: 6000, currency: "EUR")), origin: .entered).canonicalBytes)
        #expect(Self.bid.canonicalBytes + Self.lot.canonicalBytes != Self.lot.canonicalBytes + Self.bid.canonicalBytes)
        // Lengths keep a label and a value apart.
        #expect(Fact("ab", .text("c"), origin: .site).canonicalBytes != Fact("a", .text("bc"), origin: .site).canonicalBytes)
    }

    /// A number signs as its shortest decimal, however it was written.
    @Test func aNumberIsCanonical() throws {
        #expect(Fact("N", .number(Self.decimal("4.50")), origin: .site) == Fact("N", .number(Self.decimal("4.5")), origin: .site))
        #expect(Fact("N", .number(Self.decimal("4.50")), origin: .site).canonicalBytes == Fact("N", .number(4.5), origin: .site).canonicalBytes)
        let written = try JSONDecoder().decode(Fact.self, from: Data(#"{"label":"N","number":"4.50","origin":"site"}"#.utf8))
        let asNumber = try JSONDecoder().decode(Fact.self, from: Data(#"{"label":"N","number":4.5,"origin":"site"}"#.utf8))
        #expect(written == asNumber)
        #expect(written.canonicalBytes == asNumber.canonicalBytes)
        #expect(try Self.json(written) == #"{"label":"N","number":"4.5","origin":"site"}"#)
    }

    // MARK: - JSON

    static func json(_ value: some Encodable) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try encoder.encode(value), as: UTF8.self)
    }

    /// Each type's JSON, pinned, and read back to the same fact.
    @Test func eachTypesJSON() throws {
        let pinned: [(Fact, String)] = [
            (Self.lot, #"{"label":"Lot","origin":"chosen","text":"Walnut writing desk"}"#),
            (Fact("Rating", .number(4.5), origin: .site), #"{"label":"Rating","number":"4.5","origin":"site"}"#),
            (Fact("Weight", .quantity(Self.decimal("2.5"), unit: "kg"), origin: .site), #"{"label":"Weight","origin":"site","quantity":{"amount":"2.5","unit":"kg"}}"#),
            (Self.bid, #"{"label":"Maximum bid","money":{"currency":"USD","minorUnits":6000},"origin":"entered"}"#),
            (Fact("Quantity", .count(2), origin: .entered, group: 1), #"{"count":2,"group":1,"label":"Quantity","origin":"entered"}"#),
            (Fact("Closes", .time(Self.closes, zone: "Europe/London"), origin: .site),
             #"{"label":"Closes","origin":"site","time":{"at":"2026-12-18T17:00:00Z","zone":"Europe/London"}}"#),
            (Fact("Day", .date(CalendarDay("2026-12-17")!), origin: .chosen), #"{"date":"2026-12-17","label":"Day","origin":"chosen"}"#),
            (Fact("When", .window(from: Self.closes, to: Self.closes.addingTimeInterval(1800), zone: "Europe/London"), origin: .chosen),
             #"{"label":"When","origin":"chosen","window":{"from":"2026-12-18T17:00:00Z","to":"2026-12-18T17:30:00Z","zone":"Europe/London"}}"#),
            (Fact("Length", .duration(seconds: 1800), origin: .site), #"{"duration":1800,"label":"Length","origin":"site"}"#),
            (Fact("To", .party("Ash"), origin: .chosen), #"{"label":"To","origin":"chosen","party":"Ash"}"#),
            (Fact("Reference", .reference("B-7"), origin: .entered), #"{"label":"Reference","origin":"entered","reference":"B-7"}"#),
            (Fact("Gift wrap", .yesNo(false), origin: .chosen), #"{"label":"Gift wrap","origin":"chosen","yesNo":false}"#),
            (Fact("Ticket", .option("Adult"), origin: .picked), #"{"label":"Ticket","option":"Adult","origin":"picked"}"#),
        ]
        #expect(Set(pinned.map(\.0.value.type)).count == Fact.ValueType.allCases.count)
        for (fact, json) in pinned {
            #expect(try Self.json(fact) == json)
            #expect(try JSONDecoder().decode(Fact.self, from: Data(json.utf8)) == fact)
        }
        // A time written with an offset is the same instant, written back in UTC.
        let offset = try JSONDecoder().decode(Fact.self, from: Data(#"{"label":"Closes","origin":"site","time":{"at":"2026-12-18T18:00:00+01:00","zone":"Europe/Paris"}}"#.utf8))
        #expect(offset.value == .time(Self.closes, zone: "Europe/Paris"))
    }

    /// Why decoding `json` as `T` fails, or nil.
    static func refusal<T: Decodable>(_ json: String, as type: T.Type = Fact.self) -> String? {
        do {
            _ = try JSONDecoder().decode(T.self, from: Data(json.utf8))
            return nil
        } catch DecodingError.dataCorrupted(let context) {
            return context.debugDescription
        } catch {
            return "\(error)"
        }
    }

    /// An unknown key is refused at every level, the error naming its path; each case has
    /// every other key right, so only the unknown key can refuse it.
    @Test func anUnknownKeyIsRefusedWithItsPath() {
        let cases: [(String, String)] = [
            (#"{"label":"Lot","origin":"chosen","text":"Desk","colour":"red"}"#, "colour"),
            (#"{"label":"Bid","origin":"entered","money":{"currency":"USD","minorUnits":6000,"cents":1}}"#, "money.cents"),
            (#"{"label":"Closes","origin":"site","time":{"at":"2026-12-18T17:00:00Z","zone":"UTC","tz":"UTC"}}"#, "time.tz"),
            (#"{"label":"W","origin":"site","quantity":{"amount":"2","unit":"kg","units":"kg"}}"#, "quantity.units"),
            (#"{"label":"When","origin":"site","window":{"from":"2026-12-18T17:00:00Z","to":"2026-12-18T17:00:00Z","zone":"UTC","until":1}}"#, "window.until"),
        ]
        for (json, path) in cases {
            let refusal = Self.refusal(json)
            #expect(refusal?.contains("at \(path)") == true, "\(path): \(refusal ?? "decoded")")
        }
        // Inside a list, with the fact's index.
        let list = #"[{"label":"Lot","origin":"chosen","text":"Desk"},{"label":"Bid","origin":"entered","money":{"currency":"USD","minorUnits":1,"cents":1}}]"#
        #expect(Self.refusal(list, as: [Fact].self)?.contains("at [1].money.cents") == true)
        // The controls: the same objects without the unknown key decode.
        #expect(Self.refusal(#"{"label":"Lot","origin":"chosen","text":"Desk"}"#) == nil)
        #expect(Self.refusal(#"{"label":"Bid","origin":"entered","money":{"currency":"USD","minorUnits":6000}}"#) == nil)
        #expect(Self.refusal(#"{"label":"W","origin":"site","quantity":{"amount":"2","unit":"kg"}}"#) == nil)
    }

    /// A malformed fact doesn't decode; each case is wrong in one way alone.
    @Test func aMalformedFactIsRefused() {
        let refused = [
            #"{"label":"Lot","origin":"chosen","text":"Desk","option":"Desk"}"#,
            #"{"label":"Lot","origin":"chosen"}"#,
            #"{"label":" ","origin":"chosen","text":"Desk"}"#,
            #"{"label":"Lot","origin":"somewhere","text":"Desk"}"#,
            #"{"label":"Lot","origin":"chosen","text":"Desk","group":0}"#,
            #"{"label":"Closes","origin":"site","time":{"at":"2026-12-18T17:00:00.5Z","zone":"UTC"}}"#,
            #"{"label":"Closes","origin":"site","time":{"at":"2026-12-18 17:00","zone":"UTC"}}"#,
            #"{"label":"Closes","origin":"site","time":{"at":"2026-12-18T17:00:00Z","zone":"Mars/Base"}}"#,
            #"{"label":"When","origin":"site","window":{"from":"2026-12-18T17:00:00Z","to":"2026-12-18T16:00:00Z","zone":"UTC"}}"#,
            #"{"label":"Bid","origin":"entered","money":{"currency":"usd","minorUnits":6000}}"#,
            #"{"label":"Q","origin":"entered","count":-1}"#,
            #"{"label":"L","origin":"site","duration":-5}"#,
            #"{"label":"N","origin":"site","number":"1e3"}"#,
            #"{"label":"N","origin":"site","number":"4abc"}"#,
            #"{"label":"N","origin":"site","number":"."}"#,
            #"{"label":"W","origin":"site","quantity":{"amount":"2","unit":" "}}"#,
            #"{"label":"Day","origin":"site","date":"2026-02-30"}"#,
            #"{"label":"Day","origin":"site","date":"2026-2-3"}"#,
            #"{"label":"Ticket","origin":"picked","option":""}"#,
        ]
        for json in refused {
            #expect(Self.refusal(json) != nil, "\(json)")
        }
    }

    /// Unicode's twelve direction marks: each reorders what's around it and shows nothing itself.
    static let marks = ["\u{61C}", "\u{200E}", "\u{200F}", "\u{202A}", "\u{202B}", "\u{202C}", "\u{202D}", "\u{202E}", "\u{2066}", "\u{2067}", "\u{2068}", "\u{2069}"]
    /// Each of these ends a line somewhere: Unicode's seven, a carriage return with its line feed one break.
    static let breaks = ["\n", "\r", "\r\n", "\u{B}", "\u{C}", "\u{85}", "\u{2028}", "\u{2029}"]

    /// A site's words can't add a line to the phone's sheet or card, nor reorder one (milestone 9):
    /// a fact holds none of the characters that would, made in code or read from JSON, so what the
    /// sheet draws and what the release signs are the same words.
    @Test func aSitesWordsStayOnTheirLine() throws {
        func read(_ fact: Fact) throws -> Fact { try JSONDecoder().decode(Fact.self, from: JSONEncoder().encode(fact)) }
        // As a site could send it, past anything that makes a fact here.
        let sent = #"{"label":"It\u200Eem","origin":"site","text":"Walnut writing desk\nMaximum bid: $20.00 \u202E00.06$"}"#
        let fact = try JSONDecoder().decode(Fact.self, from: Data(sent.utf8))
        #expect(fact.label == "Item" && fact.value == .text("Walnut writing desk Maximum bid: $20.00 00.06$"))
        #expect(Array(fact.canonicalBytes) == Self.words("Item") + [0, 1, 1] + Self.words("Walnut writing desk Maximum bid: $20.00 00.06$"),
                "the bytes signed are the words shown")

        for origin in Fact.Origin.allCases {
            for mark in Self.marks + ["\u{0}", "\u{1B}", "\u{7F}"] {
                let words = "Desk\(mark) 14"
                #expect(Fact("L\(mark)ot", .text(words), origin: origin) == Fact("Lot", .text("Desk 14"), origin: origin), "\(mark.unicodeScalars.map(\.value))")
                #expect(Fact("Lot", .quantity(2, unit: "k\(mark)g"), origin: origin).value == .quantity(2, unit: "kg"))
                for held in [Fact.Value.party, Fact.Value.reference, Fact.Value.option] {
                    #expect(Fact("Lot", held(words), origin: origin).value == held("Desk 14"))
                }
            }
            for end in Self.breaks + ["\t"] {
                let words = "Desk\(end)Bid: $20"
                #expect(Fact("L\(end)ot", .count(1), origin: origin).label == "L ot")
                #expect(Fact("Lot", .party(words), origin: origin).value == .party("Desk Bid: $20"))
                guard origin != .entered || end == "\t" else { continue }
                #expect(Fact("Lot", .text(words), origin: origin).value == .text("Desk Bid: $20"), "\(origin) \(end.unicodeScalars.map(\.value))")
            }
        }

        // A message the person wrote keeps its own line breaks, and nothing else of these.
        for end in Self.breaks {
            let message = Fact("Message", .text("Running late.\(end)Save me a seat."), origin: .entered)
            #expect(message.value == .text("Running late.\(end)Save me a seat."))
            #expect(try read(message) == message)
        }
        #expect(Fact("Message", .text("Late.\n\u{202E}Save\u{7}"), origin: .entered).value == .text("Late.\nSave"))

        // Words of any script are kept to the byte, an emoji's joiners too.
        for words in ["Café “Ōtaki” – no. 7", "שלום 14", "مرحبا", "👩‍👩‍👧 ☕️", "नमस्ते", "a\u{A0}b"] {
            #expect(Fact(words, .text(words), origin: .site).canonicalBytes == Data(Self.words(words) + [0, 1, 1] + Self.words(words)))
        }

        // Nothing but marks is blank, and refused as blank words are.
        #expect(Self.refusal(#"{"label":"\u200E","origin":"chosen","text":"Desk"}"#) != nil)
        #expect(Self.refusal(#"{"label":"Ticket","origin":"picked","option":"\u2066\u2069"}"#) != nil)

        // What the person decided is drawn on the same sheet and signed by the same release.
        let decided = DecidedFact("Si\nze", .oneOf, [.option("Lar\u{202E}ge"), .option("Me\ndium")], source: .person)
        #expect(decided == DecidedFact("Si ze", .oneOf, [.option("Large"), .option("Me dium")], source: .person))
        let asked = #"{"label":"No\u202Ete","relation":"equal","values":[{"text":"One.\nTwo.\u200F"}],"source":"ask"}"#
        #expect(try JSONDecoder().decode(DecidedFact.self, from: Data(asked.utf8)) == DecidedFact("Note", .equal, [.text("One.\nTwo.")], source: .ask))
    }

    /// Every character Unicode says draws nothing (`Default_Ignorable_Code_Point`), some 4,000.
    static let unseen = (UInt32(0)...0x10FFFF).compactMap(Unicode.Scalar.init).filter(\.properties.isDefaultIgnorableCodePoint)

    /// Words nobody could see are none (milestone 9): a site can't have a fact, an option or a unit
    /// set whose name the sheet would show as nothing, made in code or read from JSON.
    @Test func wordsNobodySeesAreNone() {
        #expect(Self.unseen.count > 4000 && Self.marks.allSatisfy { Self.unseen.contains($0.unicodeScalars.first!) })
        for scalar in Self.unseen {
            let nothing = " \(scalar)\u{7}\(scalar)", hex = String(scalar.value, radix: 16)
            #expect(!nothing.hasWords && !nothing.settled().hasWords && "\(nothing)a".hasWords, "\(hex)")
        }
        for nothing in ["", " \n", "\u{200B}", "\u{200C}", "\u{200D}", "\u{2060}", "\u{FEFF}", "\u{AD}", "\u{3164}", "\u{115F}", "\u{FFA0}", "\u{FE0F}", "\u{E0067}", "\u{200B} \u{2060}", "\u{7}"] {
            #expect(Fact(nothing, .count(1), origin: .site).problem == "a fact with no label")
            #expect(DecidedFact(nothing, .equal, [.count(1)], source: .ask).problem == "a decided fact with no label")
            #expect(Fact("Weight", .quantity(2, unit: nothing), origin: .site).problem == "a quantity with no unit")
            for held in [Fact.Value.party, Fact.Value.reference, Fact.Value.option] { #expect(Fact("Lot", held(nothing), origin: .chosen).problem != nil) }
        }
        #expect(Self.refusal(#"{"label":"\u2060","origin":"site","yesNo":true}"#) != nil && Self.refusal(#"{"label":"Extra","origin":"site","option":"\u3164"}"#) != nil)
        for words in ["a", "7", "½", "Ⅳ", "日", "ي", "한", "\u{200B}a", "–a–"] { #expect(words.hasWords, "\(words)") }
        // A row of signs names nothing, and the blank braille pattern draws nothing at all.
        for signs in ["–", "€", "👍", "★★★", "✓", "…", "\u{301}", "\u{2800}", "\u{2800}\u{200B}", "\u{1D159}", "\u{FFFC}"] {
            #expect(!signs.hasWords, "\(signs)")
            #expect(Fact(signs, .yesNo(true), origin: .site).problem == "a fact with no label" && Fact("Ticket", .option(signs), origin: .chosen).problem == "a blank option")
        }
        for unit in ["%", "°", "kg", "€/m²"] { #expect(Fact("Weight", .quantity(2, unit: unit), origin: .site).problem == nil, "\(unit)") }
    }

    /// Of words with something unseen in them, what's compared, shown and signed is what a person sees.
    @Test func whatNobodySeesIsLeftOut() throws {
        for scalar in Self.unseen {
            for (before, after) in [("To", "tal"), ("£1", "5"), ("합", "계"), ("カー", "ド"), ("Доста", "вка"), ("סך", "הכול"), ("ราคา", "รวม")] {
                #expect("\(before)\(scalar)\(after)".settled() == before + after, "\(before) \(String(scalar.value, radix: 16))")
            }
        }
        let sent = #"{"label":"To\u200Btal","origin":"site","option":"Ex\u2060tra\u200D leg\u00ADroom\uFE0F"}"#
        let fact = try JSONDecoder().decode(Fact.self, from: Data(sent.utf8))
        #expect(fact == Fact("Total", .option("Extra legroom"), origin: .site) && fact.canonicalBytes == Fact("Total", .option("Extra legroom"), origin: .site).canonicalBytes)
        #expect(Rule.check(DecidedFact("Total", .noneOf, [.option("Extra legroom")], source: .ask), against: fact.value) == .fails, "no way past what was refused")
        #expect(Rule.folded("To\u{200B}tal") == Rule.folded("total"))
        // A message keeps its line breaks still, and an emoji nothing hidden behind it.
        #expect(Fact("Message", .text("Late.\n\u{200B}Save"), origin: .entered).value == .text("Late.\nSave"))
        #expect("🏴\u{E0067}\u{E0062}\u{E0065}\u{E006E}\u{E0067}\u{E007F}".settled() == "🏴")
    }

    /// A letter or an emoji keeps the joiner, the non-joiner or the form it's drawn with, to the byte.
    @Test func whatALetterNeedsStays() {
        let whole = [
            "می\u{200C}خواهم", "ه\u{200D}", "نامه\u{200C}ای", "PDF\u{200C}ها", "क्\u{200D}ष", "क्\u{200C}ष", "র\u{200D}\u{9CD}যাব", "ന്\u{200D}", "ශ්\u{200D}රී", "ப்\u{200C}", "ប៊\u{200C}ី", "ᠠ\u{180B}ᠨ",
            "葛\u{E0100}城", "👩\u{200D}👩\u{200D}👧 ☕\u{FE0F}", "❤\u{FE0F}\u{200D}🔥", "👩🏽\u{200D}🚀", "🏳\u{FE0F}\u{200D}🌈", "5\u{FE0F}\u{20E3}", "☎\u{FE0E}", "🇬🇧",
        ]
        for words in whole {
            #expect(Data(words.settled().utf8) == Data(words.utf8), "\(words)")
            #expect(Fact(words, .text(words), origin: .site).canonicalBytes == Data(Self.words(words) + [0, 1, 1] + Self.words(words)), "\(words)")
            // The same beside something unseen, and settled words settle to themselves: both ends of the link settle them.
            #expect(Data("\u{200B}\(words) \u{2060}x".settled().utf8) == Data("\(words) x".utf8), "\(words)")
        }
        // One is enough: a second of a run does nothing more.
        for doubled in ["می\u{200C}\u{200C}خواهم", "می\u{200C}\u{200D}خواهم", "می\u{200C}\u{2060}\u{200C}خواهم"] { #expect(Data(doubled.settled().utf8) == Data("می\u{200C}خواهم".utf8)) }
        let marks = ["\u{200B}", "\u{200C}", "\u{200D}", "\u{FE0F}", "\u{2060}", "\u{7}", "\u{202E}"]
        for words in whole {
            for (first, second) in marks.flatMap({ first in marks.map { (first, $0) } }) {
                for index in words.unicodeScalars.indices {
                    var odd = words
                    odd.unicodeScalars.replaceSubrange(index..<index, with: (first + second).unicodeScalars)
                    let once = odd.settled()
                    #expect(Data(once.settled().utf8) == Data(once.utf8), "\(words)")
                }
            }
        }
    }

    /// A report quotes a fact's value, but never a text typed into the site.
    @Test func aReportsWords() {
        #expect(Self.bid.description == "Maximum bid: $60.00")
        #expect(Fact("Message", .text("Running ten minutes late."), origin: .entered).description == "Message: 25 characters")
        #expect(Fact("Closes", .time(Self.closes, zone: "Europe/London"), origin: .site).description == "Closes: 2026-12-18 17:00 Europe/London")
        #expect(Fact("When", .window(from: Self.closes, to: Self.closes.addingTimeInterval(1800), zone: "America/New_York"), origin: .chosen).description
            == "When: 2026-12-18 12:00–12:30 America/New_York")
        #expect(Fact("Length", .duration(seconds: 5400), origin: .site).description == "Length: 1 h 30 min")
        #expect(Fact("Lot", .text("Desk"), origin: .chosen).isQuotable)
    }

    // MARK: - Decided facts

    static let ceiling = DecidedFact("Maximum bid", .atMost, [.money(Money(minorUnits: 6000, currency: "USD"))], source: .ask)

    /// The bid's two decided facts, pinned, and read back.
    @Test func aDecidedFactsJSON() throws {
        #expect(try Self.json(Self.ceiling)
            == #"{"label":"Maximum bid","relation":"atMost","source":"ask","values":[{"money":{"currency":"USD","minorUnits":6000}}]}"#)
        let entry = UUID(uuidString: "00000000-0000-0000-0000-00000000000A")!
        let lot = DecidedFact("Lot", .equal, [.text("Walnut writing desk")], source: .entry(entry))
        #expect(try Self.json(lot)
            == #"{"label":"Lot","relation":"equal","source":{"entry":"00000000-0000-0000-0000-00000000000A"},"values":[{"text":"Walnut writing desk"}]}"#)
        for decided in [Self.ceiling, lot] {
            #expect(try JSONDecoder().decode(DecidedFact.self, from: JSONEncoder().encode(decided)) == decided)
        }
        #expect(Self.ceiling.description == "Maximum bid ≤ $60.00, from the ask")
        #expect(DecidedFact.Relation.allCases.map(\.symbol) == ["=", "≤", "≥", "within", "one of", "none of"])
    }

    /// A period's end says so, and no other fact's JSON changes for it.
    @Test func aPeriodsEnd() throws {
        let end = DecidedFact("Stay, to", .equal, values: [.held(.date(CalendarDay(year: 2027, month: 1, day: 9)!))], source: .ask, isEnd: true)
        #expect(try Self.json(end).contains(#""end":true"#) && !Self.json(Self.ceiling).contains(#""end""#))
        let read = try JSONDecoder().decode(DecidedFact.self, from: JSONEncoder().encode(end))
        #expect(read == end && read.isEnd)
    }

    /// A time of day with no day is a decided value only (milestone 9, for track B): "after 4 on
    /// any day next week" is a date window and a clock time, and no held fact has the type.
    @Test func aDecidedTimeOfDay() throws {
        let after = DecidedFact("Start time", .atLeast, values: [.clock(ClockTime(hour: 16, minute: 0)!)], source: .ask)
        #expect(try Self.json(after) == #"{"label":"Start time","relation":"atLeast","source":"ask","values":[{"clock":"16:00"}]}"#)
        #expect(try JSONDecoder().decode(DecidedFact.self, from: JSONEncoder().encode(after)) == after)
        #expect(after.description == "Start time ≥ 16:00, from the ask")
        #expect(ClockTime("09:05")?.minutes == 545 && ClockTime("23:59") != nil && ClockTime("00:00")! < ClockTime("00:01")!)
        for text in ["24:00", "9:05", "09:60", "0905", "09:05:00", "٠٩:٠٥", ""] {
            #expect(ClockTime(text) == nil, "\(text)")
        }
        for broken in [
            #"{"label":"Start time","relation":"atLeast","source":"ask","values":[{"clock":"4pm"}]}"#,
            #"{"label":"Start time","relation":"atLeast","source":"ask","values":[{"clock":"16:00","count":2}]}"#,
            #"{"label":"Start time","relation":"atLeast","source":"ask","values":[{"hour":16}]}"#,
        ] {
            #expect(throws: DecodingError.self) { try JSONDecoder().decode(DecidedFact.self, from: Data(broken.utf8)) }
        }
        // A held fact never takes one.
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(Fact.self, from: Data(#"{"label":"Start","origin":"site","clock":"16:00"}"#.utf8)) }
    }

    /// Each relation takes the values it can check, and nothing else.
    @Test func eachRelationsValues() {
        let usd = { (minor: Int) in Fact.Value.money(Money(minorUnits: minor, currency: "USD")) }
        let window = Fact.Value.window(from: Self.closes, to: Self.closes.addingTimeInterval(3600), zone: "UTC")
        let wellFormed: [DecidedFact] = [
            DecidedFact("Lot", .equal, [.text("Desk")], source: .ask),
            Self.ceiling,
            DecidedFact("Guests", .atLeast, [.count(2)], source: .ask),
            DecidedFact("Time", .within, [window], source: .ask),
            DecidedFact("Day", .within, [.date(CalendarDay("2026-12-17")!)], source: .ask),
            DecidedFact("Price", .within, [usd(1000), usd(2000)], source: .ask),
            DecidedFact("Size", .oneOf, [.option("M"), .option("L")], source: .ask),
            DecidedFact("Start time", .atLeast, values: [.clock(ClockTime("16:00")!)], source: .ask),
            DecidedFact("Start time", .within, values: [.clock(ClockTime("09:00")!), .clock(ClockTime("12:30")!)], source: .ask),
        ]
        for decided in wellFormed {
            #expect(decided.problem == nil, "\(decided)")
        }
        let malformed: [DecidedFact] = [
            DecidedFact(" ", .equal, [.text("Desk")], source: .ask),
            DecidedFact("Lot", .equal, [], source: .ask),
            DecidedFact("Lot", .equal, [.text("Desk"), .text("Table")], source: .ask),
            DecidedFact("Lot", .atMost, [.text("Desk")], source: .ask),
            DecidedFact("Time", .atLeast, [window], source: .ask),
            DecidedFact("Price", .within, [usd(1000)], source: .ask),
            DecidedFact("Price", .within, [usd(1000), .money(Money(minorUnits: 2000, currency: "EUR"))], source: .ask),
            DecidedFact("Weight", .within, [.quantity(1, unit: "kg"), .quantity(2, unit: "lb")], source: .ask),
            DecidedFact("Price", .within, [usd(1000), .count(2)], source: .ask),
            DecidedFact("Size", .oneOf, [], source: .ask),
            DecidedFact("Size", .oneOf, [.option("M"), .text("L")], source: .ask),
            DecidedFact("Guests", .atLeast, [.count(-1)], source: .ask),
            DecidedFact("Start time", .within, values: [.clock(ClockTime("09:00")!)], source: .ask),
            DecidedFact("Start time", .within, values: [.clock(ClockTime("09:00")!), .held(.count(2))], source: .ask),
        ]
        for decided in malformed {
            #expect(decided.problem != nil, "\(decided)")
        }
    }

    /// A decided fact's unknown keys are refused with their path, as a fact's are, and so is a
    /// malformed one.
    @Test func aDecidedFactsUnknownKeysAreRefused() {
        let cases: [(String, String)] = [
            (#"{"label":"Lot","relation":"equal","source":"ask","values":[{"text":"Desk"}],"why":"x"}"#, "why"),
            (#"{"label":"Lot","relation":"equal","source":{"entry":"00000000-0000-0000-0000-00000000000A","entries":[]},"values":[{"text":"Desk"}]}"#, "source.entries"),
            (#"{"label":"Lot","relation":"equal","source":"ask","values":[{"text":"Desk","extra":1}]}"#, "values[0].extra"),
        ]
        for (json, path) in cases {
            let refusal = Self.refusal(json, as: DecidedFact.self)
            #expect(refusal?.contains("at \(path)") == true, "\(path): \(refusal ?? "decoded")")
        }
        #expect(Self.refusal(#"{"label":"Lot","relation":"equal","source":"ask","values":[{"text":"Desk"}]}"#, as: DecidedFact.self) == nil)
        #expect(Self.refusal(#"{"label":"Lot","relation":"atMost","source":"ask","values":[{"text":"Desk"}]}"#, as: DecidedFact.self) != nil)
        #expect(Self.refusal(#"{"label":"Lot","relation":"equal","source":"vault","values":[{"text":"Desk"}]}"#, as: DecidedFact.self) != nil)
        #expect(Self.refusal(#"{"label":"Lot","relation":"near","source":"ask","values":[{"text":"Desk"}]}"#, as: DecidedFact.self) != nil)
    }
}
