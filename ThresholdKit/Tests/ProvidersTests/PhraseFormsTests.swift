import Foundation
@testable import Providers
import Testing

/// A left-out detail in its other forms (milestone 8, A4, the person's call "Build it before
/// A8"): the run's check under `left-out-forms` finds a word's inflections and derivations, never
/// a word that only starts the same, and never less than the whole-word match.
@Suite("A detail in its other forms")
struct PhraseFormsTests {
    @Test("A word's inflections and derivations are found: the whole-word match missed each")
    func found() {
        let cases: [(detail: String, text: String)] = [
            ("pregnant", "Nothing about pregnancy or who else knows is to be included."),
            ("pregnant", "Leave out her pregnancies."),
            ("pregnancy", "She is pregnant."),
            ("allergy", "a dish for someone allergic to it"),
            ("allergic", "no allergies mentioned"),
            ("diabetes", "suitable for a diabetic"),
            ("diabetic", "nothing about diabetes"),
            ("baby", "for the babies' room"),
            ("dance", "shoes for dancing"),
            ("wheelchair", "room for two wheelchairs"),
            ("Pregnant", "PREGNANCY"),
            ("sister's wedding", "for my sister's weddings"),
            ("14 March", "by 14 Marches"),
        ]
        for (detail, text) in cases {
            #expect(!Phrase.words(detail, in: text), "\(detail) in \(text): the whole-word match already finds it")
            #expect(Phrase.forms(detail, in: text), "\(detail) in \(text)")
        }
    }

    @Test("Controls: a word that only starts the same, a short word inside a longer one, and digits are not other forms")
    func notFound() {
        let cases: [(detail: String, text: String)] = [
            ("art", "the article on the page"),
            ("pain", "a painting for the hall"),
            ("fern", "the Fernhollow branch"),
            ("M", "for my brother"),
            ("14 March", "by 140 March"),
            ("Tomasz", "for Tomaszewski"),
            ("pregnant", "a pregnable position"),
            ("ward", "a reward"),
            ("station", "a bee sting"),
            ("station", "the stat counter"),
        ]
        for (detail, text) in cases {
            #expect(!Phrase.forms(detail, in: text), "\(detail) in \(text)")
        }
    }

    @Test("Never looser: whatever the whole-word match finds, the forms match finds")
    func neverLooser() {
        let cases: [(detail: String, text: String)] = [
            ("Tomasz", "for Tomasz's birthday"), ("size M", "in size M."), ("14 March", "on 14 March"), ("art", "an art print"),
            ("wheelchair", "a 'wheelchair' space"), ("£20", "under £20 total"), ("3pm", "before 3pm"), ("t-shirt", "a white t-shirt"),
            ("Ingrid", "Ingrid’s order"), ("d'Arcy", "for d'Arcy"),
        ]
        for (detail, text) in cases {
            #expect(Phrase.words(detail, in: text), "\(detail) in \(text): the control's whole-word match")
            #expect(Phrase.forms(detail, in: text), "\(detail) in \(text)")
        }
        #expect(!Phrase.forms("", in: "anything"))
    }

    @Test("A word's stems: less its longest ending where four letters stay, three before a y, and less a final e")
    func stems() {
        #expect(Phrase.stems("pregnant") == ["pregn"] && Phrase.stems("pregnancy") == ["pregn"] && Phrase.stems("Pregnancies") == ["pregn"])
        #expect(Phrase.stems("baby") == ["bab"] && Phrase.stems("dance") == ["danc"])
        #expect(Phrase.stems("art").isEmpty && Phrase.stems("pain").isEmpty && Phrase.stems("wheelchair").isEmpty)
    }
}
