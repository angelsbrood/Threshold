import Foundation
@testable import Local
import Synchronization
import Testing

/// Milestone 9 (the planner, 2026-12-27): one objection of the page reader's looked at by itself, what the person settled told apart, and a
/// page read as a run reads it. The same made-up pottery studio as `PageReadingTests`.
struct PageObjectionTests {
    static let page = PageReadingTests.page
    /// The clay the person picked, told apart.
    static var apart: PageQuestion {
        var page = page
        page.answered = ["Day: Tuesday"]
        page.lines[1].settled = true
        return page
    }

    @Test("The words are the ones that were measured: a change of any is a new look, to be read on its pages again")
    func measured() {
        let field = (ObjectionSpec.words.fields ?? []).map { "\($0.name): \($0.description) \(($0.choices ?? []).joined(separator: ","))" }
        let told = [PageSpec.settled, PageSpec.broughtAlong, ObjectionSpec.line(on: "S"), ObjectionSpec.question(on: "S")]
        #expect(Data(ObjectionSpec.instructions.utf8).sha256.hasPrefix("df494a5d179e") && Data(field.joined(separator: "\n").utf8).sha256.hasPrefix("951822f7cb95") && Data(told.joined(separator: "\n").utf8).sha256.hasPrefix("8573aa9735f5"))
        #expect(PageSpec.longLimit == .seconds(180))
    }

    @Test("What the person settled stands beside their ask with its label and value alone, and not among the lines; told apart or not, the rest of the text is the same")
    func toldApart() {
        let text = Self.apart.text.components(separatedBy: "\n"), whole = Self.apart.whole.text.components(separatedBy: "\n")
        #expect(text.filter { !whole.contains($0) } == [PageSpec.settled, "- Clay: \"Stoneware\""])
        #expect(whole.filter { !text.contains($0) } == ["- Clay: \"Stoneware\" (chosen by the person)", "    the site also offers: \"Porcelain\""])
        #expect(text.firstIndex(of: PageSpec.settled)! < text.firstIndex { $0.hasPrefix("The last page of the site") }!)
        #expect(Self.page.whole == Self.page && !Self.page.text.contains(PageSpec.settled))
    }

    @Test("An objection by what the person settled names it, but there's no line to put right")
    func namesWhatIsSettled() throws {
        var lines = Self.apart.lines
        let both = try #require(PageReading(json: PageReadingTests.json("different", line: "Clay"), lines: lines, seconds: 0))
        #expect(both.line == "Clay" && both.places == [4], "the other line of that label is the one it can be about")
        lines.remove(at: 4)
        let settled = try #require(PageReading(json: PageReadingTests.json("different", line: "clay: Stoneware"), lines: lines, seconds: 0))
        #expect(settled.line == "Clay" && settled.places.isEmpty && settled.answer == .different)
    }

    @Test("The look at an objection gets what the person said and that line or question alone: not the page's other lines, nor what the reader thought should be there")
    func objections() throws {
        let line = try #require(PageObjection(PageReading(answer: .different, line: "Class", places: [0], instead: "zebra"), on: Self.apart))
        #expect(line.text == """
            Today is Monday 7 December 2026.

            What the person asked for:
            "A pottery class"

            The person has no notes that bear on it.

            What the person answered when asked:
            - Day: Tuesday

            \(PageSpec.settled)
            - Clay: "Stoneware"

            \(ObjectionSpec.line(on: "\"Kiln\""))
            - Class: "Throwing, all morning" (chosen by the assistant)
                the site says of it: "Four hours at the wheel"
                the site also offers: "Glazing" ("One hour, 'no clay'"); "Hand building"
            """)
        let question = try #require(PageObjection(PageReading(answer: .person, question: "Is \"all\nmorning\" fine?"), on: Self.page))
        #expect(question.text.hasSuffix(ObjectionSpec.question(on: "\"Kiln\"") + "\n\"Is 'all morning' fine?\"") && !question.text.contains("Throwing") && !question.text.contains("Total"))
        // Every line of the label, as the reader's word doesn't say which.
        #expect(PageObjection(PageReading(answer: .different, line: "Clay", places: [1, 4]), on: Self.page)?.about == .lines([Self.page.lines[1], Self.page.lines[4]]))
        #expect(PageObjection(PageReading(answer: .asked), on: Self.page) == nil && PageObjection(PageReading(answer: .different), on: Self.page) == nil && PageObjection(PageReading(answer: .person), on: Self.page) == nil)
    }

    /// Says what it's told, in order, of pages and of objections.
    final class Told: PageReader, Sendable {
        let name = "told", requests = 1
        let says: [PageReading?], looks: [PageReading.Alone?], asked = Mutex<(pages: Int, objections: Int)>((0, 0))
        init(_ says: [PageReading?], _ looks: [PageReading.Alone?]) { (self.says, self.looks) = (says, looks) }
        func read(_ page: PageQuestion) async throws -> PageReading {
            let nth = asked.withLock { $0.pages += 1; return $0.pages - 1 }
            guard let said = says[nth] else { throw PageReaderFailure.unreadable }
            return said
        }
        func look(at objection: PageObjection) async throws -> PageReading.Alone {
            let nth = asked.withLock { $0.objections += 1; return $0.objections - 1 }
            guard let said = looks[nth] else { throw PageReaderFailure.unreadable }
            return said
        }
    }

    @Test("A page counts as asked only when both readings do, an objection that fell among them; it ends at the first that counts as different and at one that fails, and an objection nobody could look at is unclear")
    func verdicts() async {
        let asked = PageReading(answer: .asked), different = PageReading(answer: .different, line: "Class", places: [0]), person = PageReading(answer: .person, question: "Which?"), unnamed = PageReading(answer: .different)
        let cases: [(String, [PageReading?], [PageReading.Alone?], counted: PageReading.Answer?, passes: Int, looks: Int)] = [
            ("both asked", [asked, asked], [], .asked, 2, 0), ("falls, then asked", [different, asked], [.falls], .asked, 2, 1), ("both fall", [person, different], [.falls, .falls], .asked, 2, 2),
            ("stands", [different], [.stands], .different, 1, 1), ("unclear", [different], [.unclear], .different, 1, 1), ("nobody could look", [different], [nil], .different, 1, 1),
            ("falls, then stands", [different, different], [.falls, .stands], .different, 2, 2), ("the person's stands, then asked", [person, asked], [.stands], .person, 2, 1), ("the person's stands, then falls", [person, different], [.stands, .falls], .person, 2, 2),
            ("no line named", [unnamed], [], .different, 1, 0), ("no reading", [nil], [], nil, 1, 0), ("falls, then no reading", [different, nil], [.falls], nil, 2, 1),
        ]
        for one in cases {
            let verdict = await Told(one.1, one.2).verdict(on: Self.page, alone: true)
            #expect(verdict.reading?.counted == one.counted && verdict.passes.count == one.passes && verdict.requests == one.passes + one.looks, "\(one.0)")
            #expect(verdict.passes.compactMap { $0.reading?.alone } == one.2.map { $0 ?? .unclear } && verdict.passes.count { $0.lookFailure != nil } == one.2.count { $0 == nil }, "\(one.0)")
        }
        let off = await Told([different], []).verdict(on: Self.page, alone: false)
        #expect(off.reading?.counted == .different && off.requests == 1 && off.reading?.alone == nil)
        let plain = await ScriptedPageReader(otherwise: person).verdict(on: Self.page, alone: true)
        #expect(plain.reading?.counted == .person && plain.reading?.alone == .stands, "a reader that can't look leaves it as it is")
    }

    @Test("A look is one request, in its own words; only a plain no lets the objection fall, and an answer that's none of the three is none")
    func oneRequest() async throws {
        let objection = try #require(PageObjection(PageReading(answer: .different, line: "Class", places: [0]), on: Self.page))
        for (said, alone) in [("yes", PageReading.Alone.stands), ("no", .falls), ("unclear", .unclear)] {
            try await PageReadingTests.reader("{\"against\":\"\(said)\"}") { reader, wire, bodies in
                #expect(try await reader.look(at: objection) == alone && wire.records.map(\.outcome) == [.sent])
                let sent = String(decoding: try #require(bodies().first), as: UTF8.self)
                #expect(sent.contains("raised one objection") && sent.contains("Four hours at the wheel") && !sent.contains("Stoneware"))
            }
        }
        for other in ["{\"against\":\"No\"}", "{\"answer\":\"no\"}"] {
            try await PageReadingTests.reader(other) { reader, _, _ in await #expect(throws: PageReaderFailure.unreadable) { try await reader.look(at: objection) } }
        }
        try await PageReadingTests.reader("{\"against\":\"no\"}", after: .seconds(20), limit: .milliseconds(300)) { reader, _, _ in
            await #expect(throws: PageReaderFailure.timedOut(.milliseconds(300))) { try await reader.look(at: objection) }
        }
    }

    @Test("A run's reader waits three minutes only with the switch, else one; the three switches bring no reader by themselves and aren't in the chosen set")
    func limits() throws {
        for (fixes, limit) in [("understand", Duration.seconds(60)), ("understand,long-reading", .seconds(180)), ("understand,settled-apart,objection-alone", .seconds(60)), ("settled-apart,objection-alone,long-reading", nil)] {
            var models = OMLXModels()
            models.fixes = try LocalFixes(LocalFixes.chosen.name + "," + fixes)
            let folder = FileManager.default.temporaryDirectory.appending(path: "PageObjectionTests-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let layer = try LocalLayer.omlx(key: "k", log: folder.appending(path: "local.jsonl"), models: models)
            defer { layer.close() }
            #expect((layer.facts?.pages as? OMLXPageReader)?.limit == limit, "\(fixes)")
        }
        #expect(LocalFixes.chosen.brief.isDisjoint(with: [.settledApart, .objectionAlone, .longReading, .wholeNotes, .withinGroups]))
    }

    @Test("A page is read from the format a set of pages is written in, and says the same text again")
    func format() throws {
        let written = """
            {"ask":"A pottery class","notes":["Weekdays are busy."],"answered":["Day: Tuesday"],"today":"2026-12-07T10:00:00Z","timeZone":{"identifier":"GMT"},"site":"Kiln","leftAlone":false,"lines":[
              {"label":"Clay","value":"Stoneware","origin":"picked","about":"","others":[{"value":"Porcelain","about":"White"}],"settled":true},
              {"label":"Total","value":"£40","origin":"site","about":"","others":[]}]}
            """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let page = try decoder.decode(PageQuestion.self, from: Data(written.utf8))
        #expect(page.lines.map(\.settled) == [true, nil] && page.lines.map(\.origin) == [.picked, .site] && page.text.contains("Monday 7 December 2026") && page.text.contains(PageSpec.settled + "\n- Clay: \"Stoneware\""))
        #expect(try JSONDecoder().decode(PageQuestion.self, from: JSONEncoder().encode(page)) == page)
    }
}
