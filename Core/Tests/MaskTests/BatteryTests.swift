import Foundation
@testable import Mask
import Testing

/// Every dev scenario as the pages its errand would meet, with people nobody is in the place of its own,
/// and what the key makes of them, counted by the kind of page.
struct Scenario: Decodable, Sendable, CustomTestStringConvertible {
    struct Ask: Decodable { var ask: String, needs: [String]? }
    struct Note: Decodable { var id: String, text: String }
    struct Item: Decodable {
        struct Service: Decodable { var name: String; var minutes: Int?; var priceMinor: Int? }
        struct Option: Decodable { var label: String; var values: [String] }
        struct Fact: Decodable { struct Value: Decodable { var text: String? }; var label: String; var value: Value }
        var name: String, summary: String?, address: String?, reference: String?, priceMinor: Int?, services: [Service]?, option: Option?, facts: [Fact]?
    }
    struct Part: Decodable {
        struct Question: Decodable { var label: String; var choices: [String]? }
        var questions: [Question]?, button: String?, title: String?
    }
    struct Site: Decodable { var name: String, tagline: String?, description: String?, items: [Item]?, pages: [Part] }
    var id: String, domain: String, asks: [Ask], context: [Note], site: Site
    var testDescription: String { id }

    static let all: [Scenario] = {
        let folder = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../Eval/scenarios").standardized
        return (try! FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)).filter { $0.pathExtension == "json" }.sorted { $0.path < $1.path }
            .map { try! JSONDecoder().decode(Scenario.self, from: Data(contentsOf: $0)) }
    }()
    /// The people the scenarios speak of.
    static let given = Set("Agnes Dmitri Halvard Lucan Mireille Oskar Signe Tobin Anwen Bea Bel Annabel Corin Gethin Hettie Henrietta Huw Juno Juniper Kit Kitty Morwen Otto Ottilie Pell Rhian Rhiannon Ros Rosalind".split(separator: " ").map(String.init))
}

/// One made-up household on one scenario's pages.
struct Household {
    /// A page's line, and the real details that stand in it.
    typealias Written = (line: Line, secrets: [String])
    typealias Kept = (kind: String, title: Written, lines: [Written])
    let scenario: Scenario, person: Person, others: [(given: String, family: String)]
    /// Somebody who stands nowhere else.
    let stranger: String
    private var instead: [String: String] = [:], families: [String: String] = [:]

    init(_ scenario: Scenario, seed: Int) {
        self.scenario = scenario
        person = Person(seed)
        var draw = Seeded(seed &* 31 &+ 7)
        // None of them is called like one of the scenario's own.
        others = Array(Folk.people(20, &draw).filter { !Scenario.given.contains($0.given) }.prefix(9))
        stranger = Folk.given.filter { [others, person] in $0 != person.given && !Scenario.given.contains($0) && !others.map(\.given).contains($0) }.randomElement(using: &draw)!
        var free = Folk.given.filter { $0 != person.given }.shuffled(using: &draw)
        for name in Scenario.given.sorted() where ([scenario.site.name] + scenario.asks.map(\.ask) + scenario.context.map(\.text) + (scenario.site.items ?? []).map(\.name)).contains(where: { $0.words.contains { $0.text == name } }) { instead[name] = free.removeLast() }
        for item in scenario.site.items ?? [] where item.name.words.count == 2 && instead[item.name.words[0].text] != nil { families[item.name.words[1].text] = families[item.name.words[1].text] ?? Folk.family.randomElement(using: &draw)! }
    }

    /// `text` with this household's people in it, and which of them.
    func written(_ text: String) -> (text: String, secrets: [String]) {
        var secrets: [String] = [], out = "", end = text.startIndex
        let words = text.words
        for (index, word) in words.enumerated() {
            guard let other = instead[word.text] ?? (index > 0 && instead[words[index - 1].text] != nil ? families[word.text] : nil) else { continue }
            out += text[end..<word.range.lowerBound] + other
            end = word.range.upperBound
            secrets.append(other)
        }
        return (out + text[end...], secrets)
    }

    var errand: (Errand, secrets: [String]) {
        let ask = written(scenario.asks[0].ask), notes = scenario.context.map { written($0.text) }
        return (Errand(ask: ask.text, notes: notes.map(\.text), details: person.details, site: scenario.site.name, purpose: scenario.site.description ?? "", today: Date(timeIntervalSince1970: 1_798_400_000)), ask.secrets + notes.flatMap(\.secrets))
    }

    var pages: [Kept] {
        func price(_ minor: Int?) -> String { minor.map { "$\($0 / 100).\($0 % 100 < 10 ? "0" : "")\($0 % 100)" } ?? "Free" }
        func line(_ kind: Line.Kind, _ words: String, question: String? = nil, holds: String? = nil, asks: [String] = [], _ secrets: [String] = []) -> Written {
            let text = written(words)
            return (Line(kind, text.text, question: question, group: kind == .choice ? 0 : nil, holds: holds, isOn: kind == .choice ? false : nil, place: 0, asks: asks), text.secrets + secrets)
        }
        let whole = "\(person.given) \(person.family)", me = [person.given, person.family], site = scenario.site, items = site.items ?? []
        let top = [line(.link, site.name), line(.link, "Home"), line(.link, "Help and contact"), line(.link, "Sign out"), line(.link, "\(person.given)'s account", [person.given])]
        let foot = [line(.text, "Open Monday to Saturday, 9am to 5pm. Closed on Sundays and at Christmas."), line(.link, "Terms"), line(.link, "Privacy"), line(.link, "Gift cards"), line(.text, "© 2026 \(site.name)")]
        let first = items.first
        let questions = site.pages.flatMap { $0.questions ?? [] }
        let ordered = first.map { $0.name } ?? site.name
        var details: [Written] = []
        for item in items {
            details += [line(.heading, item.name), line(.text, item.summary ?? "")]
            if let address = item.address { details.append(line(.text, address)) }
            if let reference = item.reference { details.append(line(.text, "Reference \(reference)", [reference])) }
            for fact in item.facts ?? [] { details.append(line(.text, "\(fact.label): \(fact.value.text ?? "Yes")")) }
            for value in item.option?.values ?? [] { details.append(line(.choice, value, question: item.option!.label)) }
            for service in item.services ?? [] { details.append(line(.link, "\(service.name)\n\(price(service.priceMinor)) · \(service.minutes ?? 30) min")) }
        }
        var times: [Written] = []
        for day in ["Monday 4 January", "Tuesday 5 January", "Friday 8 January"] {
            times.append(line(.heading, day))
            for time in ["09:00", "11:30", "16:15"] { times.append(line(.link, "\(time)\n\(day), with \(others[1].given)", [others[1].given])) }
        }
        var answers: [Written] = []
        for question in questions { for choice in question.choices ?? [] { answers.append(line(.choice, choice, question: question.label)) } }
        let listed = others.sorted { $0 < $1 }
        var people: [Written] = []
        for (index, one) in listed.enumerated() {
            let next = listed[(index + 4) % listed.count], first = String(one.given.prefix(1)), both = first + one.family.prefix(1).uppercased()
            let last = ["See you on Friday!", "Can \(next.given) come too?", "\(next.given): did you get the tickets?", "Photo", "You: running late, ask \(next.given)", "ok"][index % 6]
            let avatar = index % 2 == 0 ? both : first
            people.append(line(.link, "\(avatar)\n\(one.given) \(one.family)\n\(last)\nMonday", [one.given, one.family] + (avatar.count > 1 ? [avatar] : []) + (last.contains(next.given) ? [next.given] : [])))
        }
        let short = others[4], initial = String(short.given.prefix(1))
        people.append(line(.text, "\(initial). \(short.family) has left the group", [short.family, "\(initial). \(short.family)"]))
        people.append(line(.text, "\(stranger) sent you a photo", [stranger]))
        people.append(line(.text, "5 stars from \(others[5].given) \(others[5].family.prefix(1).uppercased()).", [others[5].given]))
        var pages: [(String, String, [Written])] = [
            ("list", site.name, [line(.heading, site.tagline ?? site.name), line(.box, "Search")] + items.map { line(.link, "\($0.name)\n\(price($0.priceMinor))\n\($0.summary ?? "")") }),
            ("detail", ordered, details + [line(.button, "Continue")]),
            ("times", "Choose a time", times),
            ("form", "Your details", answers + [
                line(.box, "Full name", holds: whole, asks: ["name"], me), line(.box, "Email", holds: person.email, asks: ["email"], [person.email]), line(.box, "Mobile", holds: person.phone, asks: ["tel"], [person.phone]),
                line(.box, "Address", holds: person.street, asks: ["street-address"], [person.street]), line(.box, "Town or city", holds: person.town, asks: ["address-level2"], [person.town]), line(.box, "Postcode", holds: person.postcode, asks: ["postal-code"], [person.postcode]),
                line(.box, "Emergency contact", holds: "\(others[0].given) \(others[0].family)", [others[0].given, others[0].family]), line(.tick, "Send me news and offers"), line(.button, "Continue"),
            ]),
            ("review", "Review and submit", [
                line(.heading, "Check your order"), line(.text, "1 × \(ordered)"), line(.text, "Total \(price(first?.priceMinor))"), line(.text, "\(whole)\n\(person.street)\n\(person.town)\n\(person.postcode)", me + [person.street, person.town, person.postcode]),
                line(.text, "We'll send updates to \(person.email).", [person.email]), line(.text, "Card ending \(person.account.suffix(4))", [String(person.account.suffix(4))]), line(.link, "Change"), line(.button, site.pages.compactMap(\.button).first ?? "Submit"),
            ]),
            ("done", site.pages.last?.title ?? "Thank you", [
                line(.heading, "Thank you, \(person.given)", [person.given]), line(.text, "Your reference is \(person.account).", [person.account]), line(.text, "A receipt is on its way to \(person.email).", [person.email]), line(.text, ordered),
                line(.text, "Share with \(others[2].given) and \(others[3].given)", [others[2].given, others[3].given]),
            ]),
            ("people", "Messages", people),
        ]
        for index in pages.indices { pages[index].2 = top + pages[index].2 + foot }
        return pages.map { kind, title, lines in
            (kind, line(.text, title), lines.enumerated().map { place, one in var line = one.line; line.place = place; return (line, one.secrets) })
        }
    }
}

/// Says rightly what's somebody's name, and of the asks' words those that are `facts`.
private struct OnlyNames: Picking {
    var facts: Set<String> = []
    static let known = Set((Folk.given + Folk.family).flatMap(\.words).map(\.folded) + ["leeds", "tacoma", "wrexham", "duluth", "nana"])
    func picks(_ question: Question, from things: [String]) async throws -> Set<Int> {
        Set(things.indices.filter { index in
            switch question.kind {
            case .isName: Self.known.contains(things[index].words[0].folded)
            case .isPrivate: facts.contains(Facts.singular(things[index].folded))
            case .isLike, .isNeeded: true
            default: false
            }
        })
    }
}

@Suite struct Battery {
    /// How many households each scenario has here; more with THRESHOLD_ROUNDS.
    static let rounds = Int(ProcessInfo.processInfo.environment["THRESHOLD_ROUNDS"] ?? "") ?? 1

    /// One scenario in how many; all of them but where THRESHOLD_EVERY says else.
    static let every = Int(ProcessInfo.processInfo.environment["THRESHOLD_EVERY"] ?? "") ?? 1

    struct Count { var pages = 0, lines = 0, out = 0, changed = 0, covered = 0, back = 0 }

    /// Nothing real of who and where gets out of any page of any scenario; what the site says for itself stays;
    /// and what isn't covered comes back as it was.
    /// With a local model that says rightly what's a name, and with none.
    @Test(arguments: [true, false], [false, true]) func everyScenariosPages(isAsked: Bool, isLabelling: Bool) async throws { try await Self.all(isAsked, isLabelling) { $0.pages } }

    /// The same on the pages the demo sites really have, as the errand's reader kept them.
    @Test(.enabled(if: KeptPages.folder != nil), arguments: [true, false], [false, true]) func everyRealPage(isAsked: Bool, isLabelling: Bool) async throws { try await Self.all(isAsked, isLabelling) { try KeptPages.of($0) } }

    static func all(_ isAsked: Bool, _ isLabelling: Bool, _ pages: @escaping @Sendable (Household) throws -> [Household.Kept]) async throws {
        let picker = isAsked ? OnlyNames() : nil, arm = (isLabelling ? "labels " : "") + (isAsked ? "asked" : "alone")
        var counts: [String: Count] = [:], instead: [String: Int] = [:], leaks: [String] = []
        try await withThrowingTaskGroup(of: ([String: Count], [String], [String]).self) { group in
            for (index, scenario) in Scenario.all.enumerated() where index % every == 0 { group.addTask { try await run(scenario, index, picker, isLabelling, pages) } }
            for try await (some, words, out) in group {
                for (kind, one) in some {
                    var sum = counts[kind] ?? Count()
                    sum.pages += one.pages; sum.lines += one.lines; sum.out += one.out; sum.changed += one.changed; sum.covered += one.covered; sum.back += one.back
                    counts[kind] = sum
                }
                for word in words { instead[word, default: 0] += 1 }
                leaks += out
            }
        }
        for (kind, one) in counts.sorted(by: { $0.key < $1.key }) { print("BATTERY \(arm) \(kind): \(one.pages) pages, \(one.lines) lines, \(one.out) with something real, \(one.changed) of the site's own changed, \(one.covered) covered, \(one.back) not back") }
        for (word, count) in instead.sorted(by: { ($1.value, $0.key) < ($0.value, $1.key) }) { print("CHANGED \(arm) \(count) × \(word)") }
        for leak in leaks.sorted() { print("OUT \(arm) \(leak.replacing("\n", with: " / "))") }
        #expect(counts.values.allSatisfy { $0.out == 0 && $0.back == 0 }, "\(leaks.count) got out")
    }

    /// The asks that say something of the person's life, each with six households, and a model that says rightly what does.
    @Test func aFactIsExchangedOnEveryPage() async throws {
        var count = Count(), told: Set<String> = []
        for (index, scenario) in Scenario.all.enumerated() {
            for ask in scenario.asks.map(\.ask) {
                guard let fact = ClefOnRealWords.fact(in: ask), !"\(scenario.site.name) \(scenario.site.description ?? "")".has(fact) else { continue }
                for round in 0..<6 {
                    let home = Household(scenario, seed: index * 100 + round)
                    var errand = home.errand.0
                    errand.ask = home.written(ask).text
                    let key = Key(errand, picker: OnlyNames(facts: [fact]), draw: Seeded(index * 1000 + round)), pages = home.pages.map { page in Page(title: page.title.line.words, lines: page.lines.map(\.line)) }
                    _ = try await key.shown(pages[0])
                    let asked = String(try await key.told().split(separator: "\n")[0])
                    told.insert(asked)
                    #expect(!asked.has(fact), "\(asked)")
                    #expect(asked.contains(covered) ? true : try await key.real(asked, for: nil).folded == errand.ask.folded, "\(asked)")
                    let made = zip(errand.ask.words, asked.words).first { one, _ in Facts.singular(one.folded) == fact }?.1.folded
                    for page in pages {
                        for line in try await key.shown(page).lines {
                            let was = page.lines.first { $0.place == line.place }!
                            count.lines += 1
                            if line.words.contains(covered) { count.covered += 1; print("FACT covered: \(was.words.replacing("\n", with: " / ")) -> \(line.words.replacing("\n", with: " / "))") }
                            if line.words != was.words, was.words.has(fact) || made.map(was.words.has) == true { print("FACT \(fact) for \(made ?? "nothing"): \(was.words.replacing("\n", with: " / ")) -> \(line.words.replacing("\n", with: " / "))") }
                            #expect(!line.words.has(fact) || made.map { made in page.lines.contains { $0.words.has(made) } } == true, "\(line.words)")
                        }
                    }
                }
            }
        }
        for ask in told.sorted() { print("FACT told: \(ask)") }
        print("FACT \(count.lines) lines, \(count.covered) covered")
    }

    static func run(_ scenario: Scenario, _ index: Int, _ picker: (any Picking)?, _ isLabelling: Bool, _ pages: (Household) throws -> [Household.Kept]) async throws -> ([String: Count], [String], [String]) {
        var counts: [String: Count] = [:], changed: [String] = [], leaks: [String] = []
        for round in 0..<rounds {
            let home = Household(scenario, seed: index * 100 + round), (errand, secrets) = home.errand
            let key = Key(errand, picker: picker, labels: isLabelling, draw: Seeded(index * 1000 + round))
            // The site's own name says nothing of anybody who's called like it.
            let told = try await key.told().replacing(scenario.site.name, with: "")
            for secret in Set(secrets + home.person.secrets.filter { $0.count > 3 } + [home.person.given, home.person.family]) where told.names(secret) { leaks.append("told: \(secret) in \(told)") }
            for (kind, title, lines) in try pages(home) {
                let page = Page(title: title.line.words, lines: lines.map(\.line)), shown = try await key.shown(page)
                var count = counts[kind] ?? Count()
                count.pages += 1
                // With labels nothing is left out or covered, and every line can be turned back, word for word.
                if isLabelling { for (place, one) in lines.enumerated() where !shown.lines.contains(where: { $0.place == place }) { count.back += 1; leaks.append("\(kind), left out: \(one.line.words)") } }
                for line in shown.lines {
                    count.lines += 1
                    let (was, secrets) = lines[line.place], text = [line.words, line.question, line.holds].compactMap(\.self).joined(separator: "\n"), real = [was.words, was.question, was.holds].compactMap(\.self).joined(separator: "\n")
                    // A made-up name may have the real one's letters by chance, as often as any others.
                    let parts = text.split(separator: "\n"), initials = parts.count > 1 ? String(parts[1].split(separator: " ").compactMap(\.first).prefix(2)) : ""
                    let out = secrets.filter { text.names($0) && !($0.count == 2 && $0.uppercased() == initials) }
                    if !out.isEmpty { count.out += 1; leaks.append("\(scenario.id) \(kind): \(out) in \(text)") }
                    if kind == "times", was.words.contains("January"), !line.words.contains(was.words.split(separator: "\n").last!.split(separator: ",")[0]) { count.out += 1; leaks.append("\(scenario.id) \(kind), another day: \(text)") }
                    if isLabelling {
                        for (own, its) in [(was.words, line.words), (was.question ?? "", line.question ?? ""), (was.holds ?? "", line.holds ?? "")] {
                            let back = try? await key.real(its, for: nil)
                            if back.map(Table.key) != Table.key(own) || its.contains(covered) { count.back += 1; leaks.append("\(kind), not back: \(own) from \(its) as \(back ?? "refused")") }
                        }
                    } else if text.contains(covered) { count.covered += 1; changed.append("COVERED \(kind): \(real.replacing("\n", with: " / ")) -> \(text.replacing("\n", with: " / "))") }
                    // What stands for a letter in the place of a face says nothing back.
                    else if !text.split(separator: "\n").contains(where: { $0.count < 3 && $0.allSatisfy(\.isUppercase) }) {
                        var words = "refused", holds = line.holds
                        do { (words, holds) = (try await key.real(line.words, for: line), line.holds == nil ? nil : try await key.real(line.holds!, for: line)) } catch is Key.Refusal {}
                        if words != was.words || holds != was.holds { count.back += 1; leaks.append("\(kind), not back: \(real) from \(text) as \(words)") }
                    }
                    if secrets.isEmpty, text != real {
                        count.changed += 1
                        changed.append("\(real.replacing("\n", with: " / ")) -> \(text.replacing("\n", with: " / "))")
                    }
                }
                counts[kind] = count
            }
        }
        return (counts, changed, leaks)
    }
}

extension String {
    /// Whether a real detail stands in it: a name that's short or a word too in the way it's written, and any other in any way.
    func names(_ secret: String) -> Bool { bare(secret).count > 4 && !Lexicon.isOrdinary(secret.folded) ? holds(secret) : words.contains { $0.folded == secret.folded && $0.isCapitalized } }
}
