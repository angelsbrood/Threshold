import Foundation
import Synchronization
@testable import Mask
import Testing

private func errand(_ ask: String, notes: [String] = [], details: [String: String] = [:]) -> Errand {
    Errand(ask: ask, notes: notes, details: details, site: "Mock Messages", purpose: "Send messages to people you know", today: Date(timeIntervalSince1970: 1_798_400_000))
}

private func inbox(_ people: [(given: String, family: String)]) -> Page {
    var lines = [Line(.link, "Mock Messages", place: 0), Line(.heading, "Messages", place: 1), Line(.link, "New message", place: 2)]
    let last = ["See you at 5", "Will do, thanks!", "Mark as read", "Did you get the keys?", "You: on my way", "Rose petals, 3 for $12.50", "Call me when you're home"]
    for (index, person) in people.enumerated() { lines.append(Line(.link, "\(person.given) \(person.family)\n\(last[index % last.count])", place: 3 + index)) }
    return Page(title: "Messages · Mock Messages", lines: lines)
}

/// The pages of a messenger as somebody goes through them for `one` of `people`.
private func messenger(_ one: (given: String, family: String), _ people: [(given: String, family: String)]) -> [Page] {
    let whole = "\(one.given) \(one.family)", handle = "\(one.given).\(one.family.replacing(" ", with: ""))".lowercased()
    return [
        inbox(people),
        Page(title: "\(whole) · Mock Messages", lines: [
            Line(.link, "All messages", place: 0), Line(.heading, whole, place: 1), Line(.text, "Hi, it's \(one.given). Are you there?", place: 2),
            Line(.text, "\(one.given)'s number has changed", place: 3), Line(.text, "@\(handle)", place: 4), Line(.box, "Message", place: 5), Line(.button, "Review", place: 6),
        ]),
        Page(title: "New message", lines: people.enumerated().map { Line(.choice, "\($1.given) \($1.family)", question: "To", group: 1, isOn: false, place: $0) } + [Line(.box, "Message \(one.given)", holds: "Hi \(one.given)", place: 90)]),
        Page(title: "Review and send", lines: [Line(.heading, "Review and send", place: 0), Line(.text, "To", place: 1), Line(.text, whole, place: 2), Line(.button, "Send to \(whole.uppercased())", place: 3)]),
        Page(title: "Sent", lines: [Line(.heading, "Sent to \(whole)", place: 0), Line(.text, "Message 41 is on its way.", place: 1)]),
    ]
}

@Suite struct Names {
    @Test func theAskAndTheContactListShowTheSameOtherName() async throws {
        let key = Key(errand("Let Hettie know the gate code has changed"), draw: Seeded(1))
        let told = try await key.told()
        #expect(told.hasPrefix("Let ") && told.hasSuffix(" know the gate code has changed") && !told.contains("Hettie"))
        let other = told.words[1].text
        let page = try await key.shown(inbox([("Hettie", "Marlowe"), ("Henrietta", "Marlowe"), ("Tom", "Baxter")]))
        let rows = page.lines.dropFirst(3).map { $0.words.split(separator: "\n")[0].split(separator: " ").map(String.init) }
        #expect(rows[0][0] == other)
        #expect(rows[0][1] == rows[1][1], "two who share a surname still share one")
        #expect(Set(rows.map { $0[0] }).count == 3, "two people stay two people")
        #expect(page.lines.compactMap(\.number) == Array(1...5))
        #expect(page.lines[0].words == "Mock Messages" && page.lines[2].words == "New message", "the site's own words stay")
        let back = try await key.real("Hi \(other), the code is 4471. Tell \(rows[1].joined(separator: " ")) too.", for: nil)
        #expect(back == "Hi Hettie, the code is 4471. Tell Henrietta Marlowe too.")
    }

    @Test(arguments: 0..<60) func nobodysNameGetsOutAndEveryLineComesBack(seed: Int) async throws {
        var draw = Seeded(seed)
        let people = Folk.people(9, &draw), one = people[seed % 9]
        let asks = ["Let \(one.given) know the gate code has changed", "Message \(one.given) \(one.family) that I'm on my way", "Can you tell \(one.given) the keys are under the mat?"]
        let ask = asks[seed % asks.count]
        let key = Key(errand(ask, notes: ["\(one.given) \(one.family) is in the flat below"], details: ["name": "Ottoline Quarrie"]), draw: Seeded(seed + 1000))
        var shown = [try await key.told()]
        for real in messenger(one, people) {
            let page = try await key.shown(real)
            shown += page.told
            #expect(Set(page.lines.map(\.place)) == Set(real.lines.map(\.place)))
            for line in page.lines where !line.words.contains(covered) {
                let back = try await key.real(line.words, for: line)
                #expect(back == real.lines.first { $0.place == line.place }!.words)
            }
        }
        let secrets = people.flatMap { [$0.given, $0.family] } + ["Ottoline", "Quarrie"]
        for text in shown {
            for secret in secrets where secret.count > 3 && !["Will", "Mark", "Rose"].contains(secret) { #expect(!text.replacing("'s", with: "").holds(secret), "\(secret) in \(text)") }
            for secret in secrets { #expect(!text.words.contains { $0.isCapitalized && $0.folded == secret.folded } || ["Will do", "Mark as", "Rose petals"].contains { text.contains($0) }, "\(secret) in \(text)") }
        }
    }

    @Test func aMadeUpNameThatStandsThereForRealGetsAnother() async throws {
        let key = Key(errand("Let Hettie know I'm late"), draw: Seeded(3))
        let other = try await key.told().words[1].text
        let page = try await key.shown(inbox([("Hettie", "Marlowe"), (other, "Baxter")]))
        let names = page.lines.dropFirst(3).map { $0.words.words[0].text }
        #expect(names[0] == other && names[1] != other)
        #expect(try await key.real(names[1], for: nil) == other)
        #expect(try await key.real(names[0], for: nil) == "Hettie")
        // In small letters, where nothing says it's a name.
        let small = Key(errand("Let Hettie know I'm late"), draw: Seeded(3)), word = other.lowercased()
        let line = try await small.shown(Page(title: "", lines: [Line(.text, "the \(word) of it", place: 0)])).lines[0].words
        #expect(!line.contains(word))
        #expect(try await small.real(line, for: nil) == "the \(word) of it")
    }

    @Test(arguments: ["hettiemarlowe", "HettieM", "marlowe88", "xhettiex", "https://messages.test/u/hettie-marlowe?to=hettiemarlowe"])
    func aNameWithinAWordIsFound(text: String) async throws {
        let key = Key(errand("Let Hettie Marlowe know I'm late"), draw: Seeded(11))
        let shown = try await key.shown(Page(title: "", lines: [Line(.text, "Seen by \(text) today", place: 0)])).lines[0].words
        #expect(!shown.holds("hettie") && !shown.holds("marlowe") && !shown.contains(covered), "\(shown)")
        #expect(try await key.real(shown, for: nil) == "Seen by \(text) today")
    }

    @Test func aMadeUpNameIsFoundHoweverItsWritten() async throws {
        let key = Key(errand("Let Hettie Marlowe know I'm late"), draw: Seeded(4))
        let words = try await key.told().words, given = words[1].text, family = words[2].text
        let hex = given.utf8.map { String(format: "%%%02X", $0) }.joined()
        let ways = [
            "https://messages.test/thread/\(given.lowercased())", "to=\(given)+\(family)&text=hi", "to=\(hex)", "to=\(hex.replacing("%", with: "%25"))",
            #"{"to":"\#(given.unicodeScalars.map { String(format: "\\u%04x", $0.value) }.joined())"}"#, "to=&#\(given.unicodeScalars.first!.value);\(given.dropFirst())",
            "{\"to\":\"\(given.uppercased())\"}", "/u/\(given.lowercased())-\(family.lowercased())", "q=" + Data("to \(given)".utf8).base64EncodedString(), "name=\(given.prefix(3))-\(given.dropFirst(3))",
        ]
        for way in ways { #expect(key.madeUp(in: way).contains(given), "\(way)") }
        #expect(key.madeUp(in: "to=Hettie+Marlowe&text=The+gate+code+has+changed").isEmpty)
    }

    /// Somebody's name is found whatever the page has beside it: the same in small letters, one as short as a word, or in other letters.
    @Test(arguments: [(["Hettie sent you a photo", "hettie.m@post.test"], ["Hettie", "hettie"]), (["Hettie sent you a photo", "hi hettie", "hettie liked this"], ["Hettie", "hettie"]), (["Oyelaran sent you a photo", "/u/oyelaran"], ["Oyelaran", "oyelaran"]),
                      (["Message Li", "Dev", "Li Li", "Bo's number"], ["Li", "Dev", "Bo"]), (["Оксана sent you a photo", "Message Ελένη", "Message 秀英", "秀英"], ["Оксана", "Ελένη", "秀英"])])
    func aNameHidesBehindNothing(lines: [String], names: [String]) async throws {
        for picker in [Scripted(plain: ["Message"]) as (any Picking)?, nil] {
            let shown = try await Key(errand("Find the last message"), picker: picker, draw: Seeded(1)).shown(Page(title: "", lines: lines.enumerated().map { Line(.text, $1, place: $0) })).lines.map(\.words)
            #expect(!names.contains { name in shown.contains { $0.has(name) || $0.contains(name) } }, "\(shown)")
        }
    }

    /// A sign nobody sees within a name, "Ro\u{AD}sa", hides neither the name nor makes the key ask for ever.
    @Test(.timeLimit(.minutes(5)), arguments: ["Rosa", "Ivy", "Ed"], ["\u{AD}", "\u{200B}"]) func aSignNobodySeesInAName(name: String, sign: String) async throws {
        let split = String(name.prefix(1)) + sign + name.dropFirst()
        for picker in [Scripted(), Scripted(plain: [name, split]), Scripted(isSilent: true), nil] {
            let shown = try await Key(errand("Order a kettle", details: ["name": "\(name) Marlowe"]), picker: picker, draw: Seeded(1)).shown(Page(title: "", lines: [Line(.text, "Dear \(split),", place: 0), Line(.text, "\(split) Marlowe", place: 1)])).lines.map(\.words)
            #expect(!shown[1].has(name) && !shown[1].has(split) && !shown[1].contains("Marlowe"), "\(shown)")
        }
        #expect(try await Key(errand("Tell Bohdan I'm late"), draw: Seeded(1)).told().hasSuffix(" I'm late"))
    }

    /// In the ask and the notes as well: "Message Li that I'm late".
    @Test func aShortNameInTheAsk() async throws {
        let told = try await Key(errand("Message Li that I'm late. Bo's number is on the fridge", notes: []), picker: Scripted(plain: ["Message"]), draw: Seeded(1)).told()
        #expect(!told.has("Li") && !told.has("Bo") && told.hasPrefix("Message "), "\(told)")
    }

    /// A family word only a page has, and what a note that stays home says, are hidden there too.
    @Test func whatOnlyAPageRepeats() async throws {
        let key = Key(Errand(ask: "Cancel the gym", notes: ["We're going through a divorce."], site: "Fenn Gym", today: .now), picker: Scripted(isPrivate: ["divorce"]), draw: Seeded(1))
        #expect(try await !key.told().contains("divorce"))
        let shown = try await key.shown(Page(title: "", lines: [Line(.text, "Because you told us about your divorce", place: 0), Line(.text, "Dana (my sister)", place: 1)])).lines.map(\.words)
        #expect(!shown[0].contains("divorce") && !shown[1].contains("Dana") && !shown[1].contains("sister"), "\(shown)")
    }

    /// "Bill Marlowe Books" is what to do and for whom, "Mark is coming" somebody: a model says, and where none does it's a name.
    @Test func aVerbThatIsAName() async throws {
        for (picker, isTold) in [(Scripted(plain: ["Bill"]), true), (Scripted(), false), (Scripted(silentOn: .isName), false)] {
            let told = try await Key(errand("Bill Copperlane Books £600 all in"), picker: picker, draw: Seeded(1)).told()
            #expect(told.hasPrefix("Bill ") == isTold && !told.has("Copperlane") && told.contains(" £600 all in"), "\(told)")
        }
        #expect(try await !Key(errand("Will has asthma, so no bleach"), picker: Scripted(plain: []), draw: Seeded(1)).told().has("Will"))
    }

    /// A list of countries stays the site's own, but for the person's, which changes places with another on it; and a
    /// Georgia among people is one of them.
    @Test(arguments: 0..<10) func aListOfCountriesCanBeChosenFrom(seed: Int) async throws {
        let countries = ["Australia", "Canada", "France", "Germany", "Georgia", "Ireland", "Italy", "Jordan", "Spain"], page = Page(title: "", lines: countries.enumerated().map { Line(.choice, $1, place: $0) })
        for picker in [Scripted(), nil] {
            #expect(try await Key(errand("Send my order"), picker: picker, draw: Seeded(seed)).shown(page).lines.map(\.words) == countries)
            let key = Key(errand("Send my order to Spain"), picker: picker, draw: Seeded(seed)), told = try await key.told()
            let shown = try await key.shown(page).lines
            #expect(!told.has("Spain") && Regions.countries.contains { told.has($0[0]) }, "\(told)")
            #expect(shown.count { countries.contains($0.words) } >= countries.count - 1 && shown.first { $0.place == 8 }.map { told.has($0.words) } == true, "\(told) \(shown.map(\.words))")
            let people = try await Key(errand("Send my order"), picker: picker, draw: Seeded(seed)).shown(Page(title: "", lines: ["Georgia", "Georgia Marlowe", "Jordan"].enumerated().map { Line(.text, $1, place: $0) })).lines.map(\.words)
            #expect(!people.contains { $0.has("Georgia") || $0.has("Jordan") }, "\(people)")
        }
    }

    @Test func thePoolHasNoOrdinaryWords() {
        let all = Invented.common.values.joined()
        #expect(all.count > 250 && Set(all.map(\.folded)).count == all.count)
        for name in all { #expect(name.count > 4 && Lexicon.isSpelled(name) && !Lexicon.isOrdinary(name.folded) && !all.contains { $0 != name && $0.folded.contains(name.folded) }, "\(name)") }
    }

    /// Somebody called like a made-up one is somebody else, though a page has only "Susan's ticket" of them.
    @Test(arguments: ["%'s ticket", "%’s ticket", "% sent a photo"]) func whoIsCalledLikeAMadeUpOneGetsAnother(line: String) async throws {
        let key = Key(errand("Message Hettie"), picker: Scripted(), draw: Seeded(1)), made = try #require(try await key.told().words.last?.text)
        let real = Line(.text, line.replacing("%", with: made), place: 0), shown = try await key.shown(Page(title: "", lines: [real])).lines[0]
        #expect(!shown.words.hasPrefix(made), "\(shown.words)")
        #expect(try await key.real(shown.words, for: shown) == real.words)
    }

    /// A real name may have a made-up one within it: that isn't it, going back.
    @Test func aMadeUpNameWithinARealOneIsNotIt() async throws {
        let key = Key(errand("Message Hettie"), picker: Scripted(), draw: Seeded(1)), made = try #require(try await key.told().words.last?.text)
        let line = Line(.text, "Message \(made)son", place: 0), shown = try await key.shown(Page(title: "", lines: [line])).lines[0]
        #expect(!shown.words.has(made + "son"))
        #expect(try await key.real(shown.words, for: shown) == line.words)
        #expect(!key.madeUp(in: "to=\(made)").isEmpty && key.madeUp(in: "to=\(made)son").isEmpty)
    }

    /// A place this Mac doesn't know may be somebody: what stands for it is good for both, so that "from Clayton to Stafford"
    /// is a train still.
    @Test(arguments: 0..<10) func whatMayBeAPlaceGetsANameThatIsBoth(seed: Int) async throws {
        let key = Key(errand("Is there a direct train from Inchkeld to Osierwick?"), picker: Scripted(), draw: Seeded(seed)), told = try await key.told().words
        for word in [told[6], told[8]] { #expect(Invented.kind(of: word.text) == .either, "\(word.text)") }
        let shown = try await key.shown(Page(title: "", lines: [Line(.text, "Dana Marlowe", place: 0), Line(.text, "Calls at Fenstock", place: 1)])).lines.map(\.words)
        #expect(shown[0].words.map { Invented.kind(of: $0.text) } == [.given, .family] && Invented.kind(of: shown[1].words.last!.text) == .either, "\(shown)")
    }

    /// A name that only comes about where two other words meet isn't one: "Siobhan sent", "Bartholomew and Al".
    @Test func whereTwoWordsMeetIsNoName() {
        for (sent, made) in [("Siobhán sent you a photo", "Hansen"), ("Share with Bartholomew and Al", "Wanda"), ("to=Bartholomew+and+Al", "Wanda")] { #expect(Sent(sent).holds([made]).isEmpty, "\(sent)") }
        for sent in ["to=Han-sen", "HAN SEN", "u/hansen99", "xhansenx", "to:Han.sen,ok", "name=H%61nsen"] { #expect(Sent(sent).holds(["Hansen"]) == ["Hansen"], "\(sent)") }
    }

    @Test func aCoverCantBeWritten() async throws {
        let key = Key(errand("Let Hettie know I'm late"), draw: Seeded(5))
        await #expect(throws: Key.Refusal.holdsCover) { try await key.real("Hi \(covered)", for: nil) }
        #expect("\(key)" == "a key of 1 entries")
    }

    @Test(arguments: [
        ("Ask Will to bring the keys", "Will"), ("tell priya im late", "priya"), ("Swap my Tuesday shift with Dana", "Dana"), ("Book me with Dr Ford at the Leeds clinic", "Ford"),
        ("Book me with Dr Ford at the Leeds clinic", "Leeds"), ("Is Grace Oyelaran-Smith coming on Friday?", "Grace"), ("Write to Ludwig van der Berg", "Berg"), ("Thank HETTIE for the flowers", "HETTIE"),
    ]) func aNameInTheAskIsFound(ask: String, name: String) async throws {
        let told = try await Key(errand(ask), draw: Seeded(6)).told()
        #expect(!told.words.contains { $0.folded == name.folded }, "\(told)")
        #expect(told.contains(ask.words[0].text))
    }

    @Test(arguments: ["No", "Yes", "Wednesdays", "Old price", "Page 2", "Part 1", "Price", "Real wood", "List", "Wednesdays and Fridays", "Case", "Total", "The Think Tank"])
    func anOrdinaryWordThatThisMacListsAsANameStays(text: String) async throws {
        #expect(try await Key(errand("Put Oskar down for it"), draw: Seeded(8)).shown(Page(title: "", lines: [Line(.text, text, place: 0)])).lines[0].words == text)
    }

    /// A name that's a word too is swapped where only somebody can stand, and never covered there.
    @Test func whatIsSomebodysIsSwapped() async throws {
        let lines = ["Will's account", "Thank you, Will!", "Dear Will", "Is Will coming?"].enumerated().map { Line(.text, $1, place: $0) }
        let shown = try await Key(errand("Ask Will to bring the keys"), draw: Seeded(8)).shown(Page(title: "", lines: lines)).lines.map(\.words)
        #expect(!shown[0].contains("Will") && !shown[0].contains(covered) && shown[0].hasSuffix(" account") && !shown[1].contains("Will") && !shown[1].contains(covered), "\(shown)")
        #expect(!shown.contains { $0.contains("Will") }, "\(shown)")
    }

    /// A name that's a word too, opening a note about somebody the ask doesn't name, or a line of a page.
    @Test(arguments: ["Will", "Grace", "Rose", "Mark", "Frank"]) func aNameThatOpensALineIsAskedAbout(name: String) async throws {
        let notes = ["\(name) has asthma, so no bleach.", "\(name) can't stand for long."], picker = Scripted(isPrivate: ["asthma"], guards: ["asthma", "stand"])
        for note in notes {
            let told = try await Key(errand("Book a cleaner for Friday", notes: [note]), picker: picker, draw: Seeded(4)).told()
            #expect(!told.has(name) && !told.contains(covered) && told.has(note.has("asthma") ? "bleach" : "stand"), "\(told)")
        }
        let shown = try await Key(errand("Book a cleaner for Friday"), picker: picker, draw: Seeded(4)).shown(Page(title: "", lines: [Line(.text, "\(name) sent you a photo", place: 0)])).lines[0].words
        #expect(!shown.has(name) && !shown.contains(covered), "\(shown)")
        let plain = try await Key(errand("\(name) you book a cleaner for Friday?"), picker: Scripted(plain: [name]), draw: Seeded(4)).told()
        #expect(plain.hasPrefix(name), "\(plain)")
    }

    /// The one line that answers the errand: a branch called like a word is told where a model says it's the branch, and
    /// covered where none does.
    @Test func aPlaceThatOpensALineIsAskedAbout() async throws {
        let lines = ["Borrow books, films and more. Riverside is the only branch open on Sundays.", "Riverside", "Northgate", "Riverside walks are free"].enumerated().map { Line(.choice, $1, place: $0) }
        for picker in [Scripted(plain: ["Riverside walks are free"]), nil] {
            let shown = try await Key(errand("Get me a library card for Riverside"), picker: picker, draw: Seeded(4)).shown(Page(title: "", lines: lines)).lines.sorted { $0.place < $1.place }.map(\.words)
            #expect(shown[0] == "Borrow books, films and more. \(picker == nil ? covered : shown[1]) is the only branch open on Sundays." && !shown[1].has("Riverside"), "\(shown)")
            #expect(shown[3] == "\(covered) walks are free", "where it isn't sure it stays covered: \(shown)")
        }
    }

    /// A surname that's a word in small letters somewhere: asked about after a first name, and somebody's where nobody says.
    @Test(arguments: ["Hettie Price", "Selmer Price", "Grace Price"]) func aSurnameThatIsAWordElsewhereIsAskedAbout(name: String) async throws {
        for picker in [Scripted(), nil] {
            let shown = try await Key(errand("What's the price of a clean?"), picker: picker, draw: Seeded(4)).shown(Page(title: "", lines: [Line(.text, name, place: 0), Line(.text, "The price is $20", place: 1)])).lines.map(\.words)
            #expect(!shown[0].has("Price") && shown[1] == "The price is $20", "\(shown)")
        }
        let shown = try await Key(errand("What's the price of a clean?"), picker: Scripted(plain: ["Price"]), draw: Seeded(4)).shown(Page(title: "", lines: [Line(.text, "Olive Price", place: 0)])).lines[0].words
        #expect(shown.has("Price"), "\(shown)")
    }

    /// Where the key misses somebody, on purpose here, nothing about the names' form says which one is real: this Mac
    /// knows them all for names, and the lengths are the same sort. (One that's an ordinary word too would: those stay
    /// out of the pool, or Claude's own words would be taken for them.)
    @Test(arguments: 0..<30) func aNameThatSlipsThroughLooksLikeTheOthers(seed: Int) async throws {
        let real = [("Martha", "Reeves"), ("Philip", "Garner"), ("Teresa", "Dawson"), ("Colin", "Mercer"), ("Laura", "Jennings"), ("Steven", "Whitman"), ("Monica", "Delgado"), ("Adrian", "Barrett")]
        let lines = real.enumerated().map { Line(.text, "\($1.0) \($1.1) left a message", place: $0) }, missed = seed % real.count
        var shown = try await Key(errand("Book a cleaner for Friday"), picker: Scripted(), draw: Seeded(seed)).shown(Page(title: "", lines: lines)).lines.sorted { $0.place < $1.place }.map(\.words)
        for (index, one) in real.enumerated() { #expect(!shown[index].has(one.0) && !shown[index].has(one.1), "\(shown[index])") }
        shown[missed] = lines[missed].words
        func form(_ line: String) -> [Bool] { line.words.prefix(2).flatMap { word in [Lexicon.isSpelled(word.text), word.text.count < 4, word.text.count > 12] } + [line.words.count == 5] }
        #expect(Set(shown.map(form)).count == 1, "\(shown)")
    }

    /// Whoever is called like a made-up one gets another, in any form, and each line comes back as it was.
    @Test(arguments: 0..<20) func realNamesMayBeAsCommonAsMadeUpOnes(seed: Int) async throws {
        var draw = Seeded(seed)
        let people = (0..<40).map { _ in (Invented.name(.given, by: &draw) { _ in false }, Invented.name(.family, by: &draw) { _ in false }) }
        let key = Key(errand("Let \(people[0].0) \(people[0].1) know I'm late"), picker: Scripted(), draw: Seeded(seed + 100))
        _ = try await key.told()
        for part in 0..<4 {
            let page = Page(title: "", lines: people[(part * 10)..<(part * 10 + 10)].enumerated().map { Line(.text, "\($1.0) \($1.1) asked about \($1.0)'s ticket", place: $0) })
            for line in try await key.shown(page).lines {
                let person = people[part * 10 + line.place]
                #expect(!line.words.hasPrefix(person.0) && line.words.words[1].folded != person.1.folded, "\(line.words)")
                #expect(try await key.real(line.words, for: line) == page.lines[line.place].words, "\(line.words)")
            }
        }
    }

    /// Europe is nobody, whatever a model takes it for.
    @Test func aPartOfTheWorldStays() async throws {
        let texts = ["European cover", "Europe", "Cover in Africa and Asia", "Northern Europe"], key = Key(errand("Get cover for my car"), picker: Scripted(plain: []), draw: Seeded(1))
        let shown = try await key.shown(Page(title: "", lines: texts.enumerated().map { Line(.text, $1, place: $0) })).lines.map(\.words)
        #expect(shown == texts, "\(shown)")
    }

    /// Two people may have the same two letters, and a made-up name one's real ones by chance: they're never shown.
    @Test func twoLettersAreNeverTheRealOnes() async throws {
        let page = Page(title: "", lines: ["MP\nMark Price", "MP\nMei Petrov", "HM\nHettie Marlowe"].enumerated().map { Line(.link, $1, place: $0) })
        for seed in 0..<300 {
            let shown = try await Key(errand("Book a cleaner for Friday"), picker: Scripted(), draw: Seeded(seed)).shown(page).lines.map(\.words)
            #expect(!shown.contains { $0.hasPrefix("MP") || $0.hasPrefix("HM") }, "\(shown)")
        }
    }

    /// Somebody may be called like the site; the site keeps its name where it stands whole.
    @Test(arguments: ["Tarrin Marsh", "Hettie Marsh", "Grace Marsh", "Dr Marsh"]) func whoIsCalledLikeTheSiteIsSomebody(name: String) async throws {
        let details = name.hasPrefix("Grace") ? ["given-name": "Grace", "family-name": "Marsh"] : [:]
        let key = Key(Errand(ask: "Order my usual from Marsh Lane Pharmacy", details: details, site: "Marsh Lane Pharmacy", purpose: "Medicines and more", today: .now), picker: Scripted(), draw: Seeded(4))
        #expect(try await key.told().hasPrefix("Order my usual from Marsh Lane Pharmacy"))
        let shown = try await key.shown(Page(title: "Marsh Lane Pharmacy", lines: [Line(.text, "Packed by \(name)", place: 0), Line(.heading, "Marsh Lane Pharmacy", place: 1), Line(.text, "Marsh Lane Pharmacy, open until 9", place: 2)]))
        #expect(!shown.lines[0].words.has("Marsh"), "\(shown.lines[0].words)")
        #expect(shown.title == "Marsh Lane Pharmacy" && shown.lines[1].words == "Marsh Lane Pharmacy" && shown.lines[2].words.hasPrefix("Marsh Lane Pharmacy,"), "\(shown)")
    }

    /// That it's a word in one line says nothing of the next page's.
    @Test func aWordOfOneLineMayBeANameInAnother() async throws {
        let key = Key(errand("Book a cleaner for Friday"), picker: Scripted(plain: ["Mark as read"]), draw: Seeded(4))
        #expect(try await key.shown(Page(title: "", lines: [Line(.text, "Mark as read", place: 0)])).lines[0].words == "Mark as read")
        #expect(try await !key.shown(Page(title: "", lines: [Line(.text, "Mark sent you a photo", place: 0)])).lines[0].words.has("Mark"))
    }

    /// In the person's own words it's swapped wherever it stands, and comes back.
    @Test(arguments: ["Ida", "Will", "Grace", "Hettie"]) func aNameThatOpensANoteIsSwapped(name: String) async throws {
        let note = "\(name) has epilepsy.", key = Key(errand("Book an evening out on Friday for \(name) and me.", notes: [note]), picker: Scripted(isPrivate: ["epilepsy"], guards: ["epilepsy"]), draw: Seeded(4))
        let told = try await key.told()
        #expect(!told.has(name) && !told.contains(covered), "\(told)")
        #expect(try await key.real(try #require(told.split(separator: "\n").last { $0.contains(" has ") }.map(String.init)), for: nil) == note)
        // Where nobody can be asked, too.
        let alone = try await Key(errand("Tell \(name) I'm late. \(name) has the key."), draw: Seeded(4)).told()
        #expect(!alone.has(name) && !alone.contains(covered), "\(alone)")
    }

    @Test(arguments: ["Lotte van der Berg", "Bram van Dijk", "Hettie de Winter", "Lotte van der Stone", "Oskar von Field"]) func aSurnameWithAParticleGoesWhole(name: String) async throws {
        let shown = try await Key(errand("Put Oskar down for it"), picker: Scripted(plain: ["van", "der", "Berg", "Dijk"]), draw: Seeded(8)).shown(Page(title: "", lines: [Line(.text, "Posted by \(name) today", place: 0)])).lines[0].words
        #expect(!name.words.contains { shown.words.map(\.text).contains($0.text) }, "\(shown)")
    }

    @Test func whatMayBeANameIsAskedAboutAndIsOneWhereNobodySays() async throws {
        let page = Page(title: "", lines: ["French", "Christmas", "Olive", "Marlowe"].enumerated().map { Line(.choice, $1, place: $0) })
        let asked = try await Key(errand("Put Oskar down for it"), picker: Scripted(), draw: Seeded(8)).shown(page).lines.map(\.words)
        #expect(asked[..<3] == ["French", "Christmas", "Olive"] && asked[3] != "Marlowe")
        let silent = try await Key(errand("Put Oskar down for it"), picker: Scripted(isSilent: true), draw: Seeded(8)).shown(page).lines.map(\.words)
        #expect(Set(silent).isDisjoint(with: ["Christmas", "Olive", "Marlowe"]))
    }

    @Test func aFirmKeepsWhatItDoesAndAPersonKeepsNothing() async throws {
        let page = Page(title: "", lines: ["Latchkin Locks", "Ampmere Electrical", "Hettie Banks"].enumerated().map { Line(.link, $1, place: $0) })
        let shown = try await Key(errand("Put Oskar down for it"), picker: Scripted(plain: ["Locks", "Electrical"]), draw: Seeded(8)).shown(page).lines.sorted { $0.place < $1.place }.map(\.words)
        #expect(shown[0].hasSuffix(" Locks") && !shown[0].contains("Latchkin") && shown[1].hasSuffix(" Electrical") && !shown[2].contains("Hettie") && !shown[2].contains("Banks"), "\(shown)")
        let alone = try await Key(errand("Put Oskar down for it"), draw: Seeded(8)).shown(page).lines.map(\.words)
        #expect(!alone.contains { $0.contains("Locks") }, "\(alone)")
    }

    @Test(arguments: 0..<20) func aLetterOfANameIsAMadeUpOnes(seed: Int) async throws {
        let texts = ["HM\nHettie Marlowe", "H\nHettie Marlowe\nSee you", "H. Marlowe has left", "5 stars from Hettie M.", "Al Banks", "AL", "XS", "Wi-fi", "M. Okonkwo"]
        let key = Key(Errand(ask: "Tell Hettie I'm late", details: ["address-level1": "AL"], site: "", today: .now), picker: Scripted(plain: ["XS", "Wi-fi"]), draw: Seeded(seed))
        let lines = try await key.shown(Page(title: "", lines: texts.enumerated().map { Line(.text, $1, place: $0) })).lines, shown = lines.map(\.words)
        let name = shown[0].split(separator: "\n")[1].split(separator: " ").map(String.init), letters = name.map { $0.prefix(1) }
        // The person's state may have taken the two letters already.
        #expect(shown[0] == letters.joined() + "\n" + name.joined(separator: " ") || Regions.states.contains { $0[1] == letters.joined() } && !shown[0].hasPrefix("HM"), "\(shown)")
        #expect(shown[1] == "\(letters[0])\n\(name.joined(separator: " "))\nSee you", "\(shown)")
        #expect(shown[2] == "\(letters[0]). \(name[1]) has left" && shown[3] == "5 stars from \(name[0]) \(letters[1]).")
        #expect(!shown[4].hasPrefix("Al ") && shown[5] != "AL" && shown[6] == "XS" && shown[7] == "Wi-fi" && !shown[8].contains("Okonkwo"), "\(shown)")
        for index in [2, 3, 4, 5, 7] { #expect(try await key.real(shown[index], for: lines[index]) == texts[index]) }
    }

    @Test func whereThePersonsPlaceIsKnownThePlacesAroundItGoToo() async throws {
        let page = Page(title: "", lines: [Line(.text, "Trains from Leeds to Wrexham, every hour", place: 0)])
        let known = try await Key(Errand(ask: "Get me a ticket", details: ["address-level2": "Duluth"], site: "", today: .now), draw: Seeded(1)).shown(page).lines[0].words
        #expect(!known.contains("Leeds") && !known.contains("Wrexham") && known.hasPrefix("Trains from ") && known.hasSuffix(", every hour"), "\(known)")
        #expect(try await Key(Errand(ask: "Get me a ticket", site: "", today: .now), picker: Scripted(plain: ["Leeds", "Wrexham"]), draw: Seeded(1)).shown(page).lines[0].words == page.lines[0].words)
    }

    @Test func aTitleIsNobodysName() async throws {
        #expect(try await Key(errand("Book me with Dr Ford"), draw: Seeded(8)).told().hasPrefix("Book me with Dr "))
    }

    @Test func anOrdinaryWordStaysAnOrdinaryWord() async throws {
        let key = Key(errand("Ask Will to call Rose"), picker: Scripted(plain: ["Mark", "Will you come?"]), draw: Seeded(7))
        let page = Page(title: "Messages", lines: ["You will need a rose", "ROSE", "will.banks@mail.test", "Mark as read", "Will you come?", "Sent to Will"].enumerated().map { Line(.text, $1, place: $0) })
        let shown = try await key.shown(page).lines.map(\.words)
        #expect(shown[0] == "You will need a rose" && shown[3] == "Mark as read")
        #expect(!shown[1].contains("ROSE") && !shown[2].contains("will") && !shown[5].contains("Will"))
        #expect(shown[4] == "\(covered) you come?", "it isn't sure, so it's covered")
    }

    /// "Yours, H.M.", at the foot of a page that names Hettie Marlowe somewhere, or nobody but the person.
    @Test(arguments: 0..<8) func lettersWithDotsAreSomebodys(seed: Int) async throws {
        let page = Page(title: "", lines: ["Hettie Marlowe", "One", "Two", "Three", "Four", "Yours, H.M.", "Signed: H. M., Friday", "Made in the U.S. at 5 P.M."].enumerated().map { Line(.text, $1, place: $0) })
        for details in [[:], ["name": "Hettie Marlowe"]] {
            let key = Key(Errand(ask: "Order a kettle", details: details, site: "Fenwright Kettles", today: .now), picker: Scripted(), draw: Seeded(seed)), shown = try await key.shown(page).lines.map(\.words)
            #expect(!shown[5].contains("H.M.") && shown[5].hasPrefix("Yours, ") && shown[5].hasSuffix(".") && !shown[6].contains("H. M.") && shown[7] == "Made in the U.S. at 5 P.M.", "\(shown)")
        }
    }

    /// Rows of names in the alphabet's order would say how the real ones begin, plain text or two of one name.
    @Test(arguments: 0..<12) func rowsOfNamesStandInTheirNewOrder(seed: Int) async throws {
        let names = ["Agnieszka", "Bohdan", "Hettie", "Hettie", "Priya", "Zsofia"], labels = ["Name", "Priya", "Total", "$12.00"]
        let page = Page(title: "", lines: (labels + names).enumerated().map { Line(.text, $1, place: $0) })
        let shown = try await Key(Errand(ask: "Order a kettle", site: "Fenwright Kettles", today: .now), picker: Scripted(), draw: Seeded(seed)).shown(page).lines.map(\.words)
        #expect(Array(shown[4...]) == shown[4...].sorted { $0.folded < $1.folded } && shown[0] == "Name" && shown[2...3] == ["Total", "$12.00"] && !shown.contains { names.contains($0) }, "\(shown)")
    }

    /// No list has all names, so each word with a capital is asked about, and once: "Mere" is a word like any other. After a small word it's
    /// asked about in that line, whatever it was elsewhere.
    @Test func everyWordWithACapitalIsAskedAboutOnce() async throws {
        final class Asking: Picking {
            let asked = Mutex<[String]>([])
            func picks(_ question: Question, from things: [String]) async throws -> Set<Int> {
                if question.kind == .isName { asked.withLock { $0 += things } }
                return try await Scripted(plain: ["Small", "Blue", "Kettle", "Add", "Terms", "Use", "Mere\" in the line: Mere!"]).picks(question, from: things)
            }
        }
        let model = Asking(), lines = ["Mere!", "Order for Mere", "Mere sent you a photo", "Small Blue Kettle", "Add to basket", "Terms of Use", "Smith", "Baxter Household"], page = Page(title: "", lines: lines.enumerated().map { Line(.text, $1, place: $0) })
        let key = Key(errand("Order a kettle"), picker: model, draw: Seeded(1)), shown = try await key.shown(page).lines.map(\.words), asked = model.asked.withLock { $0 }
        #expect(!shown.contains { $0.has("Mere") || $0.has("Smith") || $0.has("Baxter") } && Array(shown[3...5]) == Array(lines[3...5]), "\(shown)")
        #expect(asked.count == Set(asked).count && ["Smith", "Baxter", "Kettle", "Add"].allSatisfy { word in asked.count { $0.hasPrefix("\"\(word)\"") } == 1 }, "\(asked)")
        // Where there is no model, a word that may have a capital anywhere stays.
        #expect(try await Key(errand("Order a kettle"), draw: Seeded(1)).shown(page).lines[4].words == "Add to basket")
        // Asked once, whatever page it's on.
        _ = try await key.shown(page)
        #expect(model.asked.withLock { $0.count } == asked.count)
    }

    /// "MN" is Minnesota and Mark Ng, "AL" a letter pair of Al's; and the site's own day stays, whoever is called May. With a model and without.
    @Test(arguments: [true, false], 0..<4) func lettersOverANameAreTheirs(isAsked: Bool, seed: Int) async throws {
        let details = ["address-level1": "MN", "address-level2": "Tulsa", "given-name": "Al", "family-name": "Lindqvist"]
        let key = Key(Errand(ask: "Tell May and Mark I'm late", details: details, site: "Fenwright", today: .now), picker: isAsked ? Scripted() : nil, draw: Seeded(seed))
        let lines = ["MN\nMark Ng\nSee you", "Tulsa, MN 55401", "AL\nAl Lindqvist\nSee you", "Friday 8 May, with Winslow Price", "MN"], shown = try await key.shown(Page(title: "", lines: lines.enumerated().map { Line(.text, $1, place: $0) })).lines.map(\.words)
        let avatar = shown[0].split(separator: "\n").map(String.init)
        #expect(avatar[0] == avatar[1].split(separator: " ").map { $0.prefix(1) }.joined() && avatar[0] != "MN" && shown[1].contains("[state or region]") && !shown[2].hasPrefix("AL") && !shown[2].hasPrefix("[") && shown[4] == "[state or region]", "\(shown)")
        #expect(shown[3].hasPrefix("Friday 8 May, with ") && !shown[3].has("Winslow") && !shown[3].has("Price"), "\(shown)")
        for (at, line) in lines.enumerated().dropLast() where !shown[at].contains(covered) { #expect(try await key.real(shown[at], for: nil) == line, "\(shown[at])") }
    }

    /// Who somebody is to somebody, though no set of kin has it: both ways, and what's only theirs stays.
    @Test(arguments: 0..<8) func whoSomebodyIsToSomebodyIsSwapped(seed: Int) async throws {
        let lines = ["Kasia (my flatmate)", "Priya (landlady)", "Is it my order or my flatmate's?", "Go to my account (new)"], page = Page(title: "", lines: lines.enumerated().map { Line(.text, $1, place: $0) })
        let key = Key(errand("Order a kettle"), picker: Scripted(plain: ["Is", "Go"], relations: ["flatmate", "landlady"]), draw: Seeded(seed)), shown = try await key.shown(page).lines.map(\.words)
        #expect(!shown.contains { $0.contains("flatmate") || $0.contains("landlady") } && shown[2].hasPrefix("Is it my order or my ") && shown[3] == lines[3], "\(shown)")
        #expect(try await key.real(shown[2], for: nil) == lines[2])
        let silent = try await Key(errand("Order a kettle"), picker: Scripted(silentOn: .isRelation), draw: Seeded(seed)).shown(page).lines.map(\.words)
        #expect(!silent.contains { $0.contains("flatmate") || $0.contains("landlady") }, "\(silent)")
    }

    /// "Late" and "foster" say more than "husband" and "daughter" do.
    @Test(arguments: 0..<6) func whatStandsBeforeAFamilyWordIsLeftOut(seed: Int) async throws {
        let lines = ["Arlo (my late husband)", "Signe (foster daughter)", "Kasia, my old flatmate", "For my wife and daughter", "My left shoe"], page = Page(title: "", lines: lines.enumerated().map { Line(.text, $1, place: $0) })
        for relations in [["flatmate"], []] {
            let picker = Scripted(plain: ["For", "My"], relations: relations, silentOn: relations.isEmpty ? .isRelation : nil), shown = try await Key(errand("Order a kettle"), picker: picker, draw: Seeded(seed)).shown(page).lines.map(\.words)
            #expect(!shown.contains { line in ["late", "husband", "foster", "old", "flatmate", "wife", "daughter"].contains(where: line.words.map(\.folded).contains) }, "\(shown)")
            #expect(shown[0].contains("(my ") && shown[0].words.count == 3 && shown[3].hasPrefix("For my ") && shown[3].contains(" and "), "\(shown)")
            if !relations.isEmpty { #expect(shown[4] == lines[4], "\(shown)") }
        }
    }

    /// "Summer" is somebody, or when an exam is.
    @Test func aSeasonIsNobody() async throws {
        let lines = ["Spring, 1 March to 20 March", "Summer, 14 June to 3 July", "Rose, your order is here"], page = Page(title: "", lines: lines.enumerated().map { Line(.choice, $1, place: $0) })
        let shown = try await Key(Errand(ask: "Enter me for the exam", site: "Ardenfield Exams", today: .now), picker: Scripted(plain: ["Spring", "Summer"]), draw: Seeded(1)).shown(page).lines.map(\.words)
        #expect(Array(shown.prefix(2)) == Array(lines.prefix(2)) && !shown[2].has("Rose"), "\(shown)")
    }

    /// A kind of bat is called after somebody, and isn't anybody. Whoever it may be is asked about, and in the ask it's a name.
    @Test func aKindCalledAfterSomebodyIsNobody() async throws {
        let lines = ["Daubenton's bat", "Myotis daubentonii", "Bewick's swan", "Daubeney's order"], page = Page(title: "", lines: lines.enumerated().map { Line(.text, $1, place: $0) })
        let shown = try await Key(Errand(ask: "Show me the bats", site: "Fenwold Wildlife", today: .now), picker: Scripted(plain: ["Daubenton", "Myotis", "Bewick"]), draw: Seeded(1)).shown(page).lines.map(\.words)
        #expect(Array(shown.prefix(3)) == Array(lines.prefix(3)) && !shown[3].has("Daubeney") && shown[3].hasSuffix("'s order"), "\(shown)")
        #expect(try await !Key(Errand(ask: "Is Daubeney's order there yet?", site: "Fenwold Wildlife", today: .now), picker: Scripted(), draw: Seeded(1)).told().has("Daubeney"))
    }

    /// Names no list of this Mac's has, those that are a word of it too, or a month, and those in letters of their own: each is asked about, and then hidden wherever it stands.
    @Test(arguments: "Taras Kasia Pål Renata Winifred Ilona Santiago Sakura 芳 Smith Müller Muñoz Quiñones Ångström Kılıç Rosa Leo August May".split(separator: " ").map(String.init)) func aNameNoListHas(name: String) async throws {
        for ask in ["Order for \(name)", "Say hello to \(name) for me"] {
            let key = Key(errand(ask), picker: Scripted(plain: ["Order", "Say"]), draw: Seeded(1)), told = try await key.told()
            #expect(!told.contains(name) && !Day.long.contains { told.contains($0) }, "\(told)")
            #expect(try await key.real(told, for: nil) == ask)
        }
        for text in ["Order for \(name)", "How shall we reach \(name)?", "\(name) sent you a photo"] {
            let page = Page(title: "", lines: [Line(.text, text, place: 0), Line(.text, "25 August 2014, at 3 May Street", place: 1)]), key = Key(errand("Order a kettle"), picker: Scripted(plain: ["Order", "How"]), draw: Seeded(1)), shown = try await key.shown(page).lines
            #expect(!shown[0].words.contains(name) && !Day.long.contains { shown[0].words.contains($0) }, "\(shown[0].words)")
            #expect(try await key.real(shown[0].words, for: nil) == text)
        }
        // Where the model says it's none, it stays.
        #expect(try await Key(errand("Order a kettle"), picker: Scripted(plain: [name]), draw: Seeded(1)).shown(Page(title: "", lines: [Line(.text, "Order for \(name)", place: 0)])).lines[0].words.hasSuffix(name) || ["Leo", "Quiñones", "Müller", "Pål"].contains(name))
    }

    /// Both halves of a name, one in small letters, and what somebody's birthday is without the word.
    @Test func halvesSmallLettersAndTheirDays() async throws {
        let lines = ["Kim Seo-yeon", "Omar al-Masri", "Is it Rosa's turn?", "hi rosa, all ok?", "Leo, 25 Mar 2014", "Posted by Leo, 14 May 2026", "Ravi (my foster daughter)", "Open since 14 May 2014", "Relationship: late husband", "Contact: your husband"]
        let key = Key(Errand(ask: "Order a kettle", site: "Fenn", today: Date(timeIntervalSince1970: 1_798_400_000)), picker: Scripted(plain: ["Is", "Open", "Posted", "Relationship", "Contact"]), draw: Seeded(1)), shown = try await key.shown(Page(title: "", lines: lines.enumerated().map { Line(.text, $1, place: $0) })).lines.map(\.words)
        for (index, words) in [["Seo", "yeon"], ["Masri"], ["Rosa"], ["rosa"], ["Leo", "25 Mar"], ["Leo"], ["Ravi", "foster"], [], ["late", "husband"]].enumerated() { for word in words { #expect(!shown[index].contains(word), "\(shown[index])") } }
        #expect(shown[5].hasSuffix(", 14 May 2026") && shown[7] == lines[7] && shown[9].hasPrefix("Contact: your "), "\(shown)")
        // "Foster" is left out, and can't come back.
        for (one, was) in zip(shown, lines) { #expect(try await key.real(one, for: nil) == was.replacing("foster ", with: "").replacing("late ", with: "")) }
    }

    /// What the person says the site will ask stays as the site says it, and what they want sent doesn't.
    @Test func aQuestionOfTheSitesStays() async throws {
        for ask in ["Book a berth. If they ask \"How long is your boat then?\", it's 6 metres.", "Book a berth. 6 metres is the answer to \"How long is your boat then?\""] {
            let ask = ask + " Then write \"I'm at the hospital until eight\" to Hettie", names = ["Book", "Then"]
            let told = try await Key(errand(ask), picker: Scripted(plain: names, sites: ["boat"]), draw: Seeded(1)).told()
            #expect(told.contains("\"How long is your boat then?\"") && !told.contains("hospital"), "\(told)")
            // Where nobody can say, each may be the person's own.
            let silent = try await Key(errand(ask), picker: Scripted(plain: names, sites: ["boat"], silentOn: .isTheSites), draw: Seeded(1)).told()
            #expect(!silent.contains("How long") && !silent.contains("hospital"), "\(silent)")
        }
    }
}
