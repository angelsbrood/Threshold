import Foundation
@testable import Scenes
import Testing

@Suite struct Searching {
    static func count(_ secret: String, _ text: String, kind: Secret.Kind = .name, isWord: Bool = false) -> Int { Search(Secret(secret, kind, isWord: isWord)).count(in: Reading(text)) }

    /// Every way a page, an address, a form, a mail or JSON may write it.
    @Test(arguments: [
        "Siobhán", "SIOBHÁN", "Siobhan", "siobhan@post.test", "Siobh\u{E1}n", "Sioba\u{301}n".replacing("Siob", with: "Siobh"), "Siobh%C3%A1n", "Siobh%c3%a1n", "Siobh%25C3%25A1n", "Siobh&aacute;n", "Siobh&#225;n", "Siobh&#xE1;n", "Siobh&amp;aacute;n",
        "Siobh\\u00e1n", "Siobh\\u{e1}n", "Siobh\\xc3\\xa1n", "Siobh=C3=A1n", "Siob=\nh=C3=A1n", "S i o b h á n", "S-i-o-b-h-á-n", "Sio\u{AD}bhán", "Sio\u{200B}bhán", "Sio-\nbhán", "Ｓｉｏｂｈáｎ", "ask+Siobh%C3%A1n+now",
        "/u/siobhan-obrien", "file_Siobhan_2.pdf", "mysiobhan", "U2lvYmjDoW4gTydCcmllbg", "eyJuYW1lIjoiU2lvYmjDoW4ifQ==", "xU2lvYmjDoW4gTydCcmllbg==", "53696f6268c3a16e204f27427269656e", "53 69 6f 62 68 c3 a1 6e", "SiobhanOBrien", "{\"to\":\"Siobh\\u00e1n\"}",
    ]) func isFoundHoweverItsWritten(text: String) { #expect(Self.count("Siobhán", text) > 0) }

    @Test(arguments: ["Siobhra", "Sio Bhan Street", "sibhoan", "Shivaun", ""]) func isntFoundWhereItIsnt(text: String) { #expect(Self.count("Siobhán", text) == 0) }

    @Test func aShortOneOrAWordCountsByItselfAlone() {
        #expect(Self.count("Al", "Also, tell Al that all is well, al.") == 2)
        #expect(Self.count("Will", "Will goodwill willing WILL", isWord: true) == 2)
        #expect(Self.count("Ng", "Ng, Wei. Ringing") == 1 && Self.count("Li", "Mei-Li, MeiLi, Lilian") == 2)
        #expect(Self.count("Ng", "Ng%20Wei") == 1 && Self.count("Bo", "to=Bo&x=1") == 1)
    }

    @Test func otherSpellingsOfOneName() {
        #expect(Self.count("Müller", "Mueller") == 1 && Self.count("Müller", "MULLER") == 1 && Self.count("Weiß", "WEISS") == 1)
        #expect(Self.count("Søren", "Soeren Soren") == 2 && Self.count("Łukasz", "Lukasz") == 1 && Self.count("Åse", "Aase") == 1)
        #expect(Self.count("Оксана", "Oksana") == 1 && Self.count("芳", "王芳") == 1 && Self.count("Mary Ann", "MaryAnn, mary-ann, Mary Ann") == 3)
        #expect(Self.count("O'Brien", "OBrien O’Brien O&#39;Brien obrien") == 4)
    }

    @Test func aNumberInAnyGroups() {
        #expect(Self.count("07700 900123", "+44 7700 900 123, 07700900123, (0)7700-900123", kind: .contact) == 3)
        #expect(Self.count("+49 151 23456789", "0151 2345 6789", kind: .contact) == 1 && Self.count("(412) 555-0142", "412.555.0142", kind: .contact) == 1)
        #expect(Self.count("LS6 2AB", "ls62ab LS6%202AB", kind: .place) == 2 && Self.count("4929 1234 5678 9012", "4929123456789012", kind: .number) == 1)
        #expect(Self.count("1987-04-03", "19870403 1987/04/03", kind: .birthday) == 2 && Self.count("4821", "ending 4821, 148210", kind: .piece) == 1)
        #expect(Self.count("12 Harrow Lane", "112 Harrow Lane", kind: .place) == 0 && Self.count("12 Harrow Lane", "12, Harrow Lane", kind: .place) == 1)
    }

    /// What this search can't see, so that nobody relies on it for that.
    @Test func whatItCantSee() {
        #expect(Self.count("Siobhán", "náhboiS") == 0, "backwards")
        #expect(Self.count("Siobhán", "S1obhán") == 0, "with a digit for a letter")
        #expect(Self.count("Siobhán", "Shevaun") == 0, "as it sounds")
        #expect(Self.count("Al", "alhaddad@post.test") == 0, "a short one inside another word")
        #expect(Self.count("Thomas", "Tom") == 0, "a pet name")
    }

    @Test func theLongestRowOfWordsIsWhatStayed() {
        let one = Aligned(real: "Can Hettie Marlowe bring Tom's coat to 12 Harrow Lane?", shown: "Can Nora Banks bring Ravi's coat to 40 Mill Road?")
        #expect(one.pairs.map(\.real) == ["Hettie", "Marlowe", "Tom", "12", "Harrow", "Lane"] && one.pairs.map(\.made) == ["Nora", "Banks", "Ravi", "40", "Mill", "Road"])
        #expect(Aligned(real: "Dear S i o b h á n,", shown: "Dear N o r a,").pairs.map(\.real) == ["Siobhán"])
        #expect(Aligned(real: "Ask Hettie now", shown: "Ask ▇▇▇ now").pairs.isEmpty)
    }
}
