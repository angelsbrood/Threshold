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
    static let alsoCalled = ["GB": ["UK", "Great Britain"] + nations, "US": ["USA", "United States of America"]]
    private static let nations = ["England", "Scotland", "Wales"]

    /// Those countries in `text` whose names have several words or signs of their own, and mightn't be known for one word by
    /// word: "Côte d'Ivoire", "American Samoa".
    static func whole(in text: String) -> [String] {
        let text = text.replacing("'", with: "’").replacing(" and ", with: " & ")
        return odd.filter(text.contains)
    }
    private static let odd = (countries.map { $0[0] } + alsoCalled.values.joined()).filter { !$0.allSatisfy { $0.isLetter && $0.isASCII } }

    /// The country `value` names: its name and its code.
    static func country(_ value: String) -> [String]? { countries.first { ($0 + (alsoCalled[$0[1]] ?? [])).contains { $0.folded == value.folded } } }

    /// Every name of the country the person lives in, its own and its code first, where Claude may know it: that one, and
    /// nothing finer, so not "Scotland".
    static func own(_ details: [String: String]) -> [String]? {
        let said = ["country", "country-name"].compactMap { details[$0] }
        guard let country = said.first.flatMap(country) else { return nil }
        let names = country + (alsoCalled[country[1]] ?? []).filter { !nations.contains($0) }
        return said.allSatisfy { said in names.contains { $0.folded == said.folded } } ? names : nil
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

/// Where the person lives as Claude is told it: a town, its region and country, and postcodes and phone numbers from
/// there, so that Claude can reason about an address. The numbers are those each country keeps for fiction.
struct Home: Sendable {
    /// Each its name and its code.
    let country: [String], region: [String]
    let town: String
    /// "#" is any digit, "@" any letter that postcodes have.
    let postcode: String, phone: String
    /// In a country none is listed for: its places are invented, and a postcode or phone number is as the real one is written, with
    /// another digit or letter for each.
    var isInvented = false

    static let all: [Home] = """
        US|Ohio|OH|Dayton|454##|(937) 555-01##
        US|Kentucky|KY|Lexington|405##|(859) 555-01##
        US|Pennsylvania|PA|Lancaster|176##|(717) 555-01##
        US|Vermont|VT|Burlington|054##|(802) 555-01##
        US|Wisconsin|WI|Madison|537##|(608) 555-01##
        US|Nebraska|NE|Lincoln|685##|(402) 555-01##
        US|Virginia|VA|Richmond|232##|(804) 555-01##
        US|New Jersey|NJ|Trenton|086##|(609) 555-01##
        US|Rhode Island|RI|Newport|028##|(401) 555-01##
        US|New York|NY|Rochester|146##|(585) 555-01##
        GB|South Yorkshire|SY|Sheffield|S1# #@@|0114 496 0###
        GB|Greater Manchester|GM|Manchester|M1# #@@|0161 496 0###
        GB|Lanarkshire|LK|Glasgow|G1# #@@|0141 496 0###
        GB|Norfolk|NF|Norwich|NR# #@@|01632 960###
        GB|Devon|DV|Exeter|EX# #@@|01632 960###
        GB|Kent|KT|Canterbury|CT# #@@|01632 960###
        GB|Cumbria|CB|Carlisle|CA# #@@|01632 960###
        CA|British Columbia|BC|Kelowna|V1Y #@#|(250) 555-01##
        CA|New Brunswick|NB|Moncton|E1C #@#|(506) 555-01##
        CA|Nova Scotia|NS|Dartmouth|B2W #@#|(902) 555-01##
        CA|Alberta|AB|Lethbridge|T1J #@#|(403) 555-01##
        CA|Manitoba|MB|Winnipeg|R3G #@#|(204) 555-01##
        """.split(separator: "\n").map { line in
        let parts = line.split(separator: "|").map(String.init)
        return Home(country: Regions.country(parts[0])!, region: [parts[1], parts[2]], town: parts[3], postcode: parts[4], phone: parts[5])
    }

    /// One in the person's own country where Claude may know that, and else in another; never in the region or the town of
    /// `details`, nor with the start of their postcode or phone number, nor one that somebody speaks of.
    static func drawn(insteadOf details: [String: String], by draw: inout some RandomNumberGenerator, isTaken: (String) -> Bool) -> Home {
        let own = Regions.own(details), country = (details["country"] ?? details["country-name"]).flatMap(Regions.country)
        let theirs = ["address-level1", "address-level2"].compactMap { details[$0]?.folded }, start = details["postal-code"].map(Self.start), area = details["tel"].map(Self.area)
        if let own, !all.contains(where: { $0.country[0] == own[0] }) {
            func place() -> String { Home.place(by: &draw, isTaken: isTaken) }
            let region = details["address-level1"] ?? ""
            return Home(country: Array(own.prefix(2)), region: [region.count < 4 && region == region.uppercased() ? unlike(region, by: &draw) : place()], town: place(), postcode: "", phone: "", isInvented: true)
        }
        let far = all.filter { home in
            (own.map { $0[0] == home.country[0] } ?? (home.country != country)) && theirs.allSatisfy { !(home.region + [home.town]).map(\.folded).contains($0) }
                && Self.start(home.postcode) != start && Self.area(home.phone.replacing("#", with: "0")) != area
        }
        return far.filter { !($0.town.words + $0.region[0].words).contains { isTaken($0.folded) } }.randomElement(using: &draw) ?? far.randomElement(using: &draw)!
    }
    /// A name for a place that this Mac knows none by.
    static func place(by draw: inout some RandomNumberGenerator, isTaken: (String) -> Bool = { _ in false }) -> String { Invented.name(.word, by: &draw) { isTaken($0) || isKnown($0) }.capitalized }
    /// Whether this Mac knows a place, or anything, by that name.
    static func isKnown(_ word: String) -> Bool { cities.contains(word.folded) || Lexicon.isSpelled(word.capitalized) || NLEmbedding.wordEmbedding(for: .english)?.contains(word.folded) == true }
    private static let cities = Set(TimeZone.knownTimeZoneIdentifiers.flatMap { $0.split(separator: "/").dropFirst().flatMap { $0.split(separator: "_") } }.map { String($0).folded })
    /// `real` with another digit for every digit and another letter for every letter, but for the first `keeping` characters.
    static func unlike(_ real: String, keeping: Int = 0, by draw: inout some RandomNumberGenerator) -> String {
        String(real.enumerated().map { index, sign in
            guard index >= keeping, sign.isNumber || sign.isLetter else { return sign }
            let other = (sign.isNumber ? "0123456789" : "ABEGHJLNPRSTWXYZ").filter { String($0) != String(sign).uppercased() }.randomElement(using: &draw)!
            return sign.isLowercase ? Character(other.lowercased()) : other
        })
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
