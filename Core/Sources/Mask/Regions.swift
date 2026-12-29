import Foundation
import NaturalLanguage

/// Where a person lives, as far as lists offer it.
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

    private static let languages = Set(Locale.availableIdentifiers.compactMap { Locale(identifier: $0).language.languageCode?.identifier }.compactMap { Locale(identifier: "en_US").localizedString(forLanguageCode: $0)?.folded })
    private static let starts = Set(names.flatMap(\.words).map(\.folded).filter { $0.count > 3 }.map { $0.prefix(3) })
    /// Whether `word` may say where somebody is from: a language, or what begins as a country does, "Brazilian".
    static func mayBePeople(_ word: Word) -> Bool { word.isCapitalized && !names.contains(word.folded) && (languages.contains(word.folded) || word.folded.count > 4 && starts.contains(word.folded.prefix(3))) }
}
