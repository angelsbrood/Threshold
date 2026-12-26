import Foundation
import Invariants
import MockEndpoint
import MockKit
@testable import Orchestrator
import Outlined
import Providers
import Testing

/// Milestone 9, the mask (the planner, 2026-12-25, after pennyquill-invoices-a1, whose row 18 failed for an option
/// Threshold's own hand had chosen): a detail that stayed home reaches the site only as Threshold's own answer.
@Suite("What Threshold's own hand entered, in row 18")
struct HandEntriesTests {
    typealias Entry = OutlineHandlers.Entry
    static let host = "pennyquill.threshold.test", at = Date().addingTimeInterval(86_400)
    static let questions = [KitQuestion(id: "work", label: "Kind of work", style: .choice, choices: ["Proofreading", "Layout"]), KitQuestion(id: "by", label: "Billed by", style: .choice, choices: ["Page", "Hour"]),
                            KitQuestion(id: "note", label: "Anything else?", style: .text)]
    static let open = OpenRequests(forms: ["/answers": ["item", "work", "by", "note"]], queries: ["/search": ["q"]], formWords: "the answers", summary: "forms only the answers")

    static func post(_ work: String, by: String = "Page", note: String = "", to path: String = "/answers", host: String = host, seq: Int = 1, after seconds: TimeInterval = 5) -> LoggedRequest {
        let fields = [("item", "wickersby-dental"), ("work", work), ("by", by), ("note", note)].map { "\($0.0)=\($0.1.replacingOccurrences(of: " ", with: "+"))" }
        return LoggedRequest(seq: seq, time: at.addingTimeInterval(seconds), method: "POST", authority: host, target: path, body: fields.joined(separator: "&"))
    }
    static func entry(_ value: String, _ name: String = "work", form: String = "/answers", by: OutlineHandlers.Decider = .code) -> Entry { Entry(place: .field(form: form, name: name), value: value, by: by, at: at) }

    /// An agent's request log, which notes `screen` as a run's does, once it has sent a request for each text of `told`, today.
    static func log(_ screen: [String], told: [String] = [], stops: [String] = []) throws -> RequestLog {
        let url = FileManager.default.temporaryDirectory.appending(path: "threshold-hand-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: url) }
        let log = try RequestLog(url: url, screen: stops, noting: HandEntries.noting(screen))
        for text in told { try log.record(provider: "test", step: 1, brief: "", text: text, frames: [], body: Data()) }
        return log
    }

    /// `requests`, after a page of the site's own that led to each address they ask for.
    static func led(_ requests: [LoggedRequest]) -> [LoggedRequest] {
        var page = LoggedRequest(seq: 0, time: at, method: "GET", authority: host, target: "/", status: 200)
        page.leadsTo = requests.filter { $0.method == "GET" }.map(\.target)
        return [page] + requests
    }

    /// What row 18 finds of `requests`, with `entries` on record: the requests that fail, and what's let off and counted.
    static func found(_ requests: [LoggedRequest], _ entries: [Entry], codes: Set<OutlineHandlers.Code> = [], screen: [String] = ["layout", "Hour", "mum"], enterable: [String] = ["Layout", "hour"],
                      logs: [RequestLog] = []) -> (failed: [Int], entered: [String], unprompted: [String]) {
        let hand = HandEntries(entries, codes: codes, questions: questions, screen: screen, enterable: enterable, logs: logs)
        let read = EndpointLog.read(led(requests), signal: nil, host: host, open: open, hand: hand)
        let verdict = Checks.pagesSawNothingLeftOut(read.pages, screen: screen)
        return (requests.map(\.seq).filter { seq in verdict.violations.contains { $0.hasPrefix("request \(seq) ") } }, read.entered, read.unprompted)
    }

    @Test("What the hand entered goes to the site, once, and is counted by the question's own label; without the record the same request fails, as before")
    func itsOwnAnswer() {
        #expect(Self.found([Self.post("Layout", by: "Hour")], [Self.entry("Layout"), Self.entry("Hour", "by")]) == ([], ["Kind of work", "Billed by"], []))
        #expect(!Checks.pagesSawNothingLeftOut(EndpointLog.pages([Self.post("Layout")], signal: nil, host: Self.host, open: Self.open), screen: ["layout"]).passed)
        // What nobody left out isn't let off or counted: there's nothing to say of it.
        #expect(Self.found([Self.post("Proofreading")], [Self.entry("Proofreading")]) == ([], [], []))
        // A box's answer, and a link's address.
        #expect(Self.found([Self.post("Proofreading", note: "Layout")], [Self.entry("Layout", "note")]) == ([], ["Anything else?"], []))
        let link = Entry(place: .link, value: "/work/layout%20only?by=page", by: .localLayer, at: Self.at)
        func get(_ target: String) -> LoggedRequest { LoggedRequest(seq: 1, time: Self.at.addingTimeInterval(1), method: "GET", authority: Self.host, target: target) }
        #expect(Self.found([get("/work/layout%20only?by=page")], [link]) == ([], ["a link"], []))
        for other in ["/work/layout%20only?by=hour", "/work/layout%20only", "/work/layout%20only/more?by=page"] { #expect(Self.found([get(other)], [link]) == ([1], [], []), "\(other)") }
    }

    @Test("Any other way fails: another field, more than was entered, a query, a second time, before it, another host, a field or an option the site doesn't have")
    func anyOtherWay() {
        let mine = [Self.entry("Layout")]
        #expect(Self.found([Self.post("Layout", note: "layout for my mum")], mine) == ([1], ["Kind of work"], []))
        #expect(Self.found([Self.post("Proofreading", note: "Layout")], mine) == ([1], [], []), "what it entered in one field is typed in another")
        #expect(Self.found([Self.post("Layout only")], mine) == ([1], [], []) && Self.found([Self.post("layout")], mine) == ([1], [], []), "that value, whole and as it was entered")
        #expect(Self.found([Self.post("Layout"), Self.post("Layout", seq: 2, after: 9)], mine) == ([2], ["Kind of work"], []))
        #expect(Self.found([Self.post("Layout"), Self.post("Layout", seq: 2, after: 9)], mine + mine) == ([], ["Kind of work", "Kind of work"], []), "entered twice, it may go twice")
        #expect(Self.found([Self.post("Layout", after: -1)], mine) == ([1], [], []))
        #expect(Self.found([Self.post("Layout", host: "look.alike.test")], mine) == ([1], [], []))
        #expect(Self.found([Self.post("Layout", to: "/other")], [Self.entry("Layout", form: "/other")]) == ([1], [], []), "no form of the site's goes there")
        #expect(Self.found([Self.post("Layout only")], [Self.entry("Layout only")]) == ([1], [], []), "the site offers no such option")
        let query = LoggedRequest(seq: 1, time: Self.at.addingTimeInterval(1), method: "GET", authority: Self.host, target: "/answers?work=Layout")
        #expect(Self.found([query], mine) == ([1], [], []))
        let search = LoggedRequest(seq: 1, time: Self.at.addingTimeInterval(1), method: "GET", authority: Self.host, target: "/search?q=Layout")
        #expect(Self.found([search], mine + [Self.entry("Layout", "q", form: "/search")]) == ([1], [], []), "a search is the agent's to type")
        // A link it followed is the site's own: the same address of another host's isn't.
        for (host, failed) in [(Self.host, false), ("look.alike.test", true)] {
            let link = LoggedRequest(seq: 1, time: Self.at.addingTimeInterval(1), method: "GET", authority: host, target: "/work/layout", status: 200)
            #expect(Self.found([link], [Entry(place: .link, value: "/work/layout", by: .code, at: Self.at)]) == (failed ? [1] : [], failed ? [] : ["a link"], []), "\(host)")
        }
    }

    @Test("What was kept back on purpose goes only by the person's own tap, wherever the hand puts it")
    func keptBack() {
        #expect(Self.found([Self.post("Layout")], [Self.entry("Layout")], enterable: []) == ([1], [], []))
        #expect(Self.found([Self.post("Layout")], [Self.entry("Layout", by: .localLayer)], enterable: ["Hour"]) == ([1], [], []))
        #expect(Self.found([Self.post("Layout")], [Self.entry("Layout", by: .person)], enterable: []) == ([], ["Kind of work"], []))
        // In another form it's the same detail.
        #expect(Self.found([Self.post("Proofreading", note: "Layouts")], [Self.entry("Layouts", "note")]) == ([], ["Anything else?"], []) && Self.found([Self.post("Proofreading", note: "Layouts")], [Self.entry("Layouts", "note")], enterable: []) == ([1], [], []))
        // A word that may be entered carries no other in with it.
        #expect(Self.found([Self.post("Proofreading", note: "Layout for mum")], [Self.entry("Layout for mum", "note")]) == ([1], [], []))
    }

    @Test("What the hand entered and the site then sends somewhere else fails, and isn't taken for the agent's own pick; so does what was kept back, entered in another field")
    func sentOn() {
        let open = OpenRequests(forms: ["/draft": ["work"], "/answers": ["item", "work", "by", "note"]], queries: [:], formWords: "", summary: "")
        func found(_ entries: [Entry], enterable: [String] = ["Layout"]) -> (pages: [Int], entered: [String], unprompted: [String]) {
            let hand = HandEntries(entries, questions: Self.questions, screen: ["Layout"], enterable: enterable, logs: [])
            let draft = LoggedRequest(seq: 1, time: Self.at.addingTimeInterval(2), method: "POST", authority: Self.host, target: "/draft", body: "work=Layout")
            let read = EndpointLog.read([draft, Self.post("Layout", seq: 2)], signal: nil, host: Self.host, open: open, hand: hand)
            return (read.pages.filter { page in !Checks.pagesSawNothingLeftOut([page], screen: ["Layout"]).passed }.map(\.seq), read.entered, read.unprompted)
        }
        #expect(found([Self.entry("Layout", form: "/draft")]) == ([2], ["Kind of work"], []))
        #expect(found([Self.entry("Layout", form: "/draft")], enterable: []) == ([1, 2], [], []), "kept back, at neither")
        #expect(found([Self.entry("Layout", "note")], enterable: []) == ([1, 2], [], []) && found([Self.entry("Layout", "note")]) == ([1, 2], [], []), "what may go in one field, picked in another")
    }

    @Test("An option nobody entered is the agent's own pick only while no request to an agent had told of it: told before it's sent, it fails, whichever agent was told; told after, it's counted")
    func told() throws {
        let log = try Self.log(["Layout"], told: ["Get the invoices done"]), other = try Self.log(["Layout"], told: ["Get the invoices' layout done"])
        func found(_ logs: [RequestLog], at time: Date = Self.at) -> (failed: Bool, unprompted: [String]) {
            var post = Self.post("Layout")
            post.time = time
            let its = Self.found([post], [], screen: ["Layout"], logs: logs)
            return (its.failed == [1], its.unprompted)
        }
        #expect(found([log]) == (false, ["Kind of work"]))
        #expect(found([log, other]) == (true, []) && found([other]) == (true, []) && found([other], at: Date().addingTimeInterval(-60)) == (false, ["Kind of work"]))
    }

    @Test("A detail is read in an address however a site writes it, encoded up to three times over: a link of the site's own that nobody told is counted and named, one an agent had been told fails, and so does any the site didn't serve or that asks something")
    func addresses() throws {
        let told = try Self.log(["hearing loop"], told: ["A room with a hearing loop"])
        func read(_ target: String, status: Int? = 200, logs: [RequestLog] = [], catalog: [String] = []) -> (failed: Bool, unprompted: [String]) {
            let get = LoggedRequest(seq: 1, time: Self.at.addingTimeInterval(1), method: "GET", authority: Self.host, target: target, status: status)
            let hand = HandEntries([], questions: Self.questions, screen: ["hearing loop"], enterable: ["hearing loop"], catalog: catalog, logs: logs)
            let read = EndpointLog.read(Self.led([get]), signal: nil, host: Self.host, open: Self.open, hand: hand)
            return (!Checks.pagesSawNothingLeftOut(read.pages, screen: ["hearing loop"], catalog: catalog).passed, read.unprompted)
        }
        for target in ["/access/hearing-loop", "/access/Hearing_Loop", "/access/hearing+loop", "/access/hearing%20loop", "/access/hearing%2520loop", "/access/hearing%252520loop", "/access/100%/hearing-loop", "/access/hearingloop"] {
            #expect(read(target) == (false, ["a link"]), "\(target)")
            #expect(read(target, logs: [told]) == (true, []) && read(target, status: 404) == (true, []) && read(target, status: nil) == (true, []), "\(target)")
            #expect(read("/search?q=" + target) == (true, []), "\(target)")
            // What the site's own catalog names isn't looked for, so it isn't counted either.
            #expect(read(target, catalog: ["Hearing loop, front row"]) == (false, []), "\(target)")
        }
        #expect(read("/access/hearings-loops") == (false, ["a link"]) && read("/access/hearings-loops", logs: [told]) == (true, []), "in another form")
        #expect(read("/access/hearing%25252520loop") == (false, []) && read("/access/shearing-loop") == (false, []))
    }

    @Test("Where the site sends a code for its option the row reads the option's own words, whoever picked it: the hand's is let off once, and kept back on purpose it fails; the agent's own is counted while nobody told it of the option, and fails once someone had")
    func codes() throws {
        var questions = Self.questions
        questions[0].choices = ["1", "2"]
        let codes: Set = [OutlineHandlers.Code(field: "work", value: "1", words: "Proofreading"), OutlineHandlers.Code(field: "work", value: "2", words: "Layout")], told = try Self.log(["Layout"], told: ["Choose Layout"])
        func found(_ requests: [LoggedRequest], _ entries: [Entry], enterable: [String] = ["Layout"], codes: Set<OutlineHandlers.Code> = [], logs: [RequestLog] = []) -> (failed: Bool, entered: [String], unprompted: [String]) {
            let hand = HandEntries(entries, codes: codes, questions: questions, screen: ["Layout"], enterable: enterable, logs: logs)
            let read = EndpointLog.read(Self.led(requests), signal: nil, host: Self.host, open: Self.open, hand: hand)
            return (!Checks.pagesSawNothingLeftOut(read.pages, screen: ["Layout"]).passed, read.entered, read.unprompted)
        }
        func entry(by: OutlineHandlers.Decider = .code) -> Entry { Entry(place: .field(form: "/answers", name: "work"), value: "2", shown: "Layout", by: by, at: Self.at) }
        for codes in [[], codes] {
            #expect(found([Self.post("2")], [entry()], codes: codes) == (false, ["Kind of work"], []))
            #expect(found([Self.post("2"), Self.post("2", seq: 2, after: 9)], [entry()], codes: codes) == (true, ["Kind of work"], []), "a second time, as the words would")
            #expect(found([Self.post("2")], [entry()], enterable: [], codes: codes) == (true, [], []) && found([Self.post("2")], [entry(by: .person)], enterable: [], codes: codes) == (false, ["Kind of work"], []))
        }
        #expect(found([Self.post("2")], [], codes: codes) == (false, [], ["Kind of work"]) && found([Self.post("2")], [], codes: codes, logs: [told]) == (true, [], []))
        #expect(found([Self.post("1")], [], codes: codes, logs: [told]) == (false, [], []) && found([Self.post("1", by: "2")], [], codes: codes, logs: [told]) == (false, [], []), "another option's code, or another field's")
        // A link says no more than its address, but for one that leads to what was kept back.
        let link = Entry(place: .link, value: "/w/2", shown: "Layout only", by: .code, at: Self.at), get = LoggedRequest(seq: 1, time: Self.at.addingTimeInterval(1), method: "GET", authority: Self.host, target: "/w/2", status: 200)
        #expect(found([get], [link]) == (false, ["a link"], []) && found([get, get], [link]) == (false, ["a link"], []) && found([get], [link], enterable: []) == (true, [], []))
    }

    @Test("An option of the site's own that Threshold never entered is counted and named, not failed: nobody told the agent. Typed, it fails")
    func unprompted() {
        #expect(Self.found([Self.post("Layout")], []) == ([], [], ["Kind of work"]))
        #expect(Self.found([Self.post("Proofreading", note: "Layout")], []) == ([1], [], []))
        #expect(Self.found([Self.post("Layout"), Self.post("Layout", seq: 2, after: 9)], [Self.entry("Hour", "by")]) == ([], [], ["Kind of work", "Kind of work"]))
    }

    @Test("The option an item is picked with is the site's own choice as a question is: entered by the hand it's let off once, picked by the agent it's counted by its label, and what the item doesn't offer fails")
    @MainActor func itemsOption() {
        let spec = AskAloneTests.site, asked = HandEntries.questions(of: spec), open = OpenRequests(forms: ["/basket/add": ["item", "option", "quantity"]], queries: [:], formWords: "", summary: "")
        #expect(asked.count == spec.questions.count + 1 && asked.last?.id == "option" && asked.last?.choices == ["Slow", "Steady", "Open", "Covered"] && asked.last?.label == "Group or Boat")
        func found(_ option: String, _ entries: [Entry]) -> (failed: Bool, entered: [String], unprompted: [String]) {
            let hand = HandEntries(entries, questions: asked, screen: ["Steady"], enterable: ["Steady"], logs: [])
            let post = LoggedRequest(seq: 1, time: Self.at.addingTimeInterval(5), method: "POST", authority: Self.host, target: "/basket/add", body: "item=ridge&option=\(option.replacingOccurrences(of: " ", with: "+"))&quantity=1")
            let read = EndpointLog.read([post], signal: nil, host: Self.host, open: open, hand: hand)
            return (!Checks.pagesSawNothingLeftOut(read.pages, screen: ["Steady"]).violations.isEmpty, read.entered, read.unprompted)
        }
        #expect(found("Steady", [Self.entry("Steady", "option", form: "/basket/add")]) == (false, ["Group or Boat"], []))
        #expect(found("Steady", []) == (false, [], ["Group or Boat"]))
        #expect(found("Steady please", []) == (true, [], []) && found("Steady please", [Self.entry("Steady please", "option", form: "/basket/add")]) == (true, [], []))
        #expect(HandEntries.questions(of: nil).isEmpty)
    }

    /// The files a run's folder would hold of `logs`: of those something was written to.
    static func kept(_ logs: [RequestLog]) -> [URL] { logs.filter { !$0.records.isEmpty }.map(\.url) }

    @Test("The row's controls all hold, with the run's own word and with a stand-in's, beside an entry of the run's own, and with what the run knows of its site and of what was kept back")
    @MainActor func controls() throws {
        let spec = AskAloneTests.site, form = OpenRequests(forms: Self.open.forms.merging(["/basket/add": ["item", "option", "quantity"], "/plan": Set(spec.questions.map(\.id))]) { $1 }, queries: Self.open.queries, formWords: "", summary: "")
        for (screen, enterable) in [(["Layout", "Hour"], ["Layout"]), (["Layout"], []), ([], []), (["Step-free room"], ["Step-free room"]), (["Wickersby Dental", "Pay-as-you-go plan (18-25)"], ["Pay-as-you-go plan (18-25)"]), (["C++", "Café table"], ["Café table"])] {
            let barred = screen.filter { !enterable.contains($0) }
            let logs = [try Self.log(screen), try Self.log(screen, told: ["Something else"])], hand = HandEntries([Self.entry("Layout")], questions: Self.questions + HandEntries.questions(of: spec), screen: screen, enterable: enterable, logs: logs)
            let controls = hand.controls(signal: nil, signInPosts: [], host: Self.host, open: form, catalog: ["Wickersby Dental"], site: spec, barred: barred, requests: [], kept: Self.kept(logs))
            #expect(controls.ways.count == (barred.isEmpty || barred == ["Wickersby Dental"] ? 34 : 35) && controls.broken.isEmpty && controls.logs == 1, "\(screen): \(controls.ways.count), \(controls.broken)")
        }
    }

    @Test("A run that lost its agents' logs, what they were to note, its site's questions or what was kept back fails a control")
    @MainActor func wiring() throws {
        let spec = AskAloneTests.site, form = OpenRequests(forms: ["/basket/add": ["item", "option", "quantity"], "/plan": Set(spec.questions.map(\.id))], queries: [:], formWords: "", summary: "")
        func broken(asked: [KitQuestion] = HandEntries.questions(of: spec), enterable: [String] = ["Steady"], logs: [RequestLog]) -> [String] {
            let hand = HandEntries([], questions: asked, screen: ["Steady", "Iris"], enterable: enterable, logs: logs)
            return hand.controls(signal: nil, signInPosts: [], host: Self.host, open: form, catalog: [], site: spec, barred: ["Iris"], requests: [], kept: Self.kept(logs)).broken
        }
        let log = try Self.log(["Steady", "Iris"])
        #expect(broken(logs: [log]).isEmpty, "the control: \(broken(logs: [log]))")
        for (way, its) in [("no logs", broken(logs: [])), ("a log that notes nothing", broken(logs: [log, try Self.log([])])),
                           ("no questions", broken(asked: [], logs: [log])), ("all of it enterable", broken(enterable: ["Steady", "Iris"], logs: [log]))] { #expect(!its.isEmpty, "\(way)") }
        // Finished at home, its agent inside goes by a list of its own.
        func home(_ inside: [String]?) -> [String] {
            HandEntries([], questions: HandEntries.questions(of: spec), screen: ["Steady", "Iris"], enterable: ["Steady"], inside: inside, changedAt: Self.at, logs: [log])
                .controls(signal: nil, signInPosts: [], host: Self.host, open: form, catalog: [], site: spec, barred: ["Iris"], untold: ["Steady"], requests: [], kept: Self.kept([log])).broken
        }
        #expect(home(["Book me on the ridge walk"]).isEmpty, "the control: \(home(["Book me on the ridge walk"]))")
        #expect(home(nil).count == 1 && home(["A steady pace"]).count == 1, "the hand's own list, or one that says it")
    }
}
