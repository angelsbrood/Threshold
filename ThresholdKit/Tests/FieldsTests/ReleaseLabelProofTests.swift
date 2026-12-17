import CryptoKit
import Fields
import Foundation
import Testing

/// What `threshold-release/7` signs (milestone 9, A1), pinned by bytes worked out apart from this
/// code: a short script that follows m9-dialect5.md sections 1 and 5 alone (in the track's
/// notes), not the Swift. A line's label (milestone 8, B4) is now its detail fact's label, the
/// detail an option the site names.
struct ReleaseLabelProofTests {
    static let request = UUID(uuidString: "00112233-4455-6677-8899-AABBCCDDEEFF")!
    static let profile = UUID(uuidString: "5EED0000-0000-4000-8000-000000000002")!
    static let nonce = Data([0xA1, 0xB2, 0xC3])
    static let approvedAt = Date(timeIntervalSince1970: 1_800_000_000.123)

    static func order(_ label: String?) -> Commitment {
        Commitment.order([Commitment.Line(what: "Plain white t-shirt", detail: "M", quantity: 1, unitMinor: 1800, detailLabel: label),
                          Commitment.Line(what: "Canvas tote bag", detail: nil, quantity: 2, unitMinor: 1800)],
                         total: Commitment.Total(minorUnits: 5400, currency: "USD"))
    }

    static func message(_ commitment: Commitment, endpoint: String = "http://shop.threshold.test", fields: [AutofillField] = [.name],
                        fromDefault: [AutofillField] = []) -> Data {
        ReleaseProof.message(request: request, profile: profile, nonce: nonce, endpoint: endpoint, fields: fields, fromDefault: fromDefault,
                             commitment: commitment, approvedAt: approvedAt)
    }

    static func sha(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// An order made by its kind: each line's name, detail, quantity and price each as a group,
    /// then the total.
    @Test func anOrdersMessageIsThePinnedBytes() {
        let message = Self.message(Self.order(nil))
        #expect(message.count == 370)
        #expect(Self.sha(message) == "6d143da4cec1a5c262967c8e6d10795e2144f0e664b13e5822c310c4925a63d3")
        let labelled = Self.message(Self.order("Size"))
        #expect(labelled.count == 368)
        #expect(Self.sha(labelled) == "f93f67e575040bcb5277cc7daa65d10303ed8fc1c3df5530f30046741a8ce5ac")
    }

    /// A commitment of facts alone, with labels no kind has, a site, an action and something the
    /// phone makes: the bytes the phone signs for a site the code has never seen.
    @Test func aCommitmentOfFactsAloneIsThePinnedBytes() {
        let bid = Commitment(site: "Quillmoor Auctions", action: "Place bid", facts: [
            Fact("Lot", .text("Walnut writing desk"), origin: .site),
            Fact("Maximum bid", .money(Money(minorUnits: 6000, currency: "GBP")), origin: .chosen),
            Fact("Bidding ends", .time(Date(timeIntervalSince1970: 1_797_613_200), zone: "Europe/London"), origin: .site),
        ], made: [Commitment.Made("A note for the seller", .note)])
        let message = Self.message(bid, endpoint: "http://quillmoor.threshold.test", fields: [.name, .email], fromDefault: [.email])
        #expect(message.count == 324)
        #expect(Self.sha(message) == "6574aadd1667e4ceff42931d65dbc2d9c253ec0deeafa0aea17f772d707cc187")
    }

    /// A labelled line's detail is an option under the site's label, where an unlabelled one is a
    /// text under "Detail": that fact's bytes differ, and nothing else.
    @Test func aLabelIsItsDetailFactsLabel() {
        let without = Self.message(Self.order(nil)), with = Self.message(Self.order("Size"))
        func detail(_ label: String, type: UInt8) -> Data {
            var bytes = Data([0, 0, 0, UInt8(label.utf8.count)])
            bytes.append(Data(label.utf8))
            bytes.append(contentsOf: [1, 0, 0, 0, 1, 2, type, 0, 0, 0, 1])
            bytes.append(Data("M".utf8))
            return bytes
        }
        let plain = detail("Detail", type: 1), named = detail("Size", type: 13)
        let at = without.range(of: plain)!
        #expect(with == without.prefix(upTo: at.lowerBound) + named + without.suffix(from: at.upperBound))
    }

    /// A release signed over the label verifies only with it.
    @Test func aSignatureOverTheLabelVerifiesOnlyWithIt() throws {
        let key = P256.Signing.PrivateKey()
        let signature = try key.signature(for: Self.message(Self.order("Size"))).derRepresentation
        func verify(_ commitment: Commitment) -> Bool {
            ReleaseProof.verify(signature: signature, releaseKey: key.publicKey.x963Representation, request: Self.request, profile: Self.profile,
                                nonce: Self.nonce, endpoint: "http://shop.threshold.test", fields: [.name], fromDefault: [], commitment: commitment,
                                approvedAt: Self.approvedAt)
        }
        #expect(verify(Self.order("Size")))
        #expect(!verify(Self.order(nil)) && !verify(Self.order("Colour")))
    }
}
