import Facts
import Foundation
@testable import Local
import Testing

/// Milestone 9, F7's last part (the planner, 2026-12-25): what a note no writer is given rules out or
/// requires is read at home and held to a page or a form's boxes, and what it answers isn't.
struct HeldLimitsTests {
    /// Gives `limits` to a reading of the notes, and nothing to any other; keeps what it was given.
    final class Writer: DecidedWriter, @unchecked Sendable {
        let draws: [[WrittenFact]]
        var given: [(ask: String, notes: [String])] = []
        /// One list for each reading, the last for any after it.
        init(_ draws: [[WrittenFact]]) { self.draws = draws }
        var name: String { "told" }
        func decide(ask: String, notes: [String], today: Date, site: String?, commits: Bool, calendar: Calendar) async throws -> DecidedTask {
            given.append((ask, notes))
            return DecidedTask(action: "book", facts: draws[min(given.count, draws.count) - 1])
        }
    }
    struct Needing: FactNeeds {
        var labels: Set<String>
        var name: String { "needing" }
        func needs(_ facts: [DecidedFact], site: NeedsSite) async throws -> [Need] { facts.map { labels.contains($0.label) ? 1 : 0 } }
        func tells(_ facts: [DecidedFact], site: NeedsSite) async throws -> [Double] { facts.map { _ in 0 } }
        func reads(_ facts: [DecidedFact], left: [String], site: NeedsSite) async throws -> BriefRead { BriefRead(task: nil, lines: facts.map { _ in LineRead() }) }
        func goesOut(_ question: String, beside: [String], ask: String, site: String?) async throws -> Double { 1 }
    }
    /// Two texts sharing a word of five letters or more mean the same; keeps what it was asked.
    final class Sharing: Pairer, @unchecked Sendable {
        var asked: [(String, String)] = []
        var name: String { "sharing" }
        func pair(_ decided: [DecidedFact], held: [Fact]) async throws -> [[Double]] { try await ScriptedPairer().pair(decided, held: held) }
        func same(_ pairs: [(decided: DecidedFact, held: Fact)]) async throws -> [Double] {
            func words(_ text: String) -> Set<Substring> { Set(text.lowercased().split { !$0.isLetter }.filter { $0.count > 4 }) }
            return pairs.map { pair in
                asked.append((pair.decided.values.compactMap(\.words).joined(separator: "|"), pair.held.value.words ?? ""))
                return pair.decided.values.compactMap(\.words).contains { !words($0).isDisjoint(with: words(pair.held.value.words ?? "")) } ? 0.95 : 0.02
            }
        }
    }

    static let note = HomeNotes.Note(id: UUID(), words: "[health] Gentle ones, for my gums: nothing with menthol, 40 minutes at most."), ask = "Book me a polish"
    static let choices = [SiteChoice(label: "Service", options: ["Gentle polish", "Strong polish"])]
    static let written = [WrittenFact(label: "Service", relation: .equal, type: .option, value: "Gentle", source: "note 1"),
                          WrittenFact(label: "Paste", relation: .noneOf, type: .text, value: "menthol", source: "note 1"),
                          WrittenFact(label: "Length", relation: .atMost, type: .duration, value: "40", source: "note 1"),
                          WrittenFact(label: "Reason", relation: .equal, type: .text, value: "my gums", source: "note 1"),
                          WrittenFact(label: "Visit", relation: .equal, type: .text, value: "polish", source: "ask")]

    static func read(_ facts: [WrittenFact] = written, again: [WrittenFact]? = nil, notes: [HomeNotes.Note] = [note], needs: Set<String> = []) async throws -> (limits: HeldLimits, writer: Writer) {
        let writer = Writer([facts] + (again.map { [$0] } ?? [])), layer = FactsLayer(decided: writer, needs: Needing(labels: needs), pairer: ScriptedPairer())
        return (try await HeldLimits.read(notes, ask: ask, site: NeedsSite(line: "Pellow: a dentist"), choices: choices, facts: layer, today: Date(timeIntervalSince1970: 1_797_163_200), zone: .gmt), writer)
    }

    @Test("What a note rules out or requires is held with its note's entry; what it answers waits for the person, what the ask says is the brief's, and what it only says of the person isn't kept unless the site would need it")
    func whatIsHeld() async throws {
        let (limits, writer) = try await Self.read()
        #expect(limits.facts.map { "\($0.label) \($0.relation)" } == ["Paste noneOf", "Length atMost"])
        #expect(limits.lost == 0)
        #expect(limits.facts.allSatisfy { $0.source == .entry(Self.note.id) } && writer.given.map(\.notes) == [[Self.note.words]] && limits.requests == 2)
        #expect(limits.lines == limits.facts.map(FactLines.line) && limits.lines.allSatisfy { !$0.contains("gums") })
        #expect(try await Self.read(needs: ["Reason"]).limits.facts.map(\.label) == ["Paste", "Length", "Reason"])
        // One request where nothing is left to judge the needs of, and none with no note.
        #expect(try await Self.read(Array(Self.written[1...2])).limits.requests == 1)
        let none = try await Self.read(notes: [])
        #expect(none.limits == HeldLimits() && none.limits.isEmpty && none.writer.given.isEmpty)
    }

    @Test("A limit code can't ground in the note or type is counted as lost, and its note kept as it stands for the page's reader; an answer lost the same way isn't, and asks nothing twice")
    func lost() async throws {
        let ungrounded = WrittenFact(label: "Paste", relation: .noneOf, type: .text, value: "peppermint oil", source: "note 1"), untyped = WrittenFact(label: "Length", relation: .atMost, type: .duration, value: "gums", source: "note 1")
        let answer = WrittenFact(label: "Service", relation: .equal, type: .text, value: "zinc", source: "note 1")
        for (facts, lost) in [([ungrounded], 1), ([untyped], 1), ([ungrounded, untyped, Self.written[1]], 2), ([answer], 0)] {
            let (limits, writer) = try await Self.read(facts)
            #expect(limits.unread == (lost == 0 ? [] : [Self.note]) && writer.given.count == (lost == 0 ? 1 : 2) && writer.given.allSatisfy { $0.ask == Self.ask && $0.notes == [Self.note.words] }, "\(facts.map(\.value))")
            #expect(limits.requests == writer.given.count && limits.lines.count == limits.facts.count)
            #expect(limits.lost == lost && limits.isEmpty == (lost == 0) && limits.facts.count == facts.count - max(lost, facts == [answer] ? 1 : 0), "\(facts.map(\.value))")
        }
    }

    @Test("A lost limit is read once more: a reading that gives the note as many limits as it was read to have, and loses none, settles it; one that gives fewer, or none, leaves the note to the page's reader, with what either held still held")
    func readOnceMore() async throws {
        let lost = WrittenFact(label: "Paste", relation: .noneOf, type: .text, value: "peppermint oil", source: "note 1"), paste = Self.written[1], length = Self.written[2]
        for (name, first, again, held, isSettled) in [("found", [lost], [paste], ["Paste"], true), ("found beside another", [length, lost], [paste, length], ["Length", "Paste"], true),
                                                      ("found, and another lost", [lost], [paste, WrittenFact(label: "Length", relation: .atMost, type: .duration, value: "gums", source: "note 1")], ["Paste"], false),
                                                      ("not written", [lost], [], [], false), ("only the other", [length, lost], [length], ["Length"], false),
                                                      ("lost in the other's place", [length, lost], [paste, WrittenFact(label: "Length", relation: .atMost, type: .duration, value: "gums", source: "note 1")], ["Length", "Paste"], false)] as [(String, [WrittenFact], [WrittenFact], [String], Bool)] {
            let (limits, writer) = try await Self.read(first, again: again)
            #expect(limits.facts.map(\.label) == held && writer.given.count == 2 && limits.requests == 2, "\(name): \(limits.facts.map(\.label))")
            #expect(limits.lost == (isSettled ? 0 : 1) && limits.unread == (isSettled ? [] : [Self.note]), "\(name)")
        }
        // Another note, all of whose limits were read, isn't the reader's, whatever a second reading says of it; a limit laid to no note may be any one's.
        let other = HomeNotes.Note(id: UUID(), words: "[circumstance] Nothing before noon, and no lift."), lift = WrittenFact(label: "Lift", relation: .noneOf, type: .text, value: "lift", source: "note 2")
        for again in [[lost, lift], [lost]] {
            let limits = try await Self.read([lost, lift], again: again, notes: [Self.note, other]).limits
            #expect(limits.unread == [Self.note] && limits.facts.map(\.label) == ["Lift"], "\(again.count)")
        }
        var unlaid = lost
        unlaid.source = "note 7"
        let either = try await Self.read([unlaid, lift], notes: [Self.note, other]).limits
        #expect(either.unread == [Self.note, other] && either.lost == 1 && either.facts.map(\.label) == ["Lift"])
    }

    static func limit(_ label: String, _ relation: DecidedFact.Relation, _ values: Fact.Value...) -> DecidedFact { DecidedFact(label, relation, values, source: .entry(note.id)) }
    static let page = [Fact("Service", .text("Gentle polish"), origin: .chosen), Fact("Length", .duration(seconds: 1800), origin: .site), Fact("Where", .party("Menthol Lane Dental"), origin: .site),
                       Fact("Paste", .option("Mint"), origin: .entered)]

    @Test("What's ruled out is looked for in everything chosen or typed, under any label and by meaning, and in nothing the site only says; what's under a limit is read against its own fact; the person's own picks win")
    func broken() async throws {
        let limits = HeldLimits(facts: [Self.limit("Taste", .noneOf, .text("menthol paste")), Self.limit("Length", .atMost, .duration(seconds: 2400))]), pairer = Sharing()
        #expect(try await limits.broken(by: Self.page, pairer: pairer) == [])
        #expect(Set(pairer.asked.map(\.1)) == ["Gentle polish", "Mint"], "the place, which only the site says, isn't read against it")
        func against(_ change: (inout [Fact]) -> Void, theirs: Set<Int> = [], offerings: Set<Int> = [], set: Set<Int> = []) async throws -> [HeldLimits.Broken] {
            var page = Self.page
            change(&page)
            return try await limits.broken(by: page, theirs: theirs, offerings: offerings, set: set, pairer: Sharing())
        }
        let strong: (inout [Fact]) -> Void = { $0[3] = Fact("Paste", .option("Strong menthol"), origin: .entered) }, long: (inout [Fact]) -> Void = { $0[1] = Fact("Length", .duration(seconds: 3600), origin: .site) }
        #expect(try await against(strong) == [.init(limit: 0, held: 3)])
        #expect(try await against(strong, theirs: [3]).isEmpty)
        #expect(try await against(long) == [.init(limit: 1, held: 1)])
        #expect(try await against(long, theirs: [1]).isEmpty)
        #expect(try await against({ strong(&$0); long(&$0) }).count == 2)
        // The item chosen says so by the site's data, and what the form already had set goes as if chosen.
        #expect(try await against({ _ in }, offerings: [2]) == [.init(limit: 0, held: 2)])
        #expect(try await against({ _ in }, set: [2]) == [.init(limit: 0, held: 2)])
        // The very words are code's to find, with nothing asked.
        let same = Sharing(), exact = HeldLimits(facts: [Self.limit("Taste", .noneOf, .text("mint"))])
        #expect(try await exact.broken(by: Self.page, pairer: same) == [.init(limit: 0, held: 3)] && same.asked.count == 1)
        // A note that rules out one of the site's own options, by its name there, rules out another way of saying it.
        #expect(try await HeldLimits(facts: [Self.limit("Paste", .noneOf, .option("Menthol"))]).broken(by: { var page = Self.page; strong(&page); return page }(), pairer: Sharing()) == [.init(limit: 0, held: 3)])
        // A page with nothing a limit is about goes against none.
        #expect(try await limits.broken(by: [Fact("Total", .text("menthol"), origin: .site)], pairer: Sharing()).isEmpty)
        #expect(try await limits.broken(by: [], pairer: Sharing()).isEmpty)
    }

    @Test("A box that's ticked chooses what its label says, and one that isn't chooses nothing")
    func ticked() async throws {
        let limits = HeldLimits(facts: [Self.limit("Taste", .noneOf, .text("menthol paste"))])
        for (ticked, broken) in [(true, 1), (false, 0)] {
            #expect(try await limits.broken(by: [Fact("Add a menthol rinse", .yesNo(ticked), origin: .entered)], pairer: Sharing()).count == broken)
        }
    }

    @Test("Of what was decided of an errand, a note's limits are all it says but a plain answer to one of the site's choices; the notes the site's question asks about are those told, plain or ask-first")
    func among() {
        let answer = DecidedFact("Service", .equal, [.option("Gentle polish")], source: .entry(Self.note.id)), named = Self.limit("Paste", .noneOf, .text("menthol"))
        let ruledOut = DecidedFact("Service", .noneOf, [.option("Strong polish")], source: .entry(Self.note.id)), asked = DecidedFact("Length", .atMost, [.duration(seconds: 60)], source: .ask)
        #expect(HeldLimits.among([answer, named, ruledOut, asked], choices: Self.choices) == [named, ruledOut])
        let other = HomeNotes.Note(id: UUID(), words: "[health] b"), plain = HomeNotes.Note(id: UUID(), words: "[note] c"), notes = HomeNotes(plain: [plain], askFirst: [Self.note, other])
        func told(_ note: HomeNotes.Note) -> SiteChoices.Told { SiteChoices.Told(label: "Service", option: "Gentle polish", entry: note.id) }
        #expect(notes.asked(in: [told(Self.note)]) == [Self.note] && notes.asked(in: [told(Self.note), told(plain)]).count == 2 && notes.asked(in: []).isEmpty && notes.asked(in: nil).isEmpty)
    }
}
