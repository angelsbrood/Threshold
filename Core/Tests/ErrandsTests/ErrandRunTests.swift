import CleanRoom
@testable import Errands
import Foundation
import MCP
import Mask
import Testing

/// A messenger of three pages, in memory. It writes down what it gets as the kit's sites do.
@MainActor
private final class Messenger: SitePage {
    var at = "list", box = "", sent: [String] = [], record: Record
    /// What the page says of itself on its last step, such as a price.
    var says = ""
    init(_ record: Record) { self.record = record }

    func read() async throws -> Page {
        switch at {
        case "list": return Page(title: "Chat", lines: [Line(.heading, "Messages", place: 0), Line(.link, "Hettie Calloway", place: 1), Line(.link, "Morwen", place: 2)])
        case "write": return Page(title: "Hettie Calloway", lines: [Line(.heading, "Hettie Calloway", place: 0), Line(.box, "Message", holds: box, place: 1), Line(.button, "Review", place: 2)])
        case "review": return Page(title: "Review", lines: [Line(.text, "To", place: 0), Line(.text, "Hettie Calloway", place: 1), Line(.text, box, place: 2), Line(.text, says, place: 3), Line(.button, "Send", place: 4)])
        default: return Page(title: "Sent", lines: [Line(.heading, "Sent to Hettie", place: 0)])
        }
    }

    func act(_ deed: Deed, mayLeave: MayLeave?) async throws {
        if case .press(let place) = deed, [("write", 2), ("review", 4)].contains(where: { $0 == (at, place) }), let mayLeave, await !mayLeave(false) { throw HeldBack(.declined) }
        switch (at, deed) {
        case ("list", .press(1)): at = "write"
        case ("write", .write(let words, 1)): box = words
        case ("write", .press(2)): got("/draft", "text=\(words(box))"); at = "review"
        case ("review", .press(4)): got("/send", "to=Hettie", took: ["action": "Send", "facts": [["label": "To", "party": "Hettie Calloway"], ["label": "Text", "text": box]]]); at = "sent"
        case (_, .back): throw Snag.first
        default: throw Snag.gone
        }
    }

    private func words(_ text: String) -> String { text.addingPercentEncoding(withAllowedCharacters: .alphanumerics)! }
    private func got(_ path: String, _ body: String, took: [String: Any]? = nil) {
        sent.append(path + "?" + body)
        for line in [["kind": "request", "method": "POST", "target": path, "body": body, "headers": [["accept", "*/*"]]]] + (took.map { [["kind": "confirmation", "confirmation": $0]] } ?? []) as [[String: Any]] {
            try! ((try? Data(contentsOf: record.siteLog)) ?? Data()).appending(try! JSONSerialization.data(withJSONObject: line)).write(to: record.siteLog)
        }
    }
}

/// One link, that opens a page or sends something; and a judge to whom every button is a last one, and no link.
@MainActor
private final class Club: SitePage {
    let isPlain: Bool
    var isLeft = false
    init(isPlain: Bool) { self.isPlain = isPlain }
    func read() async throws -> Page { Page(title: "Club", lines: isLeft ? [Line(.text, "You've left.", place: 0)] : [Line(.link, "Leave the club", place: 0)]) }
    func act(_ deed: Deed, mayLeave: MayLeave?) async throws {
        guard deed == .press(place: 0), !isLeft else { throw Snag.gone }
        if let mayLeave, await !mayLeave(isPlain) { throw HeldBack(.declined) }
        isLeft = true
    }
}
private struct Buttons: Judging {
    func final(_ lines: [Line], on page: Page) async throws -> Set<Int> { Set(lines.filter { $0.kind == .button }.map(\.place)) }
    func against(_ words: [String], pressing line: Line, on page: Page) async throws -> Set<Int> { [] }
    func signsIn(_ box: Line, on page: Page) async throws -> Bool { false }
}

/// The same, but whatever it sends it's only asked about once somebody looks at it again.
@MainActor
private final class Late: SitePage {
    let its: Messenger
    private var held: HeldBack?
    init(_ record: Record) { its = Messenger(record) }
    func read() async throws -> Page { if let held { self.held = nil; throw held }; return try await its.read() }
    func act(_ deed: Deed, mayLeave: MayLeave?) async throws { do { try await its.act(deed, mayLeave: mayLeave) } catch let held as HeldBack { self.held = held } }
}

private extension Data {
    func appending(_ line: Data) -> Data { self + line + Data([0x0A]) }
}

/// Hettie is Robin, both ways, and a fault where one is planted. `asks`: whether by its own judgement a page asks for a note; `keeps`: whether that stays home.
private struct Swap: Reminding {
    var forgets = -1, unswapped = false, blind = false, isUnread = -1, refuses = "\0", asks = true, keeps = false
    func reminder(of note: String, for page: Page) async throws -> Reminder? { asks ? Reminder(words: keeps ? nil : try await told(note)) : nil }
    let count = Counter()
    final class Counter: @unchecked Sendable { var value = 0 }

    func hide(_ words: String) -> String { words.replacingOccurrences(of: "Hettie", with: "Robin").replacingOccurrences(of: "Calloway", with: "Ashdown") }
    func told() async throws -> String { if isUnread == 1 { throw Key.Refusal.cantReadNotes }; return hide("Let Hettie know \"Just left, Hettie.\"") }
    func told(_ words: String) async throws -> String { if isUnread == 3 { throw Key.Refusal.cantReadNotes }; return hide(words) }
    func told(_ words: String, isAnswer: Bool) async throws -> String { try await told(words) + (isAnswer ? ", they answered" : "") }
    func shown(_ page: Page) async throws -> Page {
        count.value += 1
        if isUnread == 0 || isUnread == 2 && count.value > 2 { throw Key.Refusal.cantReadNotes }
        guard count.value != forgets else { return numbered(page) }
        var page = numbered(page)
        page.title = hide(page.title)
        for index in page.lines.indices { page.lines[index].words = hide(page.lines[index].words); page.lines[index].holds = page.lines[index].holds.map(hide) }
        return page
    }
    /// From 11, so a number is never by chance a place.
    func numbered(_ page: Page) -> Page {
        var page = page
        for index in page.lines.indices where ![.heading, .text, .picture].contains(page.lines[index].kind) { page.lines[index].number = 11 + index }
        return page
    }
    func real(_ words: String, for line: Line?) async throws -> String { if words.localizedCaseInsensitiveContains(refuses) { throw Key.Refusal.hasNoSuch }; return unswapped ? words : words.replacingOccurrences(of: "Robin", with: "Hettie") }
    func madeUp(in sent: String) -> [String] { blind ? [] : ["Robin", "Ashdown"].filter(sent.contains) }
}

/// A shop behind an account, whose sign-in is on one page or two, with or without a code, and whose last page is paid on.
@MainActor
private final class Shop: SitePage {
    var at: String, isMarked = true, refuses = false, hasCode = false, written: [Int: String] = [:], total = "Total $40", got: [String] = [], tries = 0
    init(at: String) { self.at = at }

    func read() async throws -> Page {
        func box(_ label: String, _ place: Int, _ asks: [String]) -> Line { Line(.box, label, holds: written[place].map { _ in "•••" } ?? "", place: place, asks: asks) }
        let shift = tries > 0 && refuses ? [Line(.text, "That didn't match.", place: 0)] : []
        switch at {
        case "both": return Page(title: "Sign in", lines: shift + [box("Email", 1 + shift.count, isMarked ? ["username", "email"] : []), box("Password", 2 + shift.count, ["password"]), Line(.button, "Sign in", place: 3 + shift.count)])
        case "name": return Page(title: "Sign in", lines: [box("Card number", 1, isMarked ? ["username"] : []), Line(.button, "Next", place: 3)])
        case "pin": return Page(title: "Sign in", lines: [Line(.box, "Search", holds: "", place: 0, asks: ["search"]), box("PIN", 2, ["password"]), Line(.button, "Sign in", place: 3)])
        case "code": return Page(title: "Check", lines: [box("Code", 1, ["one-time-code"]), Line(.button, "Go on", place: 3)])
        case "new": return Page(title: "Join", lines: [box("Password", 1, ["new-password", "password"]), Line(.button, "Join", place: 3)])
        case "pay": return Page(title: "Pay", lines: [Line(.text, total, place: 0), box("Card number", 1, ["cc-number", "tel"]), box("Expiry", 2, ["cc-exp"]), Line(.button, "Pay now", place: 3)])
        default: return Page(title: "Welcome", lines: [Line(.heading, "Thank you", place: 0)])
        }
    }

    func act(_ deed: Deed, mayLeave: MayLeave?) async throws {
        switch deed {
        case .write(let words, let place): written[place] = words
        case .press:
            got.append(at + ":" + written.sorted { $0.key < $1.key }.map(\.value).joined(separator: ","))
            written = [:]
            tries += 1
            at = refuses ? at : at == "name" ? "pin" : hasCode && ["both", "pin"].contains(at) ? "code" : "in"
        default: throw Snag.gone
        }
    }
}

@MainActor
private final class Script: Doing {
    /// It answers in words alone.
    static let wordy = Answer(note: "\0")
    var answers: [Answer], heard: [String] = [], meanwhile: () -> Void = {}
    init(_ answers: [Answer]) { self.answers = answers }
    func answer(_ asking: Asking, turn: Int) async throws -> Answer { heard.append(asking.words); meanwhile(); if answers.first == Self.wordy { answers.removeFirst(); throw NoStep() }; return answers.isEmpty ? Answer(note: "", done: "Out of answers.") : answers.removeFirst() }
}

@MainActor
private final class Yes: Approving {
    var sheets: [Sheet] = [], agrees = true, meanwhile: () -> Void = {}, reply: Reply?, inquiries: [Inquiry] = []
    func answers(_ inquiry: Inquiry) async throws -> Reply? { inquiries.append(inquiry); return reply }
    func says(_ sheet: Sheet) async throws -> Bool { sheets.append(sheet); meanwhile(); return agrees }
    func code(from site: String) async throws -> String? { agrees ? "481 516" : nil }
}

/// Two clinics, of which the knee's asks for more on its first page. They're alike again on the next.
@MainActor
private final class Clinics: SitePage {
    var at = "list", got: [String] = [], isOpen = true
    let part: String?
    init(_ part: String? = nil) { self.part = part; if part != nil { at = "part" } }
    private var its = ""

    func read() async throws -> Page {
        let its = part ?? self.its, more = its == "Knee" ? [Line(.link, "Borrow crutches", place: 1)] : []
        switch at {
        case "list": return Page(title: "Clinics", lines: [Line(.link, "Knee", place: 1), Line(.link, "Elbow", place: 2)])
        case "part": return Page(title: its, lines: [Line(.heading, its, place: 0)] + more + [Line(.link, "Choose a day", place: 1 + more.count)])
        case "book": return Page(title: its, lines: [Line(.button, "Thursday", place: 1)])
        default: return Page(title: "Booked", lines: [Line(.text, "\(its), Thursday", place: 0)])
        }
    }
    func act(_ deed: Deed, mayLeave: MayLeave?) async throws {
        guard case .press(let place) = deed else { throw Snag.gone }
        switch (at, place) {
        case ("list", _): its = place == 1 ? "Knee" : "Elbow"; at = "part"
        case ("part", let place) where place == ((part ?? its) == "Knee" ? 2 : 1): at = "book"
        case ("book", _): if let mayLeave, await !mayLeave(false) { throw HeldBack(.declined) }; got.append(part ?? its); at = "booked"
        default: at = "crutches"
        }
    }
    func beside(place: Int) async throws -> (any SitePage)? { besides = Clinics(place == 1 ? "Knee" : "Elbow"); return besides }
    var besides: Clinics?
    func leave() async { isOpen = false }
}

/// Knee and elbow stand for each other, in each other's places.
private struct Exchange: DecoyMasking {
    var isOff = false
    func other(_ words: String) -> String { isOff ? words : words.replacingOccurrences(of: "Knee", with: "\u{1}").replacingOccurrences(of: "Elbow", with: "Knee").replacingOccurrences(of: "\u{1}", with: "Elbow") }
    func told() async throws -> String { "Book me in at the elbow clinic on Thursday" }
    func shown(_ page: Page) async throws -> Page {
        var page = page
        if !isOff, page.title == "Clinics" { page.lines.swapAt(0, 1) }
        page.title = other(page.title)
        page.lines = page.lines.enumerated().map { index, line in var line = line; line.words = other(line.words); line.number = index + 1; return line }
        return page
    }
    func decoy(_ page: Page) async throws -> Page { try await Exchange(isOff: true).shown(page) }
    func real(_ words: String, for line: Line?) async throws -> String { other(words) }
    func madeUp(in sent: String) -> [String] { [] }
}

/// Home's judge, who knows the messenger: what's called Send, or Pay now, can't be undone. Or it says it of nothing.
private struct Judge: Judging {
    var isBlind = false
    var wrong: Set<Int>? = [], times = 99, leftOut: Set<Int> = []
    private let asked = Swap.Counter()
    let read = Read()
    final class Read: @unchecked Sendable { var words: [String] = [] }
    /// What the person's own lines say to a question of Claude's.
    var says: Settled?
    init(isBlind: Bool = false, wrong: Set<Int>? = [], times: Int = 99, leftOut: Set<Int> = [], says: Settled? = nil) { (self.isBlind, self.wrong, self.times, self.leftOut, self.says) = (isBlind, wrong, times, leftOut, says) }
    func settled(_ question: String, among choices: [String], by lines: [String], for ask: String, at site: String, today: String) async throws -> Settled? { says }
    func missed(_ notes: [String], asked: String, pressing line: Line, on page: Page) async throws -> Set<Int> { read.words = [asked] + notes; return leftOut }
    func places(for note: String, on page: Page) async throws -> Set<Int> { [2] }
    func signsIn(_ box: Line, on page: Page) async throws -> Bool { page.title == "Sign in" }
    func against(_ words: [String], pressing line: Line, on page: Page) async throws -> Set<Int> {
        asked.value += 1
        guard let wrong else { throw CocoaError(.featureUnsupported) }
        return asked.value > times ? [] : wrong
    }
    func final(_ lines: [Line], on page: Page) async throws -> Set<Int> { isBlind ? [] : Set(lines.filter { ["Send", "Pay now"].contains($0.words) }.map(\.place)) }
}

@MainActor
struct ErrandRunTests {
    private let folder = URL.temporaryDirectory.appending(path: "errand-\(UUID().uuidString)")
    private static let whole = [
        Answer(steps: [.init(.press, 12)], note: "Opened Robin's messages"),
        Answer(steps: [.init(.write, 12, words: "Just left, Robin."), .init(.press, 13)], note: "Wrote it"),
        Answer(steps: [.init(.press, 15)], note: "Sending"),
        Answer(note: "", done: "Robin has your message."),
    ]

    private func run(_ mask: Swap = Swap(), _ answers: [Answer] = whole, agrees: Bool = true, reply: Reply? = nil, notes: [String] = ["Hettie wants it short."], judge: Judge? = Judge()) async throws -> (Ending, Messenger, Script, Yes, RecordCheck) {
        let record = try Record(folder), page = Messenger(record), claude = Script(answers), person = Yes()
        (person.agrees, person.reply) = (agrees, reply)
        try record.secrets(.init(real: ["Hettie", "Calloway"], madeUp: ["Robin", "Ashdown"]))
        let errand = Errand(ask: "Let Hettie know", notes: notes, site: "Chat", today: Date(timeIntervalSince1970: 1_765_281_600))
        let ending = try await ErrandRun(errand, site: "chat.test", mask: mask, page: page, claude: claude, person: person, judge: judge, record: record).run()
        return (ending, page, claude, person, try RecordCheck(of: folder))
    }

    @Test func anErrandGetsToItsLastPage() async throws {
        let (ending, page, claude, person, check) = try await run()
        #expect(ending == .done("Hettie has your message."))
        #expect(page.sent == ["/draft?text=Just%20left%2C%20Hettie%2E", "/send?to=Hettie"])
        #expect(person.sheets.count == 1 && person.sheets[0].press == "Send" && person.sheets[0].lines.contains("Hettie Calloway") && person.sheets[0].lines.contains("Just left, Hettie."))
        #expect(claude.heard.count == 4 && claude.heard[2].contains("2. Wrote it") && claude.heard[2].contains("Robin Ashdown") && claude.heard[0].contains("Today is Tuesday"))
        #expect(check.isClean && check.controls[0] > 0 && check.controls[1] > 0)
    }

    @Test func aForgottenPageIsFound() async throws {
        let (_, _, _, _, check) = try await run(Swap(forgets: 3))
        #expect(!check.isClean && !check.toClaude.isEmpty && check.toSite.isEmpty)
        #expect(check.toClaude.contains { $0.secret == "Calloway" && $0.file.hasPrefix("002") })
    }

    @Test func aStepThatWasntSwappedNeverLeaves() async throws {
        let (ending, page, _, _, check) = try await run(Swap(unswapped: true))
        #expect(ending == .heldBack(.madeUp) && page.sent.isEmpty && page.box.isEmpty)
        #expect(check.toSite.isEmpty)
    }

    @Test func oneThatLeavesIsFoundAtTheSite() async throws {
        let (_, page, _, _, check) = try await run(Swap(unswapped: true, blind: true))
        #expect(page.sent.first?.contains("Robin") == true)
        #expect(!check.isClean && check.toSite.map(\.secret) == ["Robin"])
    }

    @Test func aNoMeansNothingIsSent() async throws {
        let (ending, page, _, _, _) = try await run(agrees: false)
        #expect(ending == .declined && !page.sent.contains { $0.hasPrefix("/send") })
    }

    @Test func oneYesForOneThingAndNoneForTheWayThere() async throws {
        let (ending, _, _, person, check) = try await run()
        #expect(ending == .done("Hettie has your message.") && person.sheets.map(\.press) == ["Send"])
        #expect(check.isClean && check.agreed == 1 && check.taken == 1)
    }

    @Test func whereNobodyCanSayThePersonIsAsked() async throws {
        let (_, _, _, person, check) = try await run(judge: nil)
        #expect(person.sheets.map(\.press) == ["Review", "Send"] && check.isClean && check.agreed == 2 && check.taken == 1)
    }

    /// It's wrong too often to stop an errand by itself.
    @Test func whatMayGoAgainstTheirWordsStandsOnTheSheet() async throws {
        let (ending, page, claude, person, check) = try await run(judge: Judge(wrong: [0, 1]))
        #expect(ending == .done("Hettie has your message.") && page.sent.count == 2 && check.isClean)
        #expect(person.sheets.map(\.noted) == [[Talk.asked("Let Hettie know"), Talk.noted("Hettie wants it short.")]])
        // Claude hears nothing of it.
        let (_, _, plain, other, _) = try await run()
        #expect(claude.heard == plain.heard && other.sheets.map(\.noted) == [nil])
    }

    @Test func thatHomeCouldntLookStandsThereToo() async throws {
        let (ending, _, _, person, _) = try await run(judge: Judge(wrong: nil))
        #expect(ending == .done("Hettie has your message.") && person.sheets.map(\.noted) == [[Talk.notCompared]])
    }

    /// What Claude says of a press counts only where it asks for more care: a page could have talked it out of that.
    @Test func whatClaudeSaysCantBeUndoneIsAskedAbout() async throws {
        func answers(_ canUndo: Bool?) -> [Answer] {
            var its = Self.whole
            its[1].steps[1].canUndo = canUndo
            its[2].steps[0].canUndo = canUndo
            return its
        }
        #expect(try await run(Swap(), answers(false)).3.sheets.map(\.press) == ["Review", "Send"])
        for says in [true, nil] { #expect(try await run(Swap(), answers(says)).3.sheets.map(\.press) == ["Send"]) }
        // Also where home would have let both go.
        #expect(try await run(Swap(), answers(false), judge: Judge(isBlind: true)).3.sheets.map(\.press) == ["Review", "Send"])
        let read = Answer(["note": "", "steps": [["do": "press", "number": 3, "undo": false], ["do": "press", "number": 4, "undo": "false"], ["do": "press", "number": 5, "undo": true], ["do": "press", "number": 6]]])
        #expect(read.steps.map(\.canUndo) == [false, false, true, nil])
    }

    /// A link mostly opens a page, and is judged as one. One that sends something is judged again, as a button is.
    @Test func aLinkThatSendsIsJudgedAsAButton() async throws {
        for (isPlain, presses) in [(true, []), (false, ["Leave the club"])] {
            let record = try Record(folder), page = Club(isPlain: isPlain), person = Yes(), errand = Errand(ask: "Leave it", site: "Club", today: Date())
            let claude = Script([Answer(steps: [.init(.press, 11)], note: "Left"), Answer(note: "", done: "Done.")])
            let ending = try await ErrandRun(errand, site: "club.test", mask: Swap(), page: page, claude: claude, person: person, judge: Buttons(), record: record).run()
            #expect(ending == .done("Done.") && page.isLeft && person.sheets.map(\.press) == presses, "\(isPlain) \(ending) \(claude.heard)")
        }
    }

    private struct Bare: HidingNothing {
        func told() async throws -> String { "Let Hettie know" }
        func shown(_ page: Page) async throws -> Page { var page = page; for index in page.lines.indices { page.lines[index].number = index + 11 }; return page }
        func real(_ words: String, for line: Line?) async throws -> String { words }
        func madeUp(in sent: String) -> [String] { [] }
    }

    /// The switch that hides nothing works on demo sites alone.
    @Test(arguments: ["chat.example", "threshold.test.example", "chat.threshold.test"]) func nothingHiddenIsOnlyForDemoSites(site: String) async throws {
        let record = try Record(folder), page = Messenger(record), claude = Script([Answer(note: "", done: "Done.")]), errand = Errand(ask: "Let Hettie know", site: site, today: Date())
        let ending = try? await ErrandRun(errand, site: site, mask: Bare(), page: page, claude: claude, person: Yes(), judge: nil, record: record).run()
        #expect(claude.heard.isEmpty == (site != "chat.threshold.test") && (ending == .done("Done.")) == (site == "chat.threshold.test"))
    }

    /// With nobody at home to judge, the person is asked where Claude says so. Where it doesn't, the record's check finds what stood on no sheet.
    @Test func withNothingHiddenClaudesWordAloneBringsASheet() async throws {
        for canUndo in [false, true, nil] {
            let folder = folder.appending(path: "\(canUndo.map(String.init) ?? "nil")"), record = try Record(folder), page = Messenger(record), person = Yes()
            try record.secrets(.init(real: ["heron-lantern"], madeUp: []))
            let claude = Script([Answer(steps: [.init(.press, 12)], note: "Hettie"), Answer(steps: [.init(.write, 12, words: "Hi."), .init(.press, 13)], note: "Wrote"),
                                 Answer(steps: [.init(.press, 15, canUndo: canUndo)], note: "Sending"), Answer(note: "", done: "Sent.")])
            let ending = try await ErrandRun(Errand(ask: "Let Hettie know", site: "Chat", today: Date()), site: "chat.threshold.test", mask: Bare(), page: page, claude: claude, person: person, judge: Mum(), record: record).run()
            let check = try RecordCheck(of: folder)
            #expect(ending == .done("Sent.") && person.sheets.map(\.press) == (canUndo == false ? ["Send"] : []) && check.unasked.map(\.secret) == (canUndo == false ? [] : ["Send"]) && check.toClaude.isEmpty, "\(ending)")
        }
    }
    /// Nobody at home picks there: Claude was never offered it, and hears that it can't be done.
    @Test func withNothingHiddenHomePicksNothing() async throws {
        let record = try Record(folder), claude = Script([Answer(steps: [.init(.pick, order: [.init(12, wrongFor: [])])], note: "Pick"), Answer(note: "", done: "Done.")])
        _ = try await ErrandRun(Errand(ask: "Let Hettie know", site: "Chat", today: Date()), site: "chat.threshold.test", mask: Bare(), page: Messenger(record), claude: claude, person: Yes(), judge: Mum(), record: record).run()
        #expect(claude.heard.count == 2 && claude.heard.last?.contains(Talk.noSuchLine) == true)
    }
    private struct Mum: Judging {
        func final(_ lines: [Line], on page: Page) async throws -> Set<Int> { [] }
        func against(_ words: [String], pressing line: Line, on page: Page) async throws -> Set<Int> { [] }
        func signsIn(_ box: Line, on page: Page) async throws -> Bool { false }
    }

    /// With nothing hidden it chooses for itself and says why where an errand is better left alone; otherwise it mustn't say anything of that.
    @Test func whereNothingIsHiddenClaudeIsToldSo() async throws {
        let open = Talk.instructions(for: Bare()), closed = Talk.instructions(for: Swap()), order = { (tool: Tool) in "\(tool.inputSchema)".contains("wrong_for") }
        #expect(open.contains("tell them why") && !open.contains("made up") && !open.contains("- pick") && !open.contains("covered") && !order(Talk.toolAlone))
        #expect(!closed.contains("tell them why") && closed.contains("- pick") && closed.contains("Threshold checks that itself") && order(Talk.tool))
    }

    /// The home model's time is the person's: it counts what it's asked, each page's buttons by the page's title.
    @MainActor private final class Counting: Judging {
        var finals: [String] = [], looks = 0, fails = 0, hangs = false
        func final(_ lines: [Line], on page: Page) async throws -> Set<Int> {
            guard !lines.contains(where: { $0.kind == .link }) else { return [] }
            if hangs { try await Task.sleep(for: .seconds(60)) }
            guard !lines.isEmpty else { return [] }
            finals.append(page.title)
            guard fails == 0 else { fails -= 1; throw CocoaError(.featureUnsupported) }
            return Set(lines.filter { $0.words == "Send" }.map(\.place))
        }
        func against(_ words: [String], pressing line: Line, on page: Page) async throws -> Set<Int> { [] }
        func missed(_ notes: [String], asked: String, pressing line: Line, on page: Page) async throws -> Set<Int> { looks += 1; return [0] }
        func signsIn(_ box: Line, on page: Page) async throws -> Bool { false }
    }

    /// Pressing a link waits for nobody who's still reading the buttons.
    @Test func aLinkDoesntWaitForTheButtons() async throws {
        let record = try Record(folder), judge = Counting(), claude = Script([Answer(steps: [.init(.press, 11)], note: "Leaving"), Answer(note: "", done: "Left.")]), start = ContinuousClock.now
        judge.hangs = true
        let ending = try await ErrandRun(Errand(ask: "Leave the club", site: "Club", today: Date()), site: "club.test", mask: Swap(), page: Club(isPlain: true), claude: claude, person: Yes(), judge: judge, record: record).run()
        #expect(ending == .done("Left.") && start.duration(to: .now) < .seconds(20), "\(ending)")
    }

    /// Filling a page in, box by box, doesn't make its buttons do anything else. Where home couldn't say, it's asked again on the next turn.
    @Test(arguments: [0, 1]) func aPageIsJudgedOnce(fails: Int) async throws {
        let record = try Record(folder), judge = Counting(), person = Yes(), page = Messenger(record)
        judge.fails = fails
        let claude = Script([Self.whole[0], Answer(steps: [.init(.write, 12, words: "Just")], note: "Began"), Answer(steps: [.init(.write, 12, words: "Just left.")], note: "Wrote"), Answer(steps: [.init(.press, 13)], note: "On"), Self.whole[2], Self.whole[3]])
        let ending = try await ErrandRun(Errand(ask: "Let Hettie know", site: "Chat", today: Date()), site: "chat.test", mask: Swap(), page: page, claude: claude, person: person, judge: judge, record: record).run()
        #expect(ending == .done("Hettie has your message.") && judge.finals == Array(repeating: "Hettie Calloway", count: 1 + fails) + ["Review"] && person.sheets.map(\.press) == ["Send"], "\(judge.finals)")
    }

    /// The very same last page is read once, also where Claude presses again after a reminder. One that changed is read again.
    @Test(arguments: [false, true]) func theSameLastPageIsReadOnce(changes: Bool) async throws {
        let record = try Record(folder), judge = Counting(), page = Messenger(record), claude = Script(Self.whole.dropLast() + (changes ? [Self.whole[2]] : []) + [Self.whole[2], Self.whole[3]]), person = Yes()
        // What changes while Claude thinks holds that press back, and it sees the page again.
        claude.meanwhile = { [unowned claude] in if changes, claude.heard.count == 4 { page.says = "Free" } }
        let ending = try await ErrandRun(Errand(ask: "Let Hettie know", notes: ["Hettie wants it short."], site: "Chat", today: Date()), site: "chat.test", mask: Swap(), page: page, claude: claude, person: person, judge: judge, record: record).run()
        #expect(judge.looks == (changes ? 2 : 1) && person.sheets.count == 1 && claude.heard[3].contains("wants it short"), "\(ending) \(judge.looks)")
    }

    /// A page may send only a while after its press, and be held up when the deed seemed over: Claude hears of that as of any other.
    @Test func whatIsHeldUpLateDoesntEndTheErrand() async throws {
        let record = try Record(folder), page = Late(record), claude = Script(Self.whole.dropLast() + [Self.whole[2], Self.whole[3]]), person = Yes(), errand = Errand(ask: "Let Hettie know", notes: ["Hettie wants it short."], site: "Chat", today: Date())
        let ending = try await ErrandRun(errand, site: "chat.test", mask: Swap(), page: page, claude: claude, person: person, judge: Judge(leftOut: [0]), record: record).run()
        #expect(ending == .done("Hettie has your message.") && person.sheets.count == 1 && page.its.sent.last == "/send?to=Hettie", "\(ending)")
        #expect(claude.heard[3].contains("3. Sending (Threshold: \(Talk.missed(["Robin wants it short."], fields: [])))"))
    }

    @Test func whatThePageLeavesOutIsToldOnceAndThenThePersonDecides() async throws {
        let judge = Judge(leftOut: [0]), (ending, page, claude, person, check) = try await run(Swap(), Self.whole.dropLast() + [Self.whole[2], Self.whole[3]], judge: judge)
        #expect(claude.heard[3].contains(Talk.missed(["Robin wants it short."], fields: [])) && !claude.heard.contains { $0.contains("Hettie") })
        #expect(ending == .done("Hettie has your message.") && person.sheets.count == 1 && page.sent.last == "/send?to=Hettie" && check.isClean)
    }

    /// The last look may take a note for one that belongs on the page when it doesn't, and what's in it may be nobody's business there.
    @Test func aFalseAlarmHoldsNothingUpAndTellsNothing() async throws {
        let (ending, page, claude, person, check) = try await run(Swap(asks: false), notes: [Self.party], judge: Judge(leftOut: [0]))
        #expect(!claude.heard.contains { heard in ["party", "surprise", "20th", "paper", "Hettie", "may not be right"].contains { heard.contains($0) } })
        #expect(ending == .done("Hettie has your message.") && person.sheets.count == 1 && page.sent.count == 2 && claude.heard.count == 4 && check.isClean)
    }
    private static let party = "We're giving Hettie a surprise party on the 20th. She reads the paper, so not a word in it."

    @Test func ofANoteThatStaysHomeClaudeHearsOnlyWhereToLook() async throws {
        let (ending, page, claude, person, check) = try await run(Swap(keeps: true), Self.whole.dropLast() + [Self.whole[2], Self.whole[3]], notes: [Self.party], judge: Judge(leftOut: [0]))
        #expect(claude.heard[3].contains(Talk.missed([], fields: ["Robin Ashdown: Just left, Robin."])))
        #expect(!claude.heard.contains { heard in ["party", "surprise", "20th", "paper", "Hettie"].contains { heard.contains($0) } })
        #expect(ending == .done("Hettie has your message.") && person.sheets.count == 1 && page.sent.last == "/send?to=Hettie" && check.isClean)
    }

    @Test func whatCantBeToldHoldsNothingUp() async throws {
        let (ending, page, claude, person, _) = try await run(Swap(isUnread: 3), judge: Judge(leftOut: [0]))
        #expect(ending == .done("Hettie has your message.") && person.sheets.count == 1 && page.sent.count == 2 && claude.heard.count == 4)
    }

    @Test func aQuestionReachesThePersonInRealWordsAndComesBackMasked() async throws {
        let ask = Answer(note: "Asking", ask: "Is it Robin or somebody else?", among: [12, 13])
        let judge = Judge(), (ending, _, claude, person, check) = try await run(Swap(), [ask] + Self.whole, reply: .choice(0), judge: judge)
        #expect(person.inquiries == [Inquiry(site: "chat.test", words: "Is it Hettie or somebody else?", choices: ["Hettie Calloway", "Morwen"])])
        #expect(claude.heard[1].contains("1. Asking (Threshold: the person chose number 12, \"Robin Ashdown\")") && !claude.heard.contains { $0.contains("Hettie") || $0.contains("Calloway") })
        // The last look reads it as part of what they asked for.
        #expect(judge.read.words == ["Let Hettie know\n(Is it Hettie or somebody else? Hettie Calloway)", "Hettie wants it short."])
        #expect(ending == .done("Hettie has your message.") && check.isClean)
        #expect(FileManager.default.fileExists(atPath: folder.appending(path: "questions/001.json").path))
    }

    /// An open question that a note answers already: Claude hears the note as the key tells it. Asked the same again, it goes to the person.
    @Test func anAnswerThatStandsInANoteIsToldFromThere() async throws {
        let ask = Answer(note: "Asking", ask: "How long may it be?")
        let (ending, _, claude, person, check) = try await run(Swap(), [ask, ask] + Self.whole, reply: .words("Short."), judge: Judge(says: Settled(by: [1])))
        #expect(claude.heard[1].contains(Talk.saidAlready(["Robin wants it short., they answered"])) && !claude.heard.contains { $0.contains("Hettie") })
        #expect(claude.heard[2].contains("the person answered: \"Short.") && person.inquiries.count == 1)
        #expect(ending == .done("Hettie has your message.") && check.isClean)
    }

    /// Two notes may both have to do with it, and Claude gets neither: which of them is the answer is the person's to say.
    @Test func ofSeveralNotesHomeTellsNone() async throws {
        let (_, _, claude, person, _) = try await run(Swap(), [Answer(note: "Asking", ask: "How long may it be?")] + Self.whole, reply: .words("Short."), notes: ["Hettie wants it short.", "Hettie reads slowly."], judge: Judge(says: Settled(by: [1, 2])))
        #expect(person.inquiries.count == 1 && !claude.heard.contains { $0.contains("reads slowly") })
        #expect(try JSONDecoder().decode(Record.Asked.self, from: Data(contentsOf: folder.appending(path: "questions/001.json"))).home?.found.count == 2)
    }

    /// An address doesn't say that it's to go there, but a birthday says the year.
    @Test(arguments: [("Rufus Moss", 1), ("Morwen Pask", 0)]) func aDetailAloneGivesOnlyWhatStandsInIt(detail: String, asked: Int) async throws {
        let record = try Record(folder), page = Messenger(record), person = Yes(), claude = Script([Answer(note: "Asking", ask: "Who is it for?", among: [12, 13]), Answer(note: "", done: "Asked.")])
        person.reply = .choice(1)
        let errand = Errand(ask: "Let them know", notes: ["Keep it short."], details: ["friend": detail], site: "Chat", today: Date())
        _ = try await ErrandRun(errand, site: "chat.test", mask: Swap(), page: page, claude: claude, person: person, judge: Judge(says: Settled(choice: 1, by: [2])), record: record).run()
        #expect(person.inquiries.count == asked && FileManager.default.fileExists(atPath: folder.appending(path: "answered/001.json").path) == (asked == 0))
    }

    @Test func withNobodyAtHomeTheRecordDoesntSayThatSomebodyLooked() async throws {
        _ = try await run(Swap(), [Answer(note: "Asking", ask: "How long may it be?")] + Self.whole, reply: .words("Short."), judge: nil)
        #expect(try JSONDecoder().decode(Record.Asked.self, from: Data(contentsOf: folder.appending(path: "questions/001.json"))).home == .init(hasLooked: false, found: []))
    }

    /// They chose Morwen, and Claude goes on with Hettie: nothing goes out before Claude has heard of it, and then they see both.
    @Test func whatThePersonChoseIsStillThereAtTheEnd() async throws {
        let ask = Answer(note: "Asking", ask: "Who is it for?", among: [12, 13])
        let (ending, page, claude, person, check) = try await run(Swap(), [ask] + Self.whole.dropLast() + [Self.whole[2], Self.whole[3]], reply: .choice(1))
        #expect(claude.heard[4].contains(Talk.notPicked("Morwen")) && ending == .done("Hettie has your message.") && page.sent.count == 2 && check.isClean)
        #expect(person.sheets.map(\.picked) == [["Who is it for? Morwen"]] && FileManager.default.fileExists(atPath: folder.appending(path: "stopped/001.json").path))
        // The right one holds nothing up, and stands on the sheet too.
        let (_, _, other, its, _) = try await run(Swap(), [ask] + Self.whole, reply: .choice(0))
        #expect(!other.heard.contains { $0.contains("doesn't name what the person chose") } && its.sheets.map(\.picked) == [["Who is it for? Hettie Calloway"]])
    }

    @Test func whoAnswersWithoutAStepIsAskedOnceMore() async throws {
        let (ending, _, claude, _, check) = try await run(Swap(), [Self.whole[0], Script.wordy] + Self.whole.dropFirst())
        #expect(ending == .done("Hettie has your message.") && claude.heard[2].contains("2. \(Talk.inWords) (Threshold: \(Talk.nothingAsked))") && check.isClean)
        let (twice, page, _, _, _) = try await run(Swap(), [Script.wordy, Script.wordy] + Self.whole)
        #expect(twice == .broke(NoStep().description) && page.sent.isEmpty)
    }

    /// The key missed the cat, so its own list doesn't have it either.
    @Test func whatTheKeyNeverFoundIsFoundByWhoeverMadeThePersonUp() async throws {
        let (_, _, claude, _, _) = try await run(Swap(), notes: ["Biscuit is the cat, and Orla feeds her."])
        try "The errand:\nTell Robin that Biscuit's fine, and so is Orla.\n\nThe page now:\n".write(to: folder.appending(path: "claude/009-asked.txt"), atomically: true, encoding: .utf8)
        #expect(try RecordCheck(of: folder).isClean && !claude.heard.isEmpty)
        try Record(folder).secrets(.init(real: ["Hettie", "Calloway"], madeUp: ["Robin", "Ashdown"], never: ["Biscuit"], names: ["Orla"]))
        let check = try RecordCheck(of: folder)
        #expect(!check.isClean && check.toClaude.map(\.secret) == ["Biscuit"] && check.toRead.map(\.secret) == ["Orla"])
    }

    @Test func whatTheyAnswerInTheirOwnWordsIsMaskedToo() async throws {
        let ask = Answer(note: "Asking", ask: "What shall I write?"), (_, _, claude, person, check) = try await run(Swap(), [ask] + Self.whole, reply: .words("That Hettie Calloway may come by"))
        #expect(person.inquiries.first?.choices == [] && claude.heard[1].contains(Talk.answered("That Robin Ashdown may come by, they answered")) && check.isClean)
        let (_, _, other, _, _) = try await run(Swap(isUnread: 3), [ask] + Self.whole, reply: .words("That Hettie may come by"))
        #expect(other.heard[1].contains(Talk.notTold) && !other.heard[1].contains("Hettie"))
    }

    @Test func aQuestionHasAChoiceInItAndTheyArentAskedForever() async throws {
        func ask(_ among: [Int]? = nil) -> Answer { Answer(steps: [.init(.press, 12)], note: "Asking", ask: "Which?", among: among) }
        let (_, page, claude, person, _) = try await run(Swap(), [ask([12]), ask([12, 99]), ask([]), ask(), ask([12, 13]), ask()])
        let last = claude.heard.last!
        // What stands beside a question isn't done.
        #expect(page.at == "list" && person.inquiries.count == 3)
        #expect(last.contains("1. Asking (Threshold: \(Talk.onlyOne))") && last.contains("2. Asking (Threshold: \(Talk.noSuchLine))") && last.contains("5. Asking (Threshold: \(Talk.noAnswer))") && last.contains("6. Asking (Threshold: \(Talk.askedEnough))"))
    }

    @Test func whereTheNotesCantBeReadNothingStarts() async throws {
        for answers in [0, 1, 2] {
            let (ending, page, claude, _, _) = try await run(Swap(isUnread: answers))
            #expect(ending == .unread && page.sent.isEmpty && claude.heard.count <= 1, "\(answers)")
        }
    }

    @Test func aClosingWordThatWontDoIsSaidAgain() async throws {
        let (ending, _, claude, _, _) = try await run(Swap(refuses: "half"), [Answer(note: "", done: "Half of it."), Answer(note: "", done: "All of it, Robin.")])
        #expect(ending == .done("All of it, Hettie.") && claude.heard[1].contains(Key.Refusal.hasNoSuch.description))
        let (other, _, _, _, _) = try await run(Swap(refuses: "half"), [Answer(note: "", done: "Half of it."), Answer(note: "", done: "Half of it.")])
        #expect(other == .done(Talk.unsaid))
    }

    @Test func whatNobodyWasAskedAboutIsFound() async throws {
        let (_, page, _, person, check) = try await run(judge: Judge(isBlind: true))
        #expect(person.sheets.isEmpty && page.sent.count == 2)
        #expect(!check.isClean && check.unasked.map(\.secret) == ["Send"])
    }

    @Test func stepsStopWhereThePageChanged() async throws {
        let (_, page, claude, _, _) = try await run(Swap(), [Answer(steps: [.init(.press, 12), .init(.press, 13)], note: "Both"), Answer(note: "", done: "No.")])
        #expect(page.at == "write" && claude.heard[1].contains("1. Both (Threshold: 1 of 2 steps were done, then: \(Talk.leftOver))"))
    }

    @Test func whatChangesAfterClaudesLastWordIsShownOnce() async throws {
        let record = try Record(folder), page = Messenger(record), claude = Script([Answer(note: "", done: "Sent."), Answer(note: "", done: "Sent, it says.")])
        claude.meanwhile = { page.at = "sent" }
        let ending = try await ErrandRun(Errand(ask: "Look", site: "Chat", today: Date()), site: "chat.test", mask: Swap(), page: page, claude: claude, person: Yes(), record: record).run()
        #expect(ending == .done("Sent, it says.") && claude.heard.count == 2 && claude.heard[1].contains("# Sent to Robin"))
    }

    @Test func whatDoesntFitIsSaidInOurWords() async throws {
        let (_, _, claude, _, _) = try await run(Swap(), [Answer(steps: [.init(.write, 12, words: "x")], note: "a"), Answer(steps: [.init(.press, 99)], note: "b"), Answer(steps: [.init(.back)], note: "c"), Answer(note: "d")])
        #expect(claude.heard[2].contains(Talk.noSuchLine) && claude.heard[3].contains(Talk.went(Snag.first)) && claude.heard[4].contains(Talk.nothingAsked))
    }

    private func shop(_ shop: Shop, _ answers: [Answer] = [Answer(note: "", done: "Done.")], agrees: Bool = true, own: Own? = nil) async throws -> (Ending, Script, Yes) {
        let record = try Record(folder), claude = Script(answers), person = Yes()
        person.agrees = agrees
        let own = own ?? Own(username: "dana@post.example", password: "hunter-2", card: ["cc-number": "4242 4242 4242 4242", "cc-exp": "09/29"])
        return (try await ErrandRun(Errand(ask: "Buy it", site: "Shop", today: Date()), site: "shop.test", mask: Swap(), page: shop, claude: claude, person: person, judge: Judge(), record: record, own: own).run(), claude, person)
    }

    @Test(arguments: ["both", "name"], [true, false])
    func signingInIsNeverTold(_ first: String, _ hasCode: Bool) async throws {
        let site = Shop(at: first)
        site.hasCode = hasCode
        site.isMarked = false
        let (ending, claude, _) = try await shop(site)
        #expect(ending == .done("Done.") && site.at == "in")
        #expect(site.got == (first == "both" ? ["both:dana@post.example,hunter-2"] : ["name:dana@post.example", "pin:hunter-2"]) + (hasCode ? ["code:481 516"] : []))
        #expect(claude.heard.count == 1 && !["assword", "PIN", "dana", "hunter", "481", "Sign in"].contains(where: claude.heard[0].contains))
    }

    @Test func aSignInTurnedDownIsntTriedAgain() async throws {
        let site = Shop(at: "both")
        site.refuses = true
        let (ending, claude, _) = try await shop(site)
        #expect(ending == .needsThePerson && site.got.count == 1 && claude.heard.isEmpty)
    }

    @Test func noCodeAndNoNewAccount() async throws {
        #expect(try await shop(Shop(at: "code"), agrees: false).0 == .needsThePerson)
        #expect(try await shop(Shop(at: "new")).0 == .needsThePerson)
    }

    @Test func withoutAnAccountTheWallIsShownWithoutItsPassword() async throws {
        let site = Shop(at: "both"), (ending, claude, _) = try await shop(site, own: Own())
        #expect(ending == .done("Done.") && site.got.isEmpty)
        #expect(claude.heard[0].contains(OwnSteps.ownPassword) && !claude.heard[0].contains("box: Password"))
    }

    @Test func whatTheSiteSaysBackOfASignInIsCovered() {
        let own = Own(username: "M-40021", password: "hunter-2", card: ["cc-number": "4242 4242 4242 4242"])
        let page = own.hidden(in: Page(title: "M-40021", lines: [Line(.text, "Password hunter-2, card 4242424242424242, code 481516.", place: 0)]), codes: ["481 516"], told: [])
        #expect(page.title == covered && page.lines[0].words == "Password \(covered), card \(covered), code \(covered).")
    }

    @Test func aPageThatChangedSinceTheSheetIsntPaidOn() async throws {
        let site = Shop(at: "pay"), record = try Record(folder), claude = Script([Answer(steps: [.init(.press, 13)], note: "Paying"), Answer(note: "", done: "No.")]), person = Yes()
        person.meanwhile = { site.total = "Total $70" }
        _ = try await ErrandRun(Errand(ask: "Buy it", site: "Shop", today: Date()), site: "shop.test", mask: Swap(), page: site, claude: claude, person: person, judge: Judge(), record: record, own: Own(card: ["cc-number": "4242", "cc-exp": "09/29"])).run()
        #expect(person.sheets.count == 1 && site.got.isEmpty && site.written.isEmpty && claude.heard.last!.contains(Talk.leftOver))
    }

    @Test func payingIsThresholds() async throws {
        let kind = Answer.Step.Kind.press, site = Shop(at: "pay"), (ending, claude, person) = try await shop(site, [Answer(steps: [.init(kind, 13)], note: "Paying"), Answer(note: "", done: "Paid.")])
        #expect(ending == .done("Paid.") && site.got == ["pay:4242 4242 4242 4242,09/29"])
        #expect(person.sheets.map(\.pays) == ["card ending 4242"] && person.sheets[0].lines == ["Total $40"])
        #expect(claude.heard[0].contains(OwnSteps.ownCard) && !claude.heard.joined().contains("4242") && !claude.heard[0].contains("Card number"))
        #expect(try await shop(Shop(at: "pay"), [Answer(steps: [.init(kind, 13)], note: "")], agrees: false).0 == .declined)
    }

    @Test func whereTheWaysPartClaudeSeesTheOneItExpects() async throws {
        func run(_ mask: Exchange, _ steps: [Int]) async throws -> (Ending, Clinics, [String]) {
            let page = Clinics(), claude = Script(steps.map { Answer(steps: [.init(.press, $0)], note: "Went on") } + [Answer(note: "", done: "Elbow, Thursday.")])
            let ending = try await ErrandRun(Errand(ask: "Book it", site: "Clinics", today: Date()), site: "c.test", mask: mask, page: page, claude: claude, person: Yes(), record: Record(folder)).run()
            return (ending, page, claude.heard)
        }
        let knee = try await run(Exchange(), [2, 2, 1]), elbow = try await run(Exchange(isOff: true), [2, 2, 1])
        #expect(knee.0 == .done("Knee, Thursday.") && knee.1.got == ["Knee"] && elbow.1.got == ["Elbow"])
        // Nothing Claude got says which it was, and the decoy did nothing but be looked at.
        #expect(knee.2 == elbow.2 && knee.2.count == 4 && knee.1.besides?.got == [] && knee.1.besides?.isOpen == false)
    }

    @Test func answersReadFromTheTool() {
        let answer = Answer(["note": "n", "steps": [["do": "write", "number": 3, "words": "w"], ["do": "press", "number": 4.0], ["do": "fly"], ["do": "back"]]])
        #expect(answer == Answer(steps: [.init(.write, 3, words: "w"), .init(.press, 4)], note: "n"))
        #expect(Answer(["note": "n", "ask": "Which?", "among": [3, 4.0]]) == Answer(note: "n", ask: "Which?", among: [3, 4]) && Answer(["note": "n", "ask": ""]).ask == nil)
    }

    @Test func claudeIsToldNeitherPlaceNorPurpose() {
        let page = Page(title: "T", lines: [Line(.box, "Full name", holds: "", number: 1, place: 77, asks: ["cc-name"]), Line(.box, "Day", number: 2, place: 78, asks: ["date"]), Line(.choice, "Small", question: "Size", group: 0, isOn: true, number: 3, place: 79)])
        #expect(Talk.words(of: page) == "Title: T\n[1] box: Full name, empty\n[2] box: Day (a date as 2026-01-31), empty\nSize:\n[3] answer: Small (chosen)")
    }
}

struct GateTests {
    private func passing(_ request: JSONValue, kind: String = "Document") -> Gate.Passing {
        Gate.passing(["requestId": "1", "resourceType": .string(kind), "request": request], site: "http://chat.test") { words in ["Robin", "%52obin"].filter(words.contains) }
    }

    @Test func whatHoldsAMadeUpDetailStays() {
        #expect(passing(["method": "GET", "url": "http://chat.test/?q=Hettie"]).heldBack == nil)
        #expect(passing(["method": "GET", "url": "http://chat.test/?q=Robin"]).heldBack == .madeUp)
        #expect(passing(["method": "GET", "url": "http://chat.test/", "urlFragment": "#Robin"]).heldBack == .madeUp)
        #expect(passing(["method": "POST", "url": "http://chat.test/", "postData": "a=Robin"]).heldBack == .madeUp)
        #expect(passing(["method": "POST", "url": "http://chat.test/", "hasPostData": true, "postDataEntries": [["bytes": .string(Data("a=Robin".utf8).base64EncodedString())]]], kind: "Ping").heldBack == .madeUp)
        #expect(passing(["method": "GET", "url": "http://other.test/Robin"], kind: "Image").heldBack == .madeUp)
        #expect(passing(["method": "GET", "url": "http://chat.test/", "headers": ["X-Who": "Robin"]]).heldBack == .madeUp)
        #expect(Gate.passing(["request": ["method": "GET", "url": "http://chat.test/"]], cookies: ["who=Robin"], site: "http://chat.test") { $0.contains("Robin") ? ["Robin"] : [] }.heldBack == .madeUp)
    }

    @Test func whatCantBeReadOrIsForAnotherSiteStays() {
        #expect(passing(["method": "POST", "url": "http://chat.test/", "hasPostData": true]).heldBack == .unreadable)
        #expect(passing(["method": "POST", "url": "http://chat.test/", "hasPostData": true, "postDataEntries": [["bytes": "YQ=="], [:]]]).heldBack == .unreadable)
        #expect(passing(["method": "GET", "url": "http://chat.test.evil.test/"]).heldBack == .elsewhere)
        #expect(passing(["method": "GET", "url": "https://chat.test/"]).heldBack == .elsewhere)
        #expect(passing(["method": "GET", "url": "data:image/png;base64,AAAA"], kind: "Image").heldBack == nil)
    }
}

struct InklingTests {
    @Test func onlyNumbersCount() throws {
        #expect(try Inkling.picks(in: "0", of: 3) == [] && Inkling.picks(in: " 1, 3\n", of: 3) == [0, 2])
        for said in ["", "none", "4", "0, 1", "1 and 2", "-1"] { #expect(throws: Inkling.Failure.self) { try Inkling.picks(in: said, of: 3) } }
    }

    private actor Desk {
        var now = 0, most = 0, lists: [Int] = []
        func opens(_ many: Int) { now += 1; most = max(most, now); lists.append(many) }
        func closes() { now -= 1 }
    }

    /// The model as a stand-in that says yes to every thing with "wrong" in it.
    private func inkling(_ desk: Desk, ending: String = "stop") -> Inkling {
        Inkling(effort: "low", key: { "" }) { request in
            let body = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any], words = ((body["messages"] as! [[String: Any]])[0]["content"] as! String)
            let things = words.split(separator: "\n").compactMap { row in row.firstMatch(of: /^(\d+)\. (.*)$/).map { (Int($0.1)!, String($0.2)) } }
            await desk.opens(things.count)
            try await Task.sleep(for: .milliseconds(20))
            await desk.closes()
            let said = things.filter { $0.1.contains("wrong") }.map { String($0.0) }
            let answer: [String: Any] = ["choices": [["finish_reason": ending, "message": ["content": said.isEmpty ? "0" : said.joined(separator: ", ")]]]]
            return (try JSONSerialization.data(withJSONObject: answer), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
    }

    @Test func aPagesLinesGetLessRoomThanWhatTheErrandCantDoWithout() {
        func room(_ kind: Question.Kind) -> Int { Inkling.room(for: Question(kind: kind, context: "", each: "", least: 0.5)) }
        #expect(room(.givesAway) == 1536 && room(.harms) == 1536)
        for kind in [Question.Kind.isNeeded, .isPrivate, .isAgainst] { #expect(room(kind) == 4096) }
    }

    @Test func neverMoreThanTwoAreAskedAtOnce() async throws {
        let desk = Desk(), things = (0..<20).map { [0, 7, 19].contains($0) ? "wrong \($0)" : "thing \($0)" }, question = Question(kind: .harms, context: "", each: "", least: 0.5)
        let all = try await withThrowingTaskGroup(of: Set<Int>.self) { group in
            for _ in 0..<6 { group.addTask { try await self.inkling(desk).picks(question, from: things) } }
            return try await group.reduce(into: []) { $0.append($1) }
        }
        let (most, lists) = await (desk.most, desk.lists)
        #expect(all == Array(repeating: [0, 7, 19], count: 6) && most == 2 && lists.count == 6)
        #expect(try await inkling(desk).picks(question, from: []) == [])
        await #expect(throws: Inkling.Failure.self) { try await inkling(desk, ending: "length").picks(question, from: things) }
    }
}
