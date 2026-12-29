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

        for name in ["full name", "email", "phone", "street address", "town", "postcode", "birthday"] { #expect(shown.dropFirst().contains { $0.contains("[\(name)]") }, "\(name) \(shown)") }

        // Named as told, each comes out as the vault has it, by itself and among other words.
        for (name, field) in [("email", "email"), ("phone", "tel"), ("street address", "street-address"), ("town", "address-level2"), ("state or region", "address-level1"), ("postcode", "postal-code"), ("full name", "name")] {
            #expect(told.contains("[\(name)]"))
            #expect(try await key.real("Send it to [\(name)], please", for: nil) == "Send it to \(person.details[field]!), please", "\(name)")
            #expect(key.madeUp(in: "x=" + "[\(name)]".addingPercentEncoding(withAllowedCharacters: .alphanumerics)!) == ["[\(name)]"])
        }
        let day = Day.found(in: person.born)[0].day, month = Day.long[day.month - 1], two = { (number: Int) in number < 10 ? "0\(number)" : "\(number)" }
        for (sample, real) in [("31/12/1999", "\(two(day.day))/\(two(day.month))/\(day.year!)"), ("12/31/1999", "\(two(day.month))/\(two(day.day))/\(day.year!)"), ("1999-12-31", person.born), ("31.12.99", "\(two(day.day)).\(two(day.month)).\(day.year! % 100)"), ("DD-MM-YYYY", "\(two(day.day))-\(two(day.month))-\(day.year!)"),
                               ("December 31, 1999", "\(month) \(day.day), \(day.year!)"), ("31 Dec 1999", "\(day.day) \(month.prefix(3)) \(day.year!)"), ("31", two(day.day)), ("December", month), ("1999", "\(day.year!)")] {
            #expect(try await key.real("[birthday as \(sample)]", for: nil) == real, "\(sample)")
        }
        for (part, real) in ["bday-day": two(day.day), "bday-month": two(day.month), "bday-year": "\(day.year!)"] { #expect(try await key.real("[birthday]", for: Line(.box, "", place: 0, asks: [part])) == real) }
        // A sample that may be read two ways says no form.
        await #expect(throws: Key.Refusal.hasNoSuch) { try await key.real("[birthday as 01/02/1990]", for: nil) }
    }

    @Test func aDayToChooseStaysThoughSomebodyWasBornOnAnother() async throws {
        let key = Key(Errand(ask: "Book a table", details: ["bday": "1948-01-08"], site: "Marsh Lane Pharmacy", today: Date(timeIntervalSince1970: 1_798_400_000)), draw: Seeded(4))
        let texts = ["Friday 8 January", "Fri 8 Jan 2027", "© 2026 Marsh Lane Pharmacy", "8 January 1948", "Birthday: 8 January", "Your birthday is on Friday 8 January"]
        let shown = try await key.shown(Page(title: "", lines: texts.enumerated().map { Line(.text, $1, place: $0) })).lines.map(\.words)
        #expect(Array(shown[..<3]) == Array(texts[..<3]) && !shown[3...].contains { $0.contains("8 January") && !$0.contains("18") && !$0.contains("28") }, "\(shown)")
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
    /// A list by the alphabet stands in the order of its labels' numbers, which were drawn: where somebody stands says nothing.
    @Test(arguments: 0..<30) func aHiddenListStandsInTheOrderOfItsNumbers(seed: Int) async throws {
        var draw = Seeded(seed)
        let people = Folk.people(8, &draw).map { "\($0.given) \($0.family)" }.sorted { $0.folded < $1.folded }
        let page = Page(title: "People", lines: [Line(.heading, "People", place: 0)] + people.enumerated().flatMap { [Line(.link, $1, place: 2 * $0 + 1), Line(.text, "Last seen \($0 + 1) days ago", place: 2 * $0 + 2)] })
        let key = Key(Errand(ask: "Message \(people[3])", site: "Mock Messages", today: .now), draw: Seeded(seed + 77))
        let shown = try await key.shown(page)
        let names = shown.lines.filter { $0.kind == .link }.map(\.words)
        #expect(names == names.sorted { $0.compare($1, options: .numeric) == .orderedAscending })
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
        #expect(try await key.real("[birthday]", for: nil).contains(Day(key: person.born)!.year!.description))
    }

    /// Where the person lives stays home too, by any of the country's names, and where others live is another country's name. A list of all countries stays as the
    /// site has it, but which of them is chosen isn't shown: a name in it would tell by what's missing.
    @Test(arguments: [("GB", "the UK", "Scotland"), ("United States", "the USA", "Ohio"), ("Canada", "Canada", "Ontario"), ("Portugal", "Portugal", "Bergen")], 0..<4) func theCountryStaysHomeToo(home: (says: String, called: String, other: String), seed: Int) async throws {
        let errand = Errand(ask: "Send a kettle to \(home.called). My brother Jonas lives in Norway.", notes: ["I grew up in Peru."], details: ["country": home.says, "tel": "07700 900314"], site: "Fenwright Kettles", today: .now)
        let key = Key(errand, picker: Scripted(bears: ["Peru"]), draw: Seeded(seed)), told = try await key.told()
        #expect(told.contains("[country]") && told.contains("[phone]"), "\(told)")
        for other in ["Norway", "Peru", home.says, home.called.replacing("the ", with: "")] { #expect(!told.has(other), "\(told)") }
        #expect(try await key.real(told, for: nil).contains("Jonas lives in Norway"), "\(told)")
        let all = ["Albania", "Canada", "France", "Portugal", "United Kingdom", "United States"], theirs = Regions.country(home.says)![0]
        let page = Page(title: "", lines: all.enumerated().map { Line(.choice, $1, question: "Country", group: 1, isOn: $1 == theirs, place: $0) } + [Line(.text, "Ships within \(home.called)", place: 8), Line(.link, theirs, place: 9)]), shown = try await key.shown(page).lines
        #expect(shown[..<6].contains { $0.words == theirs } && Set(shown[..<6].map(\.words)).count == 6 && !shown[..<6].contains { $0.isOn == true } && shown[6].words.contains("[country") && shown[7].words.hasPrefix("[country") && shown.last!.words.hasPrefix("What's chosen in the list above is [country"), "\(shown.map(\.words))")
        for line in shown.dropLast() { #expect(try await key.real(line.words, for: line) == page.lines.first { $0.place == line.place }!.words) }
        #expect(try await key.real("[country]", for: shown[1]) == (home.says == "GB" ? theirs : home.says))
        #expect(key.madeUp(in: "country=\(theirs)").isEmpty)
    }

    /// A state that's one of two on offer has a label, and so has the other, and a code only where it is one: "OK" isn't Oklahoma.
    @Test func aStateStaysHomeToo() async throws {
        let key = Key(Errand(ask: "Order a kettle", details: ["address-level1": "OK", "address-level2": "Tulsa", "postal-code": "74103"], site: "Fenn", today: .now), draw: Seeded(1))
        let shown = try await key.shown(Page(title: "", lines: ["OK, got it", "Tulsa, OK 74103", "Oklahoma residents pay tax", "TULSA"].enumerated().map { Line(.text, $1, place: $0) } + [Line(.choice, "Ohio", place: 4), Line(.choice, "Oklahoma", isOn: true, place: 5)])).lines.map(\.words)
        #expect(shown == ["OK, got it", "[town], [state or region] [postcode]", "[state or region as form 2] residents pay tax", "[town]", shown[4], "[state or region as form 2]"] && shown[4].hasPrefix("["), "\(shown)")
        #expect(try await key.real("Oklahoma: [state or region as form 2], and in short [state or region]", for: nil) == "Oklahoma: Oklahoma, and in short OK")
    }

    /// In whichever country, each detail is only named, shows by its name wherever a page has it, and is written in as the vault has it.
    @Test(arguments: [["country": "NO", "address-level2": "Bergen", "postal-code": "5003", "tel": "22 12 34 56"], ["country-name": "Australia", "address-level2": "Newcastle", "address-level1": "NSW", "postal-code": "2300", "tel": "0412 345 678"],
                      ["country": "Netherlands", "address-level2": "Utrecht", "postal-code": "3511 AB", "tel": "+31 6 12345678"], ["country": "DE", "address-level2": "Bremen", "address-level1": "Bremen", "postal-code": "28195", "tel": "+49 421 3610"],
                      ["country": "Japan", "address-level2": "Nara", "postal-code": "630-8001", "tel": "0742-22-1101", "street-address": "Midori Heights 402, 3-1 Honmachi"], ["country": "Ireland", "address-level2": "Galway", "postal-code": "H91 E2K3", "tel": "091 536 400", "street-address": "The Old Forge, Mill Lane"],
                      ["country": "GB", "postal-code": "SK9 4QT", "street-address": "Rosehip Barn"], ["country": "US", "address-level1": "Ohio", "postal-code": "44101-2345", "tel": "(415) 867-1234", "street-address": "14 Quarry Lane\nFlat 3"], ["country": "CA", "address-level1": "NB", "address-level2": "Moncton", "postal-code": "K1A 0B1"]])
    func everyDetailIsOnlyNamed(details: [String: String]) async throws {
        let names = Dictionary(State.told.map { ($0.0, $0.1) }) { one, _ in one }, key = Key(Errand(ask: "Order a kettle", details: details, site: "Fenwright", today: .now), draw: Seeded(1)), told = try await key.told()
        let fields = details.keys.sorted(), shown = try await key.shown(Page(title: "", lines: fields.enumerated().flatMap { [Line(.text, "It's \(details[$1]!.replacing("\n", with: ", ")).", place: 2 * $0), Line(.box, "", holds: details[$1], place: 2 * $0 + 1)] })).lines
        // A code by itself in a sentence may be any word.
        for (index, field) in fields.enumerated() where details[field]!.count > 2 {
            let name = "[\(names[field]!)]"
            #expect(told.contains(name) && !told.contains(details[field]!), "\(told)")
            // Of two lines each has its name.
            let its = details[field]!.contains("\n") ? "[address line 1], [address line 2]" : name
            #expect(shown[2 * index].words == "It's \(field == "address-level1" && details[field] == details["address-level2"] ? shown[2 * index].words.dropFirst(5) : "\(its).")", "\(field): \(shown[2 * index].words)")
            #expect(try await key.real(name, for: nil) == details[field]!.replacing("\n", with: ", "))
        }
        #expect(!shown.contains { line in fields.contains { details[$0]!.count > 2 && (line.words + (line.holds ?? "")).contains(details[$0]!) } }, "\(shown.map(\.words))")
        if let code = details["country"], code.count == 2 { #expect(try await key.real("[country]", for: nil) == Regions.country(code)![0]) }
        for part in details["street-address"]?.split(whereSeparator: { ",\n".contains($0) }).map({ $0.trimmingCharacters(in: .whitespaces) }) ?? [] where part.words.count > 1 {
            let title = try await key.shown(Page(title: part, lines: [])).title
            #expect(title.replacing(/\[[^\]]*\]/, with: "").words.isEmpty, "\(part): \(title)")
        }
    }

    /// What Claude wrote for a part of a birthday stands in that box, and not the part. A name home has nothing for goes nowhere, and one that was left over is found at the gate, but not a box of the site's own that's called so.
    @Test func whatClaudeNamedStaysAName() async throws {
        let key = Key(Errand(ask: "Join [as a guest]", details: ["bday": "1948-01-08", "name": "Ana de la Cruz"], site: "Fenn", today: .now), draw: Seeded(1)), told = try await key.told()
        #expect(told.hasSuffix("[full name], [given name], [family name], [birthday]"), "\(told)")
        var line = Line(.box, "Day", place: 0)
        #expect(try await key.real("[birthday as 31]", for: line) == "08")
        line.holds = "08"
        let shown = try await key.shown(Page(title: "Hi Ana", lines: [line, Line(.box, "How many", holds: "08", place: 1), Line(.text, "Ana de la Cruz", place: 2), Line(.text, "Cruz, Ana", place: 3)]))
        #expect(shown.lines.map(\.holds) == ["[birthday as 31]", "08", nil, nil] && shown.title == "Hi [given name]" && shown.lines[3].words == "[part 3 of family name], [given name]", "\(shown)")
        #expect(try await key.real("[Family name], [as a guest]", for: nil) == "de la Cruz, [as a guest]")
        for unknown in ["[phone number]", "Call me on [phone]"] { await #expect(throws: Key.Refusal.hasNoSuch) { try await key.real(unknown, for: nil) } }
        #expect(key.madeUp(in: "note=Born+%5Bbirthday+as+31%2F12%2F1999%5D") == ["[birthday]"] && key.madeUp(in: "user[birthday]=1948-01-08&user%5Bfull%20name%5D=Ana").isEmpty)
    }

    /// However somebody else's country is written, it's hidden and comes back. Of "Cocos (Keeling) Islands" a word still shows.
    @Test func anothersCountryIsHidden() async throws {
        let written = ["Trinidad and Tobago", "Trinidad & Tobago", "Côte d'Ivoire", "Northern Ireland", "the Czech Republic", "the Netherlands", "Holland", "Ivory Coast", "Myanmar", "Hong Kong", "the UAE", "South Korea", "Val d’Isère", "L’Aquila"]
        let few = Regions.countries.map { $0[0] }.filter { !["GB", "CC"].contains(Regions.country($0)![1]) }.enumerated().filter { $0.offset % 6 == 0 || !$0.element.allSatisfy(\.isLetter) }.map(\.element)
        for (index, country) in (few + written).enumerated() {
            let ask = "Send a kettle to my brother Jonas in \(country)", key = Key(Errand(ask: ask, details: ["country": "GB"], site: "Fenwright Kettles", today: .now), picker: Scripted(), draw: Seeded(index)), told = try await key.told()
            #expect(!country.words.contains { $0.text.count > 3 && !["Islands", "South", "North", "Northern", "Island", "Southern"].contains($0.text) && told.has($0.text) }, "\(country): \(told)")
            let back = try await key.real(told, for: nil)
            #expect(back.folded.replacing(" & ", with: " and ").hasPrefix(ask.folded.replacing(" & ", with: " and ")), "\(told) \(back)")
        }
    }

    /// A child's birthday, one without its year, and other ways to write one; a day there's to choose stays.
    @Test(arguments: 0..<8) func everyBirthdayIsHidden(seed: Int) async throws {
        let today = Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 12, day: 28))!, key = Key(Errand(ask: "Book a table", notes: [], site: "Fenn", today: today), draw: Seeded(seed))
        let lines = ["Tom, born 25 October 2014", "Tom, 25-Oct-2001", "Joy's birthday, 7 December", "Date of birth: 03/02/2019", "Open on 7 December", "Next free: 12-Jan-2027", "Posted 14 May 2024"]
        let shown = try await key.shown(Page(title: "", lines: lines.enumerated().map { Line(.text, $1, place: $0) })).lines.map(\.words)
        #expect(!shown[0].contains("25 October") && !shown[1].contains("25-Oct") && !shown[2].contains("7 December") && !shown[3].contains("03/02/2019") && Array(shown[4...]) == Array(lines[4...]), "\(shown)")
        for (text, line) in zip(shown, lines) { #expect(try await key.real(text, for: nil) == line) }
        #expect(try await Key(Errand(ask: "Book a hall for Joy's birthday, 7 December", site: "Fenn", today: today), draw: Seeded(seed)).told().contains("7 December"))
    }

    /// Others' places: a box at the post office, and a postcode of another country before its town.
    @Test func othersPlaces() async throws {
        let lines = ["Leave it at P.O. Box 179", "Storgatan 81, 352 22 Växjö", "Kerkstraat 9, 8095 NZ Zwolle", "Elm St, Great Neck, NY 11023"], shown = try await Key(Errand(ask: "Order a kettle", details: ["country": "US", "postal-code": "44106"], site: "Fenn", today: .now), draw: Seeded(3)).shown(Page(title: "", lines: lines.enumerated().map { Line(.text, $1, place: $0) })).lines.map(\.words)
        #expect(!shown[0].contains("179") && !shown[1].contains("352 22") && !shown[2].contains("8095") && !shown[3].contains("11023"), "\(shown)")
    }

    /// With its country's code or without, in groups or in one, it's the same phone.
    /// An address is known by how it's built, whatever country it's in: something with a number, and after it a code beside a town.
    @Test(arguments: [
        ("6/88 Ocean Pde, Ballarat VIC 3350", ["6/88", "Ocean", "3350"]), ("Rose Cottage, Ballyhale, R95 X2C1 Kilkenny", ["R95", "X2C1"]), ("Leave with Kasia at 16 Wattle Grove, 3350 Ballarat", ["16", "Wattle", "3350"]),
        ("ul. Długa 79/8, 31-147 Kraków", ["Długa", "79/8", "31-147"]), ("Hauptstraße 5, 10115 Berlin", ["Hauptstraße", "10115"]), ("Deliver to: Nyhavn 12, 2800 Lyngby", ["Nyhavn", "2800"]), ("Saved address: Kasia Nowak, 9/91 Ocean Pde, 2800 Orange", ["9/91", "Ocean", "2800"]), ("14 Harbour View, T12 HY53 Cork", ["14", "Harbour", "T12", "HY53"]),
    ]) func anAddressOfAnyCountryIsHidden(_ address: String, _ its: [String]) async throws {
        let key = Key(Errand(ask: "What time do they open on Saturday?", site: "Saltbarn Market", today: .now))
        _ = try await key.told()
        let shown = try await key.shown(Page(title: "", lines: [Line(.text, address, place: 0)])).lines[0].words
        #expect(!its.contains(where: shown.contains) && shown.contains("[other postcode"), "\(shown)")
        #expect(try await key.real(shown, for: nil).folded == address.folded)
    }

    /// And what only looks a little like one stays.
    @Test(arguments: ["Order 4471, 3 items, 2027 Edition", "Pack of 12, 500 Pieces", "Built 1998, 3 beds, 1200 Watts", "Model X200, in stock, 2 left", "Size 42, Black, 100 Cotton", "3 nights, 2 guests, 1450 Total"])
    func aListOfFactsIsNoAddress(_ line: String) async throws {
        let key = Key(Errand(ask: "What time do they open on Saturday?", site: "Saltbarn Market", today: .now), picker: Scripted())
        _ = try await key.told()
        #expect(try await key.shown(Page(title: "", lines: [Line(.text, line, place: 0)])).lines[0].words == line)
    }

    @Test func aPhoneIsTheSameHoweverItsWritten() async throws {
        let ways = ["+1 (415) 867-1234", "4158671234", "415-867-1234", "14158671234"], key = Key(Errand(ask: "Order a kettle", details: ["tel": ways[0]], site: "", today: .now), draw: Seeded(1))
        let told = try await key.told(), shown = try await key.shown(Page(title: "", lines: ways.enumerated().map { Line(.text, "Call \($1)", place: $0) })).lines.map { $0.words.dropFirst(5) }
        #expect(told.contains("[phone]") && shown == ["[phone]", "[phone as form 2]", "[phone as form 3]", "[phone as form 4]"], "\(shown)")
        for (index, way) in ways.enumerated() { #expect(try await key.real(String(shown[index]), for: nil) == way) }
    }

    /// What stands for a card's last digits is never a year, nor a number that's on the page.
    /// A name in brackets stands for just one text: a part of a detail has one of its own, and a birthday written another way says how.
    @Test(arguments: [
        (["given-name": "Priya", "family-name": "ap Rhys"], ["Priya ap Rhys", "Priya Rhys", "Dear Ms Rhys", "RHYS, PRIYA"]),
        (["name": "Kim Seo-yeon", "given-name": "Seo-yeon", "family-name": "Kim"], ["Kim Seo-yeon", "Hi Seo-yeon!", "Park Min-yeon and Kim Seo-yeon", "Seo Hartwell"]),
        (["given-name": "Dana", "family-name": "Ben-Ami"], ["Dana Ben-Ami", "Ben Cohen", "Mr Ben-Ami"]),
        (["street-address": "Calle del Olmo 32, 3º B"], ["Calle del Olmo 32, 3º B", "Send it to Calle del Olmo 32", "Calle Mayor 14, 3º B"]),
        (["street-address": "The Old Forge\nMill Lane"], ["The Old Forge, Mill Lane", "Pick it up in Mill Lane", "The Old Forge"]),
        (["bday": "1993-06-01"], ["Summer opening from 1 June", "Born 1 June 1993", "Born 01/06/1993", "Born 6/1/1993", "Born 1/6/1993", "Born 1993-06-01", "Every 1st June", "Born June 1, 1993", "Born 01-Jun-1993"]),
    ], 0..<4) func aNameInBracketsStandsForOneText(its: ([String: String], [String]), seed: Int) async throws {
        let key = Key(Errand(ask: "Order a kettle", details: its.0, site: "Fenwright", today: Date(timeIntervalSince1970: 1_798_000_000)), picker: Scripted(), draw: Seeded(seed))
        let shown = try await key.shown(Page(title: "", lines: its.1.enumerated().map { Line(.text, $1, place: $0) })).lines.map(\.words)
        for (shown, line) in zip(shown, its.1) {
            let back = try await key.real(shown, for: nil)
            #expect(shown.contains("[") || shown != line, "\(line)")
            #expect(back == line || back.folded == line.folded, "\(line) -> \(shown) -> \(back)")
            #expect(!["Rhys", "Priya", "Seo", "yeon", "Ami", "Olmo", "Forge", "June", "1993"].contains { shown.has($0) }, "\(line) -> \(shown)")
        }
    }

    /// "Mobile" is a town, and what a number is.
    @Test func aTownThatIsAWordIsAskedAbout() async throws {
        let key = Key(Errand(ask: "Order a kettle", details: ["address-level2": "Mobile", "address-level1": "AL"], site: "Fenwright", today: .now), picker: Labels(), draw: Seeded(1))
        let lines = ["Mobile", "Mobile: 555-0148", "Delivery to Mobile, AL"], shown = try await key.shown(Page(title: "", lines: lines.enumerated().map { Line(.text, $1, place: $0) })).lines.map(\.words)
        #expect(shown[0] == "Mobile" && shown[1].hasPrefix("Mobile: ") && shown[2] == "Delivery to [town], [state or region]", "\(shown)")
    }
    /// It takes "Mobile" and "AL" for names in the one line.
    private struct Labels: Picking { func picks(_ question: Question, from things: [String]) async throws -> Set<Int> { question.kind == .isName ? Set(things.indices.filter { things[$0].contains("Delivery to") && !things[$0].hasPrefix("\"Delivery") }) : [] } }

    @Test func aCardsEndingIsNoYear() async throws {
        let numbers = (0..<900).map { 3000 + $0 * 7 }, lines = numbers.map { Line(.text, "Card ending in \($0)", place: $0) } + [Line(.text, "© 2026 Fenwright Kettles", place: 1), Line(.text, "Room 9402", place: 2)]
        let key = Key(Errand(ask: "Order a kettle", site: "Fenwright Kettles", today: .now), picker: Scripted(plain: ["Card", "Room"]), draw: Seeded(3)), shown = try await key.shown(Page(title: "", lines: lines)).lines
        for line in shown {
            #expect(!line.words.contains(/ending in (19|20)|ending in 9402/), "\(line.words)")
            #expect(try await key.real(line.words, for: line) == lines.first { $0.place == line.place }!.words)
        }
    }

}
