import Foundation
@testable import Mask
import Testing

/// What home picked stays hidden from Claude on every page after it.
struct OfferTests {
    private let ask = "Order me dinner from the curry house, whatever's right for me"
    private func key(_ picker: Scripted = Scripted()) -> Key { Key(Errand(ask: ask, notes: ["I'm allergic to walnuts"], site: "Lindmere Curry House", purpose: "Dinner brought to your door", today: .now), picker: picker) }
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
            #expect(shown.lines[0].words == "Basket" && shown.lines[5].words == "Delivery $2.00" && shown.lines[7].words == "All dishes come with rice")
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
