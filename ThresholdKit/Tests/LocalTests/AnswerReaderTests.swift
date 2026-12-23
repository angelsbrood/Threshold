import Fields
import Foundation
@testable import Local
import Synchronization
import Testing

/// Milestone 9, B4: whether a page answers what was asked, scored from the page's own record.
struct AnswerReaderTests {
    static let page = Answer(host: "tidewell.threshold.test", subject: "Evening  swim", facts: [Fact("Lanes", .text("Two,\nfrom seven"), origin: .site), Fact("Price", .text("$4"), origin: .site)])

    @Test("A page answers from a score of 0.59, whatever the other two hold; under it the likelier of them says why not")
    func read() {
        func page(_ answers: Double, _ another: Double, _ silent: Double) -> AnswerReading.Page { AnswerReading(answers: answers, another: another, silent: silent).page }
        // The line the fresh pages were read at.
        let line = 0.59, under = 0.58, rest = 1 - under
        #expect(page(line, 1 - line, 0) == .answers && page(line, 0, 1 - line) == .answers && page(1, 0, 0) == .answers)
        #expect(page(under, rest, 0) == .another && page(under, 0, rest) == .silent)
        #expect(page(0.3, 0.35, 0.35) == .another && page(0, 0, 1) == .silent)
    }

    @Test("The text holds the ask, what the notes settled, the site and the page as the card would show it, a line each whatever breaks a value holds")
    func text() {
        let noted = [DecidedFact("Pool", .equal, [.text("the small\npool")], source: .entry(UUID())), DecidedFact("Lane", .noneOf, [.text("fast")], source: .entry(UUID()))]
        let question = AnswerQuestion(ask: "Are lanes set aside\nin the evening?", noted: noted, site: "Tidewell: Swim by the bay", page: Self.page)
        #expect(question.text == """
            Ask: Are lanes set aside in the evening?
            From the person's notes: Pool: the small pool; Lane: not fast
            The site: Tidewell: Swim by the bay
            The page: Evening swim
            Lanes: Two, from seven
            Price: $4
            """)
        #expect(AnswerQuestion(ask: "Lanes?", page: Answer(host: "h", subject: "Swim", facts: [])).text == "Ask: Lanes?\nThe page: Swim")
        // The site's other pages by name, in its order; nothing when this is the only one.
        func beside(_ pages: [String]) -> String { AnswerQuestion(ask: "Lanes?", site: "Tidewell", page: Answer(host: "h", subject: "Swim", facts: []), pages: pages).text }
        #expect(beside(["Sauna", "Swim", "Early\nswim"]) == "Ask: Lanes?\nThe site: Tidewell\nThe site's other pages: Sauna; Early swim\nThe page: Swim")
        #expect(beside(["Swim"]) == "Ask: Lanes?\nThe site: Tidewell\nThe page: Swim")
    }

    static let answer = #"{"model":"clef-oQ4e","answers":{"page":{"type":"choice","choice":"another","confidence":0.7,"probabilities":{"answers":0.2,"another":0.7,"silent":0.1}}}}"#

    @Test("One request holds the case and the spec's words alone, and each score is read into its own")
    func oneRequest() async throws {
        let bodies = Mutex<[Data]>([])
        let transport: LocalWire.Transport = { request in
            bodies.withLock { $0.append(request.httpBody ?? Data()) }
            return (Data(Self.answer.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!)
        }
        let folder = FileManager.default.temporaryDirectory.appending(path: "AnswerReaderTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let models = OMLXModels()
        let wire = try LocalWire(endpoint: models.endpoint, log: folder.appending(path: "local.jsonl"), transport: transport)
        defer { wire.close() }
        let question = AnswerQuestion(ask: "Are lanes set aside?", site: "Tidewell: Swim by the bay", page: Self.page, pages: ["Evening  swim", "Sauna"])
        let reader = OMLXAnswerReader(models: models, key: "k", wire: wire)
        #expect(try await reader.read(question) == AnswerReading(answers: 0.2, another: 0.7, silent: 0.1))
        #expect(wire.records.count == 1)
        struct Sent: Decodable {
            struct State: Decodable { var instructions: String; var prompt: String }
            struct Question: Decodable { var type: String; var instructions: String; var criteria: [String: String] }
            var state: State
            var questions: [String: Question]
        }
        // Alone on its site, a page can't be the wrong one for another there, and isn't said to be.
        var alone = question
        alone.pages = []
        _ = try await reader.read(alone)
        let single = try JSONDecoder().decode(Sent.self, from: try #require(bodies.withLock { $0 }.last))
        #expect(single.questions["page"]?.criteria["another"] == AnswerSpec.criterion(.another, beside: false) && !single.state.prompt.contains("other pages"))
        #expect(AnswerSpec.criterion(.another, beside: false) != AnswerSpec.criterion(.another, beside: true))
        let sent = try JSONDecoder().decode(Sent.self, from: try #require(bodies.withLock { $0 }.first))
        #expect(sent.state.instructions == AnswerSpec.instructions && sent.state.prompt == question.text && Array(sent.questions.keys) == ["page"])
        #expect(sent.questions["page"]?.instructions == AnswerSpec.question)
        #expect(sent.questions["page"]?.criteria == Dictionary(uniqueKeysWithValues: AnswerReading.Page.allCases.map { ($0.rawValue, AnswerSpec.criterion($0, beside: true)) }))
    }

    @Test("The words name no kind of site and nothing the development pages are about")
    func general() {
        #expect(AnswerSpec.words.last == "\(AnswerSpec.line)")
        let words = AnswerSpec.words.joined(separator: " ").lowercased()
        for told in ["train", "bus", "ferry", "shuttle", "membership", "ticket", "delivery", "return", "refund", "bill", "payment", "fee", "price", "hours", "sunday", "shop", "product", "recall", "date"] {
            #expect(!words.contains(told), "\(told)")
        }
    }

    @Test("The stand-in reads every page as answering but those it's told; oMLX's facts layer reads with Clef")
    func layers() async throws {
        let told = ScriptedAnswerReader(another: ["Evening  swim"], silent: ["Sauna"])
        #expect(try await told.read(AnswerQuestion(ask: "a", page: Self.page)).page == .another)
        #expect(try await told.read(AnswerQuestion(ask: "a", page: Answer(host: "h", subject: "Sauna", facts: []))).page == .silent)
        #expect(try await FactsLayer.scripted().answers.read(AnswerQuestion(ask: "a", page: Self.page)).page == .answers)
        let log = FileManager.default.temporaryDirectory.appending(path: "AnswerReaderTests-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: log) }
        var models = OMLXModels()
        models.fixes = LocalFixes(brief: [.facts])
        let layer = try LocalLayer.omlx(key: "k", log: log, models: models)
        defer { layer.close() }
        #expect(layer.facts?.answers is OMLXAnswerReader)
    }
}
