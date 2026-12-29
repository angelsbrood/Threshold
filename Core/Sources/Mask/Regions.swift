import Foundation
import NaturalLanguage

/// Where a person lives, as far as lists offer it. A made-up one has to be on the list too, so two of a
/// list are exchanged.
enum Regions {
    static let states: [[String]] = {
        let names = "Alabama Alaska Arizona Arkansas California Colorado Connecticut Delaware Florida Georgia Hawaii Idaho Illinois Indiana Iowa Kansas Kentucky Louisiana Maine Maryland Massachusetts Michigan Minnesota Mississippi Missouri Montana Nebraska Nevada New_Hampshire New_Jersey New_Mexico New_York North_Carolina North_Dakota Ohio Oklahoma Oregon Pennsylvania Rhode_Island South_Carolina South_Dakota Tennessee Texas Utah Vermont Virginia Washington West_Virginia Wisconsin Wyoming"
        let codes = "AL AK AZ AR CA CO CT DE FL GA HI ID IL IN IA KS KY LA ME MD MA MI MN MS MO MT NE NV NH NJ NM NY NC ND OH OK OR PA RI SC SD TN TX UT VT VA WA WV WI WY"
        return zip(names.split(separator: " "), codes.split(separator: " ")).map { [String($0).replacing("_", with: " "), String($1)] }
    }()

    static let provinces = [["Alberta", "AB"], ["British Columbia", "BC"], ["Manitoba", "MB"], ["New Brunswick", "NB"], ["Newfoundland and Labrador", "NL"], ["Nova Scotia", "NS"], ["Ontario", "ON"], ["Prince Edward Island", "PE"], ["Quebec", "QC"], ["Saskatchewan", "SK"],
                            ["Northwest Territories", "NT"], ["Nunavut", "NU"], ["Yukon", "YT"]]

    static let countries: [[String]] = Locale.Region.isoRegions.filter { $0.subRegions.isEmpty && $0.identifier.count == 2 }.compactMap { region in
        Locale(identifier: "en_US").localizedString(forRegionCode: region.identifier).map { [$0, region.identifier] }
    }

    /// Their full names. A code may be anything: "JO" is Jordan's, and somebody.
    static let names = Set((states + countries).map { $0[0].folded } + alsoCalled.values.joined().map(\.folded))

    /// Whether `word` is a part of the world too wide to be anybody's, or what's from there: "Europe", "European".
    static func isWide(_ word: String) -> Bool { wide.contains(word.folded) }
    private static let wide = Set(Locale.Region.isoRegions.filter { !$0.subRegions.isEmpty }.compactMap { Locale(identifier: "en_US").localizedString(forRegionCode: $0.identifier)?.folded }
        .filter { $0.allSatisfy(\.isLetter) && !Lexicon.given.contains($0) }.flatMap { [$0, $0 + "n", $0 + "ns", $0 + "an", $0 + "ans"] })

    /// Those of `lines` that are a list of regions to choose from. One or two by themselves may be a Georgia and a Jordan.
    static func listed(in lines: [String]) -> Set<String> {
        let found = Set(lines).filter { names.contains($0.folded) }
        return found.count > 3 ? found : []
    }

    /// What else a country is called, by its code.
    static let alsoCalled = ["GB": ["UK", "Great Britain", "England", "Scotland", "Wales"], "US": ["USA", "United States of America"]]

    /// Those countries in `text` whose names have several words or signs of their own, and mightn't be known for one word by
    /// word: "Côte d'Ivoire", "American Samoa".
    static func whole(in text: String) -> [String] {
        let text = text.replacing("'", with: "’").replacing(" and ", with: " & ")
        return odd.filter(text.contains)
    }
    private static let odd = (countries.map { $0[0] } + alsoCalled.values.joined()).filter { !$0.allSatisfy { $0.isLetter && $0.isASCII } }

    /// The country `value` names: its name and its code.
    static func country(_ value: String) -> [String]? { countries.first { ($0 + (alsoCalled[$0[1]] ?? [])).contains { $0.folded == value.folded } } }

    /// All that the country or state called `value` is called, its code too; nil for what's neither.
    static func called(_ value: String) -> [String]? {
        guard names.contains(value.folded) else { return nil }
        return (countries + states).first { ($0 + (alsoCalled[$0[1]] ?? [])).contains { $0.folded == value.folded } }.map { $0 + (alsoCalled[$0[1]] ?? []) }
    }

    /// What peoples are called, as this Mac knows them: a language that's called after its country, "Danish".
    static let peoples: [String] = Set(Locale.availableIdentifiers.compactMap { Locale(identifier: $0).language.languageCode?.identifier }).sorted().compactMap { code in
        let english = Locale(identifier: "en_US")
        guard let name = english.localizedString(forLanguageCode: code), name.allSatisfy({ $0.isLetter && $0.isASCII }), let region = Locale.Language(identifier: Locale.Language(identifier: code).maximalIdentifier).region,
              let its = english.localizedString(forRegionCode: region.identifier), its != name, its.folded.prefix(4) == name.folded.prefix(4) else { return nil }
        return name
    }
    private static let languages = Set(Locale.availableIdentifiers.compactMap { Locale(identifier: $0).language.languageCode?.identifier }.compactMap { Locale(identifier: "en_US").localizedString(forLanguageCode: $0)?.folded })
    private static let starts = Set(names.flatMap(\.words).map(\.folded).filter { $0.count > 3 }.map { $0.prefix(3) })
    /// Whether `word` may say where somebody is from: a language, or what begins as a country does, "Brazilian".
    static func mayBePeople(_ word: Word) -> Bool { word.isCapitalized && !names.contains(word.folded) && (languages.contains(word.folded) || word.folded.count > 4 && starts.contains(word.folded.prefix(3))) }

    /// The names of `value` in `list`, each with another entry's, whose code isn't a word a page has anyway.
    /// Nil when it isn't on it.
    static func exchanged(_ value: String, among list: [[String]], by draw: inout some RandomNumberGenerator) -> [(String, String)]? {
        guard let real = list.first(where: { ($0 + (alsoCalled[$0[1]] ?? [])).contains { $0.folded == value.folded } }) else { return nil }
        // Not "American Samoa" for "Samoa", nor one that's written in more ways than one: "Ceuta & Melilla", "Côte d’Ivoire".
        let other = list.filter { $0 != real && Set($0[0].words.map(\.folded)).isDisjoint(with: real[0].words.map(\.folded)) && $0[0].allSatisfy { $0.isLetter || $0 == " " } && !["OK", "HI", "IN", "OR", "ME", "NO", "IT", "IS", "AT", "BE", "SO", "TO", "AM", "PM"].contains($0[1]) }.randomElement(using: &draw)!
        return Array(zip(real, other))
    }
}

/// A place in the person's country whose postcodes and phone numbers stand for those of others. The numbers are those each country
/// keeps for fiction.
struct Home: Sendable {
    let country: String
    /// "#" is any digit, "@" any letter that postcodes have.
    let postcode: String, phone: String

    static let all: [Home] = """
        US|454##|(937) 555-01##
        US|405##|(859) 555-01##
        US|176##|(717) 555-01##
        US|054##|(802) 555-01##
        US|537##|(608) 555-01##
        US|685##|(402) 555-01##
        US|232##|(804) 555-01##
        US|086##|(609) 555-01##
        US|028##|(401) 555-01##
        US|146##|(585) 555-01##
        GB|S1# #@@|0114 496 0###
        GB|M1# #@@|0161 496 0###
        GB|G1# #@@|0141 496 0###
        GB|NR# #@@|01632 960###
        GB|EX# #@@|01632 960###
        GB|CT# #@@|01632 960###
        GB|CA# #@@|01632 960###
        CA|V1Y #@#|(250) 555-01##
        CA|E1C #@#|(506) 555-01##
        CA|B2W #@#|(902) 555-01##
        CA|T1J #@#|(403) 555-01##
        CA|R3G #@#|(204) 555-01##
        """.split(separator: "\n").map { line in
        let parts = line.split(separator: "|").map(String.init)
        return Home(country: parts[0], postcode: parts[1], phone: parts[2])
    }

    /// One in the person's own country, where one is listed; never with the start of their postcode or phone number.
    static func drawn(insteadOf details: [String: String], by draw: inout some RandomNumberGenerator) -> Home {
        let country = (details["country"] ?? details["country-name"]).flatMap(Regions.country)?[1], start = details["postal-code"].map(Self.start), area = details["tel"].map(Self.area)
        let far = all.filter { Self.start($0.postcode) != start && Self.area($0.phone.replacing("#", with: "0")) != area }
        return far.filter { $0.country == country }.randomElement(using: &draw) ?? far.randomElement(using: &draw)!
    }
    /// What tells where a postcode is, "NR" or "45", and a phone number, "937".
    private static func start(_ postcode: String) -> String { postcode.first?.isLetter == true ? String(postcode.folded.prefix(while: \.isLetter)) : String(postcode.prefix(2)) }
    private static func area(_ phone: String) -> String { String(phone.filter(\.isNumber).suffix(10).prefix(3)) }

    /// Another phone number and postcode of its own, `after` so many that were taken: from its own town, then from others of
    /// the country, and where a page has more than those have, from anywhere.
    func phone(after tries: Int, by draw: inout some RandomNumberGenerator) -> String { Self.filled(tries > 2000 ? "(###) 555-01##" : near(tries, by: &draw).phone, by: &draw) }
    func postcode(after tries: Int, by draw: inout some RandomNumberGenerator) -> String {
        let form = near(tries, by: &draw).postcode
        return Self.filled(tries > 2000 ? String(form.map { $0.isNumber ? "#" : $0 }) : form, by: &draw)
    }
    private func near(_ tries: Int, by draw: inout some RandomNumberGenerator) -> Home { tries < 40 ? self : Self.all.filter { $0.country == country }.randomElement(using: &draw)! }

    private static func filled(_ form: String, by draw: inout some RandomNumberGenerator) -> String {
        form.map { $0 == "#" ? "\(Int.random(in: 0...9, using: &draw))" : $0 == "@" ? String("ABEGHJLNPRSTWXYZ".randomElement(using: &draw)!) : String($0) }.joined()
    }
}
