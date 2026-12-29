import Foundation
@testable import Mask
import Testing

/// Somebody nobody is, with everything a form may ask.
struct Person {
    let given: String, family: String, email: String, phone: String, street: String, town: String, state: String, postcode: String, born: String, account: String
    var details: [String: String] {
        ["name": "\(given) \(family)", "email": email, "tel": phone, "street-address": street, "address-level2": town, "address-level1": state, "postal-code": postcode, "bday": born]
    }
    /// What may stand nowhere in what Claude gets.
    var secrets: [String] { [email, phone, String(phone.filter(\.isNumber).suffix(7)), street, street.words[1].text, town, postcode, account, String(account.suffix(4)), born, String(born.prefix(4))] }

    init(_ seed: Int) {
        var draw = Seeded(seed)
        (given, family) = Folk.people(1, &draw)[0]
        email = ["\(bare(given)).\(bare(family))@quillmail.test", "\(bare(given))\(Int.random(in: 60...99, using: &draw))@post.test", "skyfox_\(seed)@fenmail.test"][seed % 3]
        phone = ["+44 7911 \(Int.random(in: 100_000...999_999, using: &draw))", "(415) 867-\(Int.random(in: 1000...9999, using: &draw))", "07911 \(Int.random(in: 100_000...999_999, using: &draw))", "+49 151 \(Int.random(in: 10_000_000...99_999_999, using: &draw))"][seed % 4]
        street = "\(Int.random(in: 201...999, using: &draw)) \(["Harrow", "Pilgrim", "Station", "Kestrel", "Wolvercote"].randomElement(using: &draw)!) \(["Lane", "Road", "St", "Avenue"].randomElement(using: &draw)!)"
        town = ["Leeds", "Tacoma", "Wrexham", "Duluth", "Kings Lynn"].randomElement(using: &draw)!
        state = ["CA", "Ohio", "West Yorkshire", "Minnesota"].randomElement(using: &draw)!
        postcode = ["LS6 2AB", "90210", "SW1A 4WW", "55802"].randomElement(using: &draw)!
        born = "\(Int.random(in: 1931...1949, using: &draw))-0\(Int.random(in: 1...9, using: &draw))-0\(Int.random(in: 1...9, using: &draw))"
        account = "\(Int.random(in: 2_000_001...9_999_998, using: &draw))"
    }

    /// The pages of an account: a form that's filled in already, a summary, a letter.
    var pages: [Page] {
        let day = Day(key: born.split(separator: "-").map { "\(Int($0)!)" }.joined(separator: "-"))!, month = Day.long[day.month - 1]
        let two = { (number: Int) in number < 10 ? "0\(number)" : "\(number)" }
        return [
            Page(title: "Your details", lines: [
                Line(.box, "Name", holds: "\(given) \(family)", place: 0, asks: ["name"]), Line(.box, "Email", holds: email, place: 1, asks: ["email"]), Line(.box, "Phone", holds: phone, place: 2, asks: ["tel"]),
                Line(.box, "Address", holds: "\(street)\n\(town)\n\(postcode)", place: 3), Line(.box, "Date of birth", holds: born, place: 4), Line(.box, "Date of birth (MM/DD/YYYY)", holds: "\(two(day.month))/\(two(day.day))/\(day.year!)", place: 5),
                Line(.text, "Account no. \(account)", place: 6), Line(.button, "Save", place: 7),
            ]),
            Page(title: "Order for \(given)", lines: [
                Line(.text, "Deliver to \(given) \(family), \(street), \(town) \(postcode)", place: 0), Line(.text, "Born \(day.day) \(month) \(day.year!)", place: 1), Line(.text, "We'll write to \(email) or call \(phone.filter(\.isNumber))", place: 2),
                Line(.text, "Paid with card ending in \(account.suffix(4))", place: 3), Line(.text, "•••• \(account.suffix(4))", place: 4), Line(.text, "Reference #\(account)", place: 5), Line(.text, "3 items, $1,249.50, Friday 8 January 2027 at 14:30", place: 6),
            ]),
        ]
    }
}

@Suite struct DetailsOfAPerson {
    @Test(arguments: 0..<80) func nothingOfThePersonGetsOutAndWhatClaudeTypesComesBack(seed: Int) async throws {
        let person = Person(seed)
        let key = Key(Errand(ask: "Send the blue kettle to my place, not account \(person.account)", details: person.details, site: "Fenwright Kettles", today: Date(timeIntervalSince1970: 1_798_400_000)), draw: Seeded(seed + 500))
        let told = try await key.told()
        var shown = [told]
        for page in person.pages { shown += try await key.shown(page).told }
        // A number that's drawn may have the year of birth in it.
        let drawn = key.everyMadeUp.filter { $0.count == 8 && $0.allSatisfy(\.isNumber) && $0 != person.account }
        for text in shown { for secret in person.secrets where secret.count > 3 { #expect(!(secret.count == 4 ? drawn.reduce(text) { $0.replacing($1, with: "") } : text).holds(secret), "\(secret) in \(text)") } }
        #expect(shown.contains { $0.contains("3 items, $1,249.50, Friday 8 January 2027 at 14:30") }, "days, times, prices and counts stay")

        // What it was told, typed as told, comes out as the vault has it.
        let given = Dictionary(uniqueKeysWithValues: told.split(separator: "\n").compactMap { line in line.firstRange(of: ": ").map { (String(line[..<$0.lowerBound]), String(line[$0.upperBound...])) } })
        for (label, field) in [("email", "email"), ("phone", "tel"), ("street address", "street-address"), ("town", "address-level2"), ("state or region", "address-level1"), ("postcode", "postal-code"), ("name", "name")] {
            #expect(try await key.real(given[label]!, for: nil) == person.details[field]!, "\(label)")
        }
        let born = Day.found(in: given["born"]!)[0].day, real = Day.found(in: person.born)[0].day
        func two(_ number: Int) -> String { number < 10 ? "0\(number)" : "\(number)" }
        #expect(try await key.real("\(two(born.month))/\(two(born.day))/\(born.year!)", for: nil) == "\(two(real.month))/\(two(real.day))/\(real.year!)")
        #expect(try await key.real("\(two(born.day))/\(two(born.month))/\(born.year!)", for: nil) == "\(two(real.day))/\(two(real.month))/\(real.year!)")
        #expect(try await key.real("\(born.year!)-\(two(born.month))-\(two(born.day))", for: nil) == person.born)
        #expect(try await key.real(Day.long[born.month - 1], for: Line(.box, "Month", place: 0, asks: ["bday-month"])) == Day.long[real.month - 1])
        #expect(try await key.real("\(born.day)", for: Line(.box, "Day", place: 0, asks: ["bday-day"])) == two(real.day))
        // A page that puts the day first means the same birthday.
        let dayFirst = try await key.shown(Page(title: "", lines: [Line(.text, "Born \(two(real.day))/\(two(real.month))/\(real.year!)", place: 0)])).lines[0].words
        #expect(dayFirst == "Born \(two(born.day))/\(two(born.month))/\(born.year!)" || dayFirst == "Born \(two(born.month))/\(two(born.day))/\(born.year!)" && real.day == real.month)
        // The phone number without its brackets is still the phone number.
        #expect(try await key.real(given["phone"]!.filter(\.isNumber), for: nil) == person.phone)
        for (label, made) in given where !["state or region", "born"].contains(label) { #expect(!key.madeUp(in: "x=" + made.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!).isEmpty, "\(label): \(made)") }
    }

    @Test func aDayToChooseStaysThoughSomebodyWasBornOnAnother() async throws {
        let key = Key(Errand(ask: "Book a table", details: ["bday": "1948-01-08"], site: "Marsh Lane Pharmacy", today: Date(timeIntervalSince1970: 1_798_400_000)), draw: Seeded(4))
        let texts = ["Friday 8 January", "Fri 8 Jan 2027", "© 2026 Marsh Lane Pharmacy", "8 January 1948", "Birthday: 8 January", "Your birthday is on Friday 8 January"]
        let shown = try await key.shown(Page(title: "", lines: texts.enumerated().map { Line(.text, $1, place: $0) })).lines.map(\.words)
        #expect(Array(shown[..<3]) == Array(texts[..<3]) && !shown[3...].contains { $0.contains("8 January") && !$0.contains("18") && !$0.contains("28") }, "\(shown)")
    }

    @Test(arguments: 0..<10) func aMadeUpNumberThatTurnsUpForRealHoldsNothingUp(seed: Int) async throws {
        let key = Key(Errand(ask: "Pay with it", site: "", today: .now), draw: Seeded(seed))
        func shown(_ digits: String) async throws -> String { String(try await key.shown(Page(title: "", lines: [Line(.text, "Card ending \(digits)", place: 0)])).lines[0].words.suffix(4)) }
        let made = try await shown("4417"), other = try await shown(made)
        #expect(made != "4417" && other != made)
        #expect(try await key.real("Card ending \(other)", for: nil) == "Card ending \(made)")
    }

    @Test(arguments: ["Friday 8 January 2027 at 14:30", "$1,249.50 for 3 items", "Size 42, 10000 steps, 100 ml", "2026/2027 season, 45 min", "Table for 6 at 19:15", "4.8 (1,204 reviews)", "Room 12, 3rd floor", "£45 · 40 min", "01/09/2027", "09:00–17:30"])
    func daysTimesPricesSizesAndCountsStay(text: String) async throws {
        let key = Key(Errand(ask: "Book it", site: "Fenwright Kettles", today: Date(timeIntervalSince1970: 1_798_400_000)), draw: Seeded(9))
        #expect(try await key.shown(Page(title: "", lines: [Line(.text, text, place: 0)])).lines[0].words == text)
    }

    @Test(arguments: ["h•••@quillmail.test", "Card •••• •••• •••• 4471", "Sent to 07••• ••0123", "Order FW-2024-01934", "IBAN GB29 NWBK 6016 1331 9268 19", "Ask @skyfox.88", "4929 1234 5678 9012", "Tracking 1Z999AA10123456784"])
    func whatOnlyTellsWhoseItIsDoesnt(text: String) async throws {
        let key = Key(Errand(ask: "Book it", site: "Fenwright Kettles", today: Date(timeIntervalSince1970: 1_798_400_000)), draw: Seeded(9))
        let shown = try await key.shown(Page(title: "", lines: [Line(.text, text, place: 0)])).lines[0].words
        for part in text.split(whereSeparator: { !$0.isLetter && !$0.isNumber }) where part.contains(where: \.isNumber) || part == "skyfox" || part == "quillmail" { #expect(!shown.holds(String(part)), "\(shown)") }
    }
}

@Suite struct AlphabeticalOrder {
    @Test(arguments: 0..<30) func aSwappedListStandsInOrder(seed: Int) async throws {
        var draw = Seeded(seed)
        let people = Folk.people(8, &draw).map { "\($0.given) \($0.family)" }.sorted { $0.folded < $1.folded }
        let page = Page(title: "People", lines: [Line(.heading, "People", place: 0)] + people.enumerated().flatMap { [Line(.link, $1, place: 2 * $0 + 1), Line(.text, "Last seen \($0 + 1) days ago", place: 2 * $0 + 2)] })
        let key = Key(Errand(ask: "Message \(people[3])", site: "Mock Messages", today: .now), draw: Seeded(seed + 77))
        let shown = try await key.shown(page)
        let names = shown.lines.filter { $0.kind == .link }.map(\.words)
        #expect(names == names.sorted { $0.folded < $1.folded })
        for (index, line) in shown.lines.enumerated() where line.kind == .link {
            #expect(try await key.real(line.words, for: line) == people[(line.place - 1) / 2])
            #expect(shown.lines[index + 1].place == line.place + 1, "what stands under a name goes with it")
        }
        #expect(shown.lines.compactMap(\.number) == Array(1...8))
    }

    @Test func aListInNoOrderKeepsItsOwn() async throws {
        let page = Page(title: "", lines: ["Tom Baxter", "Dana Price", "Xanthe Ng", "Al Marsh"].enumerated().map { Line(.link, $1, place: $0) })
        #expect(try await Key(Errand(ask: "Message Dana", site: "", today: .now), draw: Seeded(2)).shown(page).lines.map(\.place) == [0, 1, 2, 3])
    }

    /// However many addresses and handles are made of one name, each gets another, and the key doesn't look for one forever.
    @Test(.timeLimit(.minutes(1))) func thereIsAlwaysAnother() async throws {
        let person = Person(3), local = "\(person.given.lowercased()).\(person.family.lowercased())"
        let texts = (0..<12).flatMap { ["\(local)@mail\($0).test", "@\(local)\($0)"] }
        let key = Key(Errand(ask: "Update my address", details: person.details, site: "", today: .now), draw: Seeded(3))
        let shown = try await key.shown(Page(title: "", lines: texts.enumerated().map { Line(.text, "Write to \($1)", place: $0) })).lines.map(\.words)
        #expect(Set(shown).count == texts.count && !shown.contains { $0.holds(person.family) })
        for (index, text) in texts.enumerated() { #expect(try await key.real(shown[index], for: nil) == "Write to \(text)") }
    }

    /// A day there's to choose comes back as that day, whatever anybody's made-up birthday is: never as the real one.
    @Test(arguments: 0..<24) func aDayToChooseNeverComesBackAsABirthday(seed: Int) async throws {
        let calendar = Calendar(identifier: .gregorian), person = Person(seed), today = calendar.date(from: DateComponents(year: 2026, month: seed % 12 + 1, day: 28))!
        let key = Key(Errand(ask: "Book me in", details: person.details, site: "", today: today), draw: Seeded(seed)), format = DateFormatter()
        _ = try await key.told()
        format.locale = Locale(identifier: "en_GB")
        for form in ["EEEE d MMMM", "EEE d MMM", "d MMMM"] {
            format.dateFormat = form
            let days = (1..<(form.hasPrefix("E") ? 365 : 200)).map { format.string(from: calendar.date(byAdding: .day, value: $0, to: today)!) }
            for line in try await key.shown(Page(title: "", lines: days.enumerated().map { Line(.choice, $1, place: $0) })).lines {
                #expect(try await key.real(line.words, for: line) == days[line.place])
                if form.hasPrefix("E") { #expect(line.words == days[line.place]) }
            }
        }
        let born = try #require(try await key.told().split(separator: "\n").last { $0.hasPrefix("born: ") })
        #expect(try await key.real(String(born), for: nil).contains(Day(key: person.born)!.year!.description))
    }

    /// Claude has to reason about an address: its country, region, town, postcode and phone number are of one place, and none
    /// is the person's but the country, where there's a made-up home in it. Typed as told, each comes out as the vault has it, however the vault writes it.
    @Test(arguments: 0..<60) func aMadeUpAddressHoldsTogether(seed: Int) async throws {
        let homes = [
            ["tel": "07700 900314", "address-level2": "Saltmere", "address-level1": "Cheshire", "postal-code": "SK9 4QT", "country": "GB", "country-name": "United Kingdom"],
            ["tel": "4158671234", "address-level2": "Fresno", "address-level1": "CA", "postal-code": "93650", "country": "US"], ["tel": "(415) 867-1234", "address-level1": "Ohio", "postal-code": "44101-2345", "country-name": "USA"],
            ["tel": "+1 613 867 1234", "address-level2": "Ottawa", "address-level1": "Ontario", "postal-code": "K1A 0B1", "country": "CA"],
            ["address-level2": "Leith", "postal-code": "EH6 6AB", "country-name": "Scotland"], ["address-level1": "AL", "postal-code": "35203", "tel": "+1 (205) 867-1234"],
        ]
        let details = homes[seed % homes.count].merging(["street-address": "14 Quarry Lane"]) { one, _ in one }, key = Key(Errand(ask: "Order a kettle", details: details, site: "Fenwright Kettles", today: .now), draw: Seeded(seed))
        var given: [String: String] = [:]
        for line in try await key.told().split(separator: "\n") { if let colon = line.firstRange(of: ": ") { given[String(line[..<colon.lowerBound])] = String(line[colon.upperBound...]) } }
        func fits(_ made: String?, _ form: String) -> Bool {
            guard let made else { return true }
            return made.count == form.count && zip(made, form).allSatisfy { one, sign in sign == "#" ? one.isNumber : sign == "@" ? one.isLetter : one == sign }
        }
        let near = Home.all.filter { home in
            guard given["town"].map({ $0 == home.town }) ?? true, given["state or region"].map(home.region.contains) ?? true, given["country"].map { Regions.country($0)! == home.country } ?? true else { return false }
            return fits(given["postcode"], home.postcode) && fits(given["phone"], home.phone)
        }
        #expect(near.count > 0, "\(given)")
        let labels = ["phone": "tel", "town": "address-level2", "state or region": "address-level1", "postcode": "postal-code"]
        for (label, field) in labels { if let made = given[label], let real = details[field] {
            #expect(made != real)
            #expect(try await key.real(made, for: nil) == real, "\(label): \(made)")
        } }
        let country = try #require(given["country"] ?? near.first?.country[0]), its: [String] = ["country", "country-name"].compactMap { details[$0] }
        let isTold = !its.isEmpty && ["GB", "US", "CA"].contains(Regions.country(its[0])![1]) && its != ["Scotland"]
        #expect(isTold ? Regions.country(country)! == Regions.country(its[0])! : !its.contains(country))
        if !its.isEmpty { #expect(its.contains(try await key.real(country, for: nil))) }
        let page = try await key.shown(Page(title: "", lines: [Line(.text, "Delivery to \(details["address-level2"] ?? "you"), \(details["postal-code"]!)", place: 0), Line(.text, "Within the UK", place: 1), Line(.text, "Ships to the USA only", place: 2)])).lines.map(\.words)
        #expect(!page[0].holds(details["postal-code"]!) && page[0].contains(given["postcode"]!), "\(page)")
        // Whoever is told they live there reads so, and nobody else.
        for (line, code) in [(page[1], "GB"), (page[2], "US")] {
            let isTheirs = its.contains { Regions.country($0)?[1] == code }
            if isTold { #expect(["Within the UK", "Ships to the USA only"].contains(line) || !isTheirs, "\(line)"); continue }
            #expect(!line.contains(covered) && (its.isEmpty || line.has(near[0].country[0]) == isTheirs), "\(page) \(given)")
        }
    }

    /// Claude may know the country the person lives in, by any of its names, and no other: not where somebody else lives or
    /// where the person did, nor what's finer than a country.
    @Test(arguments: [("GB", "the UK", "Scotland"), ("United States", "the USA", "Ohio"), ("Canada", "Canada", "Ontario")], 0..<8) func onlyTheirOwnCountryIsTold(home: (says: String, called: String, finer: String), seed: Int) async throws {
        let errand = Errand(ask: "Send a kettle to \(home.called). My brother Jonas lives in Norway.", notes: ["I grew up in Portugal.", "Mum moved to \(home.finer)."], details: ["country": home.says, "tel": "07700 900314"], site: "Fenwright Kettles", today: .now)
        let key = Key(errand, picker: Scripted(bears: ["Portugal", "moved"]), draw: Seeded(seed)), told = try await key.told()
        #expect(told.contains("Send a kettle to \(home.called).") && told.contains("country: \(home.says)"), "\(told)")
        for other in ["Norway", "Portugal", home.finer] { #expect(!told.has(other), "\(told)") }
        #expect(try await key.real(told, for: nil).contains("Jonas lives in Norway"), "\(told)")
        let page = Page(title: "", lines: ["Albania", "Canada", "France", "Norway", "Portugal", "United Kingdom", "United States"].enumerated().map { Line(.choice, $1, place: $0) }), shown = try await key.shown(page).lines.map(\.words)
        for one in ["Canada", "United Kingdom", "United States"] where Regions.country(one) == Regions.country(home.says) { #expect(shown.contains(one), "\(shown)") }
        #expect(!shown.contains { $0.contains(covered) } && Set(shown).count == 7, "\(shown)")
        #expect(key.madeUp(in: "country=\(home.says)").isEmpty)
    }

    /// Nothing finer than the country is told, however the vault says it, and no other shares a word with what it stands for.
    @Test func whichCountryMayBeTold() {
        #expect(Regions.own(["country": "GB", "country-name": "UK"])?.first == "United Kingdom" && Regions.own(["country-name": "canada"])?.first == "Canada")
        for details in [["country": "GB", "country-name": "Scotland"], ["country": "England"], ["country": "Northern Ireland"], [:]] { #expect(Regions.own(details) == nil, "\(details)") }
        var draw = Seeded(1)
        for _ in 0..<2000 { #expect(!Regions.exchanged("Samoa", among: Regions.countries, by: &draw)![0].1.has("Samoa")) }
    }

    /// However somebody else's country is written, it's hidden and comes back. Of "Cocos (Keeling) Islands" a word still shows.
    @Test func anothersCountryIsHidden() async throws {
        let written = ["Trinidad and Tobago", "Trinidad & Tobago", "Côte d'Ivoire", "Northern Ireland", "the Czech Republic", "the Netherlands", "Holland", "Ivory Coast", "Myanmar", "Hong Kong", "the UAE", "South Korea", "Val d’Isère", "L’Aquila"]
        let few = Regions.countries.map { $0[0] }.filter { !["GB", "CC"].contains(Regions.country($0)![1]) }.enumerated().filter { $0.offset % 6 == 0 || !$0.element.allSatisfy(\.isLetter) }.map(\.element)
        for (index, country) in (few + written).enumerated() {
            let ask = "Send a kettle to my brother Jonas in \(country)", key = Key(Errand(ask: ask, details: ["country": "GB"], site: "Fenwright Kettles", today: .now), picker: Scripted(), draw: Seeded(index)), told = try await key.told()
            #expect(!country.words.contains { $0.text.count > 3 && !["Islands", "South", "North", "Northern", "Island", "Southern"].contains($0.text) && told.has($0.text) } && !told.contains(covered), "\(country): \(told)")
            let back = try await key.real(told, for: nil)
            #expect(back.folded.replacing(" & ", with: " and ").hasPrefix(ask.folded.replacing(" & ", with: " and ")), "\(told) \(back)")
        }
    }

    /// The made-up home is far from the real one, though in the same country.
    @Test(arguments: 0..<60) func aMadeUpHomeIsNotNextDoor(seed: Int) {
        var draw = Seeded(seed)
        let real = Home.all[seed % Home.all.count], details = ["country": real.country[1], "address-level1": real.region[seed / 30], "address-level2": real.town, "tel": real.phone.replacing("#", with: "7"), "postal-code": real.postcode.replacing("#", with: "3").replacing("@", with: "H")]
        for field in details.keys where field != "country" {
            let home = Home.drawn(insteadOf: details.filter { ["country", field].contains($0.key) }, by: &draw) { _ in false }
            #expect(home.country == real.country && (field != "address-level2" || home.town != real.town) && (field != "address-level1" || home.region != real.region), "\(field) \(home)")
            #expect(home.phone.prefix(5) != real.phone.prefix(5) || field != "tel")
            #expect(home.postcode.prefix(2) != real.postcode.prefix(2) || field != "postal-code")
        }
    }

    /// In a country without a made-up home of its own the country is told, the places are nobody's, and a postcode or phone number is as
    /// theirs is written, with every digit and letter another.
    @Test(arguments: [["country": "NO", "address-level2": "Bergen", "postal-code": "5003", "tel": "22 12 34 56"], ["country-name": "Australia", "address-level2": "Newcastle", "address-level1": "NSW", "postal-code": "2300", "tel": "0412 345 678"],
                      ["country": "Netherlands", "address-level2": "Utrecht", "postal-code": "3511 AB", "tel": "+31 6 12345678"], ["country": "DE", "address-level2": "Bremen", "address-level1": "Bremen", "postal-code": "28195", "tel": "+49 421 3610"],
                      ["country": "Japan", "address-level2": "Nara", "postal-code": "630-8001", "tel": "0742-22-1101"], ["country": "Ireland", "address-level2": "Galway", "postal-code": "H91 E2K3", "tel": "091 536 400"]], 0..<4)
    func aHomeInAnyOtherCountry(details: [String: String], seed: Int) async throws {
        let details = details.merging(["street-address": "14 Quarry Lane", "country": details["country"] ?? details["country-name"]!]) { one, _ in one }, key = Key(Errand(ask: "Order a kettle", details: details, site: "Fenwright", today: .now), draw: Seeded(seed)), told = try await key.told()
        var given: [String: String] = [:]
        for line in told.split(separator: "\n") { if let colon = line.firstRange(of: ": ") { given[String(line[..<colon.lowerBound])] = String(line[colon.upperBound...]) } }
        #expect(given["country"] == details["country"], "\(told)")
        for (label, field) in ["phone": "tel", "town": "address-level2", "state or region": "address-level1", "postcode": "postal-code", "street address": "street-address"] {
            guard let real = details[field] else { continue }
            let made = try #require(given[label])
            let back = try await key.real(made, for: nil)
            #expect(back == real, "\(label) \(made) \(back)")
            if ["tel", "postal-code"].contains(field) {
                #expect(made.count == real.count && zip(made, real).dropFirst().allSatisfy { $0.isNumber == $1.isNumber && $0.isLetter == $1.isLetter && ($0 != $1 || !$0.isNumber && !$0.isLetter) }, "\(real) \(made)")
            } else { for word in made.words where word.isLetters && word.text.count > 3 && !["Lane", "Road", "Street", "Avenue"].contains(word.text) { #expect(!Home.isKnown(word.text), "\(word.text)") } }
        }
        // The very number at the gate, which may be somebody's.
        #expect(key.madeUp(in: "tel=" + given["phone"]!.filter(\.isNumber)) != [] && key.madeUp(in: "tel=" + details["tel"]!.filter(\.isNumber)).isEmpty)
    }

    /// The person's own street without a number in front, whole and in its parts, is the same made-up one in the errand and on a page.
    @Test(arguments: ["The Old Forge, Mill Lane", "Rose Cottage, Ballyhale", "Midori Heights 402, 3-1 Honmachi", "Rosehip Barn"]) func aStreetWithoutANumber(street: String) async throws {
        let key = Key(Errand(ask: "Order a kettle", details: ["street-address": street, "country": "GB"], site: "Fenwright", today: .now), draw: Seeded(2)), told = try await key.told()
        let made = try #require(told.split(separator: "\n").first { $0.hasPrefix("street address: ") }).dropFirst("street address: ".count), parts = street.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        let shown = try await key.shown(Page(title: "", lines: ["Deliver to \(street)", parts[0]].enumerated().map { Line(.text, $1, place: $0) })).lines.map(\.words)
        #expect(shown[0] == "Deliver to \(made)" && !parts.contains { part in told.contains(part) || shown.contains { $0.contains(part) } }, "\(told) \(shown)")
        #expect(try await key.real(String(made), for: nil) == street)
    }

    /// A child's birthday, one without its year, and other ways to write one; a day there's to choose stays.
    @Test(arguments: 0..<8) func everyBirthdayIsHidden(seed: Int) async throws {
        let today = Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 12, day: 28))!, key = Key(Errand(ask: "Book a table", notes: [], site: "Fenn", today: today), draw: Seeded(seed))
        let lines = ["Tom, born 25 October 2014", "Tom, 25-Oct-2001", "Joy's birthday, 7 December", "Date of birth: 03/02/2019", "Open on 7 December", "Next free: 12-Jan-2027", "Posted 14 May 2024"]
        let shown = try await key.shown(Page(title: "", lines: lines.enumerated().map { Line(.text, $1, place: $0) })).lines.map(\.words)
        #expect(!shown[0].contains("25 October") && !shown[1].contains("25-Oct") && !shown[2].contains("7 December") && !shown[3].contains("03/02/2019") && Array(shown[4...]) == Array(lines[4...]), "\(shown)")
        let year = Int(shown[0].suffix(4))!
        #expect(2013...2014 ~= year, "a child stays one: \(shown[0])")
        #expect(try await key.real(shown[0], for: nil).hasSuffix("born 25 October 2014"))
        #expect(try await Key(Errand(ask: "Book a hall for Joy's birthday, 7 December", site: "Fenn", today: today), draw: Seeded(seed)).told().contains("7 December"))
    }

    /// Others' places: a box at the post office, and a postcode of another country before its town.
    @Test func othersPlaces() async throws {
        let lines = ["Leave it at P.O. Box 179", "Storgatan 81, 352 22 Växjö", "Kerkstraat 9, 8095 NZ Zwolle", "Elm St, Great Neck, NY 11023"], shown = try await Key(Errand(ask: "Order a kettle", details: ["country": "US", "postal-code": "44106"], site: "Fenn", today: .now), draw: Seeded(3)).shown(Page(title: "", lines: lines.enumerated().map { Line(.text, $1, place: $0) })).lines.map(\.words)
        #expect(!shown[0].contains("179") && !shown[1].contains("352 22") && !shown[2].contains("8095") && !shown[3].contains("11023") && shown[3].wholeMatch(of: /.*\D\d{5}/) != nil, "\(shown)")
        let told = try await Key(Errand(ask: "Order a kettle", details: ["address-level1": "NB", "address-level2": "Moncton", "country": "Canada"], site: "Fenn", today: .now), draw: Seeded(3)), made = try await told.told()
        let its = try await told.shown(Page(title: "", lines: [Line(.text, "Moncton, NB", place: 0)])).lines[0].words
        #expect(!its.contains("NB") && !its.contains("Moncton") && !made.contains("Moncton") && !made.contains(": NB"), "\(its) \(made)")
    }

    /// With its country's code or without, in groups or in one, it's the same phone.
    @Test func aPhoneIsTheSameHoweverItsWritten() async throws {
        let ways = ["+1 (415) 867-1234", "4158671234", "415-867-1234", "14158671234"], key = Key(Errand(ask: "Order a kettle", details: ["tel": ways[0]], site: "", today: .now), draw: Seeded(1))
        let told = try await key.told(), shown = try await key.shown(Page(title: "", lines: ways.enumerated().map { Line(.text, "Call \($1)", place: $0) })).lines.map { $0.words.dropFirst(5) }
        #expect(Set(shown).count == 1 && told.contains(shown[0]), "\(shown)")
    }

    /// What stands for a card's last digits is never a year, nor a number that's on the page.
    @Test func aCardsEndingIsNoYear() async throws {
        let numbers = (0..<900).map { 3000 + $0 * 7 }, lines = numbers.map { Line(.text, "Card ending in \($0)", place: $0) } + [Line(.text, "© 2026 Fenwright Kettles", place: 1), Line(.text, "Room 9402", place: 2)]
        let key = Key(Errand(ask: "Order a kettle", site: "Fenwright Kettles", today: .now), draw: Seeded(3)), shown = try await key.shown(Page(title: "", lines: lines)).lines
        for line in shown {
            #expect(!line.words.contains(/ending in (19|20)|ending in 9402/), "\(line.words)")
            #expect(try await key.real(line.words, for: line) == lines.first { $0.place == line.place }!.words)
        }
    }

    /// A page may have more phone numbers and postcodes than are kept for fiction.
    @Test(arguments: [2, 4]) func thereIsAlwaysAnotherNumber(seed: Int) async throws {
        let lines = (0..<1500).map { Line(.text, "(415) \(200 + $0 / 100) \(1000 + $0 * 5), 9\(1000 + $0) CA", place: $0) }
        let shown = try await Key(Errand(ask: "Order a kettle", site: "Fenwright Kettles", today: .now), draw: Seeded(seed)).shown(Page(title: "", lines: lines)).lines
        // A home in America has the fewest.
        #expect(shown[0].words.contains("555-01") && Set(shown.map(\.words)).count == lines.count)
    }
}
