@testable import Outline
import Testing

/// The committed word list (DESIGN-Outline, 3.6), approved by the person on 2026-12-15, with the
/// words that say something isn't so, approved on 2026-12-24. A change to either list fails here: it
/// needs the person's yes, and it's a new configuration.
struct WordListPinTests {
    @Test("List A and the run's list, pinned by their hashes")
    func pinned() {
        #expect(WordList.interface.words.count == 385)
        #expect(WordList.interface.sha256 == "586e6899fb3faa77c14238e46e0b4944304fac2d7b9be58481708c33ebbbbcdc")
        #expect(WordList.booking.words.count == 401)
        #expect(WordList.booking.sha256 == "d82cfa38cec678c975251ab855f70fb37e5d41eb612791a2c17f2453102f993d")
        #expect(WordList.committed(.probe) == nil, "the probe list is never committed")
    }

    @Test("A word's line never moves: list B's words begin with list A's first 360, and what list A gained since comes after them")
    func appended() {
        #expect(Array(WordList.booking.words.prefix(360)) == Array(WordList.interface.words.prefix(360)))
        #expect(WordList.interface.word(360) == "optional" && WordList.interface.word(361) == "nothing" && WordList.interface.word(385) == "needn't")
        #expect(WordList.booking.word(1) == "a" && WordList.booking.word(361) == "appointment" && WordList.booking.word(394) == "movie")
    }

    @Test("What a page says isn't so reads so: the word that turns it round is drawn, and what it's about stays hidden")
    func isNotSo() {
        for (says, drawn) in [("Nothing here for \u{201C}Ferrowyn\u{201D}.", "Nothing here for ▢"), ("You haven\u{2019}t chosen a Ferrowyn yet", "You haven't chosen a ▢ yet"),
                              ("Ferrowyn isn't free", "▢ isn't free"), ("We cannot add Ferrowyn or Ostlemere", "We cannot add ▢ or ▢")] {
            for list in [WordList.interface, WordList.run(brief: "Book the red one")] { #expect(list.text(list.tokens(says)) == drawn, "\(says)") }
        }
    }

    /// The planner's plants (2026-12-24): what the person's yes covers is that something isn't so, never
    /// what or whom it's about. Each reads as it did with "not" written out, which was always drawn.
    @Test("Beside a word about the person, the word that turns it round says no more than \"not\" did: what it's about stays hidden", arguments: [
        ("You aren't registered as a carer", "You are not registered as a carer", "You aren't ▢ as a ▢"),
        ("You haven't paid your March bill", "You have not paid your March bill", "You haven't ▢ your ▢"),
        ("Rosalind doesn't live here", "Rosalind does not live here", "▢ doesn't ▢ here"),
        ("Your baby wasn't found", "Your baby was not found", "Your ▢ wasn't ▢"),
        ("You can't drive for 6 months", "You can not drive for 6 months", "You can't ▢ for ▢ months"),
        ("You don't have a disability", "You do not have a disability", "You don't have a ▢"),
        ("Your scan didn't show cancer", "Your scan did not show cancer", "Your ▢ didn't show ▢"),
        ("You aren't pregnant", "You are not pregnant", "You aren't ▢"),
        ("Nothing owed", "Not owed", "Nothing ▢"),
    ])
    func besideTheirs(says: String, spelled: String, drawn: String) {
        let list = WordList.interface
        #expect(list.text(list.tokens(says)) == drawn)
        #expect(list.text(list.tokens(spelled)).filter { $0 == "▢" }.count == drawn.filter { $0 == "▢" }.count, "no word less is hidden written out, so nothing more is told")
    }

    /// DESIGN-Outline, 3.3 and 3.5: words named so no change adds one by accident.
    static let neverOnIt = [
        "health", "medical", "care", "clinic", "hospital", "doctor", "nurse", "patient", "specialist", "referral", "insurance",
        "prescription", "pharmacy", "therapy", "treatment", "diagnosis",
        "head", "headache", "migraine", "nausea", "pain",
        "wife", "husband", "partner", "son", "daughter", "mother",
        "nine", "december", "thursday", "morning", "evening", "today", "tonight", "tomorrow",
        "adult", "child", "senior", "student",
        "flashing", "strobe", "lights", "loud", "bright",
        "dollars", "provider", "providers", "portal",
        // The kit's made-up names.
        "ferrowyn", "ostlemere",
    ]

    @Test("None of the classes the note keeps off is on either list")
    func keptOff() {
        for word in Self.neverOnIt {
            #expect(WordList.booking.number(word) == nil, "\(word)")
            #expect(WordList.interface.number(word) == nil, "\(word)")
        }
        #expect(WordList.interface.number("appointment") == nil && WordList.interface.number("movie") == nil, "list A has no booking or cinema word")
    }
}
