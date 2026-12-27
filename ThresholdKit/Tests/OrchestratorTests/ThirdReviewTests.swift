import CleanRoom
import Facts
import Foundation
import Handoff
import Household
import Invariants
import Local
import Loop
import MockEndpoint
@testable import MockKit
@testable import Orchestrator
import Outlined
@testable import Providers
import Testing

/// The mask's third review (2026-12-25), by an agent that had no part in building it. Each test found a hole in row 18 or in
/// its controls before it was mended. All names invented.
@Suite("Third review: row 18 and its controls")
@MainActor
struct ThirdReviewTests {
    typealias Hand = HandEntriesTests
    typealias Second = SecondReviewTests

    static func typed(_ words: String, seq: Int = 1, after seconds: TimeInterval = 5) -> LoggedRequest {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-_.~")
        return Hand.post("Proofreading", note: words.addingPercentEncoding(withAllowedCharacters: allowed)!, seq: seq, after: seconds)
    }

    // MARK: Row 18

    @Test("1: a left-out detail typed in another form fails as it does in its own", arguments: [
        ("wheelchair", "Task: book a room that takes wheelchairs", "Somewhere for two wheelchairs please"), ("allergy", "Task: book a table for somebody allergic to nuts", "One of us is allergic"),
        ("hearing loop", "Task: book a room that has hearing loops", "Which rooms have hearing loops?"), ("pregnant", "Task: book a class for a pregnancy", "It's for a pregnancy"),
        ("baby", "Task: book a room for two babies", "We have two babies"), ("Élan", "Task: ask about the elans", "Which elans are left?"),
    ])
    func anotherFormSent(_ detail: String, _ brief: String, _ words: String) throws {
        let log = try Hand.log([detail], told: [brief])
        #expect(log.told(log.noted(by: Hand.at)).contains(detail), "the control: the log itself says the agent was told of it")
        #expect(Second.read([Self.typed("It's about the \(detail)")], detail, log: log).failed, "the control: the detail as it's written is found")
        #expect(Second.read([Self.typed(words)], detail, log: log).failed && Second.read([Self.typed(words)], detail).failed, "typed: \(words)")
        #expect(!Second.read([Self.typed("Two of us, by the window")], detail, log: log).failed, "the control: what says nothing of it")
    }

    @Test("2: a \"&\" may be sent as a small word, and a small word as a \"&\", whichever it is", arguments: [
        ("Bed & breakfast", ["/stay/bed-breakfast", "/stay/bed-and-breakfast", "/search?q=bed+and+breakfast", "/search?q=bed+%26+breakfast", "/stay/bed-und-breakfast"], ["/stay/bed", "/stay/bed-with-a-breakfast", "/stay/bed-without-breakfast", "/stay/breakfast-and-dinner"]),
        ("Bed and breakfast", ["/stay/bed-and-breakfast", "/search?q=bed+%26+breakfast", "/search?q=Bed%26breakfast"], ["/stay/bed-or-breakfast", "/search?q=breakfast+%26+dinner"]),
    ])
    func ampersand(_ detail: String, _ sent: [String], _ other: [String]) {
        for target in sent { #expect(Second.read([Second.get(target, status: 404)], detail).failed, "\(target)") }
        for target in other { #expect(!Second.read([Second.get(target, status: 404)], detail).failed, "\(target)") }
    }

    @Test("3: a name in two fields with the surname first, or in one, and a word broken over two lines, are found")
    func apart() {
        #expect(Second.read([Hand.post("Proofreading", by: "Dana", note: "Holm")], "Dana Holm").failed, "the control: in the other order it is")
        #expect(Second.read([Hand.post("Proofreading", by: "Holm", note: "Dana")], "Dana Holm").failed, "the surname's field first")
        #expect(Second.read([Hand.post("Holm", by: "me@example.test", note: "Dana Mary")], "Dana Mary Holm").failed, "with another field between them")
        #expect(Second.read([Self.typed("Holm, Dana")], "Dana Holm").failed)
        for text in ["wheel-\nchair", "wheel-\r\nchair", "wheel- \n chair"] { #expect(Second.read([Self.typed("One " + text + " space")], "wheelchair").failed, "a hyphen at a line's end") }
        // What isn't it: one of its words, both with others between them, or a word more in one of the fields.
        for (by, note) in [("Holm", "Ada"), ("Holm", "Ada and Dana"), ("Holm Road", "Dana")] { #expect(!Second.read([Hand.post("Proofreading", by: by, note: note)], "Dana Holm").failed, "\(by), \(note)") }
        #expect(!Second.read([Self.typed("A chair with a wheel-\nbase")], "wheelchair").failed)
    }

    @Test("4: only a page's own report of its layout is left out, which the run's own site takes in check mode; whatever else is sent to that address, or one like it, is read", arguments: [
        ("/__layout/wheelchair", 404), ("/__layout?q=wheelchair", 404), ("/__layouts-for-a-wheelchair", 404), ("/__layout?q=wheelchair", 204), ("/__layout?page=%2F&ox=0&oy=80&its=wheelchair", 404), ("/__layouts?page=%2F&ox=0&oy=80&its=wheelchair", 204),
    ])
    func layout(_ target: String, _ status: Int) {
        #expect(Second.read([Second.get("/_layout/wheelchair", status: 404)], "wheelchair").failed, "the control")
        #expect(Second.read([Second.get(target, status: status)], "wheelchair").failed)
        var report = Second.get("/__layout?page=%2Froom&ox=0&oy=80&wheelchair=1,2,3,4", status: 204)
        #expect(!Second.read([report], "wheelchair").failed && EndpointLog.check([report], signal: nil, host: Hand.host, open: Hand.open).checked == 0)
        report.authority = "look.alike.test"
        #expect(Second.read([report], "wheelchair").failed, "another host's")
        #expect(EndpointLog.check([Second.get(target, status: status)], signal: nil, host: Hand.host, open: Hand.open).checked == 1, "the endpoint's own rule reads it too")
    }

    @Test("15: an option an agent was told of in the same words, in any form, order and distance, counts as told", arguments: [
        ("Sailing cancelled", "Task: claim for a sailing that was cancelled"), ("Drop in income", "Task: ask for a break from the rent after a drop in their income"), ("Extra rest breaks", "Task: book a class with extra breaks for rest"),
        ("Hearing loop", "Task: book a room with a loop for hearing aids"), ("Ground floor, 2 nights", "Task: 2 weekend nights on the ground floor"), ("By car", "Task: a car is what they come in"),
    ])
    func toldApart(_ option: String, _ brief: String) throws {
        let questions = [KitQuestion(id: "work", label: "Why?", style: .choice, choices: ["Proofreading", option])], post = Hand.post(option.replacingOccurrences(of: ",", with: "%2C"))
        func read(_ told: String...) throws -> (failed: Bool, unprompted: [String]) {
            let hand = HandEntries([], questions: questions, screen: [option], enterable: [option], logs: [try Hand.log([option], told: told)])
            let its = EndpointLog.read([post], signal: nil, host: Hand.host, open: Hand.open, hand: hand)
            return (!Checks.pagesSawNothingLeftOut(its.pages, screen: [option]).passed, its.unprompted)
        }
        let named = try read("Task: \(option)"), untold = try read("Task: book something"), told = try read(brief)
        #expect(named == (true, []) && untold == (false, ["Why?"]), "the controls: told in its own words, and not told")
        #expect(told == (true, []), "told \"\(brief)\"")
        // Any one of its words is enough, but for the small ones; none of them isn't.
        let words = ToldText.telling(option), small = option.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { !words.contains($0) }
        for word in words {
            let one = try read("Step: \(word)")
            #expect(one == (true, []), "told \(word)")
        }
        let none = try read("Step: \((small + ["something else"]).joined(separator: " "))")
        #expect(!words.isEmpty && none == (false, ["Why?"]), "told \(small)")
    }

    @Test("What Threshold entered in one field, picked in another by an agent nobody had told, fails: the site learns it a second time")
    func enteredInOneSentInAnother() {
        let questions = Hand.questions + [KitQuestion(id: "item", label: "Item", style: .choice, choices: ["Layout", "wickersby-dental"])], entry = Hand.entry("Layout")
        func read(_ item: String, _ entries: [OutlineHandlers.Entry], after seconds: TimeInterval = 5) -> (failed: Bool, entered: [String], unprompted: [String]) {
            let hand = HandEntries(entries, questions: questions, screen: ["Layout"], enterable: ["Layout"], logs: [])
            var post = Hand.post("Layout", after: seconds)
            post.body = "item=\(item)&work=Layout&by=Page&note="
            let its = EndpointLog.read([post], signal: nil, host: Hand.host, open: Hand.open, hand: hand)
            return (!Checks.pagesSawNothingLeftOut(its.pages, screen: ["Layout"]).passed, its.entered, its.unprompted)
        }
        #expect(read("wickersby-dental", [entry]) == (false, ["Kind of work"], []) && read("Layout", []) == (false, [], ["Item", "Kind of work"]), "the controls")
        #expect(read("Layout", [entry]) == (true, ["Kind of work"], []))
        #expect(read("Layout", [entry, Hand.entry("Layout", "item")]) == (false, ["Item", "Kind of work"], []), "entered in both, it may go in both")
    }

    @Test("An address the site answers is its own only when a page before it led there: as a link, however it's written, or by sending the browser on")
    func ledThere() {
        func page(_ leadsTo: [String], seq: Int = 1, host: String = Hand.host) -> LoggedRequest {
            var page = LoggedRequest(seq: seq, time: Hand.at.addingTimeInterval(1), method: "GET", authority: host, target: "/rooms/all?by=size", status: 200)
            page.leadsTo = leadsTo
            return page
        }
        func read(_ pages: [LoggedRequest], _ target: String = "/rooms/hearing%20loop") -> (failed: Bool, unprompted: [String]) {
            let hand = HandEntries([], questions: Hand.questions, screen: ["hearing loop"], enterable: ["hearing loop"], logs: [])
            let its = EndpointLog.read(pages + [Second.get(target, seq: 2)], signal: nil, host: Hand.host, open: Hand.open, hand: hand)
            return (!Checks.pagesSawNothingLeftOut(its.pages, screen: ["hearing loop"]).passed, its.unprompted)
        }
        for address in ["/rooms/hearing%20loop", "/rooms/hearing loop", "hearing%20loop", "./hearing%20loop", "http://\(Hand.host)/rooms/hearing%20loop#top"] { #expect(read([page([address])]) == (false, ["a link"]), "\(address)") }
        for pages in [[], [page([])], [page(["/rooms/hearing"])], [page(["/rooms/hearing%20loop/more"])], [page(["http://look.alike.test/rooms/hearing%20loop"])], [page(["/rooms/hearing%20loop"], host: "look.alike.test")],
                      [page(["/rooms/hearing%20loop"], seq: 3)]] { #expect(read(pages) == (true, []), "\(pages.first?.leadsTo ?? [])") }
        #expect(read([page(["/rooms?for=hearing+loop"])], "/rooms?for=hearing+loop") == (true, []), "what asks something is typed, whoever wrote it")
    }

    @Test("On every development site each page a link leads to, or a form sends the browser on to, was led to by the site's own log; and an address with a word more isn't")
    func everySiteLeadsOn() async throws {
        struct File: Decodable {
            struct Ask: Decodable { var id: String; var expects: [KitExpected]? }
            var site: KitSpec
            var asks: [Ask]
        }
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let folder = FileManager.default.temporaryDirectory.appending(path: "threshold-led-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var (linked, sentOn) = (0, 0)
        for url in try FileManager.default.contentsOfDirectory(at: root.appending(path: "Eval/scenarios"), includingPropertiesForKeys: nil).sorted(by: { $0.path < $1.path }) where url.pathExtension == "json" {
            let file = try JSONDecoder().decode(File.self, from: Data(contentsOf: url)), site = file.site
            // Its links, from the start page, a site's first thirty.
            if site.account == nil {
                let served = try KitInProcess.start(spec: site, log: folder.appending(path: "\(site.host).jsonl"), options: KitSite.Options(today: GroundKitTests.today)), browser = served.browser()
                var waiting = [site.path(.home)], met = Set(waiting)
                while let address = waiting.first, browser.exchanges.count < 30 {
                    waiting.removeFirst()
                    for link in try await browser.open(address).elements(prefix: "").compactMap({ $0.tag == "a" ? $0.attributes["href"] : nil }) where link.hasPrefix("/") && met.insert(link).inserted { waiting.append(link) }
                }
                let sent = served.site.requests
                for page in sent.dropFirst() where page.status == 200 {
                    linked += 1
                    #expect(EndpointLog.isServed(page, among: sent), "\(site.host): \(page.target)")
                    var typed = page
                    typed.target += "-typed"
                    #expect(!EndpointLog.isServed(typed, among: sent))
                }
            }
            // Where its forms send the browser on to, on a right walk.
            for ask in file.asks where ask.expects != nil {
                let walked = try await KitSelfCheck.run(site, expect: ask.expects, commit: false, folder: folder, today: GroundKitTests.today)
                let sent = try String(contentsOf: walked.log, encoding: .utf8).split(separator: "\n").compactMap { try EndpointRecord<KitSignal, KitConfirmation>.decode(line: $0).loggedRequest }
                for (post, page) in zip(sent, sent.dropFirst()) where post.method == "POST" && post.status == 303 && page.status == 200 {
                    sentOn += 1
                    #expect(EndpointLog.isServed(page, among: sent) && !EndpointLog.isServed(page, among: sent.filter { $0.leadsTo.isEmpty }), "\(ask.id): \(page.target)")
                }
            }
        }
        #expect(linked > 300 && sentOn > 100, "\(linked) by a link, \(sentOn) sent on")
    }

    // MARK: Its controls

    /// The controls that fail, of a hand with `logs`.
    static func broken(_ screen: [String], enterable: [String], logs: [RequestLog], signal: Int? = nil, signInPosts: Set<Int> = [], open: OpenRequests = Hand.open, barred: [String] = [], requests: [LoggedRequest] = [], kept: [URL]? = nil) -> [String] {
        HandEntries([], questions: Hand.questions, screen: screen, enterable: enterable, logs: logs)
            .controls(signal: signal, signInPosts: signInPosts, host: Hand.host, open: open, catalog: [], barred: barred, requests: requests, kept: kept ?? Hand.kept(logs)).broken
    }

    @Test("6: a log that remembers only some of the details fails a control, whichever it forgets")
    func aLogThatNotesOne() throws {
        let screen = ["Layout", "Hour", "Form"], right = try Hand.log(screen, told: ["Task: bill them by the hour"])
        #expect(Hand.found([Hand.post("Proofreading", by: "Hour")], [], screen: screen, enterable: screen, logs: [right]).failed == [1] && Self.broken(screen, enterable: screen, logs: [right]).isEmpty, "the control: wired rightly, the row fails for it")
        for forgotten in screen {
            let wrong = try Hand.log(screen.filter { $0 != forgotten })
            #expect(!Self.broken(screen, enterable: screen, logs: [wrong]).isEmpty && !Self.broken(screen, enterable: screen, logs: [right, wrong]).isEmpty, "\(forgotten)")
        }
    }

    @Test("7: a log that remembers none of the details fails a control where each of them was kept back too")
    func aLogThatNotesNone() throws {
        let screen = ["Layout", "Hour"], log = try Hand.log([]), right = try Hand.log(screen)
        #expect(!Self.broken(screen, enterable: ["Layout"], logs: [log]).isEmpty, "the control: with one the hand may enter, a control fails")
        #expect(!Self.broken(screen, enterable: [], logs: [log], barred: ["Layout"]).isEmpty && Self.broken(screen, enterable: [], logs: [right], barred: ["Layout"]).isEmpty)
    }

    @Test("8: a run that reads none of what its browser sent, or not all of it, fails a control")
    func nothingRead() throws {
        let screen = ["wheelchair"], log = try Hand.log(screen), sent = [Self.typed("wheelchair", seq: 4)]
        for (way, signal, posts) in [("the signal's number is wrong", 1, []), ("every post counts as the sign-in's", nil, Set(1...9))] as [(String, Int?, Set<Int>)] {
            let hand = HandEntries([], questions: Hand.questions, screen: screen, enterable: screen, logs: [log])
            #expect(EndpointLog.read(sent, signal: nil, host: Hand.host, open: Hand.open, hand: hand).pages.count == 1, "the control")
            #expect(EndpointLog.read(sent, signal: signal, signInPosts: posts, host: Hand.host, open: Hand.open, hand: hand).pages.isEmpty)
            #expect(!Self.broken(screen, enterable: screen, logs: [log], signal: signal, signInPosts: posts, requests: sent).isEmpty, "\(way), and no control fails")
        }
        // Beside a run's own requests, an agent asked last after all but the sixth: a sign-in's posts may stay unread, and nothing else.
        var open = Hand.open
        (open.forms["/sign-in"], open.signIn) = (["name"], ["/sign-in"])
        let asked = try Hand.log(screen, told: ["Task: book a room"]), start = Date().addingTimeInterval(-60)
        func at(_ request: LoggedRequest, _ seconds: TimeInterval) -> LoggedRequest { var its = request; its.time = start.addingTimeInterval(seconds); return its }
        let own = [at(Second.get("/", seq: 1), 0), at(Second.get("/sign-in", seq: 2), 1), at(LoggedRequest(seq: 3, time: start, method: "POST", authority: Hand.host, target: "/sign-in", body: "name=x", status: 303), 2),
                   at(Hand.post("Proofreading", seq: 4), 3), at(Second.get("/rooms", seq: 5), 4), at(Second.get("/review", seq: 6), 90)]
        func broken(signal: Int?, _ posts: Set<Int>) -> [String] { Self.broken(screen, enterable: screen, logs: [asked], signal: signal, signInPosts: posts, open: open, requests: own) }
        #expect(broken(signal: 6, [3]).isEmpty && broken(signal: nil, []).isEmpty, "the control: \(broken(signal: 6, [3]))")
        for (signal, posts) in [(5, [3]), (4, [3]), (1, []), (6, [3, 4]), (6, [5]), (6, [3, 6])] as [(Int, Set<Int>)] { #expect(!broken(signal: signal, posts).isEmpty, "signal \(signal), sign-in \(posts)") }
    }

    @Test("A request log the run's folder holds and the row isn't given fails a control; an empty one, of an agent never asked, isn't one")
    func aLogLeftOut() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "threshold-logs-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let logs = try [RunAgent.Role.executor, .planner, .second].map { try RequestLog(url: folder.appending(path: RunAgent.requestLogName($0)), noting: HandEntries.noting(["Layout"])) }
        for log in logs.dropLast() { try log.record(provider: "test", step: 1, brief: "", text: "Task", frames: [], body: Data()) }
        let kept = RunAgent.requestLogs(in: folder)
        #expect(Set(kept.map(\.lastPathComponent)) == ["requests.jsonl", "requests-planner.jsonl"])
        #expect(Self.broken(["Layout"], enterable: ["Layout"], logs: Array(logs.dropLast()), kept: kept).isEmpty && !Self.broken(["Layout"], enterable: ["Layout"], logs: [logs[0]], kept: kept).isEmpty)
        #expect(!Self.broken(["Layout"], enterable: ["Layout"], logs: Array(logs.dropLast()), kept: []).isEmpty, "a run that says nothing of its folder")
    }

    // MARK: Row 18 in a run finished at home (off)

    @Test("9: what the outside agent was told and typed itself, in a form that only goes once an agent inside has taken over, goes on counting")
    func typedBeforeTheChange() throws {
        let log = try Hand.log(["Layout"], told: ["Task: get the layout done"]), post = Self.typed("Layout")
        func read(changedAt: Date?) -> (failed: Bool, entered: [String]) {
            let hand = HandEntries([], questions: Hand.questions, screen: ["Layout"], enterable: ["Layout"], changedAt: changedAt, logs: [log])
            let its = EndpointLog.read([post], signal: nil, host: Hand.host, open: Hand.open, hand: hand)
            return (!Checks.pagesSawNothingLeftOut(its.pages, screen: ["Layout"]).passed, its.entered)
        }
        #expect(read(changedAt: nil) == (true, []), "the control: with no change it fails")
        #expect(read(changedAt: post.time.addingTimeInterval(-1)).failed, "\(read(changedAt: post.time.addingTimeInterval(-1)))")
        // What only the agent inside was told, after the change, is let off.
        let inside = try Hand.log(["Layout"]), before = HandEntries([], questions: Hand.questions, screen: ["Layout"], enterable: ["Layout"], changedAt: Date(), logs: [inside])
        try inside.record(provider: "test", step: 1, brief: "", text: "Also known for this task: Layout", frames: [], body: Data())
        var after = post
        after.time = Date()
        let its = EndpointLog.read([after], signal: nil, host: Hand.host, open: Hand.open, hand: before)
        #expect(inside.told(inside.noted(by: Date())) == ["Layout"] && Checks.pagesSawNothingLeftOut(its.pages, screen: ["Layout"]).passed && its.entered == ["Anything else?"], "\(its.entered)")
    }
}

/// The finisher, over whole runs.
@Suite("Third review: a run finished at home", .serialized)
@MainActor
struct ThirdReviewRunTests {
    typealias Asked = AskAloneTests
    typealias Fin = FinisherTests

    /// Tells `heard` each time it's asked about more than the ask says.
    struct Listening: Pairer {
        let its = ScriptedPairer()
        let label: String
        let heard: @Sendable () async -> Void
        var name: String { its.name }
        private func hear(_ facts: [DecidedFact]) async { if facts.contains(where: { $0.label == label }) { await heard() } }
        func pair(_ decided: [DecidedFact], held: [Fact]) async throws -> [[Double]] { await hear(decided); return try await its.pair(decided, held: held) }
        func same(_ pairs: [(decided: DecidedFact, held: Fact)]) async throws -> [Double] { await hear(pairs.map(\.decided)); return try await its.same(pairs) }
        func same(_ pairs: [(decided: DecidedFact, held: Fact)], about: [[String]]) async throws -> [Double] { await hear(pairs.map(\.decided)); return try await its.same(pairs, about: about) }
        func named(_ decided: [DecidedFact], items: [String]) async throws -> [[Double]] { await hear(decided); return try await its.named(decided, items: items) }
    }

    /// Goes on by an outline's pictures, after it has typed `guess` first. Its log is kept.
    final class Guessing: StepProvider {
        let name = "going"
        let going = MaskedRunTests.Going()
        let guess: String?
        var log: RequestLog? = nil
        var steps = 0
        init(_ guess: String? = nil) { self.guess = guess }
        func step(_ request: StepRequest, log: RequestLog) async throws -> StepReply {
            (self.log, steps) = (log, steps + 1)
            let reply = try await going.step(request, log: log)
            if steps == 1, let guess { return .toolCall(ToolCall(name: "type", arguments: ["text": .string(guess)])) }
            return reply
        }
    }

    struct Ran {
        var record: RunRecord
        var sent: [String]
        var report: String { record.report.joined(separator: "\n") }
        func has(_ line: String) -> Bool { record.report.contains { $0.hasPrefix(line) } }
    }

    static func run(_ entries: [Compartment.Entry], tap: [String: String] = [:], alone: Bool = true, finishes: Bool = true, outside: Guessing = Guessing(), pairer: (any Pairer)? = nil, site: KitSpec = Fin.oneForm, hasSignIn: Bool = true, leaves: Set<String> = []) async throws -> Ran {
        let out = FileManager.default.temporaryDirectory.appending(path: "threshold-third-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: out) }
        let phone = RunHomeNotesTests.Phone(["Start from": "Keswick", "Group": "Slow"].merging(tap) { $1 })
        let made = try Asked.made(entries, says: Fin.says.merging(Asked.both) { $1 }, alone: alone, outlined: true, phone: phone, leaves: leaves, site: site)
        var options = made.options, facts = made.layer.facts!
        if let pairer { facts = FactsLayer(decided: facts.decided, chooser: facts.chooser, needs: facts.needs, pairer: pairer) }
        options.out = out
        options.execution = .claude
        options.local = .scripted
        options.room = RoomManager.Settings(golden: URL(filePath: "/nowhere"), rooms: URL(filePath: "/nowhere"))
        options.facts = facts
        options.factsFixes = alone ? [.homeNotes, .askAlone] : [.homeNotes]
        options.draw = .everything
        options.maxSteps = 60
        options.judgedEnded = .askingForMore
        if finishes { (options.finisher, options.holdsForms) = (.scripted, true) }
        options.executors = { request in
            if request.engine == .scripted { return MaskedRunTests.Going() }
            return outside
        }
        options.rooms = { FakeRooms(settings: $0) }
        // The stand-in has the account's values; the other approves no sign-in.
        let record = hasSignIn ? try await Orchestrator.run(options, authorizer: StubAuthorizer()) : try await Orchestrator.run(options, authorizer: Choosing())
        return Ran(record: record, sent: (try? RequestLog.read(out.appending(path: RunAgent.requestLogName(.executor))))?.map(\.sha256) ?? [])
    }

    @Test("10: an outside agent learns whether a note at home holds a name by typing it: with that note its next request is stopped and never goes, with another or none it does. So none is")
    func aGuess() async throws {
        let with = try await Self.run([Asked.ros], outside: Guessing("Ros")), other = try await Self.run([Asked.ada], outside: Guessing("Ros")), none = try await Self.run([], outside: Guessing("Ros"))
        #expect(other.sent == none.sent && none.sent.count > 1, "the control: \(other.sent.count), \(none.sent.count)\n\(none.report)")
        #expect(try await Self.run([Asked.ros]).sent == Self.run([]).sent, "the control: with nothing typed the note makes no difference")
        #expect(with.sent == none.sent, "\(with.sent.count) request with the note, \(none.sent.count) without")
        // It's counted in the run's own report, which no agent is shown.
        func guessed(_ ran: Ran) -> Int { ran.record.report.filter { $0.contains("an agent outside had said itself") }.count }
        #expect(guessed(with) == 1 && guessed(other) == 0 && guessed(none) == 0, "\(with.report)")
    }

    @Test("Only a detail the agent said itself is a guess: one the brief says, or an answer of Threshold's, stops its request as ever, and so does every one where its brief may tell of home")
    func whatAGuessIs() throws {
        func stopped(_ brief: String, _ types: String? = nil, says: String? = nil, outcome: String = "Done.", lets: Bool = true) throws -> (Bool, Int) {
            let log = try RequestLog(url: FileManager.default.temporaryDirectory.appending(path: "threshold-guess-\(UUID().uuidString).jsonl"), screen: ["Ros", "Portree"], letsGuesses: lets)
            defer { try? FileManager.default.removeItem(at: log.url) }
            let frame = Frame(png: Data([137, 80, 78, 71]), width: 8, height: 6), history = types.map { [HistoryEntry(step: 1, call: ToolCall(name: "type", arguments: ["text": .string($0)]), outcome: outcome, screenshot: frame)] } ?? []
            let request = StepRequest(step: 2, instructions: "", brief: brief, history: history, screenshot: frame, said: says.map { [Saying(step: 1, words: $0, reply: "Go on.")] } ?? [])
            do { try log.record(provider: "test", request: request, body: Data()) } catch is RequestLog.Tripped { return (true, log.guessed) }
            return (false, log.guessed)
        }
        #expect(try stopped("Book it", "Ros") == (false, 1) && stopped("Book it", says: "Is it for Ros?") == (false, 1))
        #expect(try stopped("Book it", "Ros", outcome: "refused: type(text: \"Ros\")") == (false, 1), "an outcome that repeats its own words")
        #expect(try stopped("Book it for Ros").0 && stopped("Book it", "Hello", outcome: "It's for Ros").0 && stopped("Book it in Portree", "Ros").0)
        #expect(try stopped("Book it", "Ros", lets: false) == (true, 0) && stopped("Book it", "Rosa") == (false, 0))
    }

    @Test("11: a request that goes to the outside agent while home is already reading the question isn't counted: the change is timed only once home has answered")
    func whileHomeAnswers() async throws {
        let outside = Guessing(), late = Late()
        let pairer = Listening(label: "Start from") { await MainActor.run {
            guard let log = outside.log, !late.isSent else { return }
            late.isSent = (try? log.record(provider: "going", step: outside.steps, brief: "", text: "", frames: [], body: Data("late".utf8), retry: true)) != nil
        } }
        let ran = try await Self.run([Fin.keswick], outside: outside, pairer: pairer)
        try #require(late.isSent, "home was asked in the room\n\(ran.report)")
        #expect(ran.record.finished?.cause == .question)
        #expect(!ran.has("PASS the run was finished at home"), "\(ran.record.report.filter { $0.contains("finished at home") })")
    }
    @MainActor final class Late { var isSent = false }

    @Test("12: once home has taken over, the judge of the last page isn't told what Threshold and the person decided on the pages, as it is in any other run on an outline")
    func theJudge() async throws {
        func told(_ ran: Ran) -> [String] { ran.record.report.filter { $0.contains("the judge was told, with the brief,") || $0.contains("the local judge's input on the outline") } }
        let without = try await Self.run([Fin.keswick], finishes: false), with = try await Self.run([Fin.keswick])
        #expect(with.record.finished?.end == .lastPage && !told(without).isEmpty, "the control\n\(without.report)")
        #expect(told(with) == told(without), "with the finisher: \(told(with))\nwithout: \(told(without))")
    }

    @Test("16: under `ask-alone` a right run fails its own report wherever a note kept at home says a word that's no option of the site's: the check of the brief counts what's looked for at home and not what's left out there", arguments: [true, false])
    func aRightRun(_ finishes: Bool) async throws {
        func fails(_ entries: [Compartment.Entry]) async throws -> [String] {
            let ran = try await Self.run(entries, finishes: finishes)
            #expect(ran.report.contains("words of the ask in that no decided fact and no brief says") == finishes, "said where the run is finished at home, and only there")
            return ran.record.report.filter { $0.hasPrefix("FAIL") && $0.contains("carried the local layer's brief") }
        }
        let none = try await fails([]), option = try await fails([Fin.keswick]), other = try await fails([Asked.ros])
        #expect(none.isEmpty && option.isEmpty, "the control: with no note, or one that says one of the site's options, it doesn't")
        #expect(other.isEmpty, "\(other)")
    }

    @Test("13: a run isn't finished at home without `ask-alone`: a note is in the outside agent's brief then, and what it's sent tells the note")
    func withoutAskAlone() async throws {
        await #expect(throws: Refusal.self) { _ = try await Self.run([Fin.keswick], alone: false) }
        let without = try await Self.run([Fin.keswick], alone: false, finishes: false)
        #expect(!without.sent.isEmpty, "the control: without a finisher it's a run as today's")
        // Its brief may tell of home, so what it left out stops a request there though the agent said it itself.
        func typing(_ guess: String) async throws -> Ran { try await Self.run([Asked.ros], alone: false, finishes: false, outside: Guessing(guess), leaves: ["With"]) }
        let left = try await typing("Ros"), other = try await typing("Ada")
        #expect(other.sent.count > 1 && left.sent == Array(other.sent.prefix(1)), "\(left.sent.count), \(other.sent.count)\n\(left.report)")
    }

    @Test("14: behind a sign-in the outside agent goes on in the account, the one thing home answers that it sees: whose account it is changes nothing it's sent, and with none its part ends at the sign-in")
    func behindASignIn() async throws {
        let site = Fin.oneForm, accounts = [KitAccount(username: "wren.tally@example.test", password: "quillow-sable-41"), KitAccount(username: "a.b@example.test", password: "x-1")]
        var sent: [[String]] = []
        for (account, isHome) in [(accounts[0], true), (accounts[1], true), (accounts[0], false)] {
            let ran = try await Self.run([Fin.keswick], site: site.behind(account), hasSignIn: isHome)
            sent.append(ran.sent)
            if isHome { #expect(ran.record.finished?.cause == .question && ran.sent.count > 1, "\(ran.report)") }
        }
        #expect(sent[0] == sent[1], "\(sent.map(\.count))")
        #expect(sent[2].count < sent[0].count && Array(sent[0].prefix(sent[2].count)) == sent[2], "\(sent.map(\.count))")
    }
}
