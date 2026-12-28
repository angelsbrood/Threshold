import Foundation
@testable import Mask
import Testing

/// Picks by words it was given, in place of a local model.
struct Scripted: Picking {
    struct Silent: Error {}
    var isPrivate: Set<String> = []
    /// Words that give a fact away on a page.
    var clues: [String] = []
    var bears: [String] = []
    /// Capitalized words that are nobody's name.
    var plain: [String] = ["French", "Christmas", "Olive"]
    var isSilent = false

    func picks(_ question: Question, from things: [String]) async throws -> Set<Int> {
        guard !isSilent else { throw Silent() }
        return Set(things.indices.filter { index in
            switch question.kind {
            case .isName: !plain.contains { things[index].hasPrefix("\"\($0)\"") }
            case .isPrivate: isPrivate.contains(things[index].folded)
            case .bears: bears.contains { things[index].contains($0) }
            case .isLike: true
            case .givesAway: clues.contains { things[index].contains($0) }
            case .isFinal, .isAgainst, .signsIn: false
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
        let row = try #require(shown.lines.first { $0.kind == .link && $0.words.has(made) }), place = parts.firstIndex(of: real)! + 1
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
        #expect(after.lines[3].words == covered && after.lines[6].words == "\(covered) care")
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
        let key = clinic("Book an assessment for my knee on Tuesday", notes: ["I had surgery on it in May"], Scripted(isSilent: true))
        let told = try await key.told()
        #expect(!told.has("knee") && !told.contains("surgery") && told.contains(covered) && told.contains("Tuesday"), "\(told)")
        #expect(!(try await key.shown(services(parts)).told.contains { $0.has("knee") }))
    }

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
