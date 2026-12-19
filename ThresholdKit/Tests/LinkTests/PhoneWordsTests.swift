import Fields
import Foundation
import Testing

/// Milestone 8, B3: the phone speaks every kind's words. Every string in the phone's String
/// Catalogs (the app's and the Live Activity's) is read, and none says order, shop, buy, cart,
/// checkout, delivery or size outside the shop's own register: the split task's parts, which run
/// on the shop (milestone 7, A5), the vault's kinds of note, a line that names each kind, and an
/// older Mac's notification key.
struct PhoneWordsTests {
    static let apps = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appending(path: "Apps")
    static let pattern = #"(?i)\b(order|orders|ordered|ordering|shop|shops|shop's|buy|buying|bought|buyer|cart|checkout|delivery|deliver|size)\b"#

    /// Whether `text` holds a shop word.
    static func shopping(_ text: String) -> Bool {
        text.range(of: pattern, options: .regularExpression) != nil
    }

    /// The shop's own register, by key.
    static let shops: Set<String> = [
        "Buyer",
        // The split task's buyer, since milestone 9's C2 without "ordered": the role stays the shop's.
        "Buyer (%@) finished with the one you picked.",
        "Buyer (%@) worked on the one you picked for %@.",
        "The researcher never saw your details; the buyer never saw your other options.",
        "Size",
        "Delivery",
        // An older Mac's notification title, kept as its loc-key: such a Mac ran only the shop.
        "Ready to send your order",
        "A profile's values are kept behind Face ID: where an order goes, and whose details a booking or form carries. A task uses the default profile unless you choose another for it, and the default fills in what that one lacks.",
    ]

    /// The catalog's strings the code still uses: an entry the export marked stale is gone from
    /// the code.
    static func strings(_ catalog: String) throws -> [String] {
        let data = try Data(contentsOf: apps.appending(path: "\(catalog)/Localizable.xcstrings"))
        let strings = try #require((try JSONSerialization.jsonObject(with: data) as? [String: Any])?["strings"] as? [String: [String: Any]])
        return strings.filter { $0.value["extractionState"] as? String != "stale" }.map(\.key)
    }

    @Test(arguments: ["iOS", "iOSActivity"])
    func noShopWordOutsideTheShopsRegister(_ catalog: String) throws {
        let strings = try Self.strings(catalog)
        #expect(strings.count > (catalog == "iOS" ? 300 : 10), "the control: the catalog was read")
        let shopping = strings.filter { !Self.shops.contains($0) && Self.shopping($0) }.sorted()
        #expect(shopping.isEmpty, "\(shopping)")
    }

    /// Every kind's words as the phone shows them on a site other than the demo shop (milestone
    /// 8, B4): the sheet's, each slot's label, template and detail. The kinds' templates aren't in
    /// the catalog until it has their words, so they're read from the descriptors; an order's
    /// own name is its kind's, not the shop's.
    static func kindWords(on host: String) -> [(Commitment.Kind, String)] {
        // The kinds the phone ships with; the registry may hold a test's kind as data meanwhile.
        (CommitmentKinds.builtIn + CommitmentKinds.access + CommitmentKinds.outlined).flatMap { kind in
            let sheet = kind.sheet(on: host)
            let words = [sheet.title, sheet.header, sheet.held, sheet.nothingSent, sheet.notSent, sheet.expired, sheet.completed, sheet.block,
                         sheet.blockHidden].compactMap(\.self)
                + kind.slots.flatMap { slot in [slot.shown.label, slot.shown.template, kind.detail(slot, on: host)].compactMap(\.self) }
            return words.map { (kind.kind, $0) }
        }
    }

    /// Whether `text` holds a shop word other than `kind`'s own name.
    static func shopping(_ text: String, kind: Commitment.Kind) -> Bool {
        let own = kind == .order ? #"(?i)\b(order|orders|ordered)\b"# : nil
        return shopping(own.map { text.replacingOccurrences(of: $0, with: "", options: .regularExpression) } ?? text)
    }

    @Test func noKindSaysAShopWordOffTheShop() {
        let words = Self.kindWords(on: "ostlemere.threshold.test")
        #expect(words.count > 40, "the control: every kind's words were read")
        let shopping = words.filter { Self.shopping($0.1, kind: $0.0) }.map { "\($0.0.rawValue): \($0.1)" }
        #expect(shopping.isEmpty, "\(shopping)")
        // The shop's own register keeps its words on the shop, and the check would catch them elsewhere.
        #expect(Self.kindWords(on: CommitmentKinds.shopHost).contains { Self.shopping($0.1, kind: $0.0) }, "the control: the shop's register is found")
    }

    @Test func theCheckFindsAShopWordAndLetsTheShopsOwnRegisterBe() {
        #expect(Self.shopping("Your order is ready to check and send."), "the control: a shop word is found")
        #expect(!Self.shopping("Booked: a massage, tomorrow at 17:30."))
        #expect(!Self.shopping("Ordinary"), "a word that only starts like one isn't one")
        #expect(Self.shops.allSatisfy { Self.shopping($0) }, "each exception holds a shop word, or it wouldn't be one")
    }
}
