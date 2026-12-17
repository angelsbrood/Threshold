import CryptoKit
import Foundation
@testable import Outline
import Testing

/// The word list and how a label is read into it (DESIGN-Outline, 3.1 and 3.6).
struct WordListTests {
    static let text = """
    a
    i
    i'm
    don't
    book
    an
    appointment
    with
    the
    next
    room
    can
    continue

    """

    static func probe() throws -> WordList { try WordList(id: .probe, text: text) }

    @Test("A list reads one lower-case word a line, numbered from 1, and keeps its text's hash")
    func reads() throws {
        let list = try Self.probe()
        #expect(list.words.count == 13)
        #expect(list.word(1) == "a" && list.word(5) == "book" && list.word(13) == "continue")
        #expect(list.word(0) == nil && list.word(14) == nil)
        #expect(list.number("appointment") == 7 && list.number("clinic") == nil)
        let hash = SHA256.hash(data: Data(Self.text.utf8)).map { String(format: "%02x", $0) }.joined()
        #expect(list.sha256 == hash)
    }

    @Test("A list refuses anything but distinct lower-case words", arguments: [
        "", "Book", "book\nBook", "book\nbook", "b", "room12", "'book", "book'", "two words", "café", "book\n\nnext",
    ])
    func refuses(_ text: String) {
        #expect(throws: WordList.Refusal.self) { try WordList(id: .probe, text: text) }
    }

    @Test("A label's words are their numbers; unlisted runs, digits and stray letters are one ▢")
    func tokens() throws {
        let list = try Self.probe()
        let book = OutlineToken.word(5), an = OutlineToken.word(6), appointment = OutlineToken.word(7), with = OutlineToken.word(8)
        #expect(list.tokens("Book an appointment") == [book, an, appointment])
        #expect(list.tokens("Book an appointment with Dr. Ferrowyn Ostle") == [book, an, appointment, with, .unlisted])
        #expect(list.tokens("Ferrowyn Ostle with the next") == [.unlisted, with, .word(9), .word(10)])
        #expect(list.tokens("Room 12") == [.word(11), .unlisted])
        #expect(list.tokens("Room 3B, the next") == [.word(11), .unlisted, .word(9), .word(10)])
        #expect(list.tokens("b the") == [.unlisted, .word(9)], "a one-letter run that isn't a or i")
        #expect(list.tokens("I can") == [.word(2), .word(12)])
        #expect(list.tokens("I\u{2019}m") == [.word(3)], "a curly apostrophe reads as a straight one")
        #expect(list.tokens("'next'") == [.word(10)], "quotes at a run's ends come off")
        #expect(list.tokens("Don't continue!") == [.word(4), .word(13)])
        #expect(list.tokens("→") == [.unlisted], "a symbol alone")
        #expect(list.tokens("") == [] && list.tokens("  \n ") == [])
        #expect(list.tokens("Café next") == [.unlisted, .word(10)])
        #expect(list.tokens("3:30 pm") == [.unlisted])
    }

    @Test("A label draws its listed words, ▢ for the rest, the first capitalised and I upright")
    func drawn() throws {
        let list = try Self.probe()
        #expect(list.text(list.tokens("book an appointment with Dr. Ostle")) == "Book an appointment with ▢")
        #expect(list.text(list.tokens("i can continue")) == "I can continue")
        #expect(list.text(list.tokens("the next i can")) == "The next I can")
        #expect(list.text([.unlisted, .word(10)]) == "▢ next")
        #expect(list.text([.word(999)]) == "▢", "a number the list doesn't hold draws as ▢ (the renderer refuses it first)")
    }

    /// The outline's one word rule (milestone 9, C3; decision 9, option (a)): list A, then the
    /// brief's words as it was sent, and never a digit.
    @Test("A run's list is list A at its numbers, then the brief's words in the order they first come")
    func run() {
        let brief = "Place a bid of $60 on Lot 14, the walnut writing desk, at Quillmoor; bidding closes 18:00. Bid on the desk."
        let list = WordList.run(brief: brief)
        let interface = WordList.interface
        #expect(list.id == .run)
        #expect(Array(list.words.prefix(interface.words.count)) == interface.words, "list A's numbers never move")
        #expect(Array(list.words.dropFirst(interface.words.count)) == ["place", "bid", "lot", "walnut", "writing", "desk", "quillmoor", "bidding", "closes"],
                "each new word once, in the brief's order; list A's own and a digit's runs left out")
        #expect(list.text(list.tokens("Maximum bid: $60")) == "▢ bid ▢", "a word the brief didn't send, and digits, stay ▢")
        #expect(list.text(list.tokens("Lot 14 — Walnut writing desk")) == "Lot ▢ walnut writing desk")
        #expect(WordList.run(brief: brief).sha256 == list.sha256, "the same brief, the same list")
        #expect(WordList.run(brief: "").words == interface.words, "no brief: list A alone")
        #expect(WordList.run(brief: "Book with Dr. Café, room 3B").number("café") == nil, "a word of more than a to z is never one")
    }
}
