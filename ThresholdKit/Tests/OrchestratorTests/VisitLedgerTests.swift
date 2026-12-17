import Fields
import Foundation
import Invariants
@testable import Orchestrator
import Testing

/// Milestone 8, C5: the ledger says the clinic learned the person's note and summary with the
/// visit and its time, and the agent saw only outlines in listed words; no frame sent shows a
/// word of the visit.
struct VisitLedgerTests {
    static let utc = TimeZone(identifier: "UTC")!
    static let visit = Commitment(kind: .visit, parts: [
        Commitment.Part(Commitment.Role.line, .line(Commitment.Line(what: "New concern or symptom"))),
        Commitment.Part(Commitment.Role.subject, .text("Dr. Ada Quillfeather")),
        Commitment.Part(Commitment.Role.focus, .text("Headaches and migraine")),
        Commitment.Part(Commitment.Role.when, .time(DateInterval(start: Date(timeIntervalSince1970: 1_800_007_200), duration: 1_800))),
        Commitment.Part(Commitment.Role.at, .party("Ferrowyn Clinic")),
    ])

    static func clinic() -> DisclosureParty {
        var party = DisclosureParty(kind: .host, name: "ferrowyn.threshold.test", roles: ["endpoint"])
        party.fields = ["tel"]
        party.commitment = "visit"
        party.content = ["note", "summary"]
        return party
    }

    static func agent() -> DisclosureParty {
        var party = DisclosureParty(kind: .account, name: "claude", roles: ["executor"])
        party.briefed = true
        party.frames = 9
        party.listedWordsOnly = true
        return party
    }

    @Test("The clinic's content is a class of its own; the agent's listed words aren't one; both merge across parts")
    func classes() {
        #expect(Self.clinic().classes == [.identity, .commitment, .health])
        #expect(Self.agent().classes == [.brief, .browsing])
        var other = Self.clinic()
        other.content = ["summary"]
        #expect(Self.clinic().merged(with: other).content == ["note", "summary"])
        var plain = DisclosureParty(kind: .host, name: "ferrowyn.threshold.test", roles: ["endpoint"])
        #expect(plain.merged(with: Self.clinic()).content == ["note", "summary"])
        plain.listedWordsOnly = false
        #expect(plain.merged(with: Self.agent()).listedWordsOnly == false, "one part not outlined: not listed words only")
    }

    @Test("A line from before reads and writes as it was: no content or listed words key")
    func before() throws {
        let host = DisclosureParty(kind: .host, name: "shop.threshold.test", roles: ["endpoint"])
        let text = String(decoding: try JSONEncoder().encode(host), as: UTF8.self)
        #expect(!text.contains("content") && !text.contains("listedWordsOnly"))
        #expect(try JSONDecoder().decode(DisclosureParty.self, from: Data(text.utf8)) == host)
        let decoded = try JSONDecoder().decode(DisclosureParty.self, from: try JSONEncoder().encode(Self.clinic()))
        #expect(decoded == Self.clinic())
    }

    @Test("The report says who learned the person's content, and who saw only outlines")
    @MainActor
    func lines() throws {
        let entry = DisclosureEntry(parties: [Self.agent(), Self.clinic()])
        let lines = RunDisclosure.lines(entry, check: DisclosureCheck.of(entry, all: [entry]), scan: nil, ledger: URL(filePath: "/nowhere/ledger.jsonl")).map(\.text)
        #expect(lines.contains("the ledger: host ferrowyn.threshold.test learned the person's note and summary, by kind, with the visit and its time"))
        #expect(lines.contains("the ledger: account claude saw the site only as outlines, in listed words only"))
        let shop = DisclosureEntry(parties: [DisclosureTests.account(), DisclosureTests.seller])
        let plain = RunDisclosure.lines(shop, check: DisclosureCheck.of(shop, all: [shop]), scan: nil, ledger: URL(filePath: "/nowhere/ledger.jsonl")).map(\.text)
        #expect(!plain.contains { $0.contains("listed words") || $0.contains("the person's note") }, "a run not outlined, with no content, says neither")
    }

    @Test("The visit's words: the reason, the doctor, the focus, the time as the site states it, the clinic and the journal's")
    func frameWords() {
        let words = RunVisit.frameWords(Self.visit, timeZone: Self.utc)
        #expect(words == ["New concern or symptom", "Dr. Ada Quillfeather", "Headaches and migraine", "10:00 AM", "Ferrowyn Clinic", "headache", "migraine", "nausea"])
    }

    @Test("Any commitment's words are its facts' words and times, under labels no kind names (milestone 9, A1)")
    func frameWordsOfAnyCommitment() {
        let stay = Commitment(site: "Thistledown Kennels", facts: [
            Fact("Run", .text("Garden run"), origin: .chosen),
            Fact("Nights", .count(3), origin: .chosen),
            Fact("Drop-off", .time(Date(timeIntervalSince1970: 1_800_000_000), zone: "UTC"), origin: .chosen),
            Fact("Kennel", .party("Thistledown Kennels"), origin: .site),
            Fact("Booking", .reference("TK-4471"), origin: .site),
        ])
        #expect(RunVisit.frameWords(stay, timeZone: Self.utc) == ["Garden run", "8:00 AM", "Thistledown Kennels", "TK-4471", "headache", "migraine", "nausea"])
    }

    @Test("A frame showing any visit word is caught; outlines in listed words aren't; the control reads one")
    func framesShowing() {
        let words = RunVisit.frameWords(Self.visit, timeZone: Self.utc)
        let outline = RecognizedFrame(name: "frame-1", lines: ["Book a new appointment here.", "[a choice Threshold makes]", "Continue"])
        #expect(RunVisit.framesShowing([outline], words: words) == 0)
        let leaks = [
            RecognizedFrame(name: "clinic", lines: ["Welcome to Ferrowyn", "Clinic"]),
            RecognizedFrame(name: "doctor", lines: ["dr. ada quillfeather"]),
            RecognizedFrame(name: "time", lines: ["Friday 10:00 AM"]),
            RecognizedFrame(name: "journal", lines: ["Headache days: about 6 a month"]),
        ]
        #expect(RunVisit.framesShowing(leaks, words: words) == leaks.count)
        #expect(RunVisit.framesShowing([outline] + leaks, words: words) == leaks.count)
    }
}
