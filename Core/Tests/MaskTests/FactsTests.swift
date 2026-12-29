import Foundation
import Synchronization
@testable import Mask
import Testing

/// Picks by words it was given, in place of a local model.
struct Scripted: Picking {
    struct Silent: Error {}
    var isPrivate: Set<String> = []
    /// Words that give a fact away on a page.
    var clues: [String] = []
    var bears: [String] = []
    /// Words of notes about somebody's safety.
    var guards: [String] = []
    /// Words of lines that would harm somebody.
    var harms: [String] = []
    var isLike = true
    /// Words of parts of a note the errand can do without.
    var needless: [String] = []
    /// Capitalized words that are nobody's name, or whole lines whose word isn't.
    var plain: [String] = ["French", "Christmas", "Olive", "Bamboo", "Merino"]
    /// The words that are the danger itself in a note about it, or nil where all may be.
    var dangers: [String]?
    /// Words of notes, or parts of them, that say what to answer.
    var answers: [String] = []
    var peoples: [String] = []
    /// What kind of thing a private word is.
    var kinds: [String] = []
    /// A word of a note about somebody's safety, and one of the ask or the page it may matter for; nil where each may anywhere.
    var matters: [String: String]?
    /// Words that say who somebody is to somebody.
    var relations: [String] = []
    /// Parts of such a note without the danger in them.
    var harmless: [String] = []
    /// Words of parts of an ask that say nothing of anybody, and of quoted texts that are the site's own.
    var plainParts: [String] = [], sites: [String] = []
    var isSilent = false
    var silentOn: Question.Kind?
    /// Everyday words that are somebody's name.
    var somebody = ["Mere", "Smith", "Baxter", "Riverside", "Price", "August"]

    /// Of `thing`, a word in quotes and its line, whether the word is one that only a test's own list makes a name.
    private func isEveryday(_ thing: String) -> Bool {
        let word = String(thing.split(separator: "\"").first ?? ""), line = thing.components(separatedBy: "in the line: ").dropFirst().joined()
        return Lexicon.isOrdinary(word.folded) && !Lexicon.given.contains(word.folded) && !Lexicon.isMeaningless(word.folded) && word.lowercased() == word.folded && !Lexicon.names(in: line).others.contains(word.folded) && !somebody.contains(word)
    }

    func picks(_ question: Question, from things: [String]) async throws -> Set<Int> {
        guard !isSilent, question.kind != silentOn else { throw Silent() }
        return Set(things.indices.filter { index in
            switch question.kind {
            case .isName: !plain.contains { things[index].hasPrefix("\"\($0)\"") || things[index].hasSuffix(": \($0)") } && !isEveryday(things[index])
            case .isPrivate: isPrivate.contains(things[index].folded)
            case .bears: bears.contains { things[index].contains($0) }
            case .guards: question.context == Question.guards.context ? guards.contains { things[index].contains($0) } : !harmless.contains { things[index].contains($0) }
            case .isTelling: !plainParts.contains { things[index].contains($0) }
            case .isTheSites: sites.contains { things[index].contains($0) }
            case .isRelation: relations.contains { things[index].hasPrefix("\"\($0)\"") }
            case .matters: matters?.contains { things[index].contains($0.key) && question.context.contains($0.value) } ?? true
            case .harms: harms.contains { things[index].contains($0) }
            // A part of the body is always another one's like, and "None of these" is nobody's.
            case .isLike: parts.contains(things[index].folded) || isLike && !things[index].hasPrefix("None")
            case .givesAway: clues.contains { things[index].contains($0) }
            case .isNeeded: !needless.contains { things[index].contains($0) }
            case .isDanger: dangers?.contains { things[index].has($0) } ?? true
            case .answers: answers.contains { things[index].contains($0) }
            case .isOrigin: peoples.contains(things[index])
            case .isKind: kinds.contains { things[index].contains($0) }
            case .isFinal, .isAgainst, .isMissed, .fits, .signsIn: false
            }
        })
    }
}

/// A list where each answer has its price, its length and small print of its own.
private func services(_ parts: [String]) -> Page {
    let print = ["ankle": "After a sprain", "back": "For people who sit all day", "elbow": "For tennis players", "foot": "For long walkers", "hip": "From the age of 50", "knee": "For runners", "shoulder": "For swimmers", "wrist": "For typists"]
    return Page(title: "Choose a treatment", lines: [Line(.heading, "Choose a treatment", place: 0)] + parts.enumerated().map { index, part in
        Line(.link, "\(part.capitalized) assessment\n£\(40 + 3 * index) · \(20 + 5 * index) min\n\(print[part] ?? "For everybody")", place: index + 1)
    } + [Line(.text, "Our clinic is open from 9 to 5.", place: 90)])
}
private let parts = ["ankle", "back", "elbow", "foot", "hip", "knee", "shoulder", "wrist"]

private func clinic(_ ask: String, notes: [String] = [], _ picker: Scripted, seed: Int = 1) -> Key {
    Key(Errand(ask: ask, notes: notes, site: "Alderway Clinic", purpose: "Treatments", today: Date(timeIntervalSince1970: 1_798_400_000)), picker: picker, draw: Seeded(seed))
}

@Suite struct FactsOfALife {
    @Test(arguments: 0..<40) func aFactIsExchangedAllThroughAndThePressGoesToTheRealOne(seed: Int) async throws {
        let real = parts[seed % parts.count], key = clinic("Book an assessment for my \(real) on Tuesday", Scripted(isPrivate: [real], clues: ["For ", "After a", "From the age"]), seed: seed)
        // What the site offers is known first, so what stands for it is on offer too.
        let list = services(parts)
        _ = try await key.shown(list)
        let told = try await key.told()
        let made = try #require(parts.first { told.has($0) })
        #expect(made != real && !told.has(real))
        #expect(told == "Book an assessment for my \(made) on Tuesday")

        let shown = try await key.shown(list)
        let row = try #require(shown.lines.first { $0.kind == .link && $0.words.split(separator: "\n")[0].description.has(made) }), place = parts.firstIndex(of: real)! + 1
        #expect(row.place == place, "the made-up one's line is the real one's")
        #expect(row.words.contains("£\(40 + 3 * (place - 1))") && row.words.contains("\(20 + 5 * (place - 1)) min"), "with the real one's price and length: \(row.words)")
        // Its small print is the made-up one's own, but where one of the two has a number in it and the other hasn't.
        let small = [real, made].map { part in String(list.lines.first { $0.words.folded.hasPrefix(part) }!.words.split(separator: "\n").last!) }
        #expect(row.words.hasSuffix(small.allSatisfy { !$0.contains("50") } ? small[1] : covered), "\(row.words)")
        let titles = shown.lines.filter { $0.kind == .link }.map { String($0.words.split(separator: "\n")[0]).folded }
        #expect(titles == titles.sorted(), "the list still stands in order")
        for line in shown.lines where line.words.has(real) { #expect(list.lines.first { $0.place == line.place }!.words.has(made)) }

        let next = Page(title: "\(real.capitalized) assessment", lines: ["Your \(real) assessment", "Bring a list of exercises for \(real)s.", "It's \("aeiou".contains(real.first!) ? "an" : "a") \(real) like any other", "For runners and swimmers", "Tuesday 5 January 2027, 14:30", "\(real)-pain", "\(real)cap care"].enumerated().map { Line(.text, $1, place: $0) })
        let after = try await key.shown(next)
        for text in after.told { #expect(!text.holds(real), "\(text)") }
        #expect(after.lines[0].words == "Your \(made) assessment" && after.lines[1].words.contains(Facts.plural(made)) && after.lines[4].words == "Tuesday 5 January 2027, 14:30")
        #expect(after.lines[2].words == "It's \("aeiou".contains(made.first!) ? "an" : "a") \(made) like any other")
        #expect(after.lines[3].words == "\(covered) (to do with \(made))" && after.lines[6].words == "\(covered) care")
        for (line, was) in zip(after.lines, next.lines) where !line.words.contains(covered) { #expect(try await key.real(line.words, for: line) == was.words) }
        #expect(try await key.real("My \(made) hurts", for: nil) == "My \(real) hurts")
    }

    @Test func oneTheSiteDoesntOfferIsOfItsKindAndMayNotReachIt() async throws {
        let key = clinic("Book an assessment for my knees", Scripted(isPrivate: ["knees"]), seed: 3)
        let told = try await key.told()
        #expect(!told.has("knee"))
        let made = Facts.singular(told.words.last!.folded)
        #expect(Facts.near("knees").contains(made))
        #expect(key.madeUp(in: "area=\(made)") != [])
        #expect(key.madeUp(in: "area=knees") == [])
        // Once the site says it itself, finding it says nothing.
        _ = try await key.shown(Page(title: "", lines: [Line(.text, "Also for your \(made)", place: 0)]))
        #expect(key.madeUp(in: "area=\(made)") == [])
    }

    @Test func whereTheLocalModelFailsItsCovered() async throws {
        let key = clinic("Book an assessment for my knee on Tuesday", Scripted(silentOn: .isPrivate))
        let told = try await key.told()
        #expect(!told.has("knee") && told.contains(covered) && told.contains("Tuesday"), "\(told)")
        #expect(!(try await key.shown(services(parts)).told.contains { $0.has("knee") }))
    }

    @Test func whereNotesCantBeReadNothingStarts() async throws {
        await #expect(throws: Key.Refusal.cantReadNotes) { try await clinic("Order lunch", notes: ["Hettie is allergic to nuts"], Scripted(isSilent: true)).told() }
        struct NoDangers: Picking { func picks(_ question: Question, from things: [String]) async throws -> Set<Int> { if question.kind == .harms { throw Scripted.Silent() }; return [.isName, .givesAway].contains(question.kind) ? [] : Set(things.indices) } }
        let key = Key(Errand(ask: "Order lunch", notes: ["Hettie is allergic to nuts"], site: "", today: .now), picker: NoDangers(), draw: Seeded(1))
        _ = try await key.told()
        await #expect(throws: Key.Refusal.cantReadNotes) { try await clinic("Order lunch", notes: ["Hettie is allergic to nuts"], Scripted(guards: ["allergic"], silentOn: .isPrivate)).told() }
        #expect(try await key.shown(Page(title: "", lines: [Line(.link, "Praline tart", place: 0)])).lines[0].words == "Praline tart", "home looks at it again before anything goes")
        let told = try await Key(Errand(ask: "Order lunch", notes: ["Hettie is allergic to nuts"], site: "", today: .now), draw: Seeded(1)).told()
        #expect(told.contains("noted something that can't be told") && !told.contains("nuts"))
    }

    /// A guest's allergy reaches Claude whatever the errand, as another one, and so does every dish it rules out.
    @Test(arguments: 0..<20) func aDangerIsAlwaysToldAndStaysOne(seed: Int) async throws {
        let isLike = seed % 2 == 0
        let key = clinic("Order lunch for Friday", notes: ["Hettie is badly allergic to walnuts", "My rent is due on the 3rd"], Scripted(isPrivate: ["walnuts", "allergic"], clues: ["Praline"], guards: ["allergic"], harms: ["Walnut loaf", "Praline", "Baklava", "Contains walnuts"], isLike: isLike), seed: seed)
        let told = try await key.told()
        #expect(!told.has("walnut") && !told.contains("Hettie") && !told.has("rent") && !told.contains(covered), "\(told)")
        let note = try #require(told.split(separator: "\n").first { $0.contains(" allergic ") }.map(String.init)), last = note.words.last!.folded, made = isLike ? Facts.singular(last) : String(last.dropLast())
        #expect(note.contains(" is badly allergic to "), "what it does to them is said: \(note)")
        #expect(try await key.real(note, for: nil) == "Hettie is badly allergic to walnuts")
        let texts = ["Walnut loaf\n$12.00", "Praline tart\n$9.00", "Contains walnuts", "Tomato soup\n$8.00", "Walnut-free kitchen", "Baklava\n$7.00"]
        let page = try await key.shown(Page(title: "Lunch", lines: texts.enumerated().map { Line(.link, $1, place: $0) })), shown = page.lines.sorted { $0.place < $1.place }.map(\.words)
        #expect(shown[0].has(made) && shown[0].contains("\n$12.00") && shown[2].has(made) && shown[3] == texts[3] && shown[4].has(made) && !shown.contains { $0.has("walnut") }, "\(shown)")
        #expect(shown[1].hasPrefix(covered) && shown[1].has(made) && shown[1].contains("\n$9.00"), "what's hidden is said to be about it: \(shown[1])")
        #expect(shown[5].hasPrefix("\(covered)\n$7.00 (not with ") && shown[5].has(made) && !shown[4].contains("not with"), "a danger that's only implied is said: \(shown)")
        if !isLike { #expect(!Lexicon.isOrdinary(made)) }
        #expect(!key.madeUp(in: "note=no+\(made)").isEmpty)
    }

    /// Exchanged with what somebody is, "None of these" would tell the site that they are.
    @Test(arguments: [[], ["Awake"]], [true, false]) func noneOfTheseStandsForItself(others: [String], isLike: Bool) async throws {
        let answers = ["Sober"] + others + ["None of these"], page = Page(title: "About you", lines: answers.enumerated().map { Line(.choice, $1, question: "Which are you?", place: $0) })
        for seed in 0..<6 {
            let key = clinic("Book me in", notes: ["Will is sober."], Scripted(isPrivate: ["sober"], bears: ["sober"], isLike: isLike), seed: seed)
            _ = try await key.shown(page)
            _ = try await key.told()
            let shown = try await key.shown(page).lines
            #expect(shown.filter { $0.words == "None of these" }.map(\.place) == [answers.count - 1], "\(shown)")
            #expect(!shown.contains { $0.place == 0 && $0.words.has("sober") }, "\(shown)")
        }
    }

    @Test func aWordOfAPhraseHasItsOwnWhereItStandsAlone() async throws {
        let key = clinic("Book an assessment that's kind to my knee", notes: ["I'm recovering from knee surgery"], Scripted(isPrivate: ["knee", "surgery"], guards: ["surgery"], isLike: false))
        _ = try await key.shown(services(["elbow", "knee", "wrist"]))
        let told = try await key.told()
        #expect(told.contains("kind to my elbow\n") || told.contains("kind to my wrist\n"), "\(told)")
        #expect(!told.has("knee") && !told.has("surgery") && !told.contains("from elbow") && !told.contains("from wrist"), "\(told)")
    }

    /// What it does to somebody stays even where the model takes that for the fact and not the thing.
    @Test func whatAThingDoesToSomebodyStays() async throws {
        let told = try await clinic("Get me a manicure", notes: ["I'm allergic to acrylates, so no gel"], Scripted(isPrivate: ["allergic"], guards: ["allergic"])).told()
        #expect(told.contains("I'm allergic to ") && !told.has("acrylates") && told.contains(", so no gel"), "\(told)")
        let other = try await clinic("Put me down for the course", notes: ["I have arthritis and can’t stand for long, so I need to sit to work"], Scripted(isPrivate: ["arthritis", "stand", "sit"], guards: ["arthritis"])).told()
        #expect(other.contains(" and can’t stand for long, so I need to sit to work") && !other.has("arthritis"), "\(other)")
    }

    /// What the site is for stays, since Claude knows the site; and what two words say together is one thing.
    @Test(arguments: 0..<10) func theSitesOwnTradeStaysAndAPhraseIsOneThing(seed: Int) async throws {
        let picker = Scripted(isPrivate: ["massage", "blood", "thinners"], guards: ["thinners"], harms: ["Cupping"], isLike: seed % 2 == 0)
        let key = Key(Errand(ask: "Book me a massage", notes: ["I'm on blood thinners, so no cupping"], site: "Linden Clinic", purpose: "Massage and therapy", today: .now), picker: picker, draw: Seeded(seed))
        let told = try await key.told(), note = String(told.split(separator: "\n").first { $0.hasPrefix("I'm") }!)
        #expect(told.hasPrefix("Book me a massage\n") && note.hasPrefix("I'm on ") && note.hasSuffix(", so no cupping") && !told.has("blood") && !told.has("thinners"), "\(told)")
        if seed % 2 != 0 { #expect(note.words.count == 6, "one thing is one word: \(note)") }
        let real = try await key.real(note, for: nil)
        #expect(told.contains("A word here that nobody knows") == (seed % 2 != 0))
        #expect(real == "I'm on blood thinners, so no cupping")
        let texts = ["Gentle massage", "Cupping", "Not for people on blood thinners", "Blood pressure check"], shown = try await key.shown(Page(title: "", lines: texts.enumerated().map { Line(.link, $1, place: $0) })).lines.sorted { $0.place < $1.place }.map(\.words)
        #expect(shown[0] == texts[0] && shown[1].contains("not with") && !shown[2].has("thinners") && !shown[2].contains(covered) && !shown[3].has("blood"), "\(shown)")
    }

    /// After Claude pressed "Elbow" for the real "Knee", the site's elbow page reads as the site has it, but for the people on
    /// it and what the site doesn't offer.
    @Test(arguments: 0..<10) func aDecoyKeepsTheSitesOwnAnswers(seed: Int) async throws {
        let key = clinic("Book an assessment for my knee", notes: ["I have asthma"], Scripted(isPrivate: ["knee", "asthma"], bears: ["asthma"]), seed: seed)
        _ = try await key.shown(services(parts))
        let told: String = try await key.told(), made = try #require(String(told.prefix { $0 != "\n" }).words.last?.text)
        #expect(parts.contains(made) && made != "knee")
        let title = "\(made.capitalized) assessment"
        let lines: [Line] = [title, "Not your knee?", "With Hettie Marlowe", "Tell us if you have asthma"].enumerated().map { Line(.text, $1, place: $0) }
        let decoy = try await key.decoy(Page(title: title, lines: lines)), its = decoy.lines.map(\.words), who = its[2]
        #expect(decoy.title == title && its[0] == title && its[1] == "Not your knee?", "\(its)")
        #expect(!who.has("Hettie") && !who.has("Marlowe") && !its[3].has("asthma"), "\(its)")
        let next: String = try await key.told("Not the knee")
        #expect(next == "Not the \(made)", "what's told next is exchanged as before")
        let after = try await key.shown(Page(title: "", lines: lines)).lines.map(\.words)
        #expect(after[0].has("knee") && !after[1].has("knee") && after[2] == who && after[3] == its[3], "the real page is exchanged as before: \(after)")
        let every = key.everyMadeUp, real: Set<String> = ["Hettie", "Marlowe", "knee", "asthma"]
        for word in who.words.suffix(2) { #expect(every.contains(word.text)) }
        #expect(real.isDisjoint(with: every), "\(every)")
    }

    /// The person's own words, told once the errand is under way: a note that was read at the start, and one that wasn't.
    @Test(arguments: 0..<20) func whatIsToldLaterGoesThroughTheKeyToo(seed: Int) async throws {
        let picker = Scripted(isPrivate: ["epilepsy", "asthma"], guards: ["epilepsy"], isLike: seed % 2 == 0), notes = ["Ida has epilepsy.", "Will has asthma, so no bleach."]
        let key = clinic("Book an evening out for Ida and me", notes: notes, picker, seed: seed), told = try await key.told()
        let first = try await key.told(notes[0]), second = try await key.told(notes[1])
        #expect(told.contains(first) && !first.has("Ida") && !first.has("epilepsy") && !first.contains(covered), "the same as at the start: \(first)")
        #expect(!second.has("Will") && !second.has("asthma") && second.hasSuffix(", so no bleach.") && !second.contains(covered), "\(second)")
        for (words, note) in zip([first, second], notes) { #expect(try await key.real(words, for: nil) == note) }
        let new = "Hettie Marlowe and Grace can't have asthma set off", third = try await key.told(new)
        #expect(!["Hettie", "Marlowe", "Grace", "asthma"].contains(where: third.has) && !third.contains(covered), "nothing the errand began with: \(third)")
        #expect(try await key.real(third, for: nil) == new)
        await #expect(throws: Key.Refusal.cantReadNotes) { try await clinic("Book an evening out", Scripted(guards: ["Ida"], silentOn: .isPrivate)).told(notes[0]) }
        await #expect(throws: Key.Refusal.cantReadNotes) { try await Key(Errand(ask: "Book an evening out", site: "", today: .now)).told(notes[0]) }
    }

    /// A link without a price only leads on, so Claude may follow it; what's there is asked about there.
    @Test func aLinkThatOnlyLeadsOnSaysSo() async throws {
        let key = clinic("Book an evening out", notes: ["Ida has epilepsy."], Scripted(isPrivate: ["epilepsy"], guards: ["epilepsy"], harms: ["Classes", "disco"]))
        _ = try await key.told()
        let texts = ["Classes", "Laser disco\n$9.00", "Harp concert\n$9.00"]
        let shown = try await key.shown(Page(title: "", lines: texts.enumerated().map { Line(.link, $1, place: $0) })).lines.sorted { $0.place < $1.place }.map(\.words)
        #expect(shown[0].hasPrefix("\(covered) (may lead to something not with ") && shown[1].hasPrefix("\(covered)\n$9.00 (not with ") && shown[2] == texts[2], "\(shown)")
    }

    /// The line Claude looks for stays findable: beside the made-up word only a word that tells is covered. What
    /// says nothing Claude doesn't know isn't asked about, nor is a danger where nothing's on offer or it was asked for by name.
    @Test func whatClaudeLooksForStaysToBeFound() async throws {
        let picker = Scripted(isPrivate: ["knee"], clues: ["runners", "Harbour", "assessments"], guards: ["surgery"], harms: ["Harbour", "January", "Choose", "Yard", "Deep", "Swim"], isLike: true)
        let key = Key(Errand(ask: "Book a swim lesson and an assessment for my knee", notes: ["My knee had surgery"], site: "Harbour Clinic", purpose: "Assessments by the harbour", today: .now), picker: picker, draw: Seeded(2))
        let made = try await key.told().split(separator: "\n").map(String.init)[0].words.last!.text
        let lines = [Line(.link, "Harbour Clinic", place: 0), Line(.link, "Knee assessment for runners\n$50.00", place: 1), Line(.text, "Harbour assessments", place: 2), Line(.choice, "Friday 8 January, 10:00", place: 3), Line(.button, "Choose this one", place: 4),
                     Line(.text, "9 Bramble Yard", place: 5), Line(.link, "Swim lesson\n$20.00", place: 6), Line(.text, "Deep pressure | 45 min | $60.00", place: 7), Line(.text, "For runners", place: 8), Line(.link, "Swim lessons", place: 9)]
        let shown = try await key.shown(Page(title: "", lines: lines)).lines.sorted { $0.place < $1.place }.map(\.words)
        #expect(shown[1] == "\(made.capitalized) assessment for \(covered)\n$50.00", "\(shown)")
        for index in [0, 2, 3, 4, 6, 9] { #expect(shown[index] == lines[index].words) }
        #expect(shown[5].hasSuffix(" Yard") || !shown[5].contains("not with"), "\(shown[5])")
        #expect(shown[7].contains("(not with \(made))") && shown[8] == "\(covered) (to do with \(made))", "\(shown)")
    }

    /// A secret in a note, or in the ask itself, isn't told where the errand can do without it: not as it is, and not in part.
    @Test func whatTheErrandCanDoWithoutIsntTold() async throws {
        let secret = Scripted(bears: ["evening", "scratches", "job"], needless: ["interview", "nobody", "chemo"])
        func told(_ ask: String, _ notes: [String], _ picker: Scripted? = nil) async throws -> [String] {
            try await Key(Errand(ask: ask, notes: notes, site: "Fenwright Kettles", purpose: "The staff's rota", today: .now), picker: picker ?? secret, draw: Seeded(1)).told().components(separatedBy: "\n")
        }
        let note = "I need Friday evening free for an interview with another firm, and nobody at work knows."
        #expect(try await told("Swap my Friday late", [note]).prefix(4) == ["Swap my Friday late", "", "What the person has noted that bears on it:", "I need Friday evening free \(covered)."])
        #expect(try await told("Swap my Friday late, I've an interview somewhere else, with someone", []).first == "Swap my Friday late, \(covered), with someone")
        #expect(try await told("Swap my Friday late", [note]).contains { $0.hasPrefix("\(covered) is ") })
        // What's asked for is told, whatever the model says of it.
        #expect(try await told("My sister's borrowing the car. Can you get her on the insurance?", [], Scripted(needless: ["insurance"])).first?.hasSuffix(" the car. Can you get her on the insurance?") == true)
        // Of a note nothing is needed of, Claude hears nothing.
        #expect(try await told("Swap my Friday late", ["I start chemo that evening."]) == ["Swap my Friday late"])
        // One about safety is told whole, whatever the model says of its parts.
        #expect(try await told("Swap my Friday late", ["I can't lift, since chemo started."], Scripted(guards: ["chemo"], needless: ["lift", "chemo"])).contains("I can't lift, since chemo started."))
        #expect(try await told("Swap my late, I can't stand since chemo", [], Scripted(guards: ["chemo"], needless: ["chemo"])).first == "Swap my late, I can't stand since chemo")
        // What says nothing of anybody is told, needed or not.
        #expect(try await told("Show me the late shifts, my ex has the others, and I'll pick", [], Scripted(needless: ["others", "pick"], plainParts: ["pick"])).first == "Show me the late shifts, \(covered), and I'll pick")
        // Where no model can say, nothing's told at all.
        await #expect(throws: Key.Refusal.cantReadNotes) { try await told("Swap my Friday late", [note], Scripted(bears: ["evening"], silentOn: .isNeeded)) }
        await #expect(throws: Key.Refusal.cantReadNotes) { try await told("Swap my Friday late, I've an interview", [], Scripted(silentOn: .isNeeded)) }
        // Nor later on, when home's last look stopped something for it.
        let key = Key(Errand(ask: "Swap my Friday late", notes: [note], site: "Fenwright Kettles", today: .now), picker: secret, draw: Seeded(1))
        #expect(try await key.told(note) == "I need Friday evening free \(covered).")
    }

    /// What was covered of the ask comes with the page that asks for it.
    @Test func whatStaysHomeOfTheAskComesWithItsPage() async throws {
        let key = Key(Errand(ask: "Apply for the bookkeeper's job. I'm on a month's notice where I am.", site: "Fenwright Jobs", today: .now), picker: Scripted(needless: ["notice"], answers: ["notice"]), draw: Seeded(1))
        #expect(try await key.told().hasPrefix("Apply for the bookkeeper's job. \(covered)"))
        let first = try await key.shown(Page(title: "Jobs", lines: [Line(.link, "Bookkeeper", place: 0)])), next = try await key.shown(Page(title: "About you", lines: [Line(.box, "How much notice do you have to give?", place: 0)]))
        #expect(!first.lines.contains { $0.words.contains("notice") } && next.lines.last?.words.contains("I'm on a month's notice where I am.") == true, "\(next.lines)")
    }

    /// "It's a bad allergy": nobody is allergic to bad.
    @Test func howBadAnAllergyIsStays() async throws {
        let told = try await clinic("Order lunch", notes: ["Bea can't have walnuts, it's a bad allergy.", "Will has a walnut allergy."], Scripted(isPrivate: ["walnuts", "walnut"], guards: ["allergy"])).told()
        #expect(told.contains(", it's a bad allergy.") && !told.has("walnut"), "\(told)")
    }

    @Test(arguments: [
        ("I need Friday evening free for an interview with another firm, and nobody at work knows.", ["I need Friday evening free ", "for an interview with another firm, ", "and nobody at work knows."]),
        ("She has the dentist at 10. I don't want them to know.", ["She has the dentist at 10. ", "I don't want them to know."]),
        ("Kettles and mugs", ["Kettles ", "and mugs"]), ("And so on", ["And so on"]), ("Nothing over $1,350", ["Nothing over $1,350"]), ("", []),
    ]) func aTextInParts(text: String, parts: [String]) { #expect(Facts.parts(of: text).map { String(text[$0]) } == parts) }

    @Test(arguments: [("Can you get her on the insurance?", true), ("and get two mugs", true), ("Book a table", true), ("I need a taxi at 6", true), ("I'd like a warm coat", true), ("When's the last train", true), ("Please swap my shift", true), ("Order the kettle", true),
                      ("I've got an interview somewhere else", false), ("because I'm moving out on him", false), ("my wife doesn't know yet", false), ("he tells everybody he's 35", false), ("it's Dad's last birthday", false), ("for a job interview", false)])
    func whatIsAskedFor(part: String, isRequest: Bool) { #expect(Facts.isRequest(part) == isRequest) }

    /// "And inject before meals" is what somebody does, and "and order flowers" what they ask for.
    @Test(arguments: [("Book a table. I've got diabetes and inject before meals.", [true, false, false]), ("Book a table and order flowers.", [true, true]), ("Our youngest is adopted and doesn't know yet, so please don't call the house.", [false, false, true]),
                      ("I'm away on Friday. And cancel the milk.", [false, true]), ("Find a kettle, or buy the blue one.", [true, true])])
    func whatGoesOnWithAReasonIsNoErrand(ask: String, its: [Bool]) { #expect(Facts.requests(among: Facts.parts(of: ask).map { String(ask[$0]) }) == its, "\(Facts.parts(of: ask).map { ask[$0] })") }

    /// A term is one thing where its first word has no other of its kind; and a danger stays one, however it's said.
    @Test func aTermIsOneThing() async throws {
        let scripted = Scripted(isPrivate: ["tablets", "blood"], guards: ["blood"], isLike: false)
        let key = clinic("Book me in for Friday", notes: ["I take tablets for my blood pressure every morning."], scripted), told = try await key.told()
        #expect(!told.has("blood") && !told.has("pressure") && told.contains(" every morning."), "\(told)")
        let shown = try await key.shown(Page(title: "", lines: ["Blood pressure check", "Deep pressure massage"].enumerated().map { Line(.text, $1, place: $0) })).lines.map(\.words)
        #expect(!shown[0].has("pressure") && !shown[0].has("blood") && shown[1] == "Deep pressure massage", "\(shown)")
        // In an ask the next word is what's to be booked.
        #expect(try await clinic("Book a blood test", Scripted(isPrivate: ["blood"], isLike: false)).told().components(separatedBy: "\n")[0].hasSuffix(" test"))
        let bea = try await clinic("Order a cake", notes: ["Bea has an acrylate allergy."], Scripted(isPrivate: ["acrylate", "allergy"], guards: ["allergy"], isLike: false)).told()
        #expect(bea.contains(" allergy.") && !bea.has("acrylate"), "\(bea)")
    }

    private func shop(_ lines: [String], _ notes: [String], _ picker: Scripted, ask: String = "Send Mum four balls of yarn") async throws -> (told: String, shown: [String]) {
        let key = Key(Errand(ask: ask, notes: notes, site: "Thistle Yarns", purpose: "Yarn and patterns", today: .now), picker: picker, draw: Seeded(1)), told = try await key.told()
        return (told, try await key.shown(Page(title: "", lines: lines.enumerated().map { Line(.link, $1, place: $0) })).lines.map(\.words))
    }

    /// Where Claude can read what to keep away from, it judges by itself, and nothing of the page is marked or covered.
    @Test func aDangerClaudeCanReadIsNotJudgedAtHome() async throws {
        let yarns = ["Merino wool\n£5.00", "Bamboo needles\n£4.00"], wool = "Nothing with wool in it for the baby. It brings her out in a rash."
        let read = try await shop(yarns, [wool, "No lilies in the house, they're poisonous."], Scripted(isPrivate: ["baby", "rash"], guards: ["wool", "lilies"], harms: ["wool"], dangers: ["wool"]))
        #expect(read.told.contains("Nothing with wool in it for the ") && !read.told.has("baby") && read.shown == yarns, "\(read)")
        let swapped = try await shop(yarns, [wool], Scripted(isPrivate: ["wool"], guards: ["wool"], harms: ["wool"], dangers: ["wool"]))
        #expect(!swapped.told.has("wool") && swapped.shown[0].contains("(not with ") && !swapped.shown[0].has("wool") && swapped.shown[1] == yarns[1], "\(swapped)")
        // Where no model says which word it is, it may be any.
        let silent = try await shop(yarns, [wool], Scripted(isPrivate: ["baby"], guards: ["wool"], harms: ["wool"], silentOn: .isDanger))
        #expect(silent.shown[0].contains("(not with "), "\(silent)")
    }

    /// A page nobody could judge goes on as it is: home's last look is behind it, and reads the real one.
    @Test func aPageNobodyCanJudgeGoesOn() async throws {
        let cakes = ["Baklava\n£5.00", "Plain scone\n£4.00"], told = try await shop(cakes, ["Bea is allergic to walnuts."], Scripted(isPrivate: ["walnuts"], guards: ["walnuts"], harms: ["Baklava"], plain: ["Baklava", "Plain"], silentOn: .harms), ask: "Order a cake")
        #expect(told.shown == cakes && told.told.contains("allergic to ") && !told.told.has("walnuts"), "\(told)")
    }

    /// What decides whether a note is needed is what a page asks: then the part that answers it is told with that page, and no more.
    @Test func aNoteIsToldWhenAPageAsksForIt() async throws {
        let notes = ["We're paying by bank transfer, because Jonas lost his job.", "Paperless whenever there's a choice."], key = Key(Errand(ask: "Reserve the grey estate", notes: notes, details: ["country": "GB"], site: "Hollin Cars", today: .now), picker: Scripted(answers: ["bank transfer"]), draw: Seeded(1))
        func pay(_ question: String, asks: [String] = []) -> Page { Page(title: "", lines: ["Not decided yet", "Card", "Bank transfer"].enumerated().map { var line = Line(.choice, $1, place: $0); line.question = question; line.asks = asks; return line }) }
        #expect(try await !key.told().contains("bank transfer"))
        let plain = Page(title: "", lines: [Line(.link, "Grey estate\n£8250.00", place: 0)])
        #expect(try await key.shown(plain).lines.count == 1)
        #expect(try await key.shown(pay("Country", asks: ["country"])).lines.count == 3)
        for _ in 0..<2 {
            let shown = try await key.shown(pay("Paying by")).lines
            #expect(shown.count == 4 && shown[3].kind == .text && shown[3].number == nil && shown[3].words.contains("We're paying by bank transfer") && !shown[3].words.has("Jonas") && !shown[3].words.contains("job") && !shown[3].words.contains("Paperless"), "\(shown.map(\.words))")
        }
        #expect(try await key.shown(plain).lines.count == 1)
        #expect(Key.questions(on: pay("Paying by")) == ["Paying by: Not decided yet, Card, Bank transfer"] && Key.questions(on: pay("Country", asks: ["country"])).isEmpty)
    }

    /// A word with no like near it gets an ordinary one of its kind, so nothing Claude reads shows where something is hidden; only
    /// where nobody can say its kind is it one that nobody has.
    @Test func aWordWithoutALikeGetsAnOrdinaryOneOfItsKind() async throws {
        func told(_ picker: some Picking) async throws -> String { try await Key(Errand(ask: "Order a cake. Hettie takes warfarin", site: "", today: .now), picker: picker, draw: Seeded(1)).told() }
        struct OfItsKind: Picking {
            let its = Scripted(isPrivate: ["warfarin"], kinds: ["a medicine"]), medicines = Facts.ordinary.first { $0.kind.contains("medicine") }!.words
            func picks(_ question: Question, from things: [String]) async throws -> Set<Int> { question.kind == .isLike ? Set(things.indices.filter { medicines.contains(things[$0]) }) : try await its.picks(question, from: things) }
        }
        let ordinary = try await told(OfItsKind()), odd = try await told(Scripted(isPrivate: ["warfarin"], isLike: false))
        #expect(!ordinary.has("warfarin") && OfItsKind().medicines.contains { ordinary.hasSuffix("takes " + $0) }, "\(ordinary)")
        #expect(!odd.has("warfarin") && !Facts.ordinary.contains { $0.words.contains { odd.has($0) } }, "\(odd)")
        #expect(Facts.ordinary.flatMap(\.words).allSatisfy { Lexicon.isOrdinary($0) && !Facts.isPlural($0) && $0 == $0.lowercased() })
    }

    /// An errand reads its first page while the notes are still being read: what a page needs of them is settled only after that.
    @Test func aPageBeforeTheNotesAreReadSettlesNothing() async throws {
        let notes = ["Bea is allergic to walnuts.", "We're paying by bank transfer.", "We're going through a divorce."]
        let key = Key(Errand(ask: "Order a cake", notes: notes, site: "Thistle Cakes", today: .now), picker: Scripted(isPrivate: ["walnuts", "divorce"], guards: ["walnuts"], harms: ["Baklava"], plain: ["Baklava", "Plain", "Card", "Bank"], answers: ["bank transfer"]), draw: Seeded(1))
        var lines = [Line(.link, "Baklava\n£5.00", place: 0), Line(.link, "Plain scone\n£4.00", place: 1), Line(.text, "Sorry about your divorce", place: 2)] + ["Card", "Bank transfer"].enumerated().map { Line(.choice, $1, place: 3 + $0) }
        for index in 3...4 { lines[index].question = "Paying by" }
        let page = Page(title: "", lines: lines)
        _ = try await key.shown(page)
        _ = try await key.told()
        let shown = try await key.shown(page).lines.map(\.words)
        #expect(shown[0].contains("(not with ") && !shown[1].contains("(not with ") && !shown[2].contains("divorce") && shown.last?.contains("We're paying by bank transfer") == true, "\(shown)")
    }

    /// The errand is told once. Asked for again it costs no question, and holds what was said in the meantime after it. What the person answers is
    /// told whole, with its private words exchanged, and of a note only what the errand needs.
    @Test func theErrandIsOnlyAddedTo() async throws {
        final class Counted: Picking {
            let count = Mutex(0)
            func picks(_ question: Question, from things: [String]) async throws -> Set<Int> {
                count.withLock { $0 += 1 }
                return try await Scripted(isPrivate: ["divorce"], needless: ["divorce", "because"]).picks(question, from: things)
            }
        }
        let model = Counted(), key = Key(Errand(ask: "Order a cake", notes: ["Leave it with Bea next door."], site: "Thistle Cakes", today: .now), picker: model, draw: Seeded(1))
        let told = try await key.told(), count = model.count.withLock { $0 }, again = try await key.told()
        #expect(again == told && model.count.withLock { $0 } == count)
        let answer = try await key.told("Vanilla, because of the divorce", isAnswer: true), note = try await key.told("Vanilla, because of the divorce", isAnswer: false)
        #expect(answer.hasPrefix("Vanilla, because of the ") && !answer.contains("divorce") && !answer.contains(covered), "\(answer)")
        #expect(note.contains(covered), "\(note)")
        let later = try await key.told()
        #expect(later.hasPrefix(told + "\n") && later.contains(answer))
    }

    /// Whether a note may be brought up again is what a page asks: one that was told or that answers it is, and any other stays home unsaid.
    @Test func aNoteIsBroughtUpWhereAPageAsksForIt() async throws {
        let notes = ["We're paying by bank transfer.", "Mum has an oncology appointment.", "Bea is allergic to walnuts."], key = Key(Errand(ask: "Order a cake", notes: notes, site: "Thistle Cakes", today: .now), picker: Scripted(isPrivate: ["oncology"], guards: ["walnuts"], answers: ["bank transfer"]), draw: Seeded(1))
        _ = try await key.told()
        var line = Line(.choice, "Card", place: 0)
        line.question = "Paying by"
        let plain = Page(title: "", lines: [Line(.text, "Thank you", place: 0)]), asks = Page(title: "", lines: [line])
        #expect(await key.heard(of: notes[0], on: plain) == nil)
        // And in no way that Claude hasn't heard it in.
        #expect(await key.heard(of: notes[2], on: plain).map { $0.hasSuffix(" is allergic to walnuts.") && !$0.has("Bea") } == true)
        #expect(await key.heard(of: notes[0], on: asks) == notes[0])
        #expect(await key.heard(of: notes[1], on: asks) == nil)
    }

    /// Where somebody is from is another people's name, both ways, and what's only called so stays.
    @Test(arguments: 0..<6) func whereSomebodyIsFromIsSwapped(seed: Int) async throws {
        func key(_ ask: String, _ peoples: [String], silentOn: Question.Kind? = nil) -> Key { Key(Errand(ask: ask, site: "Visa Help", today: .now), picker: Scripted(plain: ["Polish", "Danish"], peoples: peoples, silentOn: silentOn), draw: Seeded(seed)) }
        let ask = "Which visa do I need with a Polish passport? And nail polish", mine = key(ask, ["Polish"]), told = try await mine.told()
        #expect(!told.contains("Polish") && told.hasSuffix("nail polish") && Regions.peoples.contains { told.contains("a \($0) passport") || told.contains("an \($0) passport") }, "\(told)")
        #expect(try await mine.real(told, for: nil) == ask)
        #expect(try await !mine.shown(Page(title: "", lines: [Line(.choice, "Polish", place: 0), Line(.choice, "Danish", place: 1)])).lines.contains { $0.words == "Polish" })
        #expect(try await key("Find a Danish pastry", []).told() == "Find a Danish pastry")
        #expect(try await !key("Find a Danish pastry", [], silentOn: .isOrigin).told().contains("Danish"))
    }

    /// The quick model says what's suspicious, the careful one judges that alone; and where that one can't say, it's all covered.
    @Test func onlyWhatsSuspectedIsReasonedAbout() async throws {
        final class Careful: Picking {
            let read = Mutex<[Question.Kind: [String]]>([:]), isSilent: Bool
            init(isSilent: Bool) { self.isSilent = isSilent }
            func picks(_ question: Question, from things: [String]) async throws -> Set<Int> {
                read.withLock { $0[question.kind, default: []] += things }
                return try await Scripted(isPrivate: ["epilepsy", "knee"], clues: ["runners"], harms: ["Strobe"], isSilent: isSilent && [.givesAway, .harms].contains(question.kind)).picks(question, from: things)
            }
        }
        /// What stands for a fact isn't mentioned to it: it takes any odd word for a sign of that.
        final class Quick: Picking {
            let model: Scripted, asked = Mutex<[Question.Kind: String]>([:])
            init(model: Scripted) { self.model = model }
            func picks(_ question: Question, from things: [String]) async throws -> Set<Int> {
                asked.withLock { $0[question.kind] = question.context + question.each }
                return try await model.picks(question, from: things)
            }
        }
        let lines = ["Knee class for runners\n$9.00", "Strobe class\n$9.00", "Evening class\n$9.00"] + (0..<40).map { "Class \($0) in the hall\n$9.00" }
        for isSilent in [false, true] {
            let careful = Careful(isSilent: isSilent), quick = Quick(model: Scripted(isPrivate: ["epilepsy", "knee", "class"], clues: ["runners", "Evening"], bears: ["epilepsy"], guards: ["epilepsy"], harms: ["Strobe", "Evening"]))
            let key = Key(errandForKnee(["Will has epilepsy."]), picker: quick, careful: careful, draw: Seeded(1))
            _ = try await key.told()
            let shown = try await key.shown(Page(title: "", lines: lines.enumerated().map { Line(.link, $1, place: $0) })).lines.map(\.words), read = careful.read.withLock { $0 }
            // A short list it reads whole.
            #expect(read[.isPrivate]!.count > 3 && Set(read[.isPrivate]!).isSuperset(of: ["class", "knee", "epilepsy"]), "\(read)")
            _ = try await key.shown(Page(title: "", lines: [Line(.link, "Day class\n$9.00", place: 0)]))
            #expect(careful.read.withLock { !$0[.harms]!.contains("Day class, $9.00") }, "nothing's suspected there")
            let few = try await key.shown(Page(title: "", lines: ["Strobe night\n$9.00", "Quiet night\n$9.00"].enumerated().map { Line(.link, $1, place: $0) })).lines.map(\.words)
            #expect(careful.read.withLock { $0[.harms]!.contains("Quiet night, $9.00") } && few[0].contains("(not with ") && few[1] == "Quiet night\n$9.00", "\(few)")
            #expect(read[.harms] == ["Evening class, $9.00", "Strobe class, $9.00"] && read[.givesAway]?.allSatisfy { ["runners", "Evening"].contains(where: $0.contains) } == true, "\(read)")
            #expect(quick.asked.withLock { $0[.givesAway]!.has("knee") && !$0[.givesAway]!.contains("it now says") && $0[.harms]!.contains("Will has epilepsy.") })
            #expect(shown[1].contains("(not with ") && shown[2].contains("(not with ") == isSilent && !shown[0].has("runners") && shown[5] == "Class 2 in the hall\n$9.00", "\(shown.prefix(6))")
        }
    }

    /// A verb that says nothing by itself stays, and what it's about is exchanged.
    @Test func aBareVerbIsNoFact() async throws {
        #expect(Facts.words(in: "I need to take tablets, and I took some at noon") { _ in false }.map(\.folded).filter { ["need", "take", "took"].contains($0) }.isEmpty)
        // Any other that's private goes, whatever comes after it.
        let hidden = try await clinic("Book me in", notes: ["I wear hearing aids since they amputated my leg."], Scripted(isPrivate: ["hearing", "aids", "amputated", "leg"], guards: ["aids"], isLike: false)).told()
        #expect(!["hearing", "aids", "amputated", "leg"].contains(where: hidden.has), "\(hidden)")
        let told = try await clinic("Tell them I take tablets every day", Scripted(isPrivate: ["take", "tablets"], isLike: false)).told()
        #expect(told.contains("I take ") && !told.has("tablets"), "\(told)")
    }

    /// Whoever is exchanged, "her" and "his" still fit.
    @Test(arguments: 0..<30) func aWomanStaysAWoman(seed: Int) async throws {
        let women: Set = ["sister", "aunt", "niece", "wife", "girlfriend", "fiancée", "mum", "gran", "nan", "mom", "grandma", "mummy", "daughter", "granddaughter", "stepdaughter"]
        for one in ["sister", "wife", "mum", "daughter"] {
            let told = try await clinic("My \(one)'s borrowing the car, can you get her on the insurance?", Scripted(), seed: seed).told(), made = told.words[1].text
            #expect(made != one && women.contains(made), "\(told)")
        }
        let told = try await clinic("My uncle's coming, get him a seat", Scripted(), seed: seed).told()
        #expect(["brother", "nephew"].contains(told.words[1].text), "\(told)")
    }

    /// Asked early, nothing is asked again, and what Claude is told is the same; asked while a page is learned, too.
    @Test(arguments: 0..<8) func whatIsAskedEarlyIsAskedOnce(seed: Int) async throws {
        final class Counting: Picking {
            let asked = Mutex<[String: Int]>([:]), now = Mutex<(count: Int, most: Int)>((0, 0))
            func picks(_ question: Question, from things: [String]) async throws -> Set<Int> {
                asked.withLock { $0["\(question.kind)", default: 0] += 1 }
                let isOfTwo = [.givesAway, .harms].contains(question.kind)
                if isOfTwo { now.withLock { $0.count += 1; $0.most = max($0.most, $0.count) } }
                defer { if isOfTwo { now.withLock { $0.count -= 1 } } }
                // Each waits for the other, so that it's no matter of time.
                for _ in 0..<500 where isOfTwo && now.withLock({ $0.most }) < 2 { try await Task.sleep(for: .milliseconds(10)) }
                return try await Scripted(isPrivate: ["knee", "epilepsy"], clues: ["runners"], bears: ["epilepsy"], guards: ["epilepsy"], harms: ["Strobe"]).picks(question, from: things)
            }
        }
        let notes = ["Will has epilepsy."], page = Page(title: "Classes", lines: ["Knee class for runners\n$9.00", "Strobe class\n$9.00", "Will you come?", "Grace sent you a photo"].enumerated().map { Line(.link, $1, place: $0) })
        var told: [String] = [], shown: [Page] = []
        for isEarly in [false, true] {
            let model = Counting(), key = Key(errandForKnee(notes), picker: model, draw: Seeded(seed))
            async let early: Void = isEarly ? key.prepare() : ()
            if seed % 2 == 0 { await early }
            _ = try await key.shown(Page(title: "Welcome", lines: [Line(.text, "Grace runs it", place: 0)]))
            told.append(try await key.told())
            shown.append(try await key.shown(page))
            await early
            let asked = model.asked.withLock { $0 }
            #expect(asked["bears"] == 1 && asked["guards"] == 1 && asked["isPrivate"] == 1 && asked["harms"] == 1, "\(asked)")
            #expect(model.now.withLock { $0.most } == 2, "what tells and what harms are asked at once")
        }
        #expect(told[0].contains(" has ") && !told.contains { $0.has("epilepsy") || $0.has("knee") || $0.has("Will") }, "\(told)")
        for page in shown { #expect(page.lines[1].words.contains("(not with ") && !page.lines[0].words.has("runners"), "\(page.lines)") }
    }
    private func errandForKnee(_ notes: [String]) -> Errand { Errand(ask: "Book a class for my knee with Will", notes: notes, site: "Fenwright Classes", today: .now) }

    /// What a note told says already isn't covered on a page: Claude knows it.
    @Test func whatClaudeWasToldStaysOnThePage() async throws {
        let picker = Scripted(isPrivate: ["knee"], clues: ["runners", "lavender", "rose"], bears: ["lavender"])
        let key = Key(Errand(ask: "Order a cream for my knee", notes: ["I like lavender, but not rose"], site: "Fenwright Creams", today: .now), picker: picker, draw: Seeded(3))
        _ = try await key.told()
        let lines = [Line(.text, "Knee cream for runners, with lavender or rose oil", place: 0), Line(.text, "Lavender or rose", place: 1)]
        let shown = try await key.shown(Page(title: "", lines: lines)).lines.map(\.words)
        #expect(shown[0].hasSuffix(" cream for \(covered), with lavender or rose oil") && shown[1] == lines[1].words, "\(shown)")
    }

    /// A note about somebody's safety stays home until the ask or a page has something it may matter for; then it's on that page and each after it.
    @Test(arguments: 0..<6) func aDangerIsToldWhereItMayMatter(seed: Int) async throws {
        let notes = ["Hettie is allergic to walnuts", "I have injections every morning"], picker = Scripted(isPrivate: ["walnuts", "injections"], guards: ["allergic", "injections"], harms: ["Baklava"], plain: ["Baklava", "Plain", "Soup", "Open"], matters: ["walnuts": "Baklava", "injections": "Clinic"])
        func page(_ lines: [String]) -> Page { Page(title: "", lines: lines.enumerated().map { Line(.link, $1, place: $0) }) }
        let key = clinic("Find a present for Hettie", notes: notes, picker, seed: seed), welcome = page(["Open from nine", "Go on"])
        // The page before the notes are read settles nothing.
        _ = try await key.shown(page(["Baklava"]))
        #expect(try await !key.told().contains("allergic"))
        #expect(try await key.shown(welcome).lines.count == 2)
        let menu = try await key.shown(page(["Baklava", "Plain scone"])).lines.map(\.words), after = try await key.shown(welcome).lines.map(\.words)
        #expect(menu.count == 3 && menu[2].contains("is allergic to ") && menu[0].contains("not with ") && after.count == 3 && after[2] == menu[2], "\(menu) \(after)")
        #expect(!(menu + after).contains { $0.has("walnuts") || $0.has("Hettie") || $0.contains("injections") || $0.contains("every morning") }, "\(menu)")
        // Home's last look stops for one that has stayed home: then Claude hears it.
        #expect(try await key.told(notes[1]).hasSuffix("every morning"))
    }

    /// What's asked is as good a reason as a page; and where nobody can say, it's told at the start.
    @Test func aDangerIsToldAtTheStartWhereTheAskIsAboutIt() async throws {
        let notes = ["Hettie is allergic to walnuts"]
        for picker in [Scripted(isPrivate: ["walnuts"], guards: ["allergic"], matters: ["walnuts": "cake"]), Scripted(isPrivate: ["walnuts"], guards: ["allergic"], matters: [:], silentOn: .matters)] {
            let told = try await clinic("Order a cake for Friday", notes: notes, picker).told()
            #expect(told.contains("is allergic to ") && !told.has("walnuts"), "\(told)")
        }
        #expect(try await !clinic("Order a kettle", notes: notes, Scripted(isPrivate: ["walnuts"], guards: ["allergic"], matters: ["walnuts": "cake"])).told().contains("allergic"))
    }

    /// Only the part with the danger in it is told, and all of it where no part is said to have it.
    @Test func onlyTheDangerOfANoteIsTold() async throws {
        let note = "Hettie is allergic to walnuts, and we fell out at the wedding"
        func told(_ harmless: [String]) async throws -> String { try await clinic("Order a cake", notes: [note], Scripted(isPrivate: ["walnuts"], guards: ["allergic"], harmless: harmless)).told() }
        let some = try await told(["wedding"])
        #expect(some.contains("is allergic to ") && !some.contains("wedding"), "\(some)")
        #expect(try await told(["wedding", "allergic"]).contains("wedding"))
    }

    /// The careful model runs out of room now and then. Then what the quick one only suspects isn't covered: "Start" was the one way on.
    @Test func whatNobodyCouldJudgeIsntCovered() async throws {
        struct Silent: Picking { func picks(_ question: Question, from things: [String]) async throws -> Set<Int> {
            guard question.kind != .harms else { throw Scripted.Silent() }
            return try await Scripted(isPrivate: ["walnuts"], guards: ["walnuts"]).picks(question, from: things)
        } }
        struct Quick: Picking { func picks(_ question: Question, from things: [String]) async throws -> Set<Int> {
            guard question.kind == .harms else { return try await Silent().picks(question, from: things) }
            // It suspects all of them, and is sure of the cake.
            return Set(things.indices.filter { question.sifting == nil || things[$0].contains("cake") })
        } }
        let key = Key(Errand(ask: "Book the tasting", notes: ["Hettie is allergic to walnuts"], site: "Fenwright Bakes", today: .now), picker: Quick(), careful: Silent(), draw: Seeded(1))
        _ = try await key.told()
        let shown = try await key.shown(Page(title: "", lines: [Line(.link, "Start", place: 0), Line(.link, "Coffee cake", place: 1)])).lines.map(\.words)
        #expect(shown[0] == "Start" && shown[1].contains("not with "), "\(shown)")
    }

    /// A word that comes to be swapped after a note was judged is judged too, or a danger would stand there unread.
    @Test func aDangerThatIsSwappedLaterIsJudged() async throws {
        let key = Key(Errand(ask: "Order a cake", notes: ["Hettie is allergic to walnuts"], site: "Fenwright Bakes", today: .now), picker: Later(), draw: Seeded(1))
        let page = Page(title: "", lines: [Line(.link, "Baklava\n$9.00", place: 0)])
        #expect(try await !key.told().has("Hettie"))
        #expect(try await key.shown(page).lines[0].words == page.lines[0].words)
        _ = try await key.told("The walnuts are the trouble", isAnswer: true)
        #expect(try await key.shown(page).lines[0].words.contains("not with "))
    }

    /// A phrase is one thing however often it's said, and however many of its words have another of their kind.
    @Test(arguments: [["hearing", "aid"], ["hearing"], ["aid"], []], ["I have a hearing aid.", "My hearing aid whistles, and a Hearing aid is dear."]) func aPhraseSaidTwiceIsOneThing(alone: [String], note: String) async throws {
        let key = Key(Errand(ask: "Order a cake", notes: [note], site: "Fenwright Bakes", today: .now), picker: Partly(alone: alone), draw: Seeded(1))
        let page = Page(title: "", lines: [Line(.text, "Welcome", place: 0), Line(.text, "For your hearing aid", place: 1), Line(.text, "Hearing aid batteries", place: 2)])
        _ = try await key.shown(page)
        #expect(try await !key.told().has("hearing"))
        #expect(try await !key.shown(page).lines.contains { $0.words.has("hearing aid") })
    }
    /// Those `alone` have no other of their kind.
    private struct Partly: Picking {
        let alone: [String]
        func picks(_ question: Question, from things: [String]) async throws -> Set<Int> {
            if question.kind == .isLike, alone.contains(where: { question.context.contains("the word \"\($0)\"") }) { return [] }
            return try await Scripted(isPrivate: ["hearing", "aid"], bears: [note]).picks(question, from: things)
        }
        private let note = "whistles"
    }

    /// It takes "walnuts" for private only in what's said later.
    private struct Later: Picking { func picks(_ question: Question, from things: [String]) async throws -> Set<Int> {
        try await Scripted(isPrivate: question.context.contains("trouble") ? ["walnuts"] : [], guards: ["walnuts"], harms: ["Baklava"], plain: ["Baklava"]).picks(question, from: things)
    } }

    @Test func onlyANoteThatBearsOnItIsTold() async throws {
        let key = clinic("Order lunch for Friday", notes: ["I'm vegetarian", "Hettie has the spare key", "My rent is due on the 3rd"], Scripted(isPrivate: ["vegetarian"], bears: ["vegetarian"]))
        let told = try await key.told()
        #expect(told.contains("has noted") && !told.contains("vegetarian") && !told.contains("spare key") && !told.contains("rent"))
    }

    @Test func familyWordsMoveRoundTogether() async throws {
        for seed in 0..<20 {
            let key = Key(Errand(ask: "Order flowers for my sister, and tell Mum", site: "Fenwright Flowers", today: .now), draw: Seeded(seed))
            let told = try await key.told()
            #expect(!told.has("sister") && !told.has("mum"), "\(told)")
            #expect(try await key.real(told, for: nil) == "Order flowers for my sister, and tell Mum")
            let page = try await key.shown(Page(title: "", lines: ["Sister", "Brother", "Aunt", "Cousin", "Niece"].enumerated().map { Line(.choice, $1, question: "For your", group: 0, isOn: false, place: $0) }))
            let word = told.words[4].text
            if let line = page.lines.first(where: { $0.words.folded == word }) { #expect(line.place == 0) }
            #expect(page.lines[0].words != "Sister" && Set(page.lines.map(\.words)).count == 5)
        }
    }

    @Test func aTitleBeforeANameTellsNothing() async throws {
        let key = Key(Errand(ask: "Write to Mrs Ford", site: "", today: .now), draw: Seeded(2))
        let told = try await key.told()
        #expect(!told.has("Mrs") && !told.has("Ford"))
        #expect(try await key.real(told, for: nil) == "Write to Mrs Ford")
        #expect(try await key.shown(Page(title: "", lines: [Line(.text, "Don't miss our spring sale", place: 0)])).lines[0].words == "Don't miss our spring sale")
    }

    @Test(arguments: 0..<20) func aTextThatGoesAsItIsIsSwappedWhole(seed: Int) async throws {
        let text = "I'm at the hospital until six, can you feed Biscuit? Tell Will the knee is fine."
        let key = Key(Errand(ask: "Message Hettie: “\(text)”", site: "Mock Messages", today: .now), draw: Seeded(seed))
        let told = try await key.told()
        #expect(!told.contains("hospital") && !told.contains("Biscuit") && !told.contains("knee"))
        let made = String(told[told.range(of: "“")!.upperBound..<told.range(of: "”")!.lowerBound])
        #expect(try await key.real(made, for: nil) == text)
        #expect(try await key.real("Hi! \(made) Bye", for: nil) == "Hi! \(text) Bye")
        let page = try await key.shown(Page(title: "", lines: [Line(.text, text, place: 0), Line(.link, "Hettie Marlowe\nI'm at the hospital un…", place: 1), Line(.box, "Message", holds: text, place: 2)]))
        #expect(page.lines[0].words == made && page.lines[1].words.hasSuffix(covered) && page.lines[2].holds == made)
        #expect(!key.madeUp(in: "text=" + made.replacing(" ", with: "+")).isEmpty)
        if let half = made.split(separator: ". ").first, half.count < made.count - 2 { await #expect(throws: Key.Refusal.holdsHalf) { try await key.real(String(half), for: nil) } }
    }
}
