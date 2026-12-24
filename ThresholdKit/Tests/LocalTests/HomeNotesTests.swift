import Fields
import Foundation
import Household
@testable import Local
import Testing

/// Milestone 9, B2 (the planner, 2026-12-22): a choice the first read leaves open is read against
/// the notes left at home, the plain ones and the ask-first ones apart, and what either points to is only marked.
struct HomeNotesTests {
    @Test("A note's fact against the ask's own words: read from the ask alone, unless a fact of the ask's says it; only a pick from its words counts, and nothing is decided")
    func otherwise() async throws {
        let scent = SiteChoice(label: "Fragrance", options: ["Lavender", "Rose"]), entry = UUID()
        func fact(_ words: String, _ source: DecidedFact.Source, _ relation: DecidedFact.Relation = .equal) -> DecidedFact { DecidedFact("Scent", relation, [.option(words)], source: source) }
        func answer(_ option: Int?, source: Int?, of sources: Int = 1) -> SiteChoicesTests.Fixed {
            SiteChoicesTests.Fixed(SourcedChoice(scores: OptionChoice(options: [0, 1].map { $0 == option ? 0.9 : 0.05 }, none: option == nil ? 0.9 : 0.05),
                                                 sources: (0..<sources).map { $0 == source ? 0.9 : 0.05 }, unsourced: source == nil ? 0.9 : 0.05))
        }
        let ask = "Order the rose hand cream", noted = fact("Lavender", .entry(entry)), expected = SiteChoices.Otherwise(label: "Fragrance", note: "Lavender", ask: "Rose", entry: entry)
        let rose = answer(1, source: 0)
        let read = try await SiteChoices.otherwise([scent], ask: ask, decided: [noted, fact("Rose", .entry(entry), .noneOf)], chooser: rose)
        #expect(read.found == [expected] && read.requests == 1 && rose.request?.ask == ask && rose.request?.notes == [])
        // The ask's own written fact says it by code, the other or the same.
        for (said, found) in [("Rose", [expected]), ("Lavender", [])] {
            let written = try await SiteChoices.otherwise([scent], ask: ask, decided: [noted, fact(said, .ask)], chooser: answer(nil, source: nil))
            #expect(written.found == found && written.requests == 0)
        }
        // The same answer, none, and one that follows from nothing given.
        for quiet in [answer(0, source: 0), answer(nil, source: 0), answer(1, source: nil)] {
            #expect(try await SiteChoices.otherwise([scent], ask: ask, decided: [noted], chooser: quiet).found.isEmpty)
        }
        // One from the site's own fact isn't the ask's word.
        var told = scent
        told.facts = [SiteChoice.SiteFact(label: "Best seller", of: "Hand cream", words: "Rose")]
        #expect(try await SiteChoices.otherwise([told], ask: ask, decided: [noted], chooser: answer(1, source: 1, of: 2)).found.isEmpty)
        // Nothing a note says: never read.
        for quiet in [[], [fact("Lavender", .ask)], [fact("Lavender", .entry(entry), .noneOf)]] {
            #expect(try await SiteChoices.otherwise([scent], ask: ask, decided: quiet, chooser: rose).requests == 0)
        }
    }

    /// Picks the first option a note's words hold, naming that note; else the ask's. Keeps every
    /// request it was given.
    final class Reading: OptionChooser, @unchecked Sendable {
        var requests: [OptionRequest] = []
        var name: String { "reading" }
        func answer(to label: String, ask: String, others: [String], facts: [String]) async throws -> OptionChoice { OptionChoice(options: facts.map { _ in 0 }, none: 1) }
        func choose(_ request: OptionRequest) async throws -> SourcedChoice {
            requests.append(request)
            let count = 1 + request.notes.count + request.facts.count
            for (source, words) in ([request.ask] + request.notes).enumerated() {
                guard let option = request.options.firstIndex(where: { words.localizedCaseInsensitiveContains($0) }) else { continue }
                return SourcedChoice(scores: OptionChoice(options: request.options.indices.map { $0 == option ? 0.9 : 0.02 }, none: 0.05),
                                     sources: (0..<count).map { $0 == source ? 0.9 : 0.01 }, unsourced: 0.02)
            }
            return SourcedChoice(scores: OptionChoice(options: request.options.map { _ in 0.02 }, none: 0.9), sources: Array(repeating: 0.01, count: count), unsourced: 0.9)
        }
    }

    static let seat = SiteChoice(label: "Seat", options: ["Aisle", "Window"])
    static func note(_ words: String) -> HomeNotes.Note { HomeNotes.Note(id: UUID(), words: words) }
    static func first(_ ask: String, notes: [String] = [], entries: [UUID] = [], _ chooser: Reading) async throws -> SiteChoices.Decided {
        try await SiteChoices.decide([seat], ask: ask, notes: notes, entries: entries, decided: [], chooser: chooser)
    }

    @Test("A plain note at home marks an open choice's answer, by its entry, on one request more, and decides nothing")
    func aPlainNoteMarks() async throws {
        let chooser = Reading(), ask = "Book me a seat to Leeds", notes = [Self.note("[note] The bins go out on Monday."), Self.note("[preference] An aisle seat, always.")]
        let open = try await Self.first(ask, chooser)
        let read = try await SiteChoices.marks(open, choices: [Self.seat], ask: ask, notes: HomeNotes(plain: notes), chooser: chooser)
        #expect(open.facts.isEmpty && read.marked == [SiteChoices.Marked(label: "Seat", option: 0, entry: notes[1].id)] && read.requests == 1)
        #expect(chooser.requests.count == 2 && chooser.requests.last?.notes == notes.map(\.words))
    }

    @Test("What the ask decided isn't read again, a sent note's pick isn't read against the plain ones, and a pick that names no note at home marks nothing")
    func theFirstReadWins() async throws {
        let chooser = Reading(), home = HomeNotes(plain: [Self.note("[preference] An aisle seat, always.")], askFirst: [Self.note("[health] An aisle seat for my knee.")])
        let ask = "Book me a window seat to Leeds"
        var made = try await Self.first(ask, chooser)
        #expect(try await SiteChoices.marks(made, choices: [Self.seat], ask: ask, notes: home, chooser: chooser).requests == 0)
        // The first read said none; both picks here name the ask.
        made.facts = []
        let named = try await SiteChoices.marks(made, choices: [Self.seat], ask: ask, notes: home, chooser: chooser)
        #expect(named.marked.isEmpty && named.requests == 2)
        // A sent note decided it: only the ask-first note is read, and it says otherwise.
        let sent = try await Self.first("Book me a seat", notes: ["[preference] A window seat."], entries: [UUID()], chooser), before = chooser.requests.count
        #expect(try await SiteChoices.marks(sent, choices: [Self.seat], ask: "Book me a seat", notes: home, chooser: chooser).marked.map(\.entry) == [home.askFirst[0].id])
        #expect(chooser.requests.count == before + 1)
    }

    @Test("The two kinds are read apart, the plain note's answer first; the same answer from both is marked once, as the plain note's")
    func bothKinds() async throws {
        let chooser = Reading(), ask = "Book me a seat to Leeds", plain = [Self.note("[preference] An aisle seat, always.")]
        let window = [Self.note("[health] A window seat helps my nausea.")], aisle = [Self.note("[health] An aisle seat for my knee.")]
        let open = try await Self.first(ask, chooser)
        func marked(_ askFirst: [HomeNotes.Note], plain: [HomeNotes.Note] = plain) async throws -> [UUID] {
            try await SiteChoices.marks(open, choices: [Self.seat], ask: ask, notes: HomeNotes(plain: plain, askFirst: askFirst), chooser: chooser).marked.map(\.entry)
        }
        #expect(try await marked(window) == [plain[0].id, window[0].id])
        #expect(!chooser.requests.contains { $0.notes == (plain + window).map(\.words) })
        #expect(try await marked(aisle) == [plain[0].id])
        #expect(try await marked(window, plain: []) == [window[0].id])
    }

    @Test("A pick from a note with no entry behind it leaves the choice open for the notes at home")
    func anUnplacedPickIsOpen() async throws {
        let chooser = Reading(), plain = [Self.note("[preference] A window seat, always.")]
        let first = try await Self.first("Book me a seat", notes: ["[preference] An aisle seat."], entries: [], chooser)
        #expect(first.unplaced == 1 && first.facts.isEmpty)
        let read = try await SiteChoices.marks(first, choices: [Self.seat], ask: "Book me a seat", notes: HomeNotes(plain: plain), chooser: chooser)
        #expect(read.marked.map(\.entry) == [plain[0].id])
    }

    @Test("Notes at home: never one sent, one the person turned down, or a person's, a place's, a delivery's or an occasion's; the ask-first ones apart")
    func whichNotesAreRead() {
        func entry(_ kind: ContextEntry.Kind, sensitive: Bool = false) -> Compartment.Entry {
            Compartment.Entry(id: UUID(), text: "A \(kind.rawValue) entry", kind: kind, sensitive: sensitive, written: Date(timeIntervalSince1970: 0), profile: nil)
        }
        let sent = entry(.size), plain = [entry(.preference), entry(.note), entry(.avoid), entry(.circumstance)], quiet = entry(.health, sensitive: true)
        let refused = entry(.health, sensitive: true), allowed = entry(.health, sensitive: true), kept = entry(.size), dropped = entry(.size)
        let never = [ContextEntry.Kind.person, .place, .delivery, .occasion].map { entry($0) }
        let compartment = Compartment(entries: [sent] + plain + [quiet, refused, allowed, kept, dropped] + never, profiles: [], defaultProfile: UUID())
        var question = DrawQuestion()
        question.sensitive = [refused.id, allowed.id]
        question.contradictions = [[kept.id, dropped.id]]
        let draw = Draw(destinations: Dictionary(uniqueKeysWithValues: [sent, refused, allowed, kept, dropped].map { ($0.id, Destination.brief) }), profile: nil, source: .defaulted,
                        question: question).applying(DrawAnswer(allowed: [allowed.id], kept: [kept.id]))
        let home = draw.home(compartment)
        #expect(home.plain.map(\.id) == plain.map(\.id))
        #expect(home.askFirst.map(\.id) == [quiet.id])
        #expect(home.plain.first?.words == "[preference] A preference entry")
    }
}
