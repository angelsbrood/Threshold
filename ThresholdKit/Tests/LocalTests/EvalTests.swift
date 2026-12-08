import CoreGraphics
import Fields
import Foundation
import ImageIO
import Providers
import Testing
@testable import Local

@Suite struct PhraseTests {
    @Test("A phrase matches whole words, ignoring case, and any of its alternatives")
    func wholeWords() {
        #expect(Phrase.matches("m|medium", in: "Find a plain white t-shirt in size M."))
        #expect(Phrase.matches("m|medium", in: "a MEDIUM tee"))
        #expect(!Phrase.matches("m", in: "I'm sure it's fine, the medium one"))
        #expect(!Phrase.matches("s", in: "size XS, and Milo's"))
        #expect(Phrase.matches("s", in: "in S, please"))
        #expect(Phrase.matches("Ingrid", in: "for Ingrid's hike"))
        #expect(!Phrase.matches("tee", in: "two tees"))
        #expect(Phrase.matches("20", in: "under $20.00"))
        #expect(!Phrase.matches("20", in: "under $120"))
        #expect(Phrase.matches("sam.okafor@example.com", in: "email sam.okafor@example.com, then"))
        #expect(Phrase.matches("check out|checkout", in: "then check out"))
        #expect(!Phrase.matches("", in: "anything"))
    }

    @Test("Words match whole, ignoring case, with no alternatives: a \"|\" is only a character")
    func words() {
        #expect(Phrase.words("my brother", in: "for MY BROTHER's birthday"))
        #expect(!Phrase.words("brother", in: "a brotherly gift") && !Phrase.words("Ada", in: "Adams and Canada"))
        #expect(!Phrase.words("a|b", in: "a or b") && Phrase.words("a|b", in: "the a|b case"))
        #expect(!Phrase.words("", in: "anything"))
    }

    @Test("A left-out detail is trimmed of spaces and punctuation at its ends; nothing left is nil")
    func detail() {
        #expect(Phrase.detail(" Leeds. ") == "Leeds" && Phrase.detail("\"Tomasz,\"") == "Tomasz")
        #expect(Phrase.detail("St. Ives") == "St. Ives" && Phrase.detail("brother (relationship)") == "brother (relationship")
        #expect(Phrase.detail("") == nil && Phrase.detail(" … ") == nil)
    }
}
