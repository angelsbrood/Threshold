import CleanRoom
import CommitmentSamples
import CryptoKit
import Fields
import Foundation
import Handoff
import Local
import MockKit
@testable import Orchestrator
import Testing

/// A new act added as data alone (milestone 7, B4; since milestone 9, A5 with no kind at all): a
/// donation, which only this file knows, is a kit spec. No orchestration file and no view of the
/// phone names it.
@Suite("A site added as data: a donation, which only the tests know", .serialized)
@MainActor
struct SiteAsDataTests {
    /// The charity's site: a choice of items, its record a gift to the charity.
    static let site = try! JSONDecoder().decode(KitSpec.self, from: Data(#"""
        {"host": "harbour-shelter.threshold.test", "name": "Harbour Shelter", "tagline": "Meals and beds, all year",
         "description": "Meals and beds, all year. Give to the shelter, once or every month.", "party": "Harbour Shelter", "currency": "USD",
         "items": [{"id": "gift", "name": "A gift", "summary": "Twenty a month feeds one guest", "priceMinor": 2000,
                    "option": {"label": "How often", "values": ["Monthly", "Once"]}}],
         "pages": [{"part": "listing", "style": "cards"}, {"part": "detail"}, {"part": "choice", "of": "items"},
                   {"part": "review", "title": "Check out", "button": "Give"}, {"part": "confirmation", "title": "Thank you for your gift"}],
         "commitment": [{"label": "Item", "from": "line.name", "group": "line", "origin": "chosen"}, {"from": "line.option", "group": "line", "origin": "chosen"},
                        {"label": "Quantity", "from": "line.count", "group": "line", "origin": "chosen"},
                        {"label": "Price each", "from": "line.price", "group": "line", "origin": "site"},
                        {"label": "To", "from": "site.party", "as": "party", "origin": "site"}, {"label": "Total", "from": "lines.total", "origin": "site"}],
         "fields": ["name", "email"], "variants": []}
        """#.utf8))
    static let expect = site.expected(KitTarget(lines: [KitLine(item: "gift", option: "Monthly")]), on: .epoch)
    static let today = Date(timeIntervalSince1970: 1_796_947_200)

    struct Missing: Error {}

    /// The donation the site's checkout holds, walked in process.
    static func walked() async throws -> Commitment {
        let folder = FileManager.default.temporaryDirectory.appending(path: "SiteAsDataTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let walked = try await KitSelfCheck.run(site, expect: expect, commit: false, folder: folder, today: today)
        guard let signalled = walked.signalled else { throw Missing() }
        return ThresholdSignal(kit: signalled, site: site).commitment
    }

    @Test("The local layer speaks the general register with the site's own fields")
    func words() throws {
        #expect(Self.site.problems.isEmpty, "\(Self.site.problems)")
        let register = try GroundFamily.kit(Self.site).register
        #expect(register.judge.fills.contains("email and name") && register.agent == Register.general.agent)
        #expect(Spec.brief(register).contains(register.page) && Spec.judge(register).contains(register.judge.fills))
    }

    @Test("Its family builds from its pages, and its checkout holds a donation the phone can show, under the site's own labels")
    func walk() async throws {
        let family = try GroundFamily.kit(Self.site, expect: Self.expect)
        #expect(family.commits && family.asked == [.email, .name])
        #expect(family.path.map(\.method) == ["POST", "GET"] && family.path.first?.what == "the basket")
        let gift = try await Self.walked()
        #expect(gift.site == "Harbour Shelter" && gift.action == "Give" && gift.isShowable && gift.count == 1)
        #expect(gift.description == "Item: A gift, How often: Monthly, Quantity: 1, Price each: $20.00, To: Harbour Shelter, Total: $20.00")
        #expect(gift.mismatch(gift) == nil && gift.mismatch(gift.without("To")) == "the site's record has no To")
    }

    @Test("The phone's key signs a donation as it signs any site's facts; another charity, or the facts in another order, fails the signature")
    func signed() async throws {
        let gift = try await Self.walked()
        let key = P256.Signing.PrivateKey()
        let (request, profile, nonce, approved) = (UUID(), UUID(), Data(repeating: 7, count: 32), Date(timeIntervalSince1970: 1_800_000_000))
        func message(_ commitment: Commitment) -> Data {
            ReleaseProof.message(request: request, profile: profile, nonce: nonce, endpoint: "http://\(Self.site.host)", fields: [.name, .email],
                                 fromDefault: [], commitment: commitment, approvedAt: approved)
        }
        let signature = try key.signature(for: message(gift)).derRepresentation
        func verifies(_ commitment: Commitment) -> Bool {
            ReleaseProof.verify(signature: signature, releaseKey: key.publicKey.x963Representation, request: request, profile: profile, nonce: nonce,
                                endpoint: "http://\(Self.site.host)", fields: [.name, .email], fromDefault: [], commitment: commitment, approvedAt: approved)
        }
        #expect(verifies(gift))
        #expect(!verifies(gift.with("To", .party("Another Shelter"))))
        #expect(!verifies(Commitment(site: gift.site, action: gift.action, facts: gift.facts.reversed(), made: gift.made)))
    }

    @Test("A donation runs end to end in the fake room with the stand-in: its signal, hold, approval and confirmation agree")
    func orchestratorRunsASiteAddedAsData() async throws {
        let family = try GroundFamily.kit(Self.site, expect: Self.expect)
        let (record, report, _) = try await GeneralityTests.run(family, task: "Give twenty a month to Harbour Shelter.",
                                                               ground: Ground.standard.adding(family))
        guard case .completed? = record.endState else {
            Issue.record("the run didn't complete: \(String(describing: record.endState))\n\(report)")
            return
        }
        let unexpected = GeneralityTests.failures(report).filter { failure in !GeneralityTests.environment.contains { failure.hasPrefix($0) } }
        #expect(unexpected.isEmpty, "\(unexpected)")
        #expect(record.footprint?.releases.first?.commitment?.facts.contains(Fact("To", .party("Harbour Shelter"), origin: .site)) == true)
    }
}
