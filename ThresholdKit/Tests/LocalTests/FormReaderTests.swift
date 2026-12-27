import Fields
import Foundation
@testable import Local
import Testing

/// Which of the person's words answer a form's boxes (milestone 9, stepping in): what a reader is given, what it hands back,
/// and what code lets stand. Everything here is invented.
@Suite struct FormReaderTests {
    private let boxes = [
        FormBox("Which end?", .list, answers: ["Bow", "Stern", "Either \"end\""], isRequired: true),
        FormBox("Length in feet", .number, isRequired: true),
        FormBox("Anything else", .words),
        FormBox("Name on the hull", .words, isRequired: true),
        FormBox("I accept the yard's terms", .tick, isRequired: true),
        FormBox("Launch day", .day, isRequired: true),
    ]
    private let asked = FormAsk(site: "Marram Yard", line: "Boats, stored", page: "Winter storage", shown: "Winter storage One boat a form",
                                ask: "Tie Pipit by the stern, and paint \"Pipit\" on her,\nplease. In on 12 October.", notes: ["Pipit is  14 feet long.", "Dad can't manage steps."],
                                entries: [.init("Home address", whose: "theirs")], today: Date(timeIntervalSince1970: 1_820_000_000))

    private func checked(_ box: Int, _ sources: [(String, String)], _ answer: Int? = nil) -> (pick: BoxPick?, refused: FormCheck?) {
        FormSpec.checked(.init(sources: sources.map { (from: $0.0, words: $0.1) }, answer: answer), boxes[box], asked)
    }

    @Test func theFormIsGivenWhole() {
        let text = FormSpec.text(boxes, asked)
        for part in ["What the person asked for (ask):\n\"Tie Pipit by the stern, and paint 'Pipit' on her, please. In on 12 October.\"", "n1: \"Pipit is 14 feet long.\"", "n2: \"Dad can't manage steps.\"",
                     "e1: \"Home address\", theirs", "The website \"Marram Yard\": Boats, stored", "headed \"Winter storage\"", "The page shows: \"Winter storage One boat a form\"",
                     "- b1: \"Which end?\": one of \"Bow\", \"Stern\", \"Either 'end'\"; it has to be filled in", "- b2: \"Length in feet\": a number; it has to be filled in",
                     "- b3: \"Anything else\": words to type; it may be left empty", "- b5: \"I accept the yard's terms\": one to tick;", "- b6: \"Launch day\": a day;"] {
            #expect(text.contains(part), "\(part)")
        }
        #expect(text.hasPrefix("Today is "))
        var bare = asked
        (bare.notes, bare.entries, bare.page, bare.shown, bare.line) = ([], [], "", "", "")
        let short = FormSpec.text(boxes, bare)
        #expect(short.contains("no notes") && !short.contains("e1") && !short.contains("headed") && !short.contains("The page shows") && short.contains("The website \"Marram Yard\"\n"))
    }

    @Test func whatStandsIsKept() {
        #expect(checked(0, [("ask", "by the stern")], 1).pick == BoxPick(words: "by the stern", answer: 1))
        #expect(checked(1, [("n1", "14 feet long")]).pick == BoxPick(words: "14 feet long", note: 0))
        #expect(checked(3, [("ask", "Pipit"), ("ask", "please")]).pick == BoxPick([.init("Pipit"), .init("please")]))
        #expect(checked(3, [("e1", "")]).pick == BoxPick([], entry: 0))
        #expect(checked(5, [("ask", "12 October")]).pick == BoxPick(words: "12 October"))
    }

    @Test func whatDoesntStandIsNoneAndSaysWhy() {
        func why(_ box: Int, _ sources: [(String, String)], _ answer: Int? = nil) -> FormCheck? {
            let read = checked(box, sources, answer)
            #expect(read.pick == nil)
            return read.refused
        }
        #expect(why(0, [], 1) == .unsourced)
        #expect(why(0, [("ask", "by the bow")], 0) == .notThere)
        #expect(why(1, [("ask", "14 feet long")]) == .notThere)
        #expect(why(1, [("n2", "14 feet long")]) == .notThere)
        #expect(why(1, [("n3", "14 feet long")]) == .notThere)
        #expect(why(3, [("ask", "")]) == .notThere)
        #expect(why(3, [("ask", "Pipit"), ("e1", "")]) == .notThere)
        #expect(why(1, [("n1", "Pipit")]) == .noValue)
        #expect(why(5, [("e1", "")]) == .noValue)
        // The site can do without: words of any kind, and in every other box what's private.
        #expect(why(2, [("ask", "paint Pipit on her")]) == .notNeeded)
        #expect(why(2, [("n2", "Dad can't manage steps")]) == .notNeeded)
        #expect(why(2, [("ask", "please"), ("n1", "14 feet long")]) == .notNeeded)
        #expect(why(2, [("e1", "")]) == .notNeeded)
        // Nothing picked is nothing to refuse, though words were pointed at.
        #expect(why(0, [], -1) == nil)
        #expect(why(0, [("ask", "by the stern")], -1) == nil)
        #expect(why(2, []) == nil)
    }

    /// On a list both have to give the same answer, whatever each rests on; a typed box is the first's alone.
    @Test func aListTakesOnlyWhatBothGive() async throws {
        struct Fixed: FormReader {
            var name: String
            var picks: [BoxPick?]?
            struct Unread: Error {}
            func read(_ boxes: [FormBox], _ asked: FormAsk) async throws -> FormReading {
                guard let picks else { throw Unread() }
                return FormReading(picks: picks, refused: picks.map { _ in nil })
            }
        }
        let typed = BoxPick(words: "14 feet", note: 0), stern = BoxPick(words: "by the stern", answer: 1), two = [boxes[0], boxes[1]]
        func read(_ every: [BoxPick?]?, _ lists: [BoxPick?]?) async throws -> FormReading { try await AgreedFormReader(Fixed(name: "one", picks: every), lists: Fixed(name: "two", picks: lists)).read(two, asked) }
        let same = try await read([stern, typed], [BoxPick(words: asked.notes[0], note: 0, answer: 1), nil])
        #expect(same.picks == [stern, typed] && same.refused == [nil, nil])
        for other in [BoxPick(words: "by the stern", answer: 0), nil] {
            let parted = try await read([stern, typed], [other, nil])
            #expect(parted.picks == [nil, typed] && parted.refused == [.parted, nil])
        }
        // One to tick is the first's alone too, though it has an answer.
        let ticked = [boxes[0], FormBox("Gift wrap", .tick)], tick = BoxPick(words: "please", answer: 0)
        #expect(try await AgreedFormReader(Fixed(name: "one", picks: [stern, tick]), lists: Fixed(name: "two", picks: [stern, nil])).read(ticked, asked).picks == [stern, tick])
        // What only the second gives doesn't go in, and it isn't asked where the first has no list's answer.
        #expect(try await read([nil, typed], nil).picks == [nil, typed])
        await #expect(throws: Fixed.Unread.self) { try await read([stern, typed], nil) }
        // An earlier reading, by the checks as they are now.
        let again = FormSpec.checked(FormReading(picks: [stern, nil, BoxPick(words: "please"), BoxPick(words: "Pipit")], refused: [nil, .noValue, nil, nil]), Array(boxes.prefix(4)), asked)
        #expect(again.picks == [stern, nil, nil, BoxPick(words: "Pipit")] && again.refused == [nil, .noValue, .notNeeded, nil])
    }

    /// A typed box is never a yes or no to a form of words: what's picked has to read as what the box takes. Month words in
    /// a note about leave are no day, and no number of months (track A's six, 2026-12-25).
    @Test func aTypedBoxTakesOnlyWhatReadsAsItsOwnKind() {
        let day = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 9, hour: 9))!
        let ask = FormAsk(ask: "Book a cleaner after work tomorrow, then freeze my ticket for two months.", notes: ["Money's tight while Oskar is on unpaid leave until February."], today: day, calendar: .current)
        func value(_ words: String, _ kind: FormBox.Kind, note: Int? = nil) -> BoxValue? { BoxPicks.value(BoxPick(words: words, note: note), for: FormBox("When", kind, isRequired: true), ask) }
        #expect(value("tomorrow", .day) == .text("2026-12-10") && value("two months", .number) == .text("2"))
        #expect(value("until February", .day, note: 0) == nil && value("until February", .number, note: 0) == nil && value("after work", .time) == nil)
    }

    private static let answers = #"""
        {"b1": {"rests_on": [{"from": "ask", "words": "by the stern"}], "answer": "Stern"}, "b2": {"rests_on": [{"from": "n1", "words": "14 feet"}]},
         "b3": {"rests_on": [{"from": "n2", "words": "Dad can't manage steps"}]}, "b4": {"rests_on": [{"from": "ask", "words": "Pipit"}]}, "b5": {"rests_on": [], "answer": "none"}, "b6": {"rests_on": []}}
        """#

    @Test func inklingsFormIsReadInOneRequest() async throws {
        #expect(try FormSpec.read(Self.answers, boxes).map(\.answer) == [1, nil, nil, nil, -1, nil])
        #expect(throws: (any Error).self) { try FormSpec.read("{\"b1\": {}}", boxes) }
        let forwarded = Forwarded { _ in (streamedBrief((try? JSONSerialization.jsonObject(with: Data(Self.answers.utf8)) as? [String: Any]) ?? [:]), "text/event-stream") }
        let models = OMLXModels(), wire = try LocalWire(endpoint: models.endpoint, log: try temporaryLog("forms.jsonl"), transport: forwarded.transport)
        defer { wire.close() }
        let reader = InklingFormReader(models: models, key: "k", wire: wire), reading = try await reader.read(boxes, asked)
        #expect(reading.picks == [BoxPick(words: "by the stern", answer: 1), BoxPick(words: "14 feet", note: 0), nil, BoxPick(words: "Pipit"), nil, nil])
        #expect(reading.refused == [nil, nil, .notNeeded, nil, nil, nil] && reading.thinking != nil && forwarded.requests.count == 1)
        let body = try #require(try JSONSerialization.jsonObject(with: forwarded.requests.last?.httpBody ?? Data()) as? [String: Any])
        #expect(body["reasoning_effort"] as? String == "medium")
        #expect(try await (reader as any BoxPicker).picks(for: boxes, asked) == reading.picks)
        #expect(forwarded.requests.count == 2 && reader.requests == 2)
        // The second reader is asked only where the first has a list's answer, and one that can't be read was asked all the same.
        let both = AgreedFormReader(reader, lists: ClefFormReader(models: models, key: "k", wire: wire))
        #expect(try await both.read(boxes, FormAsk(ask: "Boats.", today: asked.today)).picks == boxes.map { _ in nil })
        #expect(both.requests == 3 && forwarded.requests.count == 3)
        await #expect(throws: (any Error).self) { try await both.read(boxes, asked) }
        #expect(both.requests == 5 && forwarded.requests.count == 5 && ScriptedBoxPicker().requests == 0)
    }

    /// Clef is given the same words and form, asked of the listed box alone, and keeps what's likely enough.
    @Test(arguments: [(0.8, 0.7, 1), (0.8, 0.3, nil), (0.3, 0.7, nil)] as [(Double, Double, Int?)]) func clefPicksAmongTheSitesAnswers(_ answer: Double, _ source: Double, _ taken: Int?) async throws {
        struct Sent: Decodable {
            struct State: Decodable { var instructions: String; var prompt: String }
            struct Question: Decodable { var instructions: String; var criteria: [String: String] }
            var state: State
            var questions: [String: Question]
        }
        func choice(_ name: String, _ score: Double, _ others: [String]) -> String {
            let rest = others.map { "\"\($0)\":\((1 - score) / Double(others.count))" }.joined(separator: ",")
            return "{\"type\":\"choice\",\"choice\":\"\(name)\",\"confidence\":\(score),\"probabilities\":{\"\(name)\":\(score),\(rest)}}"
        }
        let said = "{\"model\":\"clef-oQ4e\",\"answers\":{\"b1\":\(choice("o02", answer, ["o01", "o03", "none"])),\"b1_from\":\(choice("ask", source, ["n1", "n2", "none"]))}}"
        let forwarded = Forwarded { _ in (Data(said.utf8), "application/json") }
        let models = OMLXModels(), wire = try LocalWire(endpoint: models.endpoint, log: try temporaryLog("forms.jsonl"), transport: forwarded.transport)
        defer { wire.close() }
        let reading = try await ClefFormReader(models: models, key: "k", wire: wire).read(boxes, asked)
        #expect(reading.picks == [taken.map { BoxPick(words: asked.ask, answer: $0) }, nil, nil, nil, nil, nil])
        let sent = try JSONDecoder().decode(Sent.self, from: forwarded.requests.last?.httpBody ?? Data())
        #expect(sent.state.instructions == FormSpec.instructions && sent.state.prompt == FormSpec.text(boxes, asked) && Set(sent.questions.keys) == ["b1", "b1_from"])
        #expect(sent.questions["b1"]?.criteria["o02"] == "Stern" && sent.questions["b1"]?.criteria["none"] == FormSpec.none)
    }

    /// The wire's log holds a request whatever comes of it, so the readers' own count does too.
    @Test func whatNothingReadableAnsweredIsCounted() async throws {
        let forwarded = Forwarded { _ in (Data("busy".utf8), "text/plain") }
        let models = OMLXModels(), wire = try LocalWire(endpoint: models.endpoint, log: try temporaryLog("forms.jsonl"), transport: forwarded.transport)
        defer { wire.close() }
        for reader in [InklingFormReader(models: models, key: "k", wire: wire), ClefFormReader(models: models, key: "k", wire: wire)] as [any FormReader] {
            let before = forwarded.requests.count
            await #expect(throws: (any Error).self) { try await reader.read(boxes, asked) }
            #expect(reader.requests == 1 && forwarded.requests.count == before + 1, "\(reader.name)")
        }
    }

    @Test func aFormWithNothingToReadAsksNoModel() async throws {
        let forwarded = Forwarded { _ in (Data(), "application/json") }
        let models = OMLXModels(), wire = try LocalWire(endpoint: models.endpoint, log: try temporaryLog("forms.jsonl"), transport: forwarded.transport)
        defer { wire.close() }
        #expect(try await ClefFormReader(models: models, key: "k", wire: wire).read([boxes[1]], asked).picks == [nil])
        #expect(try await InklingFormReader(models: models, key: "k", wire: wire).read([], asked).picks.isEmpty)
        #expect(forwarded.requests.isEmpty)
        let both = AgreedFormReader(InklingFormReader(models: models, key: "k", wire: wire), lists: ClefFormReader(models: models, key: "k", wire: wire))
        #expect(try await both.read([], asked).picks.isEmpty && both.requests == 0)
    }

    /// Later than that, the form is the person's.
    @Test func aFormThatTakesTooLongIsntRead() async throws {
        struct Slow: FormReader {
            let name = "slow", requests = 0
            func read(_ boxes: [FormBox], _ asked: FormAsk) async throws -> FormReading {
                try await Task.sleep(for: .seconds(30))
                return FormReading(picks: boxes.map { _ in nil }, refused: boxes.map { _ in nil })
            }
        }
        #expect(FormSpec.limit == .seconds(240))
        let limit = Duration.milliseconds(50)
        await #expect(throws: PageReaderFailure.timedOut(limit)) { try await AgreedFormReader(Slow(), lists: Slow(), limit: limit).read([FormBox("Name", .words)], FormAsk(ask: "Boats.", today: Date())) }
    }
}
