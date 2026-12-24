import Foundation
import MCP
@testable import Providers
import Testing

@Suite("The request log")
struct RequestLogTests {
    static let frame = Frame(png: Data("abc".utf8), width: 1, height: 1)

    static func request(_ step: Int, brief: String = "Find a plain white t-shirt in size M.", history: [HistoryEntry] = [], screenshot: Frame = frame,
                        instructions: String = "Threshold's instructions") -> StepRequest {
        StepRequest(step: step, instructions: instructions, brief: brief, history: history, screenshot: screenshot)
    }

    static func temporaryLog() -> URL {
        URL.temporaryDirectory.appending(path: "request-log-\(UUID().uuidString).jsonl")
    }

    @Test("Each request is one line: provider, step, size and hashes, never the content")
    func recordsSizesAndHashes() throws {
        let folder = URL.temporaryDirectory.appending(path: "request-log-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "requests.jsonl")

        let log = try RequestLog(url: url)
        let body = Data("the body that was sent, with a screenshot in it".utf8)
        let first = try log.record(provider: "scripted", request: Self.request(1), body: body)
        let second = try log.record(provider: "scripted", request: Self.request(2, screenshot: Frame(png: Data("xyz".utf8), width: 1, height: 1)), body: Data("abc".utf8))

        // SHA-256 of "abc", from FIPS 180-2.
        let abc = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        #expect(Self.frame.sha256 == abc)
        #expect(first.bytes == body.count && first.sha256 == body.sha256 && first.frames == [abc])
        #expect(second.step == 2 && second.bytes == 3 && second.sha256 == abc && second.frames == [Data("xyz".utf8).sha256])
        // Given no brief, a record says nothing about one.
        #expect(first.carriesBrief == nil)

        let text = try String(contentsOf: url, encoding: .utf8)
        #expect(text.split(separator: "\n").count == 2)
        #expect(!text.contains("the body that was sent") && !text.contains("carriesBrief") && !text.contains("t-shirt"))
        let read = try RequestLog.read(url)
        #expect(read.map(\.sha256) == [first.sha256, second.sha256])
        #expect(read.map(\.step) == [1, 2])
        // The file keeps milliseconds.
        #expect(abs(read[0].time.timeIntervalSince(first.time)) < 0.001)
        #expect(log.records == [first, second])
    }

    @Test("The tripwire refuses a request that holds one of its values: nothing is logged, and the error doesn't name the value")
    func tripwireRefusesARequestHoldingAValue() throws {
        let url = Self.temporaryLog()
        defer { try? FileManager.default.removeItem(at: url) }
        let log = try RequestLog(url: url, tripwire: ["Port Quillmere", "77 Lanternwick Quay"])
        #expect(log.tripwireSize == 2)
        try log.record(provider: "p", request: Self.request(1), body: Data(#"{"history":"typed Port Quillmer"}"#.utf8))

        let error = #expect(throws: RequestLog.Tripped.self) {
            try log.record(provider: "p", request: Self.request(2), body: Data(#"{"history":"typed 77 Lanternwick Quay"}"#.utf8))
        }
        #expect(error?.trip.step == 2 && error?.trip.kind == .tripwire)
        #expect(error.map { !"\($0)".contains("Lanternwick") } == true)
        #expect(log.trips.map(\.step) == [2])
        #expect(log.records.map(\.step) == [1])
        #expect(try RequestLog.read(url).map(\.step) == [1])
        #expect(try RequestLog(url: url).tripwireSize == 0)
    }

    @Test("A new log replaces an old file")
    func startsFresh() throws {
        let url = Self.temporaryLog()
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("old\n".utf8).write(to: url)
        let log = try RequestLog(url: url)
        try log.record(provider: "p", request: Self.request(1), body: Data())
        #expect(try RequestLog.read(url).count == 1)
    }

    @Test("The history reads as one line per step")
    func historyText() {
        let frame = Frame(png: Data([1]), width: 1, height: 1)
        let empty = StepRequest(step: 1, instructions: "i", brief: "b", history: [], screenshot: frame)
        #expect(empty.historyText == "Nothing yet: this is the first step.")
        let request = StepRequest(step: 3, instructions: "i", brief: "b", history: [
            HistoryEntry(step: 1, call: ToolCall(name: "click", arguments: ["x": 1, "y": 2]), outcome: "done", screenshot: frame),
            HistoryEntry(step: 2, call: ToolCall(name: "key", arguments: ["keys": "Hyper"]), outcome: "refused: no such key", screenshot: frame),
        ], screenshot: frame)
        #expect(request.historyText == "Step 1: click(x: 1, y: 2) → done\nStep 2: key(keys: \"Hyper\") → refused: no such key")
    }

    // MARK: - The screen (milestone 4, item 3)

    @Test("The screen stops a request whose brief holds a left-out detail, as a whole word ignoring case, and names nothing")
    func screenStopsTheBrief() throws {
        let url = Self.temporaryLog()
        defer { try? FileManager.default.removeItem(at: url) }
        let log = try RequestLog(url: url, screen: ["Tomasz", "my brother", "Leeds"])
        #expect(log.screenSize == 3)
        // Within another word, it's no match: "Tomaszewski", "Leedsville", "brotherly".
        try log.record(provider: "p", request: Self.request(1, brief: "Find the Tomaszewski tee from Leedsville, in a brotherly blue."), body: Data())

        for (step, brief) in [(2, "Find a tee for tomasz."), (3, "A tee for MY BROTHER, size M."), (4, "Send it to Leeds' best shop."), (5, "Tomasz's tee")] {
            let error = #expect(throws: RequestLog.Tripped.self, "\(brief)") {
                try log.record(provider: "p", request: Self.request(step, brief: brief), body: Data("{}".utf8))
            }
            #expect(error?.trip.kind == .screen && error?.trip.step == step)
            for detail in ["Tomasz", "brother", "Leeds"] { #expect(error.map { !"\($0)".lowercased().contains(detail.lowercased()) } == true) }
        }
        #expect(log.trips.map(\.step) == [2, 3, 4, 5] && log.trips.allSatisfy { $0.kind == .screen })
        #expect(log.records.map(\.step) == [1])
        let text = try String(contentsOf: url, encoding: .utf8)
        #expect(!text.contains("Tomasz") && !text.contains("Leeds"))
    }

    @Test("The screen reads the history too: a detail the model typed stops the next request")
    func screenStopsTheHistory() throws {
        let url = Self.temporaryLog()
        defer { try? FileManager.default.removeItem(at: url) }
        let log = try RequestLog(url: url, screen: ["Leeds"])
        let typed = HistoryEntry(step: 1, call: ToolCall(name: "type", arguments: ["text": "t-shirts near leeds"]), outcome: "done", screenshot: Self.frame)
        #expect(throws: RequestLog.Tripped.self) {
            try log.record(provider: "p", request: Self.request(2, history: [typed]), body: Data())
        }
        #expect(log.trips.map(\.kind) == [.screen])
    }

    /// The standing 40's chatter-a2 and hollerbox-a2 (milestone 9's dry run, 2026-12-23): a note said
    /// "text", the brief left it out, and the screen stopped the run on the typing tool's own argument.
    @Test("A left-out word that is a tool's own name, its argument's or its option's doesn't stop the history; the same word in what the agent wrote does")
    func screenLeavesTheToolsOwnWords() throws {
        let url = Self.temporaryLog()
        defer { try? FileManager.default.removeItem(at: url) }
        func entry(_ name: String, _ arguments: [String: Value], _ outcome: String = "done") -> HistoryEntry {
            HistoryEntry(step: 1, call: ToolCall(name: name, arguments: arguments), outcome: outcome, screenshot: Self.frame)
        }
        // "Flat 7", "Home" and "412" are details too: a step's number, a place on the screen, an
        // amount and a key aren't the agent saying them.
        let log = try RequestLog(url: url, screen: ["text", "type", "left", "click", "7", "412", "3", "down", "Home", "Step"])
        let own = [entry("type", ["text": "Does Saturday still work?"]), entry("click", ["x": 412, "y": 7, "button": "left"]),
                   entry("scroll", ["x": 412, "y": 7, "direction": "down", "amount": 3]), entry("key", ["keys": "Home"])]
        try log.record(provider: "p", request: Self.request(3, history: own), body: Data())
        #expect(log.trips.isEmpty && Self.request(3, history: own).historyText.contains(#"type(text: "Does Saturday still work?")"#), "the agent's own copy is unchanged")
        for theirs in [entry("type", ["text": "send a text"]), entry("text", [:]), entry("type", ["left": "x"]), entry("click", ["x": 1, "y": 2, "button": "the left"]),
                       entry("scroll", ["direction": "left it"]), entry("type", ["text": ""], "refused: no text"),
                       entry("type", ["text": "Flat 7"]), entry("type", ["text": "412"]), entry("click", ["x": "7", "y": 1]), entry("scroll", ["amount": 412]),
                       entry("key", ["keys": "Home please"]), entry("type", ["text": 7])] {
            #expect(throws: RequestLog.Tripped.self, "\(theirs.call)") { try log.record(provider: "p", request: Self.request(2, history: [theirs]), body: Data()) }
        }
        #expect(log.records.count == 1)
    }

    /// Of every tool, with each of its options, so a tool added later is held to it too.
    @Test("No word of the tool set's own is in what a screen reads of a call, for every tool, argument and option")
    func noToolsWordIsTheAgents() {
        var read = 0
        for tool in ToolSet.researcher {
            for parameter in tool.parameters {
                let options: [Value] = if case .choice(let all) = parameter.kind { all.map { .string($0) } } else { [.string("ÆØ")] }
                for option in options {
                    let call = ToolCall(name: tool.name, arguments: [parameter.name: option]), shown = "\(call)"
                    #expect(Phrase.words(tool.name, in: shown) && Phrase.words(parameter.name, in: shown))
                    #expect(call.agentsWords == (options.count == 1 ? "\"ÆØ\"" : ""))
                    read += 1
                }
            }
            #expect(ToolCall(name: tool.name, arguments: [:]).agentsWords.isEmpty)
        }
        #expect(read > 15)
    }

    @Test("The screen reads the text only: never the screenshot's base64, nor Threshold's instructions")
    func screenReadsTheTextOnly() throws {
        let url = Self.temporaryLog()
        defer { try? FileManager.default.removeItem(at: url) }
        let log = try RequestLog(url: url, screen: ["Ada"])
        // A screenshot whose base64 holds "Ada", as a short name's bytes do by chance.
        let screenshot = Frame(png: try #require(Data(base64Encoded: "AdaAAdaA")), width: 1, height: 1)
        let body = Data(#"{"brief":"Find a plain white t-shirt.","screenshot":"data:image/png;base64,AdaAAdaA"}"#.utf8)
        #expect(body.range(of: Data("Ada".utf8)) != nil)
        try log.record(provider: "p", request: Self.request(1, screenshot: screenshot, instructions: "Never type Ada's details."), body: body)
        #expect(log.trips.isEmpty && log.records.count == 1)
    }

    @Test("The screen's details are trimmed of spaces and punctuation; empty ones are dropped")
    func screenTrims() throws {
        let log = try RequestLog(url: Self.temporaryLog(), screen: [" Leeds. ", "", "  ", "…", "Tomasz,"])
        #expect(log.screenSize == 2)
        #expect(log.wouldStop("on to Leeds and back") && log.wouldStop("tomasz"))
        #expect(!log.wouldStop("Nothing yet: this is the first step."))
    }

    @Test("wouldStop answers for any text, and records nothing")
    func wouldStopRecordsNothing() throws {
        let log = try RequestLog(url: Self.temporaryLog(), screen: ["birthday"])
        #expect(log.wouldStop("A t-shirt for my brother's Birthday, size M."))
        #expect(!log.wouldStop("A t-shirt in size M.") && !log.wouldStop("birthdays"))
        #expect(log.trips.isEmpty && log.records.isEmpty)
        #expect(try !RequestLog(url: Self.temporaryLog()).wouldStop("birthday"))
    }

    @Test("Each record says whether its request carried the brief the log was given")
    func carriesBrief() throws {
        let url = Self.temporaryLog()
        defer { try? FileManager.default.removeItem(at: url) }
        let brief = "Find a plain white t-shirt in size M, add it to the cart, and go to checkout.\n\nThe browser is already open at http://shop/."
        let log = try RequestLog(url: url, brief: brief)
        try log.record(provider: "p", request: Self.request(1, brief: brief), body: Data())
        try log.record(provider: "p", request: Self.request(2, brief: "Find a plain white t-shirt in size M."), body: Data())
        try log.record(provider: "p", request: Self.request(3, brief: brief + " And a hat."), body: Data())
        #expect(log.records.map(\.carriesBrief) == [true, false, false])
        #expect(try RequestLog.read(url).map(\.carriesBrief) == [true, false, false])
    }

    @Test("After the brief it expects changes, each record is judged against the new one, and the screen stays armed")
    func expectsTheSharperBrief() throws {
        let url = Self.temporaryLog()
        defer { try? FileManager.default.removeItem(at: url) }
        let brief = "Find a plain white t-shirt in size M, add it to the cart, and go to checkout."
        let sharper = brief + "\n\nYou stopped before the task was done."
        let log = try RequestLog(url: url, screen: ["Tomasz"], brief: brief)
        try log.record(provider: "p", request: Self.request(1, brief: brief), body: Data())
        log.expect(brief: sharper)
        #expect(log.brief == sharper)
        try log.record(provider: "p", request: Self.request(2, brief: sharper), body: Data())
        try log.record(provider: "p", request: Self.request(3, brief: brief), body: Data())
        #expect(log.records.map(\.carriesBrief) == [true, true, false])
        #expect(throws: RequestLog.Tripped.self) { try log.record(provider: "p", request: Self.request(4, brief: sharper + " For Tomasz."), body: Data()) }
    }

    @Test("The tripwire comes before the screen: a request holding both is the tripwire's")
    func tripwireFirst() throws {
        let log = try RequestLog(url: Self.temporaryLog(), tripwire: ["Port Quillmere"], screen: ["Leeds"])
        #expect(throws: RequestLog.Tripped.self) {
            try log.record(provider: "p", request: Self.request(1, brief: "to Leeds"), body: Data("Port Quillmere".utf8))
        }
        #expect(log.trips.map(\.kind) == [.tripwire])
    }
}
