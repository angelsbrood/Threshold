import CommitmentSamples
import CryptoKit
import Fields
import Foundation
import Testing

/// What the phone's release key signs (work item 6; the profile and the split since milestone
/// 5, item 2; the order since 2026-12-08; its unit prices since milestone 6; any commitment
/// since milestone 6 breadth; as typed parts since milestone 7, B4; as the site's facts since
/// milestone 9, A1, `threshold-release/7`): the bytes, and the check.
struct ReleaseProofTests {
    static let request = UUID(uuidString: "00112233-4455-6677-8899-AABBCCDDEEFF")!
    static let profile = UUID(uuidString: "5EED0000-0000-4000-8000-000000000002")!
    static let nonce = Data([0xA1, 0xB2, 0xC3])
    static let approvedAt = Date(timeIntervalSince1970: 1_800_000_000.123)
    static let order = Commitment.order([SampleLine("Tee", "M", quantity: 2, each: 1800)], total: 3600)
    /// 2026-12-10, 09:00 to 09:30 UTC.
    static let slot = DateInterval(start: Date(timeIntervalSince1970: 1_796_893_200), duration: 30 * 60)
    static let booking = Commitment.booking("Haircut", when: slot, at: "Studio Fennick", total: 4000)
    static let message = Commitment.message(to: "Ash", "Running late.")

    @Test func theMessageIsTheAskAndTheTimeAndNoValue() {
        let message = ReleaseProof.message(request: Self.request, profile: Self.profile, nonce: Self.nonce, endpoint: "http://a.test",
                                           fields: [.name, .ccCSC], fromDefault: [.ccCSC], commitment: Self.order, approvedAt: Self.approvedAt)
        var expected = Data("threshold-release/7".utf8) + [0]
        expected += [0x00, 0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77, 0x88, 0x99, 0xAA, 0xBB, 0xCC, 0xDD, 0xEE, 0xFF]
        expected += [0x5E, 0xED, 0x00, 0x00, 0x00, 0x00, 0x40, 0x00, 0x80, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x02]
        expected += [0, 0, 0, 3, 0xA1, 0xB2, 0xC3]
        expected += [0, 0, 0, 13] + Data("http://a.test".utf8)
        // The fields, sorted: "cc-csc" before "name".
        expected += [0, 0, 0, 2]
        expected += [0, 0, 0, 6] + Data("cc-csc".utf8)
        expected += [0, 0, 0, 4] + Data("name".utf8)
        // The fields from the default.
        expected += [0, 0, 0, 1]
        expected += [0, 0, 0, 6] + Data("cc-csc".utf8)
        // The commitment: no site, no action, and five facts. The line's four, in group 1: its
        // name and detail, chosen texts (origin 2, type 1); its quantity, a chosen count (5); its
        // price each, the site's money (origin 1, type 4). Then the total, the site's money, in
        // no group. Nothing made.
        expected += [0, 0]
        expected += [0, 0, 0, 5]
        expected += [0, 0, 0, 4] + Data("Item".utf8) + [1, 0, 0, 0, 1] + [2, 1] + [0, 0, 0, 3] + Data("Tee".utf8)
        expected += [0, 0, 0, 6] + Data("Detail".utf8) + [1, 0, 0, 0, 1] + [2, 1] + [0, 0, 0, 1] + Data("M".utf8)
        expected += [0, 0, 0, 8] + Data("Quantity".utf8) + [1, 0, 0, 0, 1] + [2, 5] + [0, 0, 0, 0, 0, 0, 0, 2]
        expected += [0, 0, 0, 10] + Data("Price each".utf8) + [1, 0, 0, 0, 1] + [1, 4] + [0, 0, 0, 0, 0, 0, 0x07, 0x08] + [0, 0, 0, 3] + Data("USD".utf8)
        expected += [0, 0, 0, 5] + Data("Total".utf8) + [0] + [1, 4] + [0, 0, 0, 0, 0, 0, 0x0E, 0x10] + [0, 0, 0, 3] + Data("USD".utf8)
        expected += [0, 0, 0, 0]
        // 1_800_000_000_123 ms = 0x0000_01A3_185C_507B.
        expected += [0x00, 0x00, 0x01, 0xA3, 0x18, 0x5C, 0x50, 0x7B]
        #expect(message == expected)
        #expect(ReleaseProof.milliseconds(Self.approvedAt) == 1_800_000_000_123)
        // As the script in the track's notes works it out from m9-dialect5.md alone.
        #expect(message.count == 264)
        #expect(SHA256.hash(data: message).map { String(format: "%02x", $0) }.joined() == "c05f2fea87fa610725e91397e689dafc6f3c9d6675cd857c88cf8ecdad3324f3")
    }

    /// That the person picked whose details go (milestone 9) is a 4, then what the ask had
    /// suggested: a 1 and its id, or a 0 for nobody. Left as suggested, the bytes are as they were.
    @Test func thePersonsPickIsSignedOnlyWhereTheyMadeOne() throws {
        func message(_ pick: Authorization.Pick?, noted: [Int] = []) -> Data {
            ReleaseProof.message(request: Self.request, profile: Self.profile, nonce: Self.nonce, endpoint: "http://a.test", fields: [.name],
                                 fromDefault: [], commitment: Self.order, noted: noted, pick: pick, approvedAt: Self.approvedAt)
        }
        /// `message` with `mark` before the time it ends in.
        func marked(_ message: Data, _ mark: [UInt8]) -> Data {
            var bytes = Data(message.dropLast(8))
            bytes.append(contentsOf: mark)
            bytes.append(message.suffix(8))
            return bytes
        }
        let home = SyntheticProfile.id
        let id: [UInt8] = withUnsafeBytes(of: home.uuid) { Array($0) }
        let nobody = Authorization.Pick(suggested: nil)
        #expect(message(nobody) == marked(message(nil), [4, 0]))
        #expect(message(Authorization.Pick(suggested: home)) == marked(message(nil), [4, 1] + id))
        #expect(message(nobody, noted: [1]) == marked(message(nil, noted: [1]), [4, 0]), "after what a note decided")

        let key = P256.Signing.PrivateKey()
        func verifies(_ signed: Authorization.Pick?, as pick: Authorization.Pick?) throws -> Bool {
            ReleaseProof.verify(signature: try key.signature(for: message(signed)).derRepresentation, releaseKey: key.publicKey.x963Representation,
                                request: Self.request, profile: Self.profile, nonce: Self.nonce, endpoint: "http://a.test", fields: [.name], fromDefault: [],
                                commitment: Self.order, pick: pick, approvedAt: Self.approvedAt)
        }
        let picks = [nil, Authorization.Pick(suggested: nil), Authorization.Pick(suggested: home), Authorization.Pick(suggested: Self.profile)]
        for (i, signed) in picks.enumerated() {
            for (j, read) in picks.enumerated() { #expect(try verifies(signed, as: read) == (i == j), "\(i) read as \(j)") }
        }
    }

    @Test func theFieldsOrderDoesntMatter() {
        let one = ReleaseProof.message(request: Self.request, profile: Self.profile, nonce: Self.nonce, endpoint: "e", fields: [.name, .email],
                                       fromDefault: [.email, .tel], commitment: Self.order, approvedAt: Self.approvedAt)
        let two = ReleaseProof.message(request: Self.request, profile: Self.profile, nonce: Self.nonce, endpoint: "e", fields: [.email, .name],
                                       fromDefault: [.tel, .email], commitment: Self.order, approvedAt: Self.approvedAt)
        #expect(one == two)
    }

    /// The two lists keep apart: a field moved from the fields to the default's changes it.
    @Test func theListsKeepApart() {
        let one = ReleaseProof.message(request: Self.request, profile: Self.profile, nonce: Self.nonce, endpoint: "e", fields: [.name, .email],
                                       fromDefault: [], commitment: Self.order, approvedAt: Self.approvedAt)
        let two = ReleaseProof.message(request: Self.request, profile: Self.profile, nonce: Self.nonce, endpoint: "e", fields: [.name],
                                       fromDefault: [.email], commitment: Self.order, approvedAt: Self.approvedAt)
        #expect(one != two)
    }

    /// Lengths keep the parts apart: moving a byte from the endpoint to the nonce changes it.
    @Test func lengthsKeepThePartsApart() {
        let one = ReleaseProof.message(request: Self.request, profile: Self.profile, nonce: Data("ab".utf8), endpoint: "c", fields: [],
                                       fromDefault: [], commitment: Self.order, approvedAt: Self.approvedAt)
        let two = ReleaseProof.message(request: Self.request, profile: Self.profile, nonce: Data("a".utf8), endpoint: "bc", fields: [],
                                       fromDefault: [], commitment: Self.order, approvedAt: Self.approvedAt)
        #expect(one != two)
    }

    @Test func aTimeCutToMillisecondsSignsTheSame() {
        let raw = Date(timeIntervalSince1970: 1_800_000_000.123_456)
        let cut = ReleaseProof.truncated(raw)
        #expect(ReleaseProof.milliseconds(cut) == 1_800_000_000_123)
        // A JSON round trip of the cut time keeps its milliseconds.
        let decoded = try? JSONDecoder().decode(Date.self, from: JSONEncoder().encode(cut))
        #expect(decoded.map(ReleaseProof.milliseconds) == 1_800_000_000_123)
    }

    /// The sheet shows each value whole, except the card number's last four digits only.
    @Test func theSheetMasksTheCardNumber() {
        #expect(ProfileValue.text("4111 1111 1111 1234").shown(as: .ccNumber) == "•••• 1234")
        #expect(ProfileValue.text("4111111111111234").shown(as: .ccNumber) == "•••• 1234")
        #expect(ProfileValue.text("Ottoline").shown(as: .name) == "Ottoline")
        #expect(ProfileValue.month(year: 2031, month: 4).shown(as: .ccExp) == "04/2031")
        #expect(ProfileValue.country(code: "US", name: "United States").shown(as: .country) == "United States (US)")
        #expect(ProfileValue.country(code: "US", name: "United States").shown(as: .countryName) == "United States")
        #expect(ProfileValue.integer(7).shown(as: .ccCSC) == "7")
        let card = SyntheticProfile.values[.ccNumber].map { $0.shown(as: .ccNumber) } ?? ""
        #expect(card.hasPrefix("•••• ") && card.count == 9)
    }

    @Test func verifyTakesOnlyTheKeysSignatureOverThisAsk() throws {
        let key = P256.Signing.PrivateKey()
        let pub = key.publicKey.x963Representation
        let message = ReleaseProof.message(request: Self.request, profile: Self.profile, nonce: Self.nonce, endpoint: "e", fields: [.name, .email],
                                           fromDefault: [.email], commitment: Self.order, approvedAt: Self.approvedAt)
        let signature = try key.signature(for: message).derRepresentation
        func verify(_ signature: Data, key: Data = pub, profile: UUID = Self.profile, nonce: Data = Self.nonce, endpoint: String = "e",
                    fields: [AutofillField] = [.name, .email], fromDefault: [AutofillField] = [.email], commitment: Commitment = Self.order,
                    at time: Date = Self.approvedAt) -> Bool {
            ReleaseProof.verify(signature: signature, releaseKey: key, request: Self.request, profile: profile, nonce: nonce, endpoint: endpoint,
                                fields: fields, fromDefault: fromDefault, commitment: commitment, approvedAt: time)
        }
        #expect(verify(signature))
        #expect(!verify(signature, profile: SyntheticProfile.id), "another profile")
        #expect(!verify(signature, fromDefault: []), "another split")
        #expect(!verify(signature, commitment: Self.order.with("Quantity", .count(3))), "another order")
        #expect(!verify(signature, commitment: Self.booking), "another commitment")
        #expect(!verify(signature, key: P256.Signing.PrivateKey().publicKey.x963Representation))
        #expect(!verify(signature, nonce: Data([0xA1, 0xB2, 0xC4])))
        #expect(!verify(signature, endpoint: "f"))
        #expect(!verify(signature, fields: [.name, .email, .tel]))
        #expect(!verify(signature, at: Self.approvedAt.addingTimeInterval(0.001)))
        #expect(!verify(Data()))
        #expect(!verify(signature, key: Data([4, 1, 2])))
    }

    /// Each part of the order is signed: a line's name, size, quantity and unit price, the
    /// lines' order, and the total's presence, amount and currency. A test per part, each
    /// changing that part alone.
    @Test func everyPartOfTheOrderIsSigned() {
        let two = [SampleLine("Tee", "M", each: 1800), SampleLine("Cap", each: 1200)]
        let base = Self.signed(.order(two, total: 3000))
        func with(_ change: (inout [SampleLine]) -> Void) -> Commitment {
            var lines = two
            change(&lines)
            return .order(lines, total: 3000)
        }
        let changed: [(String, Commitment)] = [
            ("a name", with { $0[0].name = "Top" }), ("a size", with { $0[0].detail = "L" }), ("no size", with { $0[0].detail = nil }),
            ("an empty size, apart from none", with { $0[1].detail = "" }), ("a quantity", with { $0[0].quantity = 2 }),
            ("no quantity", with { $0[0].quantity = nil }), ("a unit price", with { $0[0].each = 1801 }), ("no unit price", with { $0[0].each = nil }),
            ("a unit price of nothing", with { $0[0].each = 0 }), ("the lines' order", with { $0.reverse() }), ("a line fewer", with { $0.removeLast() }),
            ("no total", .order(two)), ("the total's amount", .order(two, total: 3001)), ("the currency", .order(two, total: 3000, currency: "EUR")),
        ]
        for (what, order) in changed {
            #expect(Self.signed(order) != base, "\(what) changes the bytes")
        }
        // Lengths keep a line's parts apart: a byte moved from the name to the size changes it.
        #expect(Self.signed(.order([SampleLine("Tee", "M")])) != Self.signed(.order([SampleLine("Te", "eM")])))
    }

    /// A booking's and a message's facts are signed too (milestone 6 breadth): its time, place,
    /// recipient and text, each changed or dropped alone.
    @Test func everyPartOfABookingAndAMessageIsSigned() {
        let start = Self.slot.start, end = Self.slot.end
        let changed: [(String, Commitment, Commitment)] = [
            ("a start", Self.booking, Self.booking.with("When", .window(from: start.addingTimeInterval(60), to: end, zone: "UTC"))),
            ("an end", Self.booking, Self.booking.with("When", .window(from: start, to: end.addingTimeInterval(60), zone: "UTC"))),
            ("no time", Self.booking, Self.booking.without("When")), ("a place", Self.booking, Self.booking.with("Where", .party("Studio Quill"))),
            ("no place", Self.booking, Self.booking.without("Where")), ("a service", Self.booking, Self.booking.with("Service", .text("Colour"))),
            ("a recipient", Self.message, Self.message.with("To", .party("Bryn"))), ("no recipient", Self.message, Self.message.without("To")),
            ("a text", Self.message, Self.message.with("Text", .text("Running later."))), ("no text", Self.message, Self.message.without("Text")),
            ("an empty text, apart from none", Self.message, Self.message.with("Text", .text(""))),
        ]
        for (what, base, commitment) in changed {
            #expect(commitment != base && Self.signed(commitment) != Self.signed(base), "\(what) changes the bytes")
        }
        // Lengths keep the parts apart: a byte moved from the recipient to the text changes it.
        #expect(Self.signed(.message(to: "Ash", "Hi")) != Self.signed(.message(to: "As", "hHi")))
    }

    /// The commitment's bytes, from its site to what it makes: the signed bytes without their
    /// head (up to the fields from the default) and the approval time.
    static func tail(_ commitment: Commitment) -> Data {
        let head = signed(Commitment(facts: [])).count - (1 + 1 + 4 + 4 + 8)
        let whole = signed(commitment)
        return whole[head..<(whole.count - 8)]
    }

    /// A commitment's facts as `/7` signs them: each one's canonical bytes (pinned per type in
    /// `FactTests`), in order, after their count.
    static func facts(_ facts: [Fact]) -> Data {
        facts.reduce(into: Data([0, 0, 0, UInt8(facts.count)])) { $0 += $1.canonicalBytes }
    }

    /// A booking and a message are signed as their facts, in order, with no site, no action and
    /// nothing made.
    @Test func aBookingsAndAMessagesFacts() {
        for commitment in [Self.booking, Self.message] {
            #expect(Self.tail(commitment) == Data([0, 0]) + Self.facts(commitment.facts) + [0, 0, 0, 0])
        }
    }

    /// One fact of each of the 13 types, alone in a commitment: signed as its canonical bytes,
    /// between a count of one and a count of nothing made. A site and an action, each a 1 and
    /// its words; what's made, each label and id.
    @Test func eachFactTypeIsSignedAsItsCanonicalForm() {
        let at = Date(timeIntervalSince1970: 1_797_613_200)
        let values: [Fact.Value] = [
            .text("Walnut desk"), .number(Decimal(string: "4.5")!), .quantity(Decimal(2), unit: "kg"), .money(Money(minorUnits: 6000, currency: "GBP")),
            .count(3), .time(at, zone: "Europe/London"), .date(CalendarDay(year: 2026, month: 12, day: 18)!),
            .window(from: at, to: at.addingTimeInterval(1800), zone: "UTC"), .duration(seconds: 90), .party("Ash"), .reference("QA-1042"),
            .yesNo(true), .option("Adult"),
        ]
        #expect(Set(values.map(\.type)) == Set(Fact.ValueType.allCases))
        for value in values {
            let fact = Fact("Label", value, origin: .site, group: 2)
            #expect(Self.tail(Commitment(facts: [fact])) == Data([0, 0]) + Self.facts([fact]) + [0, 0, 0, 0], "\(value.type)")
        }
        func words(_ text: String) -> Data { Data([0, 0, 0, UInt8(text.utf8.count)]) + Data(text.utf8) }
        let named = Commitment(site: "Quillmoor Auctions", action: "Place bid", facts: [], made: [Commitment.Made("A note", .note)])
        var expected = Data([1])
        expected += words("Quillmoor Auctions")
        expected += [1]
        expected += words("Place bid")
        expected += [0, 0, 0, 0, 0, 0, 0, 1]
        expected += words("A note")
        expected += words("note")
        #expect(Self.tail(named) == expected)
    }

    /// Every part of a commitment of facts is signed: each fact's label, group, origin, type and
    /// value, changed alone; the facts' order and count; the site and the action, there or not,
    /// empty apart from none; what's made, its label, id, order and count. A test per mutation,
    /// each changing that alone.
    @Test func everyPartOfACommitmentOfFactsIsSigned() {
        let at = Date(timeIntervalSince1970: 1_797_613_200)
        let facts = [
            Fact("Lot", .text("Walnut writing desk"), origin: .site, group: 1),
            Fact("Maximum bid", .money(Money(minorUnits: 6000, currency: "GBP")), origin: .entered),
            Fact("Bidding ends", .time(at, zone: "Europe/London"), origin: .site),
            Fact("Bidder", .reference("QA-1042"), origin: .site),
        ]
        let made = [Commitment.Made("A note for the seller", .note), Commitment.Made("Attach a file", .summary)]
        let base = Commitment(site: "Quillmoor Auctions", action: "Place bid", facts: facts, made: made)
        var changed: [(String, Commitment)] = []
        func with(_ change: (inout Commitment) -> Void) -> Commitment {
            var copy = base
            change(&copy)
            return copy
        }
        changed.append(("a label", with { $0.facts[0].label = "Item" }))
        changed.append(("a group", with { $0.facts[0].group = 2 }))
        changed.append(("no group", with { $0.facts[0].group = nil }))
        changed.append(("a group where there was none", with { $0.facts[1].group = 1 }))
        changed.append(("an origin", with { $0.facts[1].origin = .chosen }))
        changed.append(("a text's words", with { $0.facts[0].value = .text("Walnut writing desks") }))
        changed.append(("the same words as another type", with { $0.facts[0].value = .option("Walnut writing desk") }))
        changed.append(("money's amount", with { $0.facts[1].value = .money(Money(minorUnits: 6001, currency: "GBP")) }))
        changed.append(("money's currency", with { $0.facts[1].value = .money(Money(minorUnits: 6000, currency: "EUR")) }))
        changed.append(("a time", with { $0.facts[2].value = .time(at.addingTimeInterval(1), zone: "Europe/London") }))
        changed.append(("a time's zone", with { $0.facts[2].value = .time(at, zone: "UTC") }))
        changed.append(("a reference", with { $0.facts[3].value = .reference("QA-1043") }))
        changed.append(("the facts' order", with { $0.facts.swapAt(0, 1) }))
        changed.append(("a fact fewer", with { $0.facts.removeLast() }))
        changed.append(("the site", with { $0.site = "Quillmoor" }))
        changed.append(("no site", with { $0.site = nil }))
        changed.append(("an empty site, apart from none", with { $0.site = "" }))
        changed.append(("the action", with { $0.action = "Bid" }))
        changed.append(("no action", with { $0.action = nil }))
        changed.append(("a made thing's label", with { $0.made[0].label = "A note" }))
        changed.append(("a made thing's id", with { $0.made[1].made = .note }))
        changed.append(("what's made in another order", with { $0.made.reverse() }))
        changed.append(("a made thing fewer", with { $0.made.removeLast() }))
        for (what, commitment) in changed {
            #expect(Self.signed(commitment) != Self.signed(base), "\(what) changes the bytes")
        }
        // Lengths keep the parts apart: a byte moved from the site to the action, from a label to
        // its words, or from a made thing's label to its fact, changes them.
        #expect(Self.signed(with { $0.site = "Quillmoor AuctionsP"; $0.action = "lace bid" }) != Self.signed(base))
        #expect(Self.signed(Commitment(facts: [Fact("Lo", .text("tWalnut"), origin: .site)]))
            != Self.signed(Commitment(facts: [Fact("Lot", .text("Walnut"), origin: .site)])))
        #expect(Self.signed(Commitment(site: "ab", facts: [])) != Self.signed(Commitment(site: "a", action: "b", facts: [])))
    }

    /// `ReleaseProof.message` over `commitment`, the rest fixed.
    static func signed(_ commitment: Commitment) -> Data {
        ReleaseProof.message(request: request, profile: profile, nonce: nonce, endpoint: "e", fields: [.name], fromDefault: [],
                             commitment: commitment, approvedAt: approvedAt)
    }

    /// What the person decided that the page has no place for (the person's review, 2026-12-18):
    /// with none, the bytes are the ones a release always signed; with any, a 1, their count and
    /// each one's label, relation and values come before the time, and every part of them is
    /// signed. A phone that signed without them doesn't verify against an ask that has them.
    @Test func whatThePageHasNoPlaceForIsSignedOnlyWhenThereIsAny() throws {
        let issue = DecidedFact("Issue", .equal, [.text("Cracked glass")], source: .ask)
        let after = DecidedFact("Time", .atLeast, values: [.clock(try #require(ClockTime(hour: 16, minute: 0)))], source: .ask)
        func signed(_ notHeld: [DecidedFact]) -> Data {
            ReleaseProof.message(request: Self.request, profile: Self.profile, nonce: Self.nonce, endpoint: "e", fields: [.name], fromDefault: [],
                                 commitment: Self.order, notHeld: notHeld, approvedAt: Self.approvedAt)
        }
        let none = signed([])
        #expect(none == Self.signed(Self.order), "with none, the bytes don't change")
        let time = none.suffix(8)
        var expected = none.dropLast(8)
        expected += [1, 0, 0, 0, 2]
        expected += [0, 0, 0, 5] + Data("Issue".utf8) + [0, 0, 0, 5] + Data("equal".utf8) + [0, 0, 0, 1]
        expected += [1, 1] + [0, 0, 0, 13] + Data("Cracked glass".utf8)
        expected += [0, 0, 0, 4] + Data("Time".utf8) + [0, 0, 0, 7] + Data("atLeast".utf8) + [0, 0, 0, 1]
        expected += [2, 0, 0, 0x03, 0xC0]
        expected += time
        #expect(signed([issue, after]) == expected)
        var changed: [(String, [DecidedFact])] = [("one fewer", [issue]), ("the order", [after, issue])]
        var other = issue
        other.label = "Issues"
        changed.append(("a label", [other, after]))
        other = issue
        other.relation = .oneOf
        changed.append(("a relation", [other, after]))
        other = issue
        other.values = [.held(.text("Cracked glas"))]
        changed.append(("a value", [other, after]))
        other = issue
        other.values = [.held(.option("Cracked glass"))]
        changed.append(("a value's type", [other, after]))
        for (what, notHeld) in changed {
            #expect(signed(notHeld) != signed([issue, after]), "\(what) changes the bytes")
        }
        // A phone that doesn't show them signs without them: the Mac's check, with them, refuses it.
        let key = P256.Signing.PrivateKey()
        func verifies(_ signedOver: Data, _ notHeld: [DecidedFact]) throws -> Bool {
            ReleaseProof.verify(signature: try key.signature(for: signedOver).derRepresentation, releaseKey: key.publicKey.x963Representation,
                                request: Self.request, profile: Self.profile, nonce: Self.nonce, endpoint: "e", fields: [.name], fromDefault: [],
                                commitment: Self.order, notHeld: notHeld, approvedAt: Self.approvedAt)
        }
        #expect(try !verifies(none, [issue]))
        #expect(try verifies(signed([issue]), [issue]), "the control: signed with them, it verifies")
        #expect(try verifies(none, []), "the control: none, signed without")
    }

    /// What else the sheet shows (milestone 9, stepping in): with nothing, the bytes are the ones a release always signed; with
    /// anything, a 5 and the lines' digest come before the time, last of all. A phone that showed other lines, or none, doesn't verify.
    @Test func whatElseTheSheetShowsIsSignedOnlyWhenThereIsAny() throws {
        let lines = SheetLines(entered: [.init("How many people", "4", .said)])
        func signed(_ beside: Data?, noted: [Int] = []) -> Data {
            ReleaseProof.message(request: Self.request, profile: Self.profile, nonce: Self.nonce, endpoint: "e", fields: [.name], fromDefault: [],
                                 commitment: Self.order, noted: noted, beside: beside, approvedAt: Self.approvedAt)
        }
        let none = signed(nil)
        #expect(none == Self.signed(Self.order), "with nothing, the bytes don't change")
        #expect(signed(lines.digest) == none.dropLast(8) + [5, 0, 0, 0, 32] + lines.digest + none.suffix(8))
        #expect(signed(lines.digest, noted: [0]) != signed(lines.digest))
        let key = P256.Signing.PrivateKey()
        func verifies(_ signedOver: Data?, _ beside: Data?) throws -> Bool {
            ReleaseProof.verify(signature: try key.signature(for: signed(signedOver)).derRepresentation, releaseKey: key.publicKey.x963Representation,
                                request: Self.request, profile: Self.profile, nonce: Self.nonce, endpoint: "e", fields: [.name], fromDefault: [],
                                commitment: Self.order, beside: beside, approvedAt: Self.approvedAt)
        }
        var other = lines
        other.isAgain = true
        #expect(try !verifies(nil, lines.digest), "an iPhone from before, which showed none of it")
        #expect(try !verifies(other.digest, lines.digest))
        #expect(try !verifies(lines.digest, nil))
        #expect(try verifies(lines.digest, lines.digest) && verifies(nil, nil), "the controls")
    }

    /// The chosen facts nobody decided, which the sheet marks (milestone 9, C3): with none, the
    /// bytes are the ones a release always signed; with any, a 2, their count and each one's place
    /// come before the time, after what the page has no place for. Neither list reads as the other,
    /// and a phone that signed without the marks doesn't verify against an ask that has them.
    @Test func whatNobodyDecidedIsSignedOnlyWhenThereIsAny() throws {
        let issue = DecidedFact("Issue", .equal, [.text("Cracked glass")], source: .ask)
        func signed(_ undecided: [Int], _ notHeld: [DecidedFact] = []) -> Data {
            ReleaseProof.message(request: Self.request, profile: Self.profile, nonce: Self.nonce, endpoint: "e", fields: [.name], fromDefault: [],
                                 commitment: Self.order, notHeld: notHeld, undecided: undecided, approvedAt: Self.approvedAt)
        }
        let none = signed([]), time = none.suffix(8)
        #expect(none == Self.signed(Self.order), "with none, the bytes don't change")
        #expect(time.first == 0, "the time's first byte is neither list's mark")
        #expect(signed([1, 4]) == none.dropLast(8) + [2, 0, 0, 0, 2, 0, 0, 0, 1, 0, 0, 0, 4] + time)
        #expect(signed([1], [issue]) == signed([], [issue]).dropLast(8) + [2, 0, 0, 0, 1, 0, 0, 0, 1] + time, "after what the page has no place for")
        #expect(Set([none, signed([0]), signed([1]), signed([0, 1]), signed([1, 0]), signed([], [issue]), signed([1], [issue])]).count == 7)
        let key = P256.Signing.PrivateKey()
        func verifies(_ signedOver: Data, _ undecided: [Int]) throws -> Bool {
            ReleaseProof.verify(signature: try key.signature(for: signedOver).derRepresentation, releaseKey: key.publicKey.x963Representation,
                                request: Self.request, profile: Self.profile, nonce: Self.nonce, endpoint: "e", fields: [.name], fromDefault: [],
                                commitment: Self.order, undecided: undecided, approvedAt: Self.approvedAt)
        }
        #expect(try !verifies(none, [1]))
        #expect(try !verifies(signed([0]), [1]), "another fact's mark")
        #expect(try verifies(signed([1]), [1]), "the control: signed with them, it verifies")
    }

    /// Who a note of the person's names (B2), signed in the same way: a 3, their count and each
    /// one's place, after what nobody decided. The two are never read as each other.
    @Test func whoANoteNamesIsSignedOnlyWhenThereIsAny() throws {
        func signed(_ undecided: [Int], _ noted: [Int]) -> Data {
            ReleaseProof.message(request: Self.request, profile: Self.profile, nonce: Self.nonce, endpoint: "e", fields: [.name], fromDefault: [],
                                 commitment: Self.order, undecided: undecided, noted: noted, approvedAt: Self.approvedAt)
        }
        let none = signed([], []), time = none.suffix(8)
        #expect(none == Self.signed(Self.order), "with none, the bytes don't change")
        #expect(signed([], [4]) == none.dropLast(8) + [3, 0, 0, 0, 1, 0, 0, 0, 4] + time)
        #expect(signed([1], [4]) == signed([1], []).dropLast(8) + [3, 0, 0, 0, 1, 0, 0, 0, 4] + time, "after what nobody decided")
        #expect(Set([none, signed([1], []), signed([], [1]), signed([1], [2]), signed([2], [1]), signed([1, 2], []), signed([], [1, 2])]).count == 7)
        let key = P256.Signing.PrivateKey()
        func verifies(_ signedOver: Data, _ noted: [Int]) throws -> Bool {
            ReleaseProof.verify(signature: try key.signature(for: signedOver).derRepresentation, releaseKey: key.publicKey.x963Representation,
                                request: Self.request, profile: Self.profile, nonce: Self.nonce, endpoint: "e", fields: [.name], fromDefault: [],
                                commitment: Self.order, noted: noted, approvedAt: Self.approvedAt)
        }
        #expect(try !verifies(none, [1]) && !verifies(signed([1], []), [1]), "a phone that showed no mark, or the other one")
        #expect(try verifies(signed([], [1]), [1]), "the control: signed with it, it verifies")
    }

    /// An old phone signs `/6`, which signed the commitment's kind and typed parts, with the
    /// content's kinds after the time: the Mac's check, at `/7`, refuses it, though its order is
    /// the same.
    @Test func aSignatureOverTheOldMessageDoesntVerify() throws {
        let key = P256.Signing.PrivateKey()
        // `/6`'s bytes for the same ask: its own context, the same head, then the order as it
        // was: its kind, its parts' count, a line (role, no label, type 7, name, size, quantity,
        // unit price) and a total (role, no label, type 3, amount, currency); then the time.
        let current = Self.signed(Self.order)
        let head = Data("threshold-release/7".utf8).count
        let commitmentAt = current.count - 8 - Self.tail(Self.order).count
        #expect(current[commitmentAt..<(commitmentAt + 6)] == Data([0, 0, 0, 0, 0, 5]), "the cut is the commitment's start: no site, no action, five facts")
        var old = Data("threshold-release/6".utf8) + current[head..<commitmentAt]
        old += [0, 0, 0, 5] + Data("order".utf8) + [0, 0, 0, 2]
        old += [0, 0, 0, 4] + Data("line".utf8) + [0, 7]
        old += [0, 0, 0, 3] + Data("Tee".utf8) + [1, 0, 0, 0, 1] + Data("M".utf8) + [1, 0, 0, 0, 0, 0, 0, 0, 2] + [1, 0, 0, 0, 0, 0, 0, 0x07, 0x08]
        old += [0, 0, 0, 5] + Data("total".utf8) + [0, 3] + [0, 0, 0, 0, 0, 0, 0x0E, 0x10] + [0, 0, 0, 3] + Data("USD".utf8)
        old += current[(current.count - 8)...]
        let signature = try key.signature(for: old).derRepresentation
        #expect(!ReleaseProof.verify(signature: signature, releaseKey: key.publicKey.x963Representation, request: Self.request, profile: Self.profile,
                                     nonce: Self.nonce, endpoint: "e", fields: [.name], fromDefault: [], commitment: Self.order, approvedAt: Self.approvedAt))
        #expect(ReleaseProof.verify(signature: try key.signature(for: current).derRepresentation, releaseKey: key.publicKey.x963Representation,
                                    request: Self.request, profile: Self.profile, nonce: Self.nonce, endpoint: "e", fields: [.name], fromDefault: [],
                                    commitment: Self.order, approvedAt: Self.approvedAt), "the control: the same key over /7 verifies")
    }
}
