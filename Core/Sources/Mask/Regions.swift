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
    static let names = Set((states + countries).map { $0[0].folded })

    /// Those of `lines` that are a list of regions to choose from. One or two by themselves may be a Georgia and a Jordan.
    static func listed(in lines: [String]) -> Set<String> {
        let found = Set(lines).filter { names.contains($0.folded) }
        return found.count > 3 ? found : []
    }

    /// The names of `value` in `list`, each with another entry's, whose code isn't a word a page has anyway.
    /// Nil when it isn't on it.
    static func exchanged(_ value: String, among list: [[String]], by draw: inout some RandomNumberGenerator) -> [(String, String)]? {
        guard let real = list.first(where: { $0.contains { $0.folded == value.folded } }) else { return nil }
        let other = list.filter { $0 != real && !["OK", "HI", "IN", "OR", "ME", "NO", "IT", "IS", "AT", "BE", "SO", "TO", "AM", "PM"].contains($0[1]) }.randomElement(using: &draw)!
        return Array(zip(real, other))
    }
}
