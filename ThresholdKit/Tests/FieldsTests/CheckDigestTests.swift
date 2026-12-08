import Fields
import Foundation
import Testing

/// The keyed digest (milestone 5, item 1): it finds what the check on values finds, for every
/// profile, and holds no value.
struct CheckDigestTests {
    static let home = UUID()
    static let studio = UUID()

    /// A second profile whose values share nothing with the synthetic one, except where a test
    /// says so.
    static let studioValues: [AutofillField: ProfileValue] = [
        .name: .text("Perpetua Vellinghast"),
        .streetAddress: .text("4 Cobbleward Mews"),
        .addressLevel2: .text("Saltmarrow Edge"),
        .tel: .text("+1 303 555 0188"),
        .telNational: .text("303 555 0188"),
        .email: .text("perpetua.v@example.test"),
    ]

    static func digest(_ profiles: [(UUID, [AutofillField: ProfileValue])], key: Data = CheckDigest.newKey()) -> CheckDigest {
        var digest = CheckDigest(key: key)
        for (id, values) in profiles { digest.set(values, for: id) }
        return digest
    }

    /// Every text the value check is tested on, and more: the digest names the same field.
    @Test func itFindsWhatTheValueCheckFinds() {
        let digest = Self.digest([(Self.home, SyntheticProfile.values)])
        let texts = [
            "ship it to 77 Lanternwick Quay please", "email the receipt to ottoline.quaxby@example.test",
            "use my card 4242424242424242", "born 1937-08-19", "deliver to Port Quillmere",
            "SHIP IT TO 77 LANTERNWICK QUAY", "for ottoline QUAXBY", "card 4242 4242 4242 4242", "card 4242-4242-4242-4242",
            "call me on (202) 555-0147", "call +1 202 555 0147", "Ottoline Quaxby's order", "for Ottoline",
            "Buy a plain white t-shirt, size M", "a Boeing 737 model kit", "anything under 94110 cents", "a Visa gift card",
            "order 2025 12 05 1234", "Quaxby-style teapot", "ship to the United States", "Brindlewharf Optics lens cloth",
            "", "x", "77 Lanternwick Qua", "4242424242424242424242",
        ]
        for text in texts {
            let byValue = TaskCheck.heldField(in: text, values: SyntheticProfile.values)
            let held = digest.held(in: text)
            #expect(held?.field == byValue, "\(text)")
            if byValue != nil { #expect(held?.profile == Self.home, "\(text)") }
        }
    }

    /// The digest holds HMACs, never a value or a form of one.
    @Test func itHoldsNoValue() throws {
        let digest = Self.digest([(Self.home, SyntheticProfile.values), (Self.studio, Self.studioValues)])
        let stored = String(decoding: try JSONEncoder().encode(digest.entries), as: UTF8.self).lowercased()
        let forms = (SyntheticProfile.values.map { ($0.key, $0.value) } + Self.studioValues.map { ($0.key, $0.value) })
            .flatMap { TaskCheck.forms(of: $0.1, as: $0.0) }.map(\.text)
        #expect(!forms.isEmpty)
        for form in forms { #expect(!stored.contains(form)) }
        // The control: the same encoding holds a form when one is put in it.
        #expect(String(decoding: try JSONEncoder().encode([forms[0]]), as: UTF8.self).contains(forms[0].replacingOccurrences(of: "/", with: "\\/")))
    }

    /// Another key's digest finds nothing: the key is part of every comparison.
    @Test func anotherKeyFindsNothing() {
        let digest = Self.digest([(Self.home, SyntheticProfile.values)])
        let other = CheckDigest(key: CheckDigest.newKey(), stored: digest.stored)
        #expect(digest.held(in: "ship it to 77 Lanternwick Quay") != nil)
        #expect(other.held(in: "ship it to 77 Lanternwick Quay") == nil)
    }

    @Test func itNamesTheProfileWhoseValueItFound() {
        let digest = Self.digest([(Self.home, SyntheticProfile.values), (Self.studio, Self.studioValues)])
        #expect(digest.held(in: "deliver to 4 cobbleward mews") == .init(field: .streetAddress, profile: Self.studio))
        #expect(digest.held(in: "call 303-555-0188") == .init(field: .telNational, profile: Self.studio))
        #expect(digest.held(in: "deliver to 77 Lanternwick Quay") == .init(field: .streetAddress, profile: Self.home))
    }

    /// The same value in two profiles: the profile set first is named, and setting a profile
    /// again keeps its place.
    @Test func aValueInTwoProfilesNamesTheFirst() {
        var values = Self.studioValues
        values[.streetAddress] = .text("77 Lanternwick Quay")
        var digest = Self.digest([(Self.home, SyntheticProfile.values), (Self.studio, values)])
        #expect(digest.held(in: "to 77 Lanternwick Quay")?.profile == Self.home)
        digest.set(SyntheticProfile.values, for: Self.home)
        #expect(digest.order == [Self.home, Self.studio])
        #expect(digest.held(in: "to 77 Lanternwick Quay")?.profile == Self.home)
        digest.remove(Self.home)
        #expect(digest.held(in: "to 77 Lanternwick Quay")?.profile == Self.studio)
        #expect(digest.order == [Self.studio])
    }

    /// The longest form wins across profiles, as within one.
    @Test func theLongestFormWins() {
        let digest = Self.digest([(Self.home, [.givenName: .text("Perpetua Vell")]), (Self.studio, Self.studioValues)])
        #expect(digest.held(in: "for Perpetua Vellinghast")?.field == .name)
        #expect(digest.held(in: "for Perpetua Vellinghast")?.profile == Self.studio)
        #expect(digest.held(in: "for Perpetua Vell.")?.profile == Self.home)
    }

    /// Composed and decomposed accents are the same characters, as Swift compares them.
    @Test func composedAndDecomposedAreTheSame() {
        let composed: [AutofillField: ProfileValue] = [.addressLevel2: .text("Saint-\u{00C9}loi Marais")]
        let decomposed = "deliver to saint-e\u{0301}loi marais"
        #expect(TaskCheck.heldField(in: decomposed, values: composed) == .addressLevel2)
        #expect(Self.digest([(Self.home, composed)]).held(in: decomposed)?.field == .addressLevel2)
        let fromDecomposed: [AutofillField: ProfileValue] = [.addressLevel2: .text("Saint-E\u{0301}loi Marais")]
        #expect(Self.digest([(Self.home, fromDecomposed)]).held(in: "saint-\u{00E9}loi marais")?.field == .addressLevel2)
    }

    /// One field changed without the others: its old forms go, the rest stay.
    @Test func oneFieldChangesAlone() {
        var digest = Self.digest([(Self.home, SyntheticProfile.values), (Self.studio, Self.studioValues)])
        digest.set(.text("9 Fernhollow Row"), field: .streetAddress, for: Self.studio)
        #expect(digest.held(in: "to 9 fernhollow row")?.profile == Self.studio)
        #expect(digest.held(in: "to 4 Cobbleward Mews") == nil)
        #expect(digest.held(in: "to Saltmarrow Edge")?.field == .addressLevel2)
        digest.set(nil, field: .addressLevel2, for: Self.studio)
        #expect(digest.held(in: "to Saltmarrow Edge") == nil)
        #expect(digest.order == [Self.home, Self.studio])
    }

    /// Keeping only what the directory names drops the rest, and the order with it.
    @Test func keepDropsWhatIsntNamed() {
        var digest = Self.digest([(Self.home, SyntheticProfile.values), (Self.studio, Self.studioValues)])
        digest.keep([Self.home: [.streetAddress], Self.studio: Set(Self.studioValues.keys)])
        #expect(digest.held(in: "to 77 Lanternwick Quay")?.field == .streetAddress)
        #expect(digest.held(in: "ottoline.quaxby@example.test") == nil)
        digest.keep([Self.studio: Set(Self.studioValues.keys)])
        #expect(digest.order == [Self.studio])
        #expect(digest.held(in: "to 77 Lanternwick Quay") == nil)
    }

    @Test func anEmptyDigestFindsNothing() {
        #expect(CheckDigest(key: CheckDigest.newKey()).held(in: "77 Lanternwick Quay") == nil)
        #expect(CheckDigest.newKey().count == 32)
    }
}
