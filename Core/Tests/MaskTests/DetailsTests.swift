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
}
