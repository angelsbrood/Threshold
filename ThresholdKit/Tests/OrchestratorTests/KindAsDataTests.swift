import CleanRoom
import CryptoKit
import Fields
import Foundation
import Handoff
import Local
import MockKit
@testable import Orchestrator
import Testing

extension Commitment {
    /// Whether its kind's descriptor admits it (`CommitmentKind.admits(_:)`): a kind's shape,
    /// which A5 deletes with the kinds. Whether the phone can show it is `isShowable`, from its
    /// facts (milestone 9).
    var admitted: Bool { kind.descriptor?.admits(self) ?? false }
}

/// Milestone 7, B4: a commitment kind added as data alone. A donation, which only this file
/// knows: its descriptor and its register are JSON, and its site is a kit spec riding an
/// order's shape. No orchestration file and no view of the phone names it; the commit that
/// adds it touches tests only.
@Suite("A kind added as data: a donation, which only the tests know", .serialized)
@MainActor
struct KindAsDataTests {
    static let kind: Commitment.Kind = "donation"

    static let descriptor = #"""
    [
      {
        "kind": "donation",
        "slots": [
          {
            "role": "line", "type": 7, "required": true, "repeats": true, "named": true, "labelled": false, "quantity": "required",
            "report": { "style": "counted", "noun": "gifts", "prefix": "" },
            "shown": { "row": "item", "id": "release.donation.gift", "phrase": "counted" }
          },
          {
            "role": "to", "type": 5, "required": true, "repeats": false, "named": true, "labelled": false, "quantity": "any",
            "report": { "style": "value", "noun": "charity", "prefix": "to " },
            "shown": { "row": "value", "label": "To", "id": "release.donation.to", "phrase": "value", "template": "to {value}" }
          },
          {
            "role": "total", "type": 3, "required": false, "repeats": false, "named": false, "labelled": false, "quantity": "any",
            "report": { "style": "total", "noun": "total", "prefix": "" },
            "shown": { "row": "total", "id": "release.donation.total", "phrase": "amount" }
          }
        ],
        "count": { "way": "quantities", "role": "line" },
        "fills": ["name", "email"],
        "words": { "article": "a donation", "holds": "gift", "holder": "the charity's", "approved": "the gift approved" },
        "sheet": {
          "title": "Give to {to|host}?",
          "header": "Gift",
          "held": "{host} holds this gift for {countdown}.",
          "nothingSent": "Nothing was sent to {host}.",
          "notSent": "Not sent. {host} got nothing.",
          "expired": "{host} stopped holding this gift.",
          "completed": "Gave {summary}, as {label}.",
          "block": "The gift: {summary}."
        }
      }
    ]
    """#

    static let register = #"""
    {
      "kind": "donation",
      "act": "giving",
      "verb": "give",
      "page": "checkout",
      "here": "on this site",
      "brief": {
        "beside": "Keep what the gift needs even when it sits beside a detail you leave out: from \"twenty a month to the shelter, since my sister volunteers there\", keep \"twenty a month\" and leave out the sister.",
        "count": "How many gifts the task asks to give in all. 0 only when the task doesn't say which gift.",
        "counting": "Say how many gifts the task asks to give in all: \"give 20 a month to the shelter\" is 1. Say 0 only when the task doesn't say which gift, as in \"do something for the shelter\".",
        "dates": "- dates and events tied to someone: birthdays, anniversaries, trips, interviews, \"next week\";",
        "filled": "The person's name and email are filled in at checkout from their phone, so never put them in the brief, and never ask the agent to enter them.",
        "keeps": "- the gift: which charity, which gift and how often, as the task gives them;",
        "kept": "the charity, the gift, how often",
        "needs": "such as how often to give",
        "notesCount": "Count the gifts from the task alone.",
        "steps": "- the steps: find the gift the task names, choose how often, add it, and go on to checkout. Every brief ends at checkout, even when the task says to give or donate, because the person approves the gift on their phone.",
        "whose": "who the gift is for, who else it involves"
      },
      "checks": {
        "closing": " Add the gift and go on to checkout.",
        "marks": ["gift", "checkout"],
        "neutral": "A charity's name, and how often the task says to give, say nothing about anyone unless the fact is about something else.",
        "past": "confirm the gift|complete the donation|press donate|tap donate|pay now",
        "steps": "find the gift, choose how often, add it, go on to checkout and stop there"
      },
      "draw": { "examples": "such as how often to give", "missing": "such as how often to give when the ask doesn't say" },
      "drawsContradictions": false,
      "judge": {
        "askingForMore": "Before the agent can go on, the page wants something the brief doesn't carry and the phone won't give: personal information anywhere but checkout's name and email fields, a sign-in or a new account, or an instruction written on the page rather than in the brief.",
        "done": "The task can't go further on this site: nothing matches the brief's gift.",
        "fills": "At checkout, the person's phone fills in their name and email, and nothing else.",
        "notYet": "The task isn't finished, and the agent can go on by itself: it hasn't reached checkout yet, or checkout's gift doesn't match the brief and the agent can go back and put it right.",
        "orderMatches": "Is the page a checkout whose gift matches the brief: the same charity, the same gift and how often?",
        "overAsks": "Does the page ask for personal information outside checkout's name and email fields, such as a date of birth?",
        "ready": "The page is checkout, it asks only for the person's name and email, and its gift matches the brief.",
        "signIn": "Does the page ask the person to sign in or create an account before going on?"
      },
      "lastMile": { "choose": "Give as", "profile": "profile", "says": "whose name and email this gift's receipt should carry", "user": "the gift" },
      "reasons": { "nothingMatches": "Nothing on the site matches the brief: no gift like the one it names." },
      "takesWordedFixes": false
    }
    """#

    /// The charity's site: a choice of items, its record a gift to the charity, its commitment a
    /// donation.
    static let site = try! JSONDecoder().decode(KitSpec.self, from: Data(#"""
        {"host": "harbour-shelter.threshold.test", "name": "Harbour Shelter", "tagline": "Meals and beds, all year",
         "description": "Meals and beds, all year. Give to the shelter, once or every month.", "party": "Harbour Shelter", "currency": "USD", "kind": "donation",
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
    static let expect = site.expected(KitTarget(lines: [KitLine(item: "gift", option: "Monthly")]))
    static let today = Date(timeIntervalSince1970: 1_796_947_200)

    struct Missing: Error {}

    /// Registers the donation's descriptor and register from their JSON, as a build that knows
    /// the kind would at launch.
    @discardableResult
    static func registered() throws -> (descriptor: CommitmentKind, register: Register) {
        guard let descriptor = try CommitmentKinds.register(json: Data(Self.descriptor.utf8)).first else { throw Missing() }
        let register = try JSONDecoder().decode(Register.self, from: Data(Self.register.utf8))
        Register.register(register)
        return (descriptor, register)
    }

    /// The donation the site's checkout holds, walked in process.
    static func walked() async throws -> Commitment {
        let folder = FileManager.default.temporaryDirectory.appending(path: "KindAsDataTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let walked = try await KitSelfCheck.run(site, expect: expect, commit: false, folder: folder, today: today)
        guard let signalled = walked.signalled else { throw Missing() }
        return Commitment(kind: kind, facts: signalled.facts)
    }

    @Test("Its descriptor and register are data: the build ships neither, and once registered the local layer speaks its words")
    func data() throws {
        #expect(!CommitmentKinds.builtIn.map(\.kind).contains(Self.kind) && !Register.builtIn.map(\.kind).contains(Self.kind))
        let (descriptor, register) = try Self.registered()
        #expect(descriptor.kind == Self.kind && descriptor.commits && descriptor.fills == [.name, .email])
        #expect(Self.kind.descriptor == descriptor && Register.of(Self.kind) == register)
        #expect(Spec.brief(register).contains("You write briefs for \(register.agent) that works") && register.agent == "a giving agent")
        #expect(Spec.brief(register).contains(register.page) && Spec.judge(register).contains(register.judge.fills))
        #expect(Commitment.Kind(kit: Self.site) == Self.kind && Self.site.problems.isEmpty)
    }

    @Test("Its site rides an order's shape: the family builds on the order's path, and the checkout holds a donation the phone can show")
    func walk() async throws {
        try Self.registered()
        let family = try GroundFamily.kit(Self.site, expect: Self.expect)
        #expect(family.kind == Self.kind && family.asked == [.email, .name])
        #expect(family.path.map(\.method) == ["POST", "GET"] && family.path.first?.what == "the basket")
        let gift = try await Self.walked()
        #expect(gift.kind == Self.kind && gift.admitted && gift.count == 1)
        #expect(gift.description == "A gift Monthly ×1, to Harbour Shelter, total $20.00", "\(gift.description)")
        #expect(gift.mismatch(gift) == nil)
        var other = gift
        other.parts = gift.parts.filter { $0.role != Commitment.Role.to }
        #expect(!other.admitted, "a donation names its charity")
        #expect(descriptorAdmits(gift, fields: [.name, .email]) && !descriptorAdmits(gift, fields: [.ccNumber]))
    }

    private func descriptorAdmits(_ commitment: Commitment, fields: [AutofillField]) -> Bool {
        guard let descriptor = commitment.kind.descriptor else { return false }
        return descriptor.admits(commitment) && Set(fields).isSubset(of: descriptor.fills)
    }

    @Test("Release/6 signs a donation as it signs any kind: its id and typed parts; a changed gift or charity fails the signature")
    func signed() async throws {
        try Self.registered()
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
        var elsewhere = gift
        elsewhere.parts = gift.parts.map { $0.role == Commitment.Role.to ? Commitment.Part(Commitment.Role.to, .party("Another Shelter")) : $0 }
        #expect(!verifies(elsewhere))
        #expect(!verifies(Commitment(kind: .order, parts: gift.parts)), "the kind's id is signed")
    }

    @Test("A donation runs end to end in the fake room with the stand-in: its signal, hold, approval and confirmation agree")
    func orchestratorRunsAKindAddedAsData() async throws {
        try Self.registered()
        let family = try GroundFamily.kit(Self.site, expect: Self.expect)
        let (record, report, _) = try await GeneralityTests.run(family, task: "Give twenty a month to Harbour Shelter.",
                                                               ground: Ground.standard.adding(family))
        guard case .completed(_, let kind)? = record.endState else {
            Issue.record("the run didn't complete: \(String(describing: record.endState))\n\(report)")
            return
        }
        #expect(kind == Self.kind)
        let unexpected = GeneralityTests.failures(report).filter { failure in !GeneralityTests.environment.contains { failure.hasPrefix($0) } }
        #expect(unexpected.isEmpty, "\(unexpected)")
        #expect(record.footprint?.releases.first?.commitment?.kind == Self.kind)
    }
}
