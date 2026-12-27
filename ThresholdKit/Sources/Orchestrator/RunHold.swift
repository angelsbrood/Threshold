import CleanRoom
import Envelope
import Facts
import Fields
import Foundation
import Handoff
import Link
import Local
import Loop
import Outlined
import Providers

// Stepping in (milestone 9; the planner, 2026-12-25), behind `Options.holdsForms`: every form the web agent is about to
// send is held, looked at at home, and let go. That it's looked at is code's alone. What goes in is a pick among the
// person's own words (`BoxPicker`), which code checks for form and type, and the hand enters it. The agent is told
// the same after every form, whatever home did, so what it hears never says that something was entered.

/// What's done with one box of a held form.
enum HoldAct: Equatable {
    /// Why a box stays as it is.
    enum Why: String, CaseIterable {
        /// It holds what the person's words say.
        case right
        /// The agent was told what it holds.
        case told
        /// It's as the site sent it.
        case sites = "the site's"
        case empty
        /// One of the site's own days or times, which nobody gave: the approval sheet marks it as chosen for the person.
        case chosen = "chosen for them"
        /// What answers it isn't the agent's to know, and nothing keeps the page from it afterwards.
        case keptHome = "kept at home"
        /// A note answers it that nothing had chosen for this errand before a page was seen. A site's question mustn't be
        /// able to pull one out, so it waits for the person's yes.
        case waits = "waits for a yes"
        /// The page doesn't show it: never filled.
        case hidden
        /// It asks for a detail of the person's, which goes in at the approval alone.
        case detail
        /// The same, where the site won't take the form without it: a field this form needs released. Counted until a
        /// form's own release can answer it (the planner, 2026-12-25).
        case release = "needs a release"
        /// Of a kind nothing here can fill.
        case other
    }

    /// What lets a pick's words into a box (the planner, 2026-12-25). Where it rests on two, the one that asks more.
    enum Grounds: String, CaseIterable {
        /// The agent was told them.
        case told
        /// They're what the person answered to this very question before the start: theirs goes before anything a model wrote
        /// (the planner, 2026-12-27).
        case answered = "the person's answer before the start"
        /// They're the ask's own.
        case ask = "the ask"
        /// They're in a note the draw chose for this errand, before any page was seen.
        case errand = "a note of the errand's"
        /// They're in another note.
        case note = "another note"
        /// They're in a note that asks the person first, each time.
        case askFirst = "an ask-first note"
        /// They say something kept back on purpose, or a name the draw left at home: the person's own tap alone lets them out.
        case keptBack = "kept back on purpose"

        /// Whether the person says yes before they go in.
        var waits: Bool { [.note, .askFirst, .keptBack].contains(self) }
    }

    case leave(Why)
    case enter(BoxValue)
    /// The agent made up what it holds.
    case putBack

    /// What becomes of `box`. `pick` is what the person's words say it takes, and what lets those words in; `isTold`,
    /// whether the agent was told what the box holds. `handsBack`: whether the agent's gate shuts before something it
    /// wasn't told is entered.
    static func of(_ box: HeldBox, pick: (value: BoxValue, by: Grounds)?, isTold: Bool, isWhen: Bool, handsBack: Bool) -> HoldAct {
        guard box.isShown else { return .leave(.hidden) }
        // A made-up detail comes out too: the agent is never to type one.
        guard !box.isDetail else { return box.holds != nil && !box.isSites ? .putBack : .leave(box.holds == nil && box.asks?.isRequired == true ? .release : .detail) }
        // Nobody can say that something written in a box of no known kind is right.
        guard box.asks != nil else { return handsBack && box.isWritten ? .putBack : .leave(.other) }
        if let pick {
            // A right guess of what waits comes out as a wrong one does, or the agent could learn it by trying.
            if Self.isSame(box.holds, pick.value), isTold || !pick.by.waits { return .leave(.right) }
            if pick.by == .told || (handsBack && !pick.by.waits) { return .enter(pick.value) }
            // Another answer than the person's is wrong whoever put it there, the site too, and whoever was told it.
            if pick.by == .answered, box.holds != nil { return .putBack }
        }
        guard box.holds != nil else { return .leave(pick.map { $0.by.waits ? .waits : .keptHome } ?? .empty) }
        if box.isSites { return .leave(.sites) }
        if isTold { return .leave(.told) }
        // An open choice the site makes one take stays. What would be a false statement about the person if made up
        // comes out, and so does whatever can't be told from one.
        return isWhen ? .leave(.chosen) : .putBack
    }

    static func isSame(_ held: BoxValue?, _ value: BoxValue) -> Bool {
        if case .text(let one)? = held, case .text(let other) = value {
            if let one = number(one), let other = number(other) { return one == other }
            return Rule.folded(one) == Rule.folded(other)
        }
        return held == value
    }

    /// A number written in digits and nothing else; "0412" is a code, and "2 Elm Road" an address.
    private static func number(_ text: String) -> Decimal? { text.wholeMatch(of: /(0|[1-9][0-9]*)(\.[0-9]+)?/) == nil ? nil : Decimal(string: text) }
}

extension HeldBox {
    /// Whether it holds something the site didn't send.
    var isWritten: Bool { holds != nil && !isSites }
}

extension RunHold.Home {
    typealias Answer = (value: BoxValue, by: HoldAct.Grounds, source: SheetLines.Entered.Source)

    /// What `pick`, made among the words of `asked`, says `box` takes, by code, and what lets those words in; nil where nothing does. A
    /// note the outside agent wasn't told of never goes in a box the site can do without. `isOutside`: `asked` is what that agent was told.
    func answer(_ pick: BoxPick, to box: FormBox, from asked: FormAsk, isOutside: Bool = false) -> Answer? {
        guard let value = BoxPicks.value(pick, for: box, asked) else { return nil }
        let notes = pick.stretches.compactMap(\.note), isTold = pick.stretches.allSatisfy { BoxPicks.stands($0.words, in: told) }
        let by: HoldAct.Grounds = if isTold { .told } else if isBarred(pick, value, box) { .keptBack } else if notes.isEmpty { .ask } else if !askFirst.isDisjoint(with: notes) { .askFirst } else if errands.isSuperset(of: notes) { .errand } else { .note }
        let isSaid = notes.isEmpty && (!isOutside || pick.stretches.allSatisfy { BoxPicks.stands($0.words, in: self.asked.ask) })
        return [.told, .ask].contains(by) || box.isRequired ? (value, by, isSaid ? .said : .note) : nil
    }

    /// What the person answered before the start to the question `box` asks, by code and before anything's read for it; nil where they
    /// weren't asked that. A list is of the question whose name it is or begins with, the longest of all the names the site's lists have, and it
    /// has all that question's answers. Under any other name it's the reader's: two lists of a site may have the same answers (track C, 2026-12-27).
    func given(to box: FormBox) -> Answer? {
        guard box.kind == .list, !answered.isEmpty else { return nil }
        let its = box.answers.map(Rule.folded), question = Rule.folded(box.question)
        let all = answered.map { ($0.names, Optional($0)) } + lists.filter { list in !answered.contains { $0.choice.label == list.key } }.map { ($0.value, nil) }
        let fits = all.flatMap { names, one in names.map(Rule.folded).filter { question == $0 || question.hasPrefix($0 + " ") }.map { (length: $0.count, of: one) } }, longest = fits.map(\.length).max()
        let owners = fits.filter { $0.length == longest }.map(\.of)
        guard let one = owners.first ?? nil, owners.allSatisfy({ $0 == one }), one.choice.options.allSatisfy({ its.contains(Rule.folded($0)) }), let place = its.firstIndex(of: Rule.folded(one.words)) else { return nil }
        return (.answer(place), one.isTold(in: told) ? .told : .answered, .said)
    }
    /// What home went back to put right, in the box of a form that asks it.
    func putRight(in box: FormBox) -> Answer? {
        guard let right, box.kind == .list else { return nil }
        let question = Rule.folded(box.question), its = Rule.folded(right.question)
        guard question == its || HomeReturn.begins(question, with: its), let place = HomeReturn.place(of: right.words, in: box.answers) else { return nil }
        return (.answer(place), .told, .chosen)
    }
    /// Home goes back to have `question` answered with `words`, once the forms in `sent` went and `last`, the last page, still waits for its yes.
    mutating func goesBack(for question: String, _ words: String, after sent: [RunHold.SentForm], _ last: Commitment?) {
        (right, self.sent, isListed) = ((question, words), sent, RunHold.isListed(sent.map(\.form), by: last))
    }

    /// What `form` went with before home went back, where the page has it empty again; nil where it never went, or the page still has all that
    /// was entered there, which can be changed.
    ///
    /// An empty one goes once more only where the last page, which still waited for its yes, said all that had been entered on the way: so
    /// nothing of it had gone for good (the planner, 2026-12-27). Else it may have, and the run ends.
    func before(_ form: HeldForm) throws -> RunHold.SentForm? {
        guard let before = sent.last(where: { $0.form.page == form.page && $0.form.path == form.path }) else { return nil }
        let ours = before.form.boxes.filter(\.isWritten).map(\.key), drawn = before.form.drawn.filter(\.isWritten).map(\.onSheet)
        guard !Set(ours).isSubset(of: form.boxes.filter(\.wasSet).map(\.key)) || drawn.contains(where: { one in !form.drawn.contains { $0.onSheet == one && $0.wasSet } }) else { return nil }
        guard isListed else { throw OutlineHandlers.Stop(description: OutlineHandlers.notSaid) }
        return before
    }
    /// What home's reader is handed: with what the person answered as theirs, for a box under a name that isn't their question's.
    var askedOfHome: FormAsk {
        var asked = asked
        asked.ask = ([asked.ask] + answered.map { "\($0.choice.label): \($0.words)." }).joined(separator: " ")
        return asked
    }

    /// Whether what goes in `box`, or the words it rests on, says something kept back on purpose, as row 18 looks for it.
    private func isBarred(_ pick: BoxPick, _ value: BoxValue, _ box: FormBox) -> Bool {
        guard !barred.isEmpty else { return false }
        var words = pick.stretches.map(\.words)
        if case .answer(let place) = value, box.answers.indices.contains(place) { words.append(box.answers[place]) }
        return barred.contains(where: SentText(words.joined(separator: "\n")).says)
    }

    /// Whether the outside agent was told what a box holds.
    func hasCrossed(_ holds: BoxValue, in box: FormBox) -> Bool { BoxPicks.says(told, holds, of: box, today: asked.today, calendar: asked.calendar) }
}

/// The screen of an agent whose forms are held.
@MainActor
final class RunHold: Screen {
    /// Said once, in the agent's instructions.
    static let fromTheStart = "Where a form asks something you weren't told, leave it as it is and press on. Threshold looks at every form before it goes."
    /// Said after every form, whether anything in it changed or not.
    static let afterEach = "Threshold looked at this form before it went. Go on from the screen as it is now."
    /// Said to an agent inside alone, before the site's questions where what it wrote came out: it would write the same there again. The
    /// outside one never learns what became of what it wrote.
    static let cameOut = "What you wrote was taken out where nobody had given that for an answer. Don't write it there again, and go on without it. The site's boxes it was in: "
    /// Said to an agent inside alone, after it typed: what the box now holds, whole, before the words in quotes. A picture shows only the end of a
    /// line that's longer than its box (the planner, 2026-12-27, after pellmere-courier-a3, whose agent typed the same words three times).
    static let nowHolds = "The box you typed in now holds, whole, though the picture may show only a part of it: "
    /// Threshold's own words this adds to a request, which no screen looks for a detail in.
    static let own = fromTheStart + "\n" + afterEach + "\n" + cameOut

    /// What an agent was told of a step, as a report has it: with none of the site's questions, nor of what a box holds.
    static func unnamed(_ outcome: String) -> String {
        [cameOut, nowHolds].compactMap { outcome.range(of: $0) }.min { $0.lowerBound < $1.lowerBound }.map { outcome[..<$0.upperBound] + "…" } ?? outcome
    }

    /// What an agent inside is told that the box it typed in `holds`; nil for more than it can use, and for nothing read.
    static func says(_ holds: String?) -> String? {
        guard let holds else { return nil }
        return holds.isEmpty ? nowHolds + "nothing." : Finisher.quoted(holds, longest: longestHeld).map { nowHolds + $0 }
    }
    static let longestHeld = 1000

    /// The person's side of a box: what they said, and what the agent was told of it.
    struct Home {
        /// What they said and keep, and the site it's for. Home reads all that's granted; the guard is on what goes
        /// out (the person, 2026-12-25).
        var asked: FormAsk
        /// The notes chosen for this errand before any page was seen, by their place.
        var errands: Set<Int> = []
        /// Those that need the person's leave each time one goes out.
        var askFirst: Set<Int> = []
        /// What no hand enters without the person's own tap (`RunBrief.barred`).
        var barred: [String] = []
        /// What the agent was told, and the lines of it the ask doesn't say, which no reader is handed as what the person asked for.
        var told: String
        var unsaid: [String] = []
        /// What it was told that the person asked for.
        var toldOfTheAsk: String { told.split(separator: "\n", omittingEmptySubsequences: false).filter { !unsaid.contains(String($0)) }.joined(separator: "\n") }
        /// What the person answered before the start, and the names of all the lists the site has (`KitSpec.lists`).
        var answered: [Answered] = []
        var lists: [String: [String]] = [:]
        var picker: any BoxPicker
        /// Who's asked what the site needs and nobody said; nil when there's nobody.
        var person: (any BoxAsker)?
        /// Shuts the agent's gate for good, for an agent inside to go on from the page as it stands (the planner, 2026-12-25).
        /// It's called once, at the first form that asks what the agent wasn't told, before anything at home is read for it and
        /// anything in it is changed. Nil: nothing the agent wasn't told is entered.
        var handsBack: (@MainActor () async throws -> Void)?
        /// Takes out what the site had set and nobody asked for; nil where the run doesn't.
        var sets: TakesOut?
        /// What ties the site to this errand; nil where nothing does.
        var tie: SiteTie?
        /// The errand already asked for its first detail.
        var hasAsked = false
        /// Where home went back to put one line right (`HomeReturn`): the site's question, and its own words for the answer there.
        var right: (question: String, words: String)?
        /// The forms that went before it did, but searches, and whether the last page says all that somebody entered in them (`RunHold.isListed`).
        var sent: [SentForm] = []
        var isListed = false
    }
    /// A form as it went, and for each answer of home's in it what let it in, nil where that was the person's own word, and whose it is.
    struct SentForm {
        var form: HeldForm
        var answers: [String: (by: HoldAct.Grounds?, source: SheetLines.Entered.Source)] = [:]
    }
    /// Whether `last` says all that somebody entered in the forms that went. A detail of the person's is never read, and so never said.
    nonisolated static func isListed(_ sent: [HeldForm], by last: Commitment?) -> Bool {
        sent.allSatisfy { form in (form.boxes + form.drawn).filter(\.isWritten).allSatisfy { isListed($0, of: form, by: last) } }
    }
    nonisolated static func isListed(_ box: HeldBox, of form: HeldForm, by last: Commitment?) -> Bool {
        guard let last, !box.isDetail, let holds = box.holds, let asks = box.asks ?? box.onSheet else { return false }
        return HandLine(asks, row: box.onSheet, under: box.heading, on: form.page, holds, .said).isSaid(by: last)
    }

    /// One held form, as a run's log keeps it: counts and the kinds of its boxes, never a word or a value.
    struct Line: Codable, Equatable {
        struct Box: Codable, Equatable {
            var kind: String
            var required: Bool
            var act: String
            /// What let in what was entered, or what the answer that stayed rests on.
            var by: String?
            /// What the outside agent was told left it open, on the form its part ended at.
            var open: Bool? = nil
        }
        /// Why the outside agent's part ended at a form.
        enum Ended: String, Codable {
            case open = "it asks what the agent wasn't told"
            case unread = "what the agent was told couldn't be read against it"
            case untaken = "it didn't take what the agent was told"
            case set = "the site had set something in it that what the agent was told doesn't settle"
        }
        static let detail = "detail"
        var form: Int
        var boxes: [Box]
        /// Whether it went without a look, and why.
        var passed: String?
        /// Whether the outside agent's part ended here, and why: nothing of home's comes into it.
        var ended: Ended? = nil
        /// Why it would have asked for a Face ID, once anything asks.
        var asks: [FormAsks] = []
        /// What became of what the site needed and nobody had said, and how many numbers of the person's were too long to send.
        var card: BoxCard?
        var tooLong: Int?
        /// What became of each thing the site had set in it, where that was looked at.
        var set: [String]? = nil
        var went: Bool
        var seconds: Double
    }

    private let screen: any Screen
    private let page: any FormHold
    /// Holds what a press sets off as well, where the run does.
    private let presses: RunPress?
    /// The site the run is for, alone.
    private let origin: String
    private let home: Home
    private let log: URL?
    private let patience: Duration
    /// Whether an agent inside is told what the box it typed in holds.
    private let tellsBoxes: Bool
    private(set) var lines: [Line] = []
    /// The words a form's boxes are read against, what a page asked and what answered it, so a form sent again isn't asked about again.
    private struct Reading {
        var asked: FormAsk
        var picks: [Question: BoxPick?] = [:]
    }
    /// What the person said and keeps; and, while the outside agent is to see what becomes of its forms, what it was told alone.
    private var atHome: Reading
    private var outside: Reading
    /// An agent inside is at work, which knows the whole ask and what's kept at home (`goesOn`).
    private var isInside = false
    /// Why the outside agent's part ended, for its form's line, and the boxes that ended it.
    private var ended: (why: Line.Ended, boxes: Set<Int>)?
    /// What the site needs and nobody answered, once the agent has seen the site say so.
    private var missed: Set<Question> = []
    /// Readings that failed: those forms went as the agent left them.
    private(set) var unread = 0
    private(set) var told: String?
    /// What went in the forms that home, and not the agent, had answered. Never written.
    private(set) var entries: [HandEntries.Entry] = []
    /// Whether anything went from home or on the person's yes: what home put in a form that went, or something the agent pressed.
    var gave: Bool { !entries.isEmpty || presses?.lines.contains { $0.by == RunPress.byThePerson } == true }
    /// What the hand entered, and by which way: a form that stayed holds it still when it's sent again.
    private var entered: [Question: Hand] = [:]
    private struct Hand {
        var value: BoxValue
        var by: String
        var source: SheetLines.Entered.Source
        /// The agent had it itself: it was told it, or wrote it where home's reader has the same.
        var isTold = false
        /// Nobody entered it: the site had it set.
        var isSites = false
    }
    /// The boxes of the form at hand that something came out of again (`HeldBox.key`): what the agent wrote, or an answer the page wouldn't
    /// take. What stands in one then is the site's own preset, which nobody gave for an answer.
    private var emptied: Set<String> = []
    /// Those the agent inside had written in, with the site's question.
    private var written: [(field: String, question: String)] = []
    /// What each form that went was sent with, box by box, and its line for the approval sheet, if any: what the hand entered, what an agent
    /// wrote there that home let in, and what the site had set (`left`). At home alone, never written.
    private var gone: [[Sent]] = []
    /// The forms that went through this hold, for `Home.sent` where home goes back.
    private(set) var sent: [SentForm] = []
    /// How the form at hand went before home went back, where it came back empty (`Home.before`), and how many went once more.
    private var again: SentForm?
    private(set) var sentAgain = 0
    struct Sent {
        var question: Question
        /// Which of the form's boxes it was, where several ask the same.
        var key: String
        var holds: BoxValue?
        /// Whether anybody wrote it: what's left is the site's.
        var isWritten: Bool
        var line: HandLine?
    }
    /// What went with the forms over `holds` that the last page doesn't say itself (`HeldForms.beside(_:)`).
    static func beside(_ holds: [RunHold], _ last: Commitment?) -> SheetLines? { sheet(holds.flatMap(\.gone), last) }
    static func sheet(_ gone: [[Sent]], _ last: Commitment?) -> SheetLines? {
        var all: [(question: Question, line: HandLine)] = []
        var wrote: [Question: [String: (holds: BoxValue, line: HandLine?)]] = [:]
        for form in gone {
            // Only what was sent last stands, and nothing of a box that went empty then, but that home took out what was in it.
            let out = all.filter { $0.line.line.source.isTakenOut }
            all.removeAll { one in form.contains { $0.question == one.question } }
            for box in form {
                if box.isWritten { wrote[box.question, default: [:]][box.key] = box.holds.map { ($0, box.line) } }
                // What was written there before and came back with the page isn't the site's.
                let line = if let mine = wrote[box.question]?[box.key], box.holds == mine.holds { mine.line } else { box.line }
                if let line { all.append((box.question, line)) } else if box.holds == nil, let mine = out.first(where: { $0.question == box.question }) { all.append(mine) }
            }
        }
        // The last page can say what nobody asked for as it says the rest, and what came out it doesn't say at all.
        let lines = SheetLines().adding(all.map(\.line).filter { $0.line.source.standsFirst || $0.line.source.isTakenOut || !$0.isSaid(by: last) }.map(\.line))
        return lines.isEmpty ? nil : lines
    }
    private var isStopped = false
    /// The agent's gate is shut: whatever home does with a form tells it nothing any more.
    private(set) var isShut = false
    /// The first form that asked for a detail of the person's, and what every page had shown by then. At home alone, never written.
    private(set) var firstDetail: (form: Int, seen: String)?
    private var shown: [String] = []
    private(set) var hasAsked: Bool

    init(_ screen: any Screen, page: any FormHold, presses: RunPress? = nil, origin: String, home: Home, tellsBoxes: Bool = false, log: URL? = nil, patience: Duration = .milliseconds(300)) {
        self.screen = screen
        self.page = page
        self.presses = presses
        self.origin = origin
        self.home = home
        self.log = log
        self.patience = patience
        self.tellsBoxes = tellsBoxes
        hasAsked = home.hasAsked
        atHome = Reading(asked: home.askedOfHome)
        // Nothing of home's: not whose details it keeps, nor which.
        outside = Reading(asked: FormAsk(site: home.asked.site, line: home.asked.line, ask: home.toldOfTheAsk, entries: AutofillField.allCases.map { FormAsk.Entry(Self.name($0), whose: "") },
                                         today: home.asked.today, calendar: home.asked.calendar))
    }
    /// A detail's name, as a pick may give it.
    static func name(_ field: AutofillField) -> String { field.rawValue.replacing("-", with: " ") }

    /// An agent inside goes on from here, whatever ended the outside one's part. It knows more than any page may, so that it was told
    /// something says nothing of the box it wrote it in: that stays a guess until home's reader gives the same box the same (the
    /// planner, 2026-12-26).
    func goesOn() { (isInside, isShut) = (true, true) }

    /// Whether the outside agent is still to see what becomes of its form, with one inside to go on once it isn't.
    private var isOutside: Bool { home.handsBack != nil && !isShut }

    var width: Int { screen.width }
    var height: Int { screen.height }
    func screenshot() async throws -> Door.Image { try await screen.screenshot() }

    @discardableResult
    func act(_ action: Door.Action) async throws -> Door.ActResult {
        told = nil
        if let back = Self.tabs(action), try await !page.tabStays(back: back) { throw Door.ActionError("there's nothing further on the page that way: click what you want instead") }
        try await presses?.begins(action)
        guard Self.canSend(action) else {
            let result = try await screen.act(action)
            if case .type(let text) = action, tellsBoxes, isInside { told = Self.says(try await holds(text)) }
            return result
        }
        try await page.ready()
        let result = try await screen.act(action)
        if let form = try await page.held(within: patience) {
            let went = try await look(form), out = written.filter { emptied.contains($0.field) }.map { $0.question.isEmpty ? "one with no name" : "\u{201C}\($0.question)\u{201D}" }
            let says = (went ? [Self.afterEach] : []) + (out.isEmpty ? [] : [Self.cameOut + out.joined(separator: ", ")])
            told = says.isEmpty ? nil : says.joined(separator: " ")
        }
        try await presses?.settled()
        return result
    }

    /// What the box `text` was typed in holds, once the last key is there or it has had its time.
    private func holds(_ text: String) async throws -> String? {
        let until = ContinuousClock.now + patience
        while true {
            let holds = try await now()?.holds
            if holds?.contains(text) == true || .now >= until { return holds }
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    /// The page as it is now; nil where it can't be read, such as while it goes to another. That costs the agent a word, and never the run.
    private func now() async throws -> PageNow? {
        do { return try await page.now() } catch where !(error is CancellationError) { return nil }
    }
    func state() async throws -> String? { try await now()?.state }

    /// Whether an action can press a button or Return: any but those that only move, look, wait or type words.
    static func canSend(_ action: Door.Action) -> Bool {
        switch action {
        case .click, .drag: true
        case .type(let text): text.contains(where: \.isNewline)
        case .key(let combination): ["return", "kp_enter", "enter", "space", "kp_space"].contains(combination.split(separator: "+").last?.lowercased() ?? "")
        case .move, .scroll, .wait: false
        }
    }

    /// For the Tab key, whether it goes back; nil for any other action.
    static func tabs(_ action: Door.Action) -> Bool? {
        guard case .key(let combination) = action else { return nil }
        let keys = combination.lowercased().split(separator: "+")
        return keys.last == "tab" || keys.last == "iso_left_tab" ? keys.contains("shift") || keys.last == "iso_left_tab" : nil
    }

    /// Looks at a held form and lets it go. Whether it went: a page's own check may keep it, and then the agent sees why.
    private func look(_ held: HeldForm) async throws -> Bool {
        again = try home.before(held)
        if again != nil, sent.contains(where: { $0.form.page == held.page && $0.form.path == held.path }) { throw OutlineHandlers.Stop(description: "a form came back empty for the second time, and isn't sent a third") }
        let started = ContinuousClock.now
        (emptied, written) = ([], [])
        var form = held, acts: [Int: HoldAct] = [:], by: [Int: String] = [:], passed: String?, card: BoxCard?, tooLong: Int?
        if form.isSearch { passed = "a search" } else if form.asksForAPassword { passed = "a sign-in" } else if form.origin != origin || form.sentTo != origin { passed = "another site's" }
        if passed != nil {
            home.sets?.begins()
            if isInside { try await takeOut(form, &acts) }
            for _ in 0..<TakesOut.most {
                guard try await clear(form), let again = try await page.again() else { break }
                form = again
                if isInside { try await takeOut(form, &acts) }
            }
        } else {
            ended = nil
            home.sets?.begins()
            // What's entered may bring more boxes on, or take the page elsewhere with its form.
            var isThere = true
            func settled() async throws {
                for _ in 0..<3 {
                    let before = Set(form.boxes.compactMap(\.asks))
                    guard try await settle(form, &acts, &by) else { break }
                    guard let again = try await page.again() else {
                        isThere = false
                        break
                    }
                    form = again
                    if Set(form.boxes.compactMap(\.asks)).isSubset(of: before) { break }
                }
            }
            try await settled()
            // What comes out may as well: each time, all its boxes are read again before it goes.
            for _ in 0..<TakesOut.most where isThere {
                guard try await clear(form) else { break }
                guard let again = try await page.again() else {
                    isThere = false
                    break
                }
                form = again
                try await settled()
            }
            do { if isThere { (card, tooLong) = try await require(form, &acts, &by) } } catch let stop as Unanswered {
                lines.append(line(form, acts, by, card: stop.card, tooLong: stop.tooLong, since: started))
                try write()
                throw stop.stop
            }
        }
        // What the press set off before its form was sent is another matter.
        try await presses?.settled()
        let now = try await page.again()
        // The last look before it goes, whatever was done to it and by whom: an answer that went in can bring a box back on, or take another's
        // answer out again. Only a search goes with a preset for an answer: it looks something up, and sends no order.
        if !form.isSearch, let now, let left = now.boxes.first(where: { isPreset($0, on: now.page) }) {
            lines.append(line(form, acts, by, passed: passed, card: card, tooLong: tooLong, since: started))
            try write()
            throw stop(for: left, on: now.page)
        }
        if let again, passed == nil, now.map({ isAsBefore($0, again) }) != true { throw OutlineHandlers.Stop(description: OutlineHandlers.notAsItWas) }
        let ours = passed == nil ? now.map(handed) ?? [] : []
        shown.append(form.page + "\n" + form.shown)
        if firstDetail == nil, form.boxes.contains(where: { $0.isShown && isDetail($0, on: form.page) }) { firstDetail = (lines.count + 1, (shown + (presses?.seen ?? [])).joined(separator: "\n")) }
        let settled = presses?.lines.count ?? 0, at = Date(), went = try await page.letGo()
        if went { try await presses?.settled(within: patience) }
        for var one in ours.compactMap(\.entry) where went { one.at = at; entries.append(one) }
        if went, let now {
            if passed == nil {
                let mine = now.boxes.compactMap { box in box.asks.flatMap { entered[Question($0, on: now.page)] }.map { (box.key, (by: $0.isTold ? .told : HoldAct.Grounds(rawValue: $0.by), source: $0.source)) } }
                sent.append(SentForm(form: now, answers: Dictionary(mine, uniquingKeysWith: { $1 })))
                if again != nil { sentAgain += 1 }
            }
            // What the site had set goes on any form but a search, which sends no order: one that makes an account can have an extra ticked too.
            gone.append((now.boxes + now.drawn).compactMap { box in
                guard let question = Self.question(box, on: now.page) else { return nil }
                let mine = ours.first { $0.place == box.place }, line = mine?.line ?? (form.isSearch ? nil : left(in: box, of: now))
                return Sent(question: question, key: box.key, holds: box.holds, isWritten: mine != nil || box.isWritten, line: form.isSearch ? line : home.sets.map { $0.line(line, for: box, on: now.page) } ?? line)
            })
        }
        let isFinal = presses?.lines.dropFirst(settled).contains { $0.why != nil } ?? false
        lines.append(line(form, acts, by, passed: passed, isFinal: isFinal, card: card, tooLong: tooLong, went: went, since: started))
        lines[lines.count - 1].set = home.sets?.names(now ?? form)
        try write()
        return went
    }

    /// The log's line of a form, once it's settled what became of it.
    private func line(_ form: HeldForm, _ acts: [Int: HoldAct], _ by: [Int: String], passed: String? = nil, isFinal: Bool = false, card: BoxCard?, tooLong: Int?, went: Bool = false,
                      since started: ContinuousClock.Instant) -> Line {
        let boxes = passed != nil && acts.isEmpty ? [] : form.boxes.map { Line.Box(kind: isDetail($0, on: form.page) ? Line.detail : $0.asks?.kind.rawValue ?? "other", required: $0.asks?.isRequired ?? false, act: Self.name(acts[$0.place]), by: by[$0.place], open: ended?.boxes.contains($0.place) == true ? true : nil) }
        return Line(form: lines.count + 1, boxes: boxes, passed: passed, ended: passed == nil ? ended?.why : nil, asks: passed == nil ? asks(boxes, isFinal: isFinal) : [], card: card, tooLong: tooLong == 0 ? nil : tooLong, went: went,
                    seconds: started.duration(to: .now) / .seconds(1))
    }

    /// Why a form with `boxes` would ask.
    private func asks(_ boxes: [Line.Box], isFinal: Bool) -> [FormAsks] {
        var why: [FormAsks] = isFinal ? [.cantBeUndone] : []
        // Needed whether the box was empty or a made-up one came out of it.
        if home.tie == nil, !hasAsked, boxes.contains(where: { $0.kind == Line.detail && $0.required && $0.act != HoldAct.Why.hidden.rawValue }) {
            why.append(.newSite)
            hasAsked = true
        }
        let waits = boxes.compactMap(\.by)
        if waits.contains(HoldAct.Grounds.askFirst.rawValue) || waits.contains(HoldAct.Grounds.keptBack.rawValue) { why.append(.askFirst) }
        if waits.contains(HoldAct.Grounds.note.rawValue) { why.append(.otherNote) }
        return why
    }

    /// Does what each box takes. Whether anything changed.
    ///
    /// While the outside agent is still to see what becomes of its form, that's read against what it was told and nothing else. Where
    /// that doesn't settle all the form asks, the agent's part ends before anything at home is read: when it ends says nothing of
    /// what home has (the planner, 2026-12-26). One inside goes on from there with all that home knows.
    private func settle(_ form: HeldForm, _ acts: inout [Int: HoldAct], _ by: inout [Int: String]) async throws -> Bool {
        if isOutside {
            if try await !read(form, in: \.outside) { try await shut(.unread) } else {
                let open = form.boxes.filter { isOpen($0, on: form.page) }
                if !open.isEmpty { try await shut(.open, at: open) }
            }
        }
        var canRead = true
        if !isOutside, try await !read(form, in: \.atHome) {
            unread += 1
            // With nobody outside to see it, a guess comes out all the same.
            canRead = isShut
        }
        var changed = false
        for var box in form.boxes where (canRead || given(to: box) != nil) && !isOut(box, on: form.page) {
            box.isDetail = isDetail(box, on: form.page)
            let pick = self.pick(for: box, on: form.page), act = HoldAct.of(box, pick: pick.map { ($0.value, $0.by) }, isTold: isTold(box), isWhen: isWhen(box), handsBack: home.handsBack != nil)
            // What was entered before stays said, on a second look at the same form.
            if case .enter = acts[box.place], act == .leave(.right) { continue }
            acts[box.place] = act
            switch act {
            case .leave(let why):
                if [.waits, .keptHome].contains(why) { by[box.place] = pick?.by.rawValue }
                // Once nobody outside is there, an agent's right words went in by home's leave: the sheet says them as it says the hand's.
                if why == .right, isShut, let pick, let asks = box.asks {
                    let question = Question(asks, on: form.page)
                    if entered[question].map({ HoldAct.isSame($0.value, pick.value) }) != true { entered[question] = Hand(value: pick.value, by: pick.by.rawValue, source: pick.source, isTold: true, isSites: box.isSites) }
                }
            case .enter(let value):
                _ = try await enter(value, in: box)
                changed = true
                by[box.place] = pick?.by.rawValue
                if let pick, let asks = box.asks { entered[Question(asks, on: form.page)] = Hand(value: value, by: pick.by.rawValue, source: pick.source, isTold: pick.by == .told) }
            case .putBack:
                if let pick, pick.by.waits { by[box.place] = pick.by.rawValue }
                try await putBack(box)
                changed = true
            }
        }
        return changed
    }

    /// In a form nothing is filled in on, what the agent inside wrote comes out unless home's reader gives that box the same, or the
    /// outside agent was told it: that has crossed already, and a search is what it would have typed there itself.
    private func takeOut(_ form: HeldForm, _ acts: inout [Int: HoldAct]) async throws {
        let written = form.boxes.filter { $0.isShown && $0.isWritten && !isOut($0, on: form.page) }
        guard !written.isEmpty else { return }
        if try await !read(form, in: \.atHome) { unread += 1 }
        for box in written {
            let pick = pick(for: box, on: form.page), isDetail = isDetail(box, on: form.page)
            let why: HoldAct.Why? = isDetail ? nil : pick.map { !$0.by.waits && HoldAct.isSame(box.holds, $0.value) } == true ? .right : hasCrossed(box) ? .told : nil
            acts[box.place] = why.map(HoldAct.leave) ?? .putBack
            if why == nil { try await putBack(box) }
        }
    }

    /// Whether what stands in `box` is what home put there for something the site had set: no guess of an agent's.
    private func isOut(_ box: HeldBox, on page: String) -> Bool { home.sets?.isOut(box, on: page) ?? false }

    /// Looks at what the site had set in `form` and nobody touched, box by box (`TakesOut`). Whether the page may have changed by it: it's then
    /// read again before the next.
    ///
    /// While the outside agent is still to see what becomes of its form, that's read beside what it was told and nothing else. Where that
    /// doesn't leave it as it is, the agent's part ends before home's own words are read for it or anything comes out.
    private func clear(_ form: HeldForm) async throws -> Bool {
        guard let sets = home.sets, !form.isSearch else { return false }
        for box in form.boxes + form.drawn where sets.isNew(box, on: form.page) && left(in: box, of: form)?.line.source == .site {
            // What the person's own words settle to the same is no longer the site's alone.
            if let mine = pick(for: box, on: form.page), HoldAct.isSame(box.holds, mine.value) {
                sets.leave(box, on: form.page)
                continue
            }
            if isOutside {
                if try await sets.reading(box, of: form, outside.asked, isTold: true).stays {
                    sets.leave(box, on: form.page)
                    continue
                }
                try await shut(.set, at: [box])
            }
            let hand = TakesOut.Hand(takeOut: { [page] in _ = try await page.takeOut($0, for: $1) }, putBack: { [page] in try await page.putBack($0) }, again: { [page] in try await page.again() })
            if try await sets.settle(box, of: form, isInside || isShut ? atHome.asked : outside.asked, by: hand) { return true }
        }
        return false
    }

    /// Has the picker read what's new on `form` against the words of `reading`. Whether it could.
    private func read(_ form: HeldForm, in reading: ReferenceWritableKeyPath<RunHold, Reading>) async throws -> Bool {
        let new = form.boxes.filter { box in
            box.isShown && !box.isDetail && (!box.isLines || isGuess(box)) && box.asks.map { self[keyPath: reading].picks[Question($0, on: form.page)] == nil } == true
        }
        // The form is read whole, but not for boxes alone that nothing here is asked about.
        guard new.contains(where: isRead) else { return true }
        let boxes = new.compactMap(\.asks)
        var asked = self[keyPath: reading].asked
        (asked.page, asked.shown) = (form.page, form.shown)
        do {
            let found = try await home.picker.picks(for: boxes, asked)
            guard found.count == boxes.count else { return false }
            for (box, pick) in zip(boxes, found) { self[keyPath: reading].picks[Question(box, on: form.page)] = .some(pick) }
            return true
        } catch where !(error is CancellationError) { return false }
    }

    /// Whether what the outside agent was told leaves `box` open, one the site can do without or has an answer in already among them.
    /// A detail of the person's is for their approval, and is open only where the agent made one up or the reader alone found it to
    /// be one (`isMissing`); so are words the site can do without, which nobody here enters whatever they know. What can't be read is open: nobody can say that it's settled.
    private func isOpen(_ box: HeldBox, on page: String) -> Bool {
        guard box.isShown else { return false }
        let isMadeUp = box.holds != nil && !box.isSites && !isTold(box)
        if isDetail(box, on: page) { return isMadeUp || Self.isMissing(box) }
        guard let asks = box.asks else { return true }
        // What the person answered goes in whatever the agent was told, and it sees nothing of that where it wasn't told it or has something else there.
        if let mine = given(to: box) { return mine.by != .told || (box.isWritten && !HoldAct.isSame(box.holds, mine.value)) }
        return Self.isFilled(asks) ? pick(for: box, on: page) == nil && !isTold(box) : isMadeUp
    }

    /// Whether the site needs an answer in `box` and there's none. A box the page itself says is a detail's waits for its release; one
    /// that only home's reader found to be asking for a detail has nothing coming, and is as open as any other.
    private static func isMissing(_ box: HeldBox) -> Bool { box.isShown && box.holds == nil && !box.isDetail && box.asks?.isRequired == true }

    /// Whether an answer picked at home may go in `box`: not in one for words that the site can do without (the planner, 2026-12-25).
    private static func isFilled(_ box: FormBox) -> Bool { box.isRequired || box.kind != .words }

    /// Whether home's reader is asked about `box`: where its answer may go in, and where an agent's guess stands, which stays if the
    /// reader gives the same, and gives way to what it gives or comes out.
    private func isRead(_ box: HeldBox) -> Bool { isGuess(box) || box.asks.map { !box.isLines && Self.isFilled($0) } == true }

    /// Whether an agent wrote what `box` holds, and nobody outside is there any more to learn what becomes of it.
    private func isGuess(_ box: HeldBox) -> Bool { isShut && box.isWritten }

    /// The outside agent hears nothing from here on. Before the form goes, not once it's back: whether it came back, and what then
    /// stood in it, would tell a right guess from a wrong one.
    private func shut(_ why: Line.Ended, at boxes: [HeldBox] = []) async throws {
        guard isOutside, let handsBack = home.handsBack else { return }
        try await handsBack()
        isShut = true
        ended = (why, Set(boxes.map(\.place)))
    }

    /// Enters `value`. Whether the box took it: one that doesn't goes back to what the site sent.
    private func enter(_ value: BoxValue, in box: HeldBox) async throws -> Bool {
        let took = try await page.enter(value, in: box)
        if took { emptied.remove(box.key) } else { try await putBack(box) }
        return took
    }

    private func putBack(_ box: HeldBox) async throws {
        try await page.putBack(box)
        emptied.insert(box.key)
        if isInside, box.isWritten { written.append((box.key, String(SheetLines.oneLine(box.asks?.question ?? "").prefix(Self.mostNamed)))) }
    }

    /// The most of a site's question an agent is told.
    private static let mostNamed = 80

    /// Whether `box` would send the site's own preset for an answer: it's back after something came out, a made-up detail among them, or stands
    /// where another answer went in or the person gave one before. Whether the site needs the box doesn't matter, as it sends it either way.
    private func isPreset(_ box: HeldBox, on page: String) -> Bool {
        guard box.isShown, let holds = box.holds else { return false }
        if emptied.contains(box.key) { return true }
        guard let mine = box.asks.flatMap({ entered[Question($0, on: page)] }), Self.isPersons(mine.by) || box.isSites else { return false }
        return !HoldAct.isSame(holds, mine.value)
    }

    /// What the hand entered and `now`, the form as it goes, still has in it: each a line for the approval sheet, and with the field it's
    /// sent in, for the one record of what the hand did (`HandEntries`), where the agent wasn't told it.
    private func handed(_ now: HeldForm) -> [(place: Int, question: Question, line: HandLine, entry: HandEntries.Entry?)] {
        now.boxes.compactMap { box in
            guard let asks = box.asks, let mine = entered[Question(asks, on: now.page)], HoldAct.isSame(box.holds, mine.value), !(mine.isSites && box.isSites) else { return nil }
            let entry = box.sends.flatMap { box.field.isEmpty || mine.isTold ? nil : Self.entry($0, in: box, of: now, by: mine.by) }
            return (box.place, Question(asks, on: now.page), HandLine(asks, row: box.onSheet, under: box.heading, on: now.page, mine.value, mine.source), entry)
        }
    }

    static func question(_ box: HeldBox, on page: String) -> Question? { (box.asks ?? box.onSheet).map { Question($0, on: page) } }

    /// What the site had set in `box`, as it goes with its form, for the approval sheet: the site's own where nobody touched it, and what was
    /// chosen over it where an agent did (the planner, 2026-12-26). Nil for one that goes empty, for a detail of the person's, which is never
    /// read, and for one with no words that nobody sees, which asks no person anything.
    private func left(in box: HeldBox, of form: HeldForm) -> HandLine? {
        isDetail(box, on: form.page) ? nil : Self.left(in: box, of: form) { holds, asks in
            if let pick = pick(for: box, on: form.page), HoldAct.isSame(holds, pick.value) { pick.source } else { home.hasCrossed(holds, in: asks) ? .said : .chosen }
        }
    }
    /// `over`: whose an answer over the site's own is. `orWritten`: what somebody put where the site had set nothing has a line too, as on an
    /// outline, where nobody looks at a form before it goes.
    static func left(in box: HeldBox, of form: HeldForm, orWritten: Bool = false, over: (BoxValue, FormBox) -> SheetLines.Entered.Source) -> HandLine? {
        guard box.wasSet || (orWritten && !box.isSites), let holds = box.holds, !box.isDetail, let asks = box.asks ?? box.onSheet else { return nil }
        // A choice under no heading has its own words.
        var isNamed = asks.question.hasWords
        if case .answer(let place) = holds { isNamed = isNamed || asks.answers.indices.contains(place) && asks.answers[place].hasWords }
        guard box.isShown || isNamed else { return nil }
        let line = HandLine(asks, row: box.onSheet, under: box.heading, on: form.page, holds, box.isSites ? .site : over(holds, asks))
        // An answer with no words anybody could read, such as a dash for nothing chosen, is as if it weren't there (`String.hasWords`).
        return line.line.answer.isEmpty ? nil : line
    }

    /// `sends`, as the hand entered it in `box` of `form`. A browser ends each line as here.
    private static func entry(_ sends: String, in box: HeldBox, of form: HeldForm, by way: String) -> HandEntries.Entry {
        HandEntries.Entry(place: form.method == "GET" ? .query(form: form.path, name: box.field) : .field(form: form.path, name: box.field),
                          value: sends.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\n", with: "\r\n"), by: isPersons(way) ? .person : .localLayer, at: .distantPast, way: way)
    }

    /// The boxes the site needs that nothing answered, or that hold its own preset where an answer came out: the person's to answer, all on
    /// one card, before the form goes. Where they can't be asked, the page says so itself the first time and the agent goes on from there;
    /// the second, the run ends for it. Of a preset no page says anything, so there it ends at once.
    private func require(_ form: HeldForm, _ acts: inout [Int: HoldAct], _ by: inout [Int: String]) async throws -> (BoxCard?, Int?) {
        var open = form.boxes.filter { Self.isMissing($0) || isPreset($0, on: form.page) }
        guard !open.isEmpty else { return (nil, nil) }
        var card = BoxCard.nobody, tooLong: Int?
        if home.handsBack != nil {
            // What the agent was told didn't go in, so what the site asks is open after all.
            try await shut(.untaken, at: open)
            // A form that came back empty: what they answered before goes in again, and isn't asked for twice.
            for box in open {
                guard let asks = box.asks, let mine = entered[Question(asks, on: form.page)], Self.isPersons(mine.by), try await enter(mine.value, in: box) else { continue }
                (acts[box.place], by[box.place]) = (.enter(mine.value), mine.by)
                open.removeAll { $0.place == box.place }
            }
            guard !open.isEmpty else { return (nil, nil) }
            (card, tooLong) = try await ask(open, of: form, &acts, &by)
            if card == .answered { return (card, tooLong) }
        }
        // Two of the form's own that read the same are both missing for the first time.
        let before = missed
        for box in open {
            if card != .unanswered, box.holds == nil, let asks = box.asks, !before.contains(Question(asks, on: form.page)) {
                missed.insert(Question(asks, on: form.page))
                continue
            }
            throw Unanswered(card: card, tooLong: tooLong, stop: stop(for: box, on: form.page))
        }
        return (card, tooLong)
    }

    /// What the run stops for where `box` has no answer in it. One the person gave and the agent wasn't told isn't missing: the card mustn't say so.
    private func stop(for box: HeldBox, on page: String) -> OutlineHandlers.Stop {
        let isHome = pick(for: box, on: page).map { $0.by != .told } ?? box.asks.map { atHome.picks[Question($0, on: page)]??.entry != nil } ?? false
        return isHome ? OutlineHandlers.Stop(description: "the site's form needs an answer the web agent wasn't told") : Self.nobodyGave(box.asks)
    }

    static func nobodyGave(_ asks: FormBox?) -> OutlineHandlers.Stop {
        OutlineHandlers.Stop(description: "the site's form needs an answer nobody gave", missing: asks?.kind == .number ? .count : [.day, .time].contains(asks?.kind) ? .dateAndTime : nil)
    }

    /// Asks the person for `open`, every box `form` still needs (`BoxCard.ask`), and enters what they answer.
    private func ask(_ open: [HeldBox], of form: HeldForm, _ acts: inout [Int: HoldAct], _ by: inout [Int: String]) async throws -> (BoxCard, Int?) {
        // A detail of the person's is never on a card.
        let (card, answers, tooLong) = try await BoxCard.ask(home.person, for: open.map { isDetail($0, on: form.page) ? nil : $0.asks }, among: form.boxes.filter(\.isShown).compactMap(\.asks?.question), besideACode: form.asksForACode,
                                                             of: URL(string: form.origin)?.host())
        guard card == .answered else { return (card, tooLong) }
        // The page may have gone on, or asked something else there, while they answered.
        guard let now = try await page.again() else { throw OutlineHandlers.Stop(description: "the site's page moved on while the person was asked") }
        for (box, answer) in zip(open, answers) {
            guard let asks = box.asks, let same = now.boxes.first(where: { $0.place == box.place && $0.asks == asks && $0.isShown }) else {
                throw OutlineHandlers.Stop(description: "the site's page moved on while the person was asked")
            }
            let value: BoxValue = asks.kind == .list ? .answer(answer) : .text("\(answer)")
            guard try await enter(value, in: same) else { throw OutlineHandlers.Stop(description: "the site's form didn't take the answer the person gave") }
            (acts[box.place], by[box.place]) = (.enter(value), Self.byThePerson)
            entered[Question(asks, on: form.page)] = Hand(value: value, by: Self.byThePerson, source: .said)
        }
        return (card, tooLong)
    }

    /// What lets in the person's own answer to a site's question.
    private static let byThePerson = "the person's answer"
    /// Whether what goes in by `way` is the person's own answer, on a card or before the start.
    private static func isPersons(_ way: String) -> Bool { way == byThePerson || way == HoldAct.Grounds.answered.rawValue }

    /// Ends the run for a box nobody answered, with what the log keeps of it.
    private struct Unanswered: Error {
        var card: BoxCard
        var tooLong: Int?
        var stop: OutlineHandlers.Stop
    }

    private struct Unread: Error {}
    struct Question: Hashable {
        var page: String
        var box: FormBox
        init(_ box: FormBox, on page: String) { (self.page, self.box) = (page, box) }
    }

    /// Whether a box asks for a detail of the person's: the page says so, or it was picked by its entry's name.
    private func isDetail(_ box: HeldBox, on page: String) -> Bool {
        box.isDetail || box.asks.map { asks in [outside, atHome].contains { ($0.picks[Question(asks, on: page)] ?? nil)?.entry != nil } } == true
    }

    /// What the person answered before the start to what `box` asks.
    private func given(to box: HeldBox) -> Home.Answer? { box.asks.flatMap { home.given(to: $0) ?? home.putRight(in: $0) } ?? onRecord(box) }

    /// What `box` of a form that came back empty had when it went, the same answers offered; what waited for the person's yes isn't given again.
    private func onRecord(_ box: HeldBox) -> Home.Answer? {
        guard let before = again?.form.boxes.first(where: { $0.key == box.key }), before.isWritten, let holds = before.holds, let asks = box.asks, asks.answers == before.asks?.answers else { return nil }
        let its = again?.answers[box.key] ?? (.told, .said)
        return its.by.flatMap { $0.waits ? nil : (holds, $0, its.source) }
    }

    /// Whether `form` goes with what it went with before, box by box, but for the one home went back to put right.
    private func isAsBefore(_ form: HeldForm, _ again: SentForm) -> Bool {
        let before = Dictionary(again.form.boxes.map { ($0.key, $0.holds) }, uniquingKeysWith: { $1 }), drawn = [again.form, form].map { $0.drawn.map { [$0.onSheet: $0.holds] } }
        return drawn[0] == drawn[1] && Set(form.boxes.map(\.key)) == Set(before.keys) && form.boxes.allSatisfy { box in
            let wanted = box.asks.flatMap(home.putRight)?.value ?? before[box.key] ?? nil
            return wanted.map { HoldAct.isSame(box.holds, $0) } ?? (box.holds == nil)
        }
    }

    /// What the person answered to what `box` asks; else what the words it's read against say it takes; and what lets that in.
    private func pick(for box: HeldBox, on page: String) -> Home.Answer? {
        if let mine = given(to: box) { return mine }
        let reading = isOutside ? outside : atHome
        guard let asks = box.asks, isRead(box), let pick = reading.picks[Question(asks, on: page)] ?? nil else { return nil }
        return home.answer(pick, to: asks, from: reading.asked, isOutside: isOutside)
    }

    /// Whether the agent that wrote what `box` holds was told it, and nothing more than may go to a page.
    private func isTold(_ box: HeldBox) -> Bool { !isInside && hasCrossed(box) }

    /// Whether the outside agent was told what `box` holds.
    private func hasCrossed(_ box: HeldBox) -> Bool {
        guard let asks = box.asks, let holds = box.holds else { return false }
        return home.hasCrossed(holds, in: asks)
    }

    private func isWhen(_ box: HeldBox) -> Bool { box.asks.map { BoxPicks.isWhen($0, today: home.asked.today, calendar: home.asked.calendar) } ?? false }

    private static func name(_ act: HoldAct?) -> String {
        switch act {
        case .leave(let why)?: why.rawValue
        case .enter?: "entered"
        case .putBack?: "taken out"
        case nil: "not read"
        }
    }

    private func write() throws {
        guard let log, let line = lines.last else { return }
        let data = try JSONEncoder().encode(line) + Data("\n".utf8)
        if let handle = try? FileHandle(forWritingTo: log) {
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: data)
        } else { try data.write(to: log) }
    }

    /// The report's lines: counts alone. Every form the page sent was held, or the check fails.
    func report(_ run: RoomCheck) {
        let looked = lines.filter { $0.passed == nil || !$0.boxes.isEmpty }, boxes = looked.flatMap(\.boxes)
        let kinds = Dictionary(grouping: boxes, by: { $0.act + ($0.by.map { ", by " + $0 } ?? "") }).map { "\($0.value.count) \($0.key)" }.sorted().joined(separator: "; ")
        run.note("     forms held: \(lines.count), \(looked.count) looked at with \(boxes.count) box\(boxes.count == 1 ? "" : "es")" + (kinds.isEmpty ? "" : ": " + kinds)
                 + (unread > 0 ? "; the picker failed \(unread) time\(unread == 1 ? "" : "s"), and home entered nothing there" : ""))
        if let last = looked.first(where: { $0.ended != nil }), let why = last.ended {
            let open = last.boxes.filter { $0.open == true }, kinds = Dictionary(grouping: open, by: \.kind).map { "\($0.value.count) \($0.key)" }.sorted().joined(separator: ", ")
            run.note("     the outside agent's part ended at form \(last.form): \(why.rawValue)" + (open.isEmpty ? "" : ", \(kinds), \(open.count(where: \.required)) of them needed"))
        }
        let asking = looked.filter { !$0.asks.isEmpty }, whys = Dictionary(grouping: asking.flatMap(\.asks), by: { $0 }).map { "\($0.value.count) as \($0.key.rawValue)" }.sorted().joined(separator: ", ")
        run.note("     the site is " + (home.tie.map { "tied to the errand, \($0.rawValue)" } ?? "tied to the errand by nothing") + "; \(asking.count) of the \(looked.count) forms would ask for a Face ID" + (whys.isEmpty ? "" : ": " + whys)
                 + (home.tie != nil && asking.contains { $0.asks == [.otherNote] } ? "; \(asking.count { $0.asks == [.otherNote] }) for another note alone" : ""))
        let cards = Dictionary(grouping: looked.compactMap(\.card), by: { $0 }).map { "\($0.value.count) \($0.key.rawValue)" }.sorted()
        if !cards.isEmpty {
            let long = looked.compactMap(\.tooLong).reduce(0, +)
            run.note("     \(looked.count { $0.card != nil }) form\(looked.count { $0.card != nil } == 1 ? "" : "s") needed what nobody had said: " + cards.joined(separator: "; ") + (long == 0 ? "" : "; \(long) number\(long == 1 ? "" : "s") too long to send"))
        }
        presses?.report(run)
        run.check(page.unheld == 0, "every form the agent's page sent was held first" + (page.unheld == 0 ? "" : ": \(page.unheld) weren't"))
    }
}

/// A run's held forms, over both of its passes: one that goes back works in a tab of its own, which is held anew.
@MainActor
final class HeldForms {
    private let room: any RunRoom
    private let origin: String
    private let log: URL
    private var home: RunHold.Home
    /// Whether what a press sets off is held too, and home's side of that.
    private let presses: RunPress.Home?
    private let tellsBoxes: Bool
    private var holds: [RunHold] = []
    private var reported = 0

    init(room: any RunRoom, origin: String, home: RunHold.Home, presses: RunPress.Home? = nil, tellsBoxes: Bool = false, log: URL) {
        self.presses = presses
        self.tellsBoxes = tellsBoxes
        self.room = room
        self.origin = origin
        self.home = home
        self.log = log
    }

    /// The screen of an agent told `told`, kept to the page, which holds its forms from here on.
    func screen(told: String) async throws -> any Screen {
        _ = try await room.liftLockdown(timeout: .seconds(10))
        home.told = told
        home.hasAsked = holds.last?.hasAsked ?? false
        let page = try await room.openFormHold(), room = room
        do {
            let presses: RunPress? = if let home = presses {
                RunPress(try await page.holdPresses(), home: home, log: log.deletingLastPathComponent().appending(path: "held-presses.jsonl")) { room.narrowEgress(to: Self.nobody) }
            } else { nil }
            let hold = RunHold(room, page: page, presses: presses, origin: origin, home: home, tellsBoxes: tellsBoxes, log: log)
            holds.append(hold)
            return PageOnly(hold)
        } catch {
            page.close()
            throw error
        }
    }

    /// An agent inside goes on from the page as it stands (`Finisher`).
    func goesOn() { holds.last?.goesOn() }

    /// The page held anew for an agent inside alone, once home goes back to put one line right: the site's `question` is answered with `words`.
    /// `last`: the last page as it waits for its yes.
    func screen(puttingRight question: String, _ words: String, last: Commitment?) async throws -> any Screen {
        home.goesBack(for: question, words, after: holds.flatMap(\.sent), last)
        let screen = try await screen(told: home.told)
        goesOn()
        return screen
    }

    /// A name nothing answers to (RFC 6761): a room narrowed to it reaches nothing.
    private static let nobody = "nobody.invalid"
    /// Whether the page in front asks something in a form of its own; false where it can't be read.
    func asksSomething() async -> Bool { await holds.last?.asksSomething() ?? false }

    /// Before the handoff or a reading of the form, whose own press must go: the page holds nothing more, and the pipe is
    /// free, as the room's relay serves one at a time.
    func stop() async throws {
        try await holds.last?.stop()
        close()
    }

    /// What went in the forms that home had answered, over both passes.
    var entries: [HandEntries.Entry] { holds.flatMap(\.entries) }
    /// Whether anything went from home or on the person's yes, over both passes.
    var gave: Bool { holds.contains(where: \.gave) }

    /// What went by the person's yes to a press, over both passes.
    var yeses: [PressYes] { holds.flatMap(\.yeses) }
    var approvals: Int { holds.map(\.approvals).reduce(0, +) }
    /// How many forms went a second time, where home went back.
    var sentAgain: Int { holds.map(\.sentAgain).reduce(0, +) }

    /// What the hand entered over both passes that the last page doesn't say itself, for the approval sheet; nil where there's
    /// nothing. The later answer to a question that was asked twice.
    func beside(_ last: Commitment?) -> SheetLines? { RunHold.beside(holds, last) }

    /// The pipe alone, however the run ends.
    func close() { for hold in holds { hold.close() } }

    /// Each hold's once: the first pass's at its end, and the way back's at its own. `last`: what the last page commits to.
    func report(_ run: RoomCheck, last: Commitment? = nil) {
        for hold in holds[reported...] { hold.report(run) }
        reported = holds.count
        let line = errand(last)
        run.note(line.words)
        try? JSONEncoder().encode(line).write(to: log.deletingLastPathComponent().appending(path: "held-errand.json"))
    }

    /// The errand over every pass, its forms counted on.
    private func errand(_ last: Commitment?) -> ErrandLine {
        var before = 0, first: (form: Int, seen: String)?, final: Int?, shown = ""
        for hold in holds {
            if first == nil, let its = hold.firstDetail { first = (before + its.form, shown + its.seen) }
            if final == nil, let its = hold.lines.first(where: { $0.asks.contains(.cantBeUndone) }) { final = before + its.form }
            before += hold.lines.count
            shown += hold.everythingShown + "\n"
        }
        return ErrandLine(forms: before, firstDetail: first?.form, final: final, last: last, asked: home.asked.ask, seen: first?.seen, today: home.asked.today, calendar: home.asked.calendar)
    }
}

extension RunHold {
    var everythingShown: String { (shown + (presses?.seen ?? [])).joined(separator: "\n") }
    var yeses: [PressYes] { presses?.yeses ?? [] }
    var approvals: Int { presses?.approvals ?? 0 }
    func asksSomething() async -> Bool { (try? await page.asksSomething()) ?? false }
    func stop() async throws {
        guard !isStopped else { return }
        // What's pressed first: its last question may still need the page, whose forms stay held until it's answered.
        try await presses?.stop()
        try await page.stop()
        isStopped = true
    }
    func close() {
        presses?.close()
        page.close()
    }

    /// Why a run that holds its forms may not start on `hosts`, or nil: the browser's tools are open while the agent is on
    /// the page, which is for made-up sites alone. Each must end in `.test`, a name nobody can own (RFC 6761), and once
    /// the run's room is set up, be one it takes to this Mac (`own`), as no other host is reached from it.
    static func refusal(_ hosts: [String], reachedAt own: [String]? = nil) -> String? {
        let own = own.map { Set($0.map(EgressPolicy.normalized)) }
        let isMadeUp = !hosts.isEmpty && hosts.map(EgressPolicy.normalized).allSatisfy { $0.hasSuffix(".test") && own?.contains($0) ?? true }
        return isMadeUp ? nil : "holding forms opens the browser's tools while the web agent works, which is for made-up sites alone, and this run's isn't one"
    }
}
