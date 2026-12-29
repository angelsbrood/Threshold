import Foundation

/// Where a person lives, as far as lists offer it. A made-up one has to be on the list too, so two of a
/// list are exchanged.
enum Regions {
    static let states: [[String]] = {
        let names = "Alabama Alaska Arizona Arkansas California Colorado Connecticut Delaware Florida Georgia Hawaii Idaho Illinois Indiana Iowa Kansas Kentucky Louisiana Maine Maryland Massachusetts Michigan Minnesota Mississippi Missouri Montana Nebraska Nevada New_Hampshire New_Jersey New_Mexico New_York North_Carolina North_Dakota Ohio Oklahoma Oregon Pennsylvania Rhode_Island South_Carolina South_Dakota Tennessee Texas Utah Vermont Virginia Washington West_Virginia Wisconsin Wyoming"
        let codes = "AL AK AZ AR CA CO CT DE FL GA HI ID IL IN IA KS KY LA ME MD MA MI MN MS MO MT NE NV NH NJ NM NY NC ND OH OK OR PA RI SC SD TN TX UT VT VA WA WV WI WY"
        return zip(names.split(separator: " "), codes.split(separator: " ")).map { [String($0).replacing("_", with: " "), String($1)] }
    }()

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
    /// nothing finer, so not "Scotland". Nil too where there's no made-up home in it.
    static func own(_ details: [String: String]) -> [String]? {
        let said = ["country", "country-name"].compactMap { details[$0] }
        guard let country = said.first.flatMap(country), Home.all.contains(where: { $0.country == country }) else { return nil }
        let names = country + (alsoCalled[country[1]] ?? []).filter { !nations.contains($0) }
        return said.allSatisfy { said in names.contains { $0.folded == said.folded } } ? names : nil
    }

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
        let far = all.filter { home in
            (own.map { $0[0] == home.country[0] } ?? (home.country != country)) && theirs.allSatisfy { !(home.region + [home.town]).map(\.folded).contains($0) }
                && Self.start(home.postcode) != start && Self.area(home.phone.replacing("#", with: "0")) != area
        }
        return far.filter { !($0.town.words + $0.region[0].words).contains { isTaken($0.folded) } }.randomElement(using: &draw) ?? far.randomElement(using: &draw)!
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
