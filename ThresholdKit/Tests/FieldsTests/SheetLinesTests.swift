import Fields
import Foundation
import Testing

/// What the approval sheet shows beside the commitment (milestone 9, stepping in): shown whole, and signed by a digest that every bit of it changes.
struct SheetLinesTests {
    static let said = SheetLines.Entered("How many people", "4", .said)
    static let agreed = SheetLines.Agreement("I agree to the hall's terms.")

    @Test("The digest changes with every part of the lines and with the ask's own salt, and nothing kept can be tried against without it")
    func digests() throws {
        let base = SheetLines(entered: [Self.said], agreements: [Self.agreed])
        var changed: [(String, SheetLines)] = []
        func change(_ what: String, _ edit: (inout SheetLines) -> Void) {
            var copy = base
            edit(&copy)
            changed.append((what, copy))
        }
        change("a question") { $0.entered[0].question = "How many persons" }
        change("an answer") { $0.entered[0].answer = "5" }
        change("whose words") { $0.entered[0].source = .note }
        change("the site's") { $0.entered[0].source = .site }
        change("a line more") { $0.entered.append(Self.said) }
        change("a line fewer") { $0.entered = [] }
        change("a sentence") { $0.agreements[0].words = "I agree to the hall's term." }
        change("a sentence fewer") { $0.agreements = [] }
        change("sent before") { $0.isAgain = true }
        change("where a question ends") { ($0.entered[0].question, $0.entered[0].answer) = ("How many people4", "") }
        #expect(Set(([base] + changed.map(\.1)).map(\.digest)).count == changed.count + 1, "\(changed.filter { $0.1.digest == base.digest }.map(\.0))")
        #expect(SheetLines(entered: [Self.said], agreements: [Self.agreed]).digest != base.digest, "another ask's salt")
        let read = try JSONDecoder().decode(SheetLines.self, from: JSONEncoder().encode(base))
        #expect(read == base && read.digest == base.digest, "the iPhone makes the same from what it's sent")
    }

    @Test("An answer whose origin a phone doesn't know yet is read, shown as the site's own are, and signed as it was sent")
    func unknownOrigin() throws {
        let all: [SheetLines.Entered.Source] = [.said, .note, .chosen, .site]
        #expect(all.map(\.rawValue) == ["said", "note", "chosen", "site"] && all.map(\.isOurs) == [true, true, true, false])
        let sent = SheetLines(entered: [Self.said, .init("Towel hire, $6", "Yes", .init(rawValue: "partner"))]), read = try JSONDecoder().decode(SheetLines.self, from: JSONEncoder().encode(sent))
        #expect(read == sent && read.digest == sent.digest && read.isShowable && !read.entered[1].source.isOurs)
        // An origin is a word in what's sent, as it always was.
        #expect(try JSONDecoder().decode(SheetLines.Entered.self, from: Data(#"{"question": "How many people", "answer": "4", "source": "said"}"#.utf8)) == Self.said)
        #expect(String(decoding: try JSONEncoder().encode(Self.said), as: UTF8.self).contains(#""source":"said""#))
    }

    @Test("What's to be agreed to is there whole, up to what a page may hold in all its boxes together; past that, or too heavy for the link, none of it can be asked for")
    func agreements() {
        #expect(SheetLines.Agreement("  I agree\n to  this ").words == "I agree to this")
        #expect([" \u{200B}\u{3164} \u{2060}", " \u{2610} * ", "\u{2026}"].allSatisfy { SheetLines.Agreement($0).words.isEmpty }, "words that draw nothing are none, and so are signs alone")
        let most = SheetLines.longestAgreed, wide = "\u{20BB7}", family = "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}\u{200D}\u{1F466}"
        func shows(_ sentences: String...) -> Bool { SheetLines(agreements: sentences.map(SheetLines.Agreement.init)).isShowable }
        #expect(shows(String(repeating: "a", count: most)) && !shows(String(repeating: "a", count: most + 1)))
        #expect(shows(String(repeating: "a", count: most - 5), "agree") && !shows(String(repeating: "a", count: most - 4), "agree"))
        #expect(shows(String(repeating: wide, count: most)), "letters of four bytes each still fit")
        #expect(!shows(String(repeating: family, count: most)), "signs of many letters don't")
    }

    @Test("Long words are drawn in pieces that end with a sentence, or a word, and are the words to the letter", arguments: [
        String(repeating: "Places are held for one hour. Is that all right? It is! ", count: 90), String(repeating: "and the hall may change the room ", count: 60),
        String(repeating: "a", count: 1_501), String(repeating: "\u{3053}\u{308C}\u{306F}\u{898F}\u{7D04}\u{3067}\u{3059}\u{3002}", count: 200), "I agree.", ""])
    func pieces(_ sentence: String) {
        let agreement = SheetLines.Agreement(sentence), pieces = agreement.pieces()
        #expect(pieces.joined() == agreement.words && pieces.allSatisfy { $0.count <= 500 } && (pieces.count == 1 || pieces.allSatisfy { !$0.isEmpty }))
        #expect(pieces.count <= agreement.words.count / 250 + 1, "and no more of them than it takes")
        let ends = pieces.dropLast().compactMap(\.last)
        if sentence.contains("?") { #expect(!ends.isEmpty && pieces.dropLast().allSatisfy { ".?!".contains($0.trimmingCharacters(in: .whitespaces).last!) }) }
        if sentence.contains("room") { #expect(!ends.isEmpty && ends.allSatisfy { $0 == " " }, "a word is never cut") }
    }

    @Test("How many things the site had set is said where any of them names an amount of money, in whichever currency and place, and never of the person's side's own")
    func setWithAPrice() {
        func count(_ lines: SheetLines.Entered...) -> Int? { SheetLines(entered: lines).setWithAPrice }
        let priced = SheetLines.Entered("Extras: Towel hire, $6 a month", "Yes", .site), room = SheetLines.Entered("Which room", "South room", .site)
        #expect(count(priced) == 1 && count(room, priced, Self.said) == 2 && count(room, .init("Extras: Towel hire, $6 a month", "Yes", .init(rawValue: "later"))) == 2)
        #expect(count() == nil && count(room) == nil && count(room, .init("Extras: Towel hire, $6 a month", "Yes", .chosen), .init("Deposit", "$40", .said), .init("Budget", "$40", .note)) == nil)
        for price in ["€ 6", "6,00 €", "+£6", "US$6", "₹500", "CHF 12.50", "12,50 EUR", "SEK50", "٦ ر.ق \u{FDFC}"] {
            #expect(count(.init("Towel hire \(price)", "Yes", .site)) == 1 && count(.init("Delivery", "Courier, \(price)", .site)) == 1, "\(price)")
        }
        // The question can hold the sign, or the code, and the answer the number.
        #expect(count(.init("Tip in $", "5", .site)) == 1 && count(.init("Tip, EUR", "5", .site)) == 1)
        for other in ["2", "Room 14", "09:00", "EURO 2028", "Pay in EUR", "In $", "5 more, in EUR"] { #expect(count(.init("Extras", other, .site)) == nil, "\(other)") }
    }

    @Test("What nobody asked for stands before everything else; what came out says what the site had, is signed with it, and isn't counted among what the site has set; no other line may say it had something else")
    func takenOut() throws {
        let cover = SheetLines.Entered("Cover, $9", "Yes", .unasked), card = SheetLines.Entered("Your card", "Post", .takenOut, was: "Courier,  $14"), people = SheetLines.Entered("How many", "4", .said)
        let lines = SheetLines(entered: [people]).adding([card, cover])
        #expect(lines.entered == [cover, people, card] && card.was == "Courier, $14" && !card.source.isOurs && !cover.source.isOurs && lines.isShowable && lines.setWithAPrice == 1)
        let same = SheetLines.Entered("Lunch, $11", "No", .takenOutSameTotal, was: "Yes"), first = lines.adding([same])
        #expect(first.entered == [cover, same, people, card] && first.isShowable && first.setWithAPrice == 1 && !same.source.isOurs)
        #expect(SheetLines(entered: [card, same]).setWithAPrice == nil)
        // What the site changed with something home put right: first too, with what it said before, and nothing the site had set.
        let price = SheetLines.Entered("Price", "$42.00", .changed, was: "$35.00")
        #expect(lines.adding([price]).entered == [cover, price, people, card] && lines.adding([price]).isShowable && !price.source.isOurs && !price.source.isTakenOut && SheetLines(entered: [price]).setWithAPrice == nil)
        #expect(!SheetLines(entered: [.init("Price", "$42.00", .changed)]).isShowable && lines.adding([price]).digest != lines.adding([.init("Price", "$42.00", .changed, was: "$36.00")]).digest)
        #expect(try JSONDecoder().decode(SheetLines.self, from: JSONEncoder().encode(lines)) == lines)
        for (question, answer, source, was) in [("Your card", "Post", SheetLines.Entered.Source.takenOut, "Email"), ("Your card", "Post", .takenOut, ""), ("Your card", "Post", .site, nil), ("Your card", "Post", .takenOutSameTotal, "Courier, $14")] as [(String, String, SheetLines.Entered.Source, String?)] {
            var other = lines
            other.entered[2] = SheetLines.Entered(question, answer, source, was: was)
            #expect(other.digest != lines.digest)
        }
        for wrong in [SheetLines.Entered("Your card", "Post", .takenOut), .init("Your card", "Post", .site, was: "Courier"), .init("Your card", "Post", .takenOut, was: ""), .init("Your card", "Post", .takenOutSameTotal), .init("Your card", "Post", .takenOut, was: String(repeating: "a", count: 301))] {
            #expect(!SheetLines(entered: [wrong]).isShowable, "\(wrong)")
        }
    }

    @Test("Nothing that can't be shown whole, or that says less than it is, is asked for")
    func showable() {
        #expect(SheetLines(entered: [Self.said], agreements: [Self.agreed], isAgain: true).isShowable && SheetLines(isAgain: true).isShowable)
        #expect(!SheetLines().isShowable && SheetLines().isEmpty)
        var loose = Self.agreed
        loose.words = "I agree  to this"
        var reordered = Self.said
        reordered.answer = "4\u{202E}0"
        var bad: [SheetLines] = [SheetLines(agreements: [loose]), SheetLines(entered: [reordered]), SheetLines(entered: [.init("", "4", .said)]), SheetLines(entered: [.init("How many", " ", .said)]),
                                 SheetLines(entered: [.init("How many", String(repeating: "4", count: SheetLines.longest + 1), .said)]), SheetLines(agreements: [.init(" ")])]
        bad.append(SheetLines(entered: Array(repeating: Self.said, count: SheetLines.mostEntered + 1)))
        bad.append(SheetLines(agreements: Array(repeating: Self.agreed, count: SheetLines.mostAgreements + 1)))
        // The site's own don't end a run by their number, whoever's stand above them; only what a frame can't carry does.
        let site = SheetLines.Entered("Extras: Towel hire, $6 a month", "Yes", .site), ours = Array(repeating: Self.said, count: SheetLines.mostEntered)
        #expect(SheetLines(entered: ours + Array(repeating: site, count: 60)).isShowable)
        bad.append(SheetLines(entered: Array(repeating: site, count: 60) + ours + [.init("Which room", "North room", .chosen)]))
        bad.append(SheetLines(entered: Array(repeating: .init(String(repeating: "a", count: SheetLines.longest), "Yes", .site), count: 200)))
        for (index, lines) in bad.enumerated() { #expect(!lines.isShowable, "\(index)") }
    }
}
