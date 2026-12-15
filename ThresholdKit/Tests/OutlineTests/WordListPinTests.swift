@testable import Outline
import Testing

/// The committed word list (DESIGN-Outline, 3.6), approved by the person on 2026-12-15. A change
/// to either list fails here: it needs the person's yes, and it's a new configuration.
struct WordListPinTests {
    @Test("List A and the run's list, pinned by their hashes")
    func pinned() {
        #expect(WordList.interface.words.count == 360)
        #expect(WordList.interface.sha256 == "286b89138fe905d24a9b8be88af6f7ca10b642714aa95712371332a88de08553")
        #expect(WordList.booking.words.count == 401)
        #expect(WordList.booking.sha256 == "d82cfa38cec678c975251ab855f70fb37e5d41eb612791a2c17f2453102f993d")
        #expect(WordList.committed(.probe) == nil, "the probe list is never committed")
    }

    @Test("List A's numbers never move: the run's list begins with it")
    func appended() {
        #expect(Array(WordList.booking.words.prefix(360)) == WordList.interface.words)
        #expect(WordList.booking.word(1) == "a" && WordList.booking.word(361) == "appointment" && WordList.booking.word(394) == "movie")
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
