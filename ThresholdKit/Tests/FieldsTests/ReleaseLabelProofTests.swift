import CryptoKit
import Fields
import Foundation
import Testing

/// Milestone 8, B4: the release signs a line's label, which the sheet shows, only when the line
/// has one, so every release whose lines name none signs the same bytes as before.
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

    static func message(_ commitment: Commitment) -> Data {
        ReleaseProof.message(request: request, profile: profile, nonce: nonce, endpoint: "http://shop.threshold.test", fields: [.name], fromDefault: [],
                             commitment: commitment, approvedAt: approvedAt)
    }

    /// An unlabelled order's message, pinned: its SHA-256 as the proof's documented bytes give it,
    /// worked out apart from this code, before the label.
    @Test func anUnlabelledOrderSignsThePinnedBytes() {
        let message = Self.message(Self.order(nil))
        #expect(message.count == 257)
        #expect(SHA256.hash(data: message).map { String(format: "%02x", $0) }.joined() == "775da02989b54a8d54961ceb187361748589eb5c223d64db60ea0e61b4bcc212")
    }

    /// A labelled line adds a 1 and the label, length-prefixed, after its unit price, and nothing else.
    @Test func aLabelFollowsItsLinesUnitPrice() {
        let without = Self.message(Self.order(nil)), with = Self.message(Self.order("Size"))
        let added = Data([1, 0, 0, 0, 4]) + Data("Size".utf8)
        // The first line ends where the second line's role starts.
        let second = Data([0, 0, 0, 4]) + Data("line".utf8)
        let firstLine = without.range(of: Data("Plain white t-shirt".utf8))!
        let end = without.range(of: second, in: firstLine.upperBound..<without.endIndex)!.lowerBound
        #expect(with == without.prefix(upTo: end) + added + without.suffix(from: end))
    }

    /// A release signed over the label verifies only with it: an older phone's approval, made
    /// without the label, fails closed.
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
