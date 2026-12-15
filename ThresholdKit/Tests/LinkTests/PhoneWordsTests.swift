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
        "Buyer (%@) ordered the one you picked.",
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

    @Test func theCheckFindsAShopWordAndLetsTheShopsOwnRegisterBe() {
        #expect(Self.shopping("Your order is ready to check and send."), "the control: a shop word is found")
        #expect(!Self.shopping("Booked: a massage, tomorrow at 17:30."))
        #expect(!Self.shopping("Ordinary"), "a word that only starts like one isn't one")
        #expect(Self.shops.allSatisfy { Self.shopping($0) }, "each exception holds a shop word, or it wouldn't be one")
    }
}
