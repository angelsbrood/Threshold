@testable import Errands
import Foundation
import Mask
import Testing

/// A form of one page, in memory: a box, a list by name, one whose answers are only part of a birthday, and a box for whole sentences.
@MainActor
private final class Form: SitePage {
    let record: Record
    var postcode = "", note = "", country = 0, month = 0, isSent = false
    static let countries = ["Choose one", "Poland", "Portugal", "Qatar"], months = ["", "April", "May", "June"]
    init(_ record: Record) { self.record = record }

    func read() async throws -> Page {
        if isSent { return Page(title: "Thank you", lines: [Line(.text, "Country", place: 0), Line(.text, Self.countries[country], place: 1), Line(.text, "We'll write to \(postcode).", place: 2)]) }
        return Page(title: "Join", lines: [Line(.box, "Postcode", holds: postcode, place: 0)]
            + Self.countries.enumerated().map { Line(.choice, $1, question: "Country", group: 1, isOn: country == $0, place: 1 + $0) }
            + Self.months.enumerated().map { Line(.choice, $1, question: "Month", group: 2, isOn: month == $0, place: 5 + $0) }
            + [Line(.box, "Anything else", holds: note, place: 9), Line(.button, "Join", place: 10)])
    }

    func act(_ deed: Deed, mayLeave: MayLeave?) async throws {
        switch deed {
        case .write(let words, 0): postcode = words
        case .write(let words, 9): note = words
        case .choose(let place) where 1...4 ~= place: country = place - 1
        case .choose(let place) where 5...8 ~= place: month = place - 5
        case .press(10):
            let body = [("postcode", postcode), ("country", Self.countries[country]), ("month", Self.months[month]), ("note", note)].map { $0 + "=" + $1.addingPercentEncoding(withAllowedCharacters: .alphanumerics)! }.joined(separator: "&")
            try JSONSerialization.data(withJSONObject: ["kind": "request", "method": "POST", "target": "/join", "body": body]).write(to: record.siteLog)
            isSent = true
        default: throw Snag.gone
        }
    }
}

/// Keeps three details home. `blind`: it doesn't see a name that was left over; `tells`: the country is told as it is, with an entry or without.
private struct Homely: Filling {
    var kept = ["postcode": "SK9 4QT", "country": "Portugal", "birthday": "9 May 1984"]
    var fills = true, blind = false, tells = false, entry = false, isLabelling = false

    func hide(_ words: String) -> String { kept.reduce(words) { $1.key == "country" && tells ? $0 : $0.replacingOccurrences(of: $1.value, with: "[\($1.key)]") } }
    func told(_ words: String) async throws -> String { hide(words) }
    func told() async throws -> String { "Join for me. I'm Robin.\n\nKept at home: [postcode], [birthday], " + (tells ? "country: Portugal" : "[country]") }
    func shown(_ page: Page) async throws -> Page {
        var page = page
        for index in page.lines.indices {
            // A list of all countries has the person's among them.
            if page.lines[index].kind != .choice { page.lines[index].words = hide(page.lines[index].words) }
            page.lines[index].holds = page.lines[index].holds.map(hide)
            if page.lines[index].kind != .text { page.lines[index].number = 11 + index }
        }
        return page
    }
    func real(_ words: String, for line: Line?) async throws -> String { fills ? kept.reduce(words) { $0.replacingOccurrences(of: "[\($1.key)]", with: $1.value) } : words }
    func madeUp(in sent: String) -> [String] { blind ? [] : kept.keys.filter { sent.contains("[\($0)]") } }
    func tellings() -> [Telling] { entry ? [Telling(what: "Portugal", form: "country: Portugal", need: "the page asks for it")] : [] }
}

@MainActor
private final class Said: Doing {
    var answers: [Answer], heard: [Asking] = []
    init(_ answers: [Answer]) { self.answers = answers }
    func answer(_ asking: Asking, turn: Int) async throws -> Answer { heard.append(asking); return answers.isEmpty ? Answer(note: "", done: "Joined, for [postcode].") : answers.removeFirst() }
}

private struct Months: Judging {
    func final(_ lines: [Line], on page: Page) async throws -> Set<Int> { [] }
    func against(_ words: [String], pressing line: Line, on page: Page) async throws -> Set<Int> { [] }
    func signsIn(_ box: Line, on page: Page) async throws -> Bool { false }
    func answer(_ kept: String, called name: String, to question: String, among answers: [String], today: String) async throws -> Int? { question == "Month" ? answers.firstIndex { !$0.isEmpty && kept.contains($0) } : nil }
}

/// The least that does it: Claude names what's kept at home, and home fills it in.
@MainActor
struct FillingTests {
    private let folder = URL.temporaryDirectory.appending(path: "filling-\(UUID().uuidString)")

    private func run(_ mask: Homely = Homely(), _ steps: [Answer.Step], asking: Answer? = nil, person: Nobody = Nobody()) async throws -> (ending: Ending, form: Form, claude: Said, check: RecordCheck) {
        let record = try Record(folder), form = Form(record), claude = Said([asking].compactMap(\.self) + [Answer(steps: steps, note: "Filled it in"), Answer(steps: [.init(.press, 21)], note: "Joining")])
        try record.secrets(.init(real: ["SK9 4QT"], madeUp: ["Robin", "[postcode]"], ordinary: ["country": "Portugal", "born": "1984-05-09"]))
        let ending = try await ErrandRun(Errand(ask: "Join for me", site: "Club", today: .now), site: "club.test", mask: mask, page: form, claude: claude, person: person, judge: Months(), record: record).run()
        return (ending, form, claude, try RecordCheck(of: folder))
    }
    private final class Nobody: Approving {
        var reply: Reply?, inquiries: [Inquiry] = []
        init(_ reply: Reply? = nil) { self.reply = reply }
        func answers(_ inquiry: Inquiry) async throws -> Reply? { inquiries.append(inquiry); return reply }
        func says(_ sheet: Sheet) async throws -> Bool { true }
    }
    private static let all: [Answer.Step] = [.init(.write, 11, words: "[postcode]"), .init(.choose, 12, words: "[country]"), .init(.choose, 16, words: "[birthday]"), .init(.write, 20, words: "Please write to [postcode], not by phone.")]

    @Test func aBoxAListAndTheMiddleOfAText() async throws {
        let (ending, form, claude, check) = try await run(Homely(), Self.all)
        #expect(form.postcode == "SK9 4QT" && Form.countries[form.country] == "Portugal" && Form.months[form.month] == "May" && form.note == "Please write to SK9 4QT, not by phone.")
        // Claude sees that they're filled, and not with what.
        let second = claude.heard[1].words
        #expect(second.contains("holds \"[postcode]\"") && second.contains("Country (Threshold has chosen the answer for [country]):") && second.contains("Month (Threshold has chosen the answer for [birthday]):") && !second.contains("(chosen)"))
        #expect(!claude.heard.contains { $0.words.contains("SK9") || $0.words.contains("1984") } && claude.heard[0].instructions.contains("such as [postcode]"))
        #expect(ending == .done("Joined, for SK9 4QT."))
        // The site's last page says the country by itself, and this key lets it through hidden.
        #expect(claude.heard[2].words.contains("[country]") && check.isClean)
    }

    /// "[person 1]" and "[private 2]" go wherever "[postcode]" does: into a box, a sentence, a question to the person, their answer and the closing words.
    @Test func aLabelWorksWhereverItsWordsWould() async throws {
        var mask = Homely()
        (mask.kept["person 1"], mask.kept["private 2"], mask.isLabelling) = ("Signe", "a bad hip", true)
        let person = Nobody(.words("Yes, Signe, for a bad hip")), asking = Answer(note: "Asking", ask: "Is [person 1] the one who joins?")
        let (_, form, claude, check) = try await run(mask, [.init(.write, 11, words: "[postcode]"), .init(.write, 20, words: "For [person 1], who has [private 2].")], asking: asking, person: person)
        #expect(form.postcode == "SK9 4QT" && form.note == "For Signe, who has a bad hip." && person.inquiries.map(\.words) == ["Is Signe the one who joins?"])
        #expect(claude.heard[1].words.contains(Talk.answered("Yes, [person 1], for [private 2]")) && claude.heard[2].words.contains("holds \"For [person 1], who has [private 2].\""))
        #expect(!claude.heard.contains { $0.words.contains("Signe") || $0.words.contains("hip") } && check.toClaude.isEmpty && check.toSite.isEmpty)
        // Its instructions speak of nothing made up or covered, since there's nothing of either.
        #expect(claude.heard.allSatisfy { $0.instructions.contains("such as [person 1]") && !$0.instructions.contains(covered) && !$0.instructions.contains("made up") })
        // One that stays in a sentence never leaves, and one that does is found.
        (mask.fills, mask.blind) = (false, false)
        #expect(try await run(mask, [.init(.write, 20, words: "For [person 1]")]).ending == .heldBack(.madeUp))
        mask.blind = true
        #expect(try await run(mask, [.init(.write, 20, words: "For [person 1]")]).check.toSite.map(\.secret) == ["[person 1]"])
    }

    @Test func whatNoAnswerPlainlySaysIsntChosen() async throws {
        let (_, form, claude, _) = try await run(Homely(), [.init(.choose, 12, words: "[birthday]")])
        #expect(form.country == 0 && claude.heard[1].words.contains(Talk.noSuchAnswer))
    }

    @Test func aNameThatWasLeftOverNeverLeaves() async throws {
        let (ending, form, _, check) = try await run(Homely(fills: false), Self.all)
        #expect(ending == .heldBack(.madeUp) && form.postcode.isEmpty && check.toSite.isEmpty)
    }

    @Test func oneThatLeavesIsFound() async throws {
        let (_, _, _, check) = try await run(Homely(fills: false, blind: true), [Self.all[0], Self.all[3]])
        #expect(!check.isClean && check.toSite.map(\.secret) == ["[postcode]"])
    }

    @Test func whatIsToldAsItIsHasAnEntryOrIsAFind() async throws {
        let (_, _, _, without) = try await run(Homely(tells: true), Self.all)
        #expect(!without.isClean && Set(without.toClaude.map(\.secret)) == ["Portugal"])
        try JSONEncoder().encode([Telling(what: "Portugal", form: "country: Portugal", need: "Country")]).write(to: folder.appending(path: "tellings.json"))
        #expect(try RecordCheck(of: folder).isClean)
        // An entry for the country is none for anything else.
        try "The errand:\nborn: 9 May 1984, SK9 4QT\n\nThe page now:\n".write(to: folder.appending(path: "claude/009-asked.txt"), atomically: true, encoding: .utf8)
        #expect(Set(try RecordCheck(of: folder).toClaude.map(\.secret)) == ["1984-05-09", "SK9 4QT"])
    }

    @Test func aListsChosenAnswerIsFoundWhereItShows() async throws {
        _ = try await run(Homely(), Self.all)
        let file = folder.appending(path: "pages/002-shown.json")
        var page = try JSONDecoder().decode(Page.self, from: Data(contentsOf: file))
        page.lines[3].isOn = true
        try JSONEncoder().encode(page).write(to: file)
        #expect(try RecordCheck(of: folder).toClaude.map(\.secret) == ["Portugal"])
    }

    @Test func aSitesOwnBracketsArentALeftOverName() {
        for text in ["user[email]=x", "user[contact][email]=x", "a_[email]"] { #expect(!Named.isLeft("email", in: text), "\(text)") }
        for text in ["[email]", "email=[email]&x=1", "born=[email as x]", "user[email]=[email]"] { #expect(Named.isLeft("email", in: text), "\(text)") }
    }
}
