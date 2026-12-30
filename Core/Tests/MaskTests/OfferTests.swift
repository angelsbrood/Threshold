import Foundation
@testable import Mask
import Testing

/// What home picked stays hidden from Claude on every page after it.
struct OfferTests {
    private let ask = "Order me dinner from the curry house, whatever's right for me"
    private func key(_ picker: Scripted = Scripted(plain: Scripted().plain + ["bhuna"])) -> Key { Key(Errand(ask: ask, notes: ["I'm allergic to walnuts"], site: "Lindmere Curry House", purpose: "Dinner brought to your door", today: .now), picker: picker) }
    private func page(_ title: String, _ lines: [(Line.Kind, String)]) -> Page { Page(title: title, lines: lines.enumerated().map { Line($1.0, $1.1, place: $0) }) }
    private var menu: Page {
        page("Our menu", [(.link, "Basket"), (.link, "Delivery"), (.heading, "Choose your dish"), (.link, "Vegetable korma"), (.text, "Mild, with cashew cream"), (.text, "$9.50"), (.link, "Lamb bhuna"), (.text, "Hot, with tomato and ginger"), (.text, "$12.00"),
                          (.link, "Vegetable jalfrezi"), (.text, "Hot, with peppers"), (.text, "$10.25"), (.text, "All dishes come with rice")])
    }
    private func blocks(_ page: Page, _ picked: Int) -> (Range<Int>, [Range<Int>]) { let all = [3..<6, 6..<9, 9..<12]; return (all[picked], all.indices.filter { $0 != picked }.map { all[$0] }) }
    private func after(_ picked: Int, _ key: Key, on menu: Page? = nil) async {
        let menu = menu ?? self.menu, (one, others) = blocks(menu, picked)
        await key.picked(Array(menu.lines[one]), among: others.map { Array(menu.lines[$0]) })
    }

    /// The same order, whichever was picked, reads the same: that's all there is to it.
    @Test func whichOneIsNotToBeRead() async throws {
        var read: [[String]] = []
        for picked in 0..<3 {
            let key = key()
            _ = try await key.told()
            _ = try await key.shown(menu)
            await after(picked, key)
            let (name, about, price) = [("Vegetable korma", "Mild, with cashew cream", "9.50"), ("Lamb bhuna", "Hot, with tomato and ginger", "12.00"), ("Vegetable jalfrezi", "Hot, with peppers", "10.25")][picked]
            let order = page("Your order: \(name)", [(.link, "Basket"), (.heading, "You're ordering"), (.text, "1 x \(name.uppercased())"), (.text, about), (.text, "$\(price)"), (.text, "Delivery $2.00"), (.button, "Order \(name) now"), (.text, "All dishes come with rice")])
            let shown = try await key.shown(order)
            read.append(shown.texts)
            // One label for all that's said of it: how many words that has says whose it is.
            #expect(shown.lines[3].words.wholeMatch(of: /\[[^\]]+\]/) != nil, "\(shown.lines[3].words)")
            #expect(shown.lines[0].words == "Basket" && shown.lines[5].words.hasPrefix("Delivery $[number ") && shown.lines[7].words == "All dishes come with rice")
            #expect(try await key.real(shown.lines[6].words, for: nil) == "Order \(name) now")
        }
        #expect(read[0].joined(separator: "\n").contains("[thing 1]"), "\(read[0])")
        // How many labels a line has may still differ, but nothing else.
        let open = read.map { $0.map { $0.replacing(/\[[^\]]+\]/, with: "…").replacing(/…(?:[ ,]+(?:and |with )?…)+/, with: "…") } }
        #expect(open[0] == open[1] && open[1] == open[2], "\(open)")
    }

    /// A dish that had a label on the menu, for what's in its name, has another one after the pick: the old one would say which it was.
    @Test func aLabelFromTheListIsntKept() async throws {
        let key = Key(Errand(ask: "Order me dinner, and no walnuts, I'm allergic to them", notes: [], site: "Lindmere Curry House", purpose: "Dinner brought to your door", today: .now), picker: Scripted(isPrivate: ["walnuts", "walnut"]))
        let menu = page("Our menu", [(.heading, "Choose your dish"), (.link, "Walnut korma"), (.text, "Mild, with walnut cream. · $9.50"), (.link, "Walnuts"), (.text, "By the bag. · $4.00"), (.link, "Lamb bhuna"), (.text, "Hot, with ginger. · $12.00")])
        _ = try await key.told()
        let before = try await key.shown(menu).texts.flatMap { $0.matches(of: /\[private \d+/).map { String($0.0) } }
        #expect(!before.isEmpty)
        for picked in [1, 3] {
            let key = Key(key.errand, picker: Scripted(isPrivate: ["walnuts", "walnut"])), blocks = [1, 3, 5].map { Array(menu.lines[$0...($0 + 1)]) }
            _ = try await key.told(); _ = try await key.shown(menu)
            await key.picked(blocks[picked / 2], among: blocks.indices.filter { $0 != picked / 2 }.map { blocks[$0] })
            let name = menu.lines[picked].words, about = picked == 1 ? "Mild, with walnut cream." : "By the bag."
            let shown = try await key.shown(page(name, [(.heading, name), (.text, about), (.text, "1 x \(name)"), (.button, "Order \(name)"), (.text, "Contains walnut")]))
            #expect(!shown.texts.contains { text in before.contains { text.contains($0) } || text.has("korma") || text.has("bag") }, "\(shown.texts)")
            #expect(shown.lines[1].words.wholeMatch(of: /\[text \d+\]\./) != nil && shown.lines[2].words == "1 x \(shown.title)", "\(shown.texts)")
            #expect(try await key.real(shown.lines[4].words, for: nil).folded == "contains walnut")
        }
    }

    /// A line that was hidden whole in the list, for what it gives away, has another label too.
    @Test func aLineHiddenWholeHasAnotherLabel() async throws {
        let key = Key(Errand(ask: "Book me the room that's right for my knee", notes: [], site: "Lindmere Rooms", purpose: "Rooms by the night", today: .now), picker: Scripted(isPrivate: ["knee"], clues: ["Handrails"]))
        let list = page("Our rooms", [(.heading, "Choose your room"), (.link, "Blue room"), (.text, "Handrails by the bath"), (.link, "Green room"), (.text, "A view of the lake")])
        _ = try await key.told()
        let before = try await key.shown(list).lines[2].words
        #expect(before.wholeMatch(of: /\[private \d+\]/) != nil, "\(before)")
        await key.picked(Array(list.lines[1...2]), among: [Array(list.lines[3...4])])
        let shown = try await key.shown(page("Your booking", [(.text, "Handrails by the bath"), (.button, "Book it")])).lines[0].words
        #expect(shown.wholeMatch(of: /\[text \d+\]/) != nil, "\(shown)")
        #expect(try await key.real(shown, for: nil) == "Handrails by the bath")
    }

    /// "Contains cashews" on the page of the one with cashew cream; and a sentence of it that had its price beside it in the list.
    @Test func anotherFormOfItsWordIsHiddenToo() async throws {
        let key = key(), menu = page("Our menu", [(.heading, "Choose your dish"), (.link, "Vegetable korma"), (.text, "Mild, with cashew cream. By the bowl. · $9.50"), (.link, "Lamb bhuna"), (.text, "Hot, with ginger. By the plate. · $12.00")])
        _ = try await key.told(); _ = try await key.shown(menu)
        await key.picked(Array(menu.lines[1...2]), among: [Array(menu.lines[3...4])])
        let shown = try await key.shown(page("Vegetable korma", [(.text, "Contains cashews"), (.text, "By the bowl."), (.text, "Comes with kormas of the day")])).lines.map(\.words)
        #expect(shown[0].wholeMatch(of: /Contains \[text \d+[^\]]*\]/) != nil && shown[1].wholeMatch(of: /\[text \d+\]\./) != nil && !shown[2].contains("korma"), "\(shown)")
        #expect(try await key.real(shown[0], for: nil) == "Contains cashews")
    }

    /// After a second pick nothing has the label it had in the second list, not even what the first pick had labelled.
    @Test func aSecondPickHasNewLabels() async throws {
        let key = key(), sides = page("Your side", [(.link, "Naan"), (.text, "With ginger"), (.link, "Rice"), (.text, "With cardamom")])
        _ = try await key.told(); _ = try await key.shown(menu)
        await after(0, key)
        let before = try await key.shown(sides).texts.flatMap { $0.matches(of: /\[[a-z]+ \d+/).map { String($0.0) } }
        await key.picked(Array(sides.lines[0...1]), among: [Array(sides.lines[2...3])])
        let shown = try await key.shown(page("Your basket", [(.text, "Naan"), (.text, "Has ginger in it"), (.button, "Pay")])).texts
        #expect(!before.isEmpty && !shown.contains { text in before.contains { text.contains($0) } || text.has("naan") || text.has("ginger") } && shown.last == "Pay", "\(before) \(shown)")
    }

    private struct Dish { let name: String, about: String, price: String }
    /// A menu like a real one: a dish hidden whole for the note, one that costs as much as another, words that stand in several.
    private let dishes = [
        Dish(name: "Lamb biryani", about: "Slow-cooked lamb layered with rice, with a pot of raita.", price: "12.50"), Dish(name: "Chicken korma", about: "Chicken in a mild sauce of cream, coconut and almonds.", price: "10.95"),
        Dish(name: "Prawn balti", about: "King prawns with peppers and tomato, cooked in the pan.", price: "12.95"), Dish(name: "Saag paneer", about: "Spinach with cubes of cheese, garlic and a little cream.", price: "9.95"),
        Dish(name: "Chana masala", about: "Chickpeas in a tomato and ginger sauce.", price: "8.95"), Dish(name: "Aubergine and coconut curry", about: "Roasted aubergine in coconut milk with curry leaves.", price: "9.75"),
        Dish(name: "Cashew and pea curry", about: "Peas and whole cashews in a rich onion sauce. Ours alone.", price: "9.95"), Dish(name: "Tarka dal", about: "Yellow lentils finished with garlic fried in butter.", price: "8.50"),
    ]

    /// All that Claude reads after home's picks is the same whichever they were, down to the labels' numbers: a dish that was hidden on the
    /// menu and one that stood open, one that costs as much as another, and either of the strengths it comes in.
    @Test func nothingDiffersByWhatWasPicked() async throws {
        let isAt = "Quince Lane Curry House", strengths = ["Mild", "Medium", "Hot"], offered = [6, 4, 5]
        func about(_ dish: Dish, isDone: Int? = nil) -> Page {
            let choices = strengths.enumerated().map { index, words in Line(.choice, words, question: "Heat", isOn: index == isDone, place: 40 + index) }
            let head = page("\(dish.name) · \(isAt)", [(.link, "Order (0)"), (.heading, dish.name), (.text, dish.about), (.text, "£\(dish.price)"), (.text, "Contains milk"), (.text, "no")])
            return Page(title: head.title, lines: head.lines + choices + [Line(.box, "How many", place: 50), Line(.button, "Add to order", place: 51)])
        }
        func after(_ dish: Dish, _ heat: String) -> [Page] {
            // To the penny: what the dish costs with the delivery, and what's missing to £19.90, which for one of them is as much again.
            func sum(_ more: Int) -> String { let all = Int(dish.price.filter(\.isNumber))! + more, pence = abs(all); return (all < 0 ? "-" : "") + "\(pence / 100).\(String(format: "%02d", pence % 100))" }
            let first = dish.name.words[0].text, item = dish.about.contains("tomato") ? "tomato" : dish.about.words.first { $0.text.count > 6 }!.text
            return [
                page("Order · \(isAt)", [(.heading, "Your order"), (.text, "\(dish.name) · \(heat) | ×1 | £\(dish.price)"), (.text, "Total | £\(dish.price)"), (.button, "Remove \(dish.name)"), (.link, "Go on")]),
                page("Check your order", [(.text, "1 x \(dish.name.uppercased()) (\(heat.lowercased()))"), (.text, "£\(dish.price) and £2.00 delivery"), (.text, "\(first), \(heat)"), (.text, "In all \(dish.price)"), (.text, "\(dish.about) £\(dish.price)"), (.text, "\(dish.name.prefix(11))…"), (.text, "Made with \(item)"), (.text, "You collect \(Int(Double(dish.price)!)) points"),
                                          (.text, "Tarka dal goes well with it. £8.50"), (.button, "Pay £\(dish.price)")]),
                page("Pay", [(.text, "Delivery £2.00"), (.text, "Total £\(sum(200))"), (.heading, "Add a side"), (.button, "Raita"), (.text, "£1.50"), (.button, "Chutney"), (.text, "£0.90"), (.text, "Spend £\(sum(-1990).dropFirst()) more and we bring it for nothing"), (.button, "Pay £\(sum(200)) now")]),
                page("Thank you", [(.text, "Your \(dish.name.lowercased()) is on its way."), (.text, "\(dish.name)\n\(dish.about)\n£\(dish.price)")]),
            ]
        }
        var reads: [(what: String, said: [String])] = []
        for one in offered {
            for heat in [0, 1] {
                let key = Key(Errand(ask: "My sister's eating with us tonight, get her a curry she can have", notes: ["My sister has a bad nut allergy"], site: isAt, purpose: "Curry, biryani and naan to take away or have delivered", today: .now),
                              picker: Scripted(isPrivate: ["nut", "allergy"], clues: ["Cashew", "cashews", "almonds"], bears: ["nut"], plain: ["Mild", "Medium", "Hot", "Chana", "Masala", "masala", "Aubergine", "Tarka", "Lamb", "Peas", "Raita", "Chutney", "Spend", "Pay"]))
                let menu = page("\(isAt) · \(isAt)", [(.link, isAt), (.link, "Order (0)"), (.heading, "The menu"), (.heading, "Mains")] + dishes.flatMap { [(.link, $0.name), (.text, "\($0.about) · £\($0.price)")] } + [(.heading, "Rice"), (.link, "Pilau rice"), (.text, "Basmati with cardamom. · £3.50"), (.link, "Plain rice"), (.text, "Steamed basmati. · £3.00")])
                func block(_ dish: Int) -> [Line] { Array(menu.lines[(4 + 2 * dish)...(5 + 2 * dish)]) }
                _ = try await key.told()
                let shown = try await key.shown(menu)
                #expect(shown.lines[16].words.hasPrefix("[") && shown.lines[17].words.hasPrefix("[") && shown.lines[12].words == "Chana masala")
                await key.picked(block(one), among: offered.filter { $0 != one }.map(block))
                var said: [String] = []
                func read(_ page: Page) async throws {
                    let shown = try await key.shown(page)
                    said += [shown.title] + shown.lines.map { "\($0.kind) \($0.question ?? "") \($0.words) \($0.isOn == true)" }
                    for (line, real) in zip(shown.lines, page.lines) { let back = try await key.real(line.words, for: nil); #expect(Table.key(back) == Table.key(real.words), "\(back) for \(real.words)") }
                }
                let its = about(dishes[one])
                try await read(its)
                let choices = its.lines.filter { $0.kind == .choice }
                await key.picked([choices[heat]], among: [[choices[1 - heat]]])
                for next in [about(dishes[one]), about(dishes[one], isDone: heat)] + after(dishes[one], strengths[heat]) { try await read(next) }
                reads.append(("\(dishes[one].name), \(strengths[heat])", said))
            }
        }
        for read in reads.dropFirst() {
            for (one, other) in zip(reads[0].said, read.said) { #expect(one == other, "\(reads[0].what) and \(read.what)") }
            #expect(read.said.count == reads[0].said.count)
            // What else there is to choose from says its prices.
            #expect(read.said.contains { $0.contains("£1.50") } && !read.said.contains { $0.contains("£2.00") }, "\(read.said)")
        }
    }

    /// Names with a number or a comma, their price in the same line, and a word of one that stands in the site's own words too.
    @Test func aNameIsOneThingHoweverItsWritten() async throws {
        let offered = ["Swing Mooring 12, $20.00", "Row C, end, $25.00", "Full licence paper, large print, $12.50", "The flood of 1953, $20.00", "Weekend workshop, $40.00", "Grace harbour Hall, $15.00"]
        let menu = page("What we have", [(.heading, "Choose one")] + offered.map { (.link, $0) } + [(.link, "Contact")])
        var reads: [[String]] = []
        for one in offered.indices {
            let key = Key(Errand(ask: "Get me the one I'd like", site: "Cobble Market", today: .now), picker: Scripted(isPrivate: ["none"]), draw: Seeded(5))
            _ = try await key.told(); _ = try await key.shown(menu)
            await key.picked([menu.lines[one + 1]], among: offered.indices.filter { $0 != one }.map { [menu.lines[$0 + 1]] })
            let whole = offered[one], price = whole.firstIndex(of: "$")!, name = String(whole[..<price].dropLast(2))
            var said: [String] = []
            for next in [page("\(name) · Cobble Market", [(.heading, name), (.text, String(whole[price...])), (.link, "Choose this workshop")]), page("A few questions", [(.text, "You're getting \(name)"), (.box, "Full name"), (.button, "Take \(name) now")]), page("Done", [(.text, whole), (.text, "Thank you"), (.text, "You collect \(12 + one) points"), (.text, name.uppercased())]), menu] {
                let shown = try await key.shown(next)
                said += [shown.title] + shown.texts
                for (line, real) in zip(shown.lines, next.lines) { #expect(try await Table.key(key.real(line.words, for: nil)) == Table.key(real.words)) }
            }
            reads.append(said)
        }
        #expect(reads.allSatisfy { $0 == reads[0] } && reads[0].contains("Full name"), "\(Set(reads))")
        #expect(!reads[0].dropLast(menu.lines.count + 1).contains { read in ["mooring", "row", "licence", "print", "flood", "weekend", "workshop", "12", "1953"].contains(where: read.has) }, "\(reads[0])")
    }

    /// What no pick brought about: a number the ask has, a time, one of anything, what stood there before, and what's to choose from.
    @Test func otherNumbersStayAfterAPick() async throws {
        let key = Key(Errand(ask: "Order a curry for 14 people", site: "Lindmere Curry House", today: .now), picker: Scripted(isPrivate: ["none"]), draw: Seeded(5))
        _ = try await key.told(); _ = try await key.shown(menu); _ = try await key.shown(page("About us", [(.text, "We have 32 seats")]))
        await after(0, key)
        let lines: [(Line.Kind, String)] = [(.text, "For 14 people"), (.text, "Ready by 5 pm"), (.text, "1 item"), (.text, "We have 32 seats"), (.choice, "Cut in 8")]
        #expect(try await key.shown(page("Your order", lines)).lines.map(\.words) == lines.map(\.1))
        #expect(try await key.shown(page("Your order", [(.text, "You collect 32 points")])).lines[0].words.wholeMatch(of: /You collect \[number \d+\] points/) != nil)
    }

    /// "Contains nuts: yes" on a page about the picked one says which it is to whoever knows what's in it, and hiding only that one would too. So
    /// no yes or no stands there, but for what Claude was asked itself and sees again.
    @Test func whatIsSoOfItIsntToBeRead() async throws {
        var read: [[String]] = []
        for (picked, its) in [["yes", "No"], ["no", "Yes."], ["None", "no"]].enumerated() {
            let key = key()
            _ = try await key.told(); _ = try await key.shown(menu)
            _ = try await key.shown(page("How you eat", [(.tick, "Cutlery"), (.box, "Access needs")]))
            await after(picked, key)
            let name = ["Vegetable korma", "Lamb bhuna", "Vegetable jalfrezi"][picked]
            let shown = try await key.shown(page(name, [(.heading, name), (.text, "Contains nuts"), (.text, its[0]), (.text, "Contains milk"), (.text, its[1]), (.text, "Can be frozen: \(its[0])"), (.text, "Cutlery"), (.text, "no"), (.text, "Access needs: none"), (.button, "Yes"), (.text, "No refunds")]))
            read.append(Array(shown.lines.map(\.words).dropFirst()))
            // Each is one by itself, or two that are the same would say so.
            #expect(Set([2, 4, 5].compactMap { shown.lines[$0].words.firstMatch(of: /\[.+\]/)?.output }).count == 3)
            #expect(try await key.real(shown.lines[4].words, for: nil) == its[1])
            #expect(try await key.real(shown.lines[5].words, for: nil) == "Can be frozen: \(its[0])")
        }
        #expect(read[0] == read[1] && read[1] == read[2], "\(read)")
        #expect(read[2].suffix(5) == ["Cutlery", "no", "Access needs: none", "Yes", "No refunds"] && read[2][4].hasPrefix("Can be frozen: ["), "\(read[2])")
    }

    /// A time that the site has for something else too is still the one that was picked.
    @Test func aTimeIsHiddenThoughTheSiteHasItElsewhere() async throws {
        let list = page("Choose a time", [(.heading, "Choose a time"), (.button, "10:00"), (.button, "14:30"), (.button, "16:15"), (.text, "We're open from 10:00")])
        let key = Key(Errand(ask: "Book me in on Friday", site: "Lindmere Baths", today: .now), picker: Scripted(isPrivate: ["none"]))
        _ = try await key.told(); _ = try await key.shown(list)
        await key.picked([list.lines[1]], among: [[list.lines[2]], [list.lines[3]]])
        let shown = try await key.shown(page("Your visit", [(.text, "See you at 10:00"), (.button, "Book 10:00")])).texts
        #expect(!shown.contains { $0.contains("10") } && shown[1].hasPrefix("See you at ["), "\(shown)")
    }

    /// And so is one with "pm" beside it, that's said of what was picked.
    @Test func whatIsSaidOfItIsHiddenThoughTheSiteSaysItToo() async throws {
        let list = page("Choose an evening", [(.heading, "Choose an evening"), (.link, "Quiz"), (.text, "Doors at 5 pm"), (.link, "Choir"), (.text, "Doors at 7 pm"), (.text, "The café closes at 5 pm")])
        let key = Key(Errand(ask: "Get me a ticket for Friday", site: "Lindmere Hall", today: .now), picker: Scripted(isPrivate: ["none"]))
        _ = try await key.told(); _ = try await key.shown(list)
        await key.picked(Array(list.lines[1...2]), among: [Array(list.lines[3...4])])
        let shown = try await key.shown(page("Your evening", [(.text, "Be there by 5 pm")])).texts
        #expect(!shown[1].contains("5"), "\(shown)")
    }

    /// Whether what was picked stands in the order of the alphabet, with the others it stands among, says how it begins.
    @Test func whereItStandsInTheAlphabetIsntToBeRead() async throws {
        let people = ["Beata", "Kasia", "Oksana", "Wen", "Yusuf"]
        for count in [3, 5] {
            let reads = [try await classes(0, people.prefix(count)), try await classes(1, people.prefix(count))]
            #expect(reads[0] == reads[1] && !reads[0].joined().contains("Kasia"), "\(reads)")
        }
    }
    private func classes(_ picked: Int, _ people: ArraySlice<String>) async throws -> [String] {
        let offered = ["Archery", "Zither"], list = page("Classes", [(.heading, "Choose a class")] + offered.map { (.link, $0) })
        let key = Key(Errand(ask: "Sign us up for the class", site: "Lindmere Hall", today: .now), picker: Naming(), draw: Seeded(5))
        _ = try await key.told(); _ = try await key.shown(list)
        await key.picked([list.lines[1 + picked]], among: [[list.lines[2 - picked]]])
        return try await key.shown(page("Who's coming", [(.text, offered[picked])] + people.map { (.text, $0) })).texts
    }
    private struct Naming: Picking { func picks(_ question: Question, from things: [String]) async throws -> Set<Int> { question.kind == .isName ? Set(things.indices.filter { index in ["Beata", "Kasia", "Oksana", "Wen", "Yusuf"].contains { things[index].contains("\"\($0)\"") } }) : [] } }

    /// "You may also like" the two others: labels for them too, or the one that's missing is the one.
    @Test func theOthersDontSayItEither() async throws {
        let key = key()
        _ = try await key.told(); _ = try await key.shown(menu)
        await after(1, key)
        let shown = try await key.shown(page("Thank you", [(.heading, "You may also like"), (.link, "Vegetable korma"), (.text, "$9.50"), (.link, "Vegetable jalfrezi"), (.text, "$10.25")]))
        #expect(!shown.texts.contains { $0.has("korma") || $0.has("jalfrezi") || $0.contains("9.50") || $0.contains("10.25") }, "\(shown.texts)")
        #expect([1, 3].allSatisfy { shown.lines[$0].words.wholeMatch(of: /\[thing \d\]/) != nil }, "\(shown.texts)")
    }

    /// What the list said with the price beside it stands alone on the thing's page, or in other words; and a word of it is all over the site.
    @Test func aSentenceAboutItIsHiddenWhole() async throws {
        let key = key(), menu = page("Our menu", [(.text, "Try our tomato chutney"), (.heading, "Mains"), (.link, "Vegetable korma"), (.text, "Cashews in a mild cream sauce. · $9.50"), (.text, "With a poppadom"), (.link, "Lamb bhuna"), (.text, "Lamb in a tomato chutney and ginger sauce. · $12.00")])
        _ = try await key.told(); _ = try await key.shown(menu)
        await key.picked(Array(menu.lines[5...6]), among: [Array(menu.lines[2...4])])
        let shown = try await key.shown(page("Lamb bhuna", [(.text, "Lamb in a tomato chutney and ginger sauce."), (.text, "Served hot. Slow-cooked with fresh ginger and tomato."), (.text, "Your sauce is made to order, with ginger if you like, and comes in ten minutes"), (.text, "Made of tomato chutney"), (.text, "With a poppadom")])).lines.map(\.words)
        #expect(shown[0].wholeMatch(of: /\[text \d+\]\./) != nil && shown[1].wholeMatch(of: /Served hot\. \[text \d+\]\./) != nil, "\(shown)")
        #expect(shown[2].hasPrefix("Your ") && shown[2].hasSuffix("if you like, and comes in ten minutes") && !shown[2].contains("ginger") && shown[3] == "Made of tomato chutney" && shown[4].wholeMatch(of: /\[text \d+\]/) != nil, "\(shown)")
        #expect(try await key.real(shown[1], for: nil) == "Served hot. Slow-cooked with fresh ginger and tomato.")
    }

    /// Two that begin alike are two, and a word that stands all over the site says nothing of the one that has it too.
    @Test func twoOfOneNameAreTwo() async throws {
        let key = key(), sizes = page("Vegetable dishes", [(.link, "Basket"), (.link, "Delivery"), (.button, "Vegetable korma, large"), (.text, "With free delivery"), (.button, "Vegetable korma, small"), (.text, "For one")])
        _ = try await key.told(); _ = try await key.shown(sizes)
        await key.picked(Array(sizes.lines[2...3]), among: [Array(sizes.lines[4...5])])
        let shown = try await key.shown(page("Thank you", [(.text, "Vegetable korma, large"), (.text, "Vegetable korma, small"), (.text, "Delivery at eight")])).lines.map(\.words)
        #expect(shown[0] != shown[1] && !shown.contains { $0.has("large") || $0.has("small") } && shown[2] == "Delivery at eight", "\(shown)")
        #expect(try await [key.real(shown[0], for: nil), key.real(shown[1], for: nil)] == ["Vegetable korma, large", "Vegetable korma, small"])
    }

    /// The list again, as it was: labels there would say by their places what each of them stands for.
    @Test func theListStandsAsItDid() async throws {
        let key = key()
        _ = try await key.told()
        let before = try await key.shown(menu)
        await after(0, key)
        #expect(try await key.shown(menu).lines.map(\.words) == before.lines.map(\.words))
        // With what the site says there of the picked one: in the list nothing, and above it a label.
        var added = menu
        added.lines[3].words = "Vegetable korma, added"
        added.lines.insert(Line(.text, "Your basket: Vegetable korma, $9.50", place: 90), at: 1)
        let shown = try await key.shown(added)
        #expect(shown.lines.filter { $0.place != 90 }.map(\.words) == before.lines.map(\.words), "\(shown.texts)")
        #expect(shown.lines.first { $0.place == 90 }?.words.has("korma") == false && shown.lines.first { $0.place == 90 }?.words.contains("9.50") == false)
    }

    /// All of them to choose from on another page, the picked one chosen.
    @Test func whichIsChosenIsntSaid() async throws {
        let key = key()
        _ = try await key.told(); _ = try await key.shown(menu)
        await after(2, key)
        var form = page("Your order", [(.heading, "Your dish"), (.choice, "Vegetable korma"), (.choice, "Lamb bhuna"), (.choice, "Vegetable jalfrezi"), (.button, "Go on")])
        for index in 1...3 { form.lines[index].isOn = index == 3 }
        let shown = try await key.shown(form)
        #expect(shown.lines[1...3].map(\.words) == ["Vegetable korma", "Lamb bhuna", "Vegetable jalfrezi"] && !shown.lines.contains { $0.isOn == true }, "\(shown.texts)")
    }

    /// What Claude read on the one's own page before says it as well as its name does.
    @Test func itsOwnPageIsntToldAgain() async throws {
        let key = key(), about = "A favourite of the house since 1987, slowly cooked"
        _ = try await key.told(); _ = try await key.shown(menu)
        #expect(try await key.shown(page("Lamb bhuna", [(.link, "Basket"), (.heading, "Lamb bhuna"), (.text, about), (.button, "Add to basket")])).texts.contains(about))
        await after(1, key)
        let shown = try await key.shown(page("Your order", [(.link, "Basket"), (.text, about), (.button, "Send the order")]))
        #expect(!shown.texts.contains { $0.contains("favourite") } && shown.lines[0].words == "Basket" && shown.lines[2].words == "Send the order", "\(shown.texts)")
    }

    /// A line in other words that still says which: the local model finds those.
    @Test func otherWordsForItAreHiddenToo() async throws {
        let key = key(Scripted(clues: ["coconut"]))
        _ = try await key.told(); _ = try await key.shown(menu)
        await after(0, key)
        let shown = try await key.shown(page("Your order", [(.text, "Our coconut classic"), (.text, "It'll be there by eight")]))
        #expect(!shown.texts.contains { $0.contains("coconut") } && shown.lines[1].words == "It'll be there by eight", "\(shown.texts)")
    }

    /// Days and times to choose from, however the next page writes them.
    @Test func daysAndTimes() async throws {
        let key = Key(Errand(ask: "Book me a massage", site: "Quillfeather Spa", purpose: "Massages", today: Date(timeIntervalSince1970: 1_798_000_000)), picker: Scripted())
        _ = try await key.told()
        let list = page("Choose a time", [(.heading, "When would you like to come?"), (.button, "Tuesday 19 January, 10:00"), (.button, "Thursday 21 January, 10:00"), (.button, "Thursday 21 January, 14:30")])
        _ = try await key.shown(list)
        await key.picked([list.lines[3]], among: [[list.lines[1]], [list.lines[2]]])
        let shown = try await key.shown(page("Your visit", [(.text, "Thursday, January 21, 2027 at 14:30"), (.text, "2027-01-21"), (.text, "Please come ten minutes early")]))
        #expect(!shown.texts.contains { $0.has("Thursday") || $0.contains("21") || $0.contains("14:30") } && shown.lines[2].words == "Please come ten minutes early", "\(shown.texts)")
    }

    /// Two that only differ behind their name: a page that has both says which is which without saying which was picked.
    @Test func twoOfOneName() async throws {
        let key = key(), shop = page("Our menu", [(.button, "Korma (large), $9.50"), (.button, "Korma (small), $6.50")])
        _ = try await key.told(); _ = try await key.shown(shop)
        await key.picked([shop.lines[0]], among: [[shop.lines[1]]])
        let shown = try await key.shown(page("Your basket", [(.text, "Korma (large), $9.50"), (.link, "Korma (small), $6.50 instead")]))
        let numbers = shown.lines.map { $0.words.firstMatch(of: /\[thing (\d+)/)?.1 }
        #expect(numbers[0] != nil && numbers[1] != nil && numbers[0] != numbers[1] && !shown.texts.contains { $0.has("Korma") || $0.contains("$") }, "\(shown.texts)")
    }

    /// Each with the same button: what it's called stands above it.
    @Test func theSameButtonForAll() async throws {
        let key = key(), shop = page("Our menu", [(.heading, "Vegetable korma"), (.button, "Add to basket"), (.heading, "Lamb bhuna"), (.button, "Add to basket")])
        _ = try await key.told(); _ = try await key.shown(shop)
        await key.picked(Array(shop.lines[0..<2]), among: [Array(shop.lines[2..<4])])
        let shown = try await key.shown(page("Your basket", [(.text, "Lamb bhuna or Vegetable korma"), (.button, "Add to basket")]))
        #expect(!shown.texts.contains { $0.has("korma") || $0.has("bhuna") } && shown.lines[1].words == "Add to basket", "\(shown.texts)")
    }
}
