import Facts
import Fields
import Foundation
import Handoff
import Local
import Outline
import Outlined

/// What an agent inside types on an outline (milestone 9, stepping in; the planner, 2026-12-26), by the rule of a held form's boxes
/// (`RunHold.goesOn`). It knows the whole ask and what's kept at home, so what it types is a guess until home's reader gives that box the
/// same: then it goes in, or what the reader gives does, or nothing. Nothing is on the page before that.
@MainActor
final class TypedAtHome {
    private let home: RunHold.Home
    /// How often it was right, gave way to home's answer, and was kept out.
    private(set) var right = 0, gaveWay = 0, keptOut = 0
    /// The same for what the outside agent answered on a page it was shown in place of one here, and how often that stood by itself.
    private(set) var carried = (right: 0, gaveWay: 0, keptOut: 0, stood: 0)
    /// What became of each card for what a form needed and nobody had said.
    private(set) var cards: [BoxCard] = []
    /// What went in each box, by its page, the later where one was filled twice: for the approval sheet, at home alone, never written.
    private var lines: [(place: [String], words: String, by: OutlineHandlers.Decider, line: HandLine, structure: PageStructure?)] = []
    /// The forms the outline's pages sent, as they went.
    private let forms: FormWatch?
    /// The most characters of the page's own words read beside a box.
    private static let shown = 2000

    /// Whether one inside went on, whose typing is looked at.
    var goesOn = false

    /// Whether the outside agent's part has ended. Till then nothing home knows goes in, and nobody's asked: it would see that they were.
    private let isOver: @MainActor () -> Bool

    init(_ home: RunHold.Home, forms: FormWatch? = nil, isOver: @escaping @MainActor () -> Bool) { (self.home, self.forms, self.isOver) = (home, forms, isOver) }

    /// What goes in `box` where the agent typed `typed`, and whose it is; nil for nothing.
    func reads(_ typed: String, _ box: PageElement, on page: PageRead) async throws -> (words: String, by: OutlineHandlers.Decider)? {
        guard let its = try await answer(typed, box, on: page) else {
            keptOut += 1
            return try await asked(box, on: page).map { ($0, .person) }
        }
        if its.words == typed { right += 1 } else { gaveWay += 1 }
        if let line = its.line { keep(line, its.words, by: .localLayer, in: box.text, box.structure, on: page) }
        return (its.words, .localLayer)
    }

    /// What goes in for `answer`, which the outside agent gave on a page it was shown in place of this one (`LookedAt`), and whose it is, with
    /// none for the agent's own; nil for nothing. It knows the least of all, so home's reader has its say first. Where that finds nothing,
    /// what the agent chose stands, and what it typed only if it was told it.
    func carried(_ answer: LookedAt.Answer, in box: PageElement, on page: PageRead) async throws -> (said: LookedAt.Answer.Said, by: OutlineHandlers.Decider?)? {
        let typed: String? = if case .words(let words) = answer.said { words } else { nil }
        var asks = Self.asks(box)
        if typed == nil { asks = FormBox(answer.question, answer.options.isEmpty ? .tick : .list, answers: answer.options, isRequired: asks.isRequired) }
        // In a search only what it was told goes in, as when it types there itself.
        let asked = asked(on: page), isTold = typed.map { home.hasCrossed(.text($0), in: asks) } ?? true, isSearch = typed != nil && Self.isSearch(box)
        guard !Self.isDetail(box), isTold || !isSearch, let found = isSearch ? [nil] : try await picks(for: [asks], asked) else {
            carried.keptOut += 1
            return nil
        }
        guard let pick = found[0] else {
            guard isTold else {
                carried.keptOut += 1
                return nil
            }
            carried.stood += 1
            if let typed, !isSearch { keep(HandLine(asks, on: asked.page, .text(typed), BoxPicks.stands(typed, in: asked.ask) ? .said : .note), typed, by: .localLayer, in: box.text, box.structure, on: page) }
            return (answer.said, nil)
        }
        guard let its = home.answer(pick, to: asks, from: asked), !its.by.waits else {
            carried.keptOut += 1
            return nil
        }
        var (value, said, words): (BoxValue, LookedAt.Answer.Said, String) = switch its.value {
        case .answer(let place): (its.value, .option(answer.options[place]), answer.options[place])
        case .tick: (its.value, .isOn(true), "")
        case .text(let words): (its.value, .words(words), words)
        }
        if let typed, isSame(typed, value, pick, in: asks, from: asked) { (value, said, words) = (.text(typed), answer.said, typed) }
        if said == answer.said { carried.right += 1 } else { carried.gaveWay += 1 }
        keep(HandLine(asks, on: asked.page, value, its.source), words, by: .localLayer, in: asks.question, box.structure, on: page)
        return (said, said == answer.said ? nil : .localLayer)
    }

    /// The person's answer to a box home has nothing for, whose form won't go without one or would send the site's own preset for it. What they
    /// answered before goes in again. Nil where the box can do without, or nobody can be asked and the page says so itself.
    private func asked(_ box: PageElement, on page: PageRead) async throws -> String? {
        let asks = Self.asks(box), isPreset = isPreset(box, on: page), isNeeded = asks.isRequired && asks.kind == .number && Self.words(in: box) == nil
        guard isPreset || (isNeeded && !Self.isSearch(box) && !Self.isDetail(box)) else { return nil }
        if let mine = lines.last(where: { $0.place == [page.address, box.text] }), mine.by == .person { return mine.words }
        if asks.kind == .number, case .text(let words)? = try await theirs([asks], of: .init([.init(box.text)], of: box.structure.form, on: page), on: page)?.first {
            keep(HandLine(asks, on: Self.heading(page), .text(words), .said), words, by: .person, in: box.text, box.structure, on: page)
            return words
        }
        if isPreset || cards.last == .unanswered { throw RunHold.nobodyGave(asks) }
        return nil
    }

    /// What a form needs and nothing decided gives, as on a held form (`RunHold.settle`, then `require`): home's reader's answer, where what the
    /// person said or a note of this errand says one, and the person's for the rest, all on one card. Nil where they give none.
    func answers(to open: OutlineHandlers.OpenBoxes, on page: PageRead) async throws -> [(answer: OutlineHandlers.OpenBoxes.Answer, by: OutlineHandlers.Decider)]? {
        guard isOver() else { return nil }
        let boxes = open.boxes.map { FormBox($0.question, $0.options.isEmpty ? .number : .list, answers: $0.options, isRequired: true) }, asked = asked(on: page)
        let found = try await picks(for: boxes, asked) ?? boxes.map { _ in nil }
        var given: [(value: BoxValue, by: OutlineHandlers.Decider, source: SheetLines.Entered.Source)?] = zip(boxes, found).map { box, pick in
            pick.flatMap { home.answer($0, to: box, from: asked) }.flatMap { $0.by.waits ? nil : ($0.value, .localLayer, $0.source) }
        }
        let left = given.indices.filter { given[$0] == nil }
        if !left.isEmpty {
            guard let theirs = try await theirs(left.map { boxes[$0] }, of: open, on: page) else { return nil }
            for (place, value) in zip(left, theirs) { given[place] = (value, .person, .said) }
        }
        return zip(boxes, given.compactMap(\.self)).map { box, its in
            let (answer, words): (OutlineHandlers.OpenBoxes.Answer, String) = switch its.value {
            case .answer(let place): (.option(place), box.answers[place])
            case .text(let words): (.words(words), words)
            case .tick: (.words(""), "")
            }
            keep(HandLine(box, on: asked.page, its.value, its.source), words, by: its.by, in: box.question, Self.structure(asking: box.question, on: page), on: page)
            return (answer, its.by)
        }
    }

    /// The person's answers to `boxes`, by the card a held form has (`BoxCard.ask`); nil without them.
    private func theirs(_ boxes: [FormBox], of open: OutlineHandlers.OpenBoxes, on page: PageRead) async throws -> [BoxValue]? {
        let (card, answers, _) = try await BoxCard.ask(home.person, for: boxes, among: open.questions, besideACode: open.asksForACode, of: URL(string: page.origin)?.host())
        cards.append(card)
        return card == .answered ? zip(boxes, answers).map { $0.kind == .list ? .answer($1) : .text("\($1)") } : nil
    }

    private func keep(_ line: HandLine, _ words: String, by: OutlineHandlers.Decider, in question: String, _ structure: PageStructure?, on page: PageRead) {
        let place = [page.address, question]
        lines.removeAll { $0.place == place }
        lines.append((place, words, by, line, structure))
    }

    /// Ends the run where a form went whose boxes couldn't be read: nobody could be shown what went with it.
    func hasReadAll() throws {
        guard let unread = forms?.unread, unread > 0 else { return }
        throw OutlineHandlers.Stop(description: "\(unread) form\(unread == 1 ? "" : "s") went whose boxes couldn't be read, so nobody can be shown what the site had set there")
    }

    /// What went in, whoever put it there, and what the site had set, that the last page doesn't say itself, for the approval sheet, as a held
    /// form's (`HeldForms.beside(_:)`); nil where there's nothing. What home typed in no form that was heard has a line of its own all the
    /// same: one too many, never one too few. `entered` is what Threshold's own hand put in, and `signedIn` where it put a name to sign in
    /// with, once for each time: no line has that.
    func beside(_ last: Commitment?, entered: [OutlineHandlers.Entry] = [], signedIn: [OutlineHandlers.Entry.Place] = []) -> SheetLines? {
        var apart = Set(lines.indices), names = signedIn
        let gone = (forms?.sent ?? []).map { form in
            (form.boxes + form.drawn).compactMap { box -> RunHold.Sent? in
                guard let question = RunHold.question(box, on: form.page) else { return nil }
                if let name = names.firstIndex(where: { Self.isAt($0, box, of: form) }) {
                    names.remove(at: name)
                    return nil
                }
                let place = lines.indices.last { Self.isIn(box, of: form, lines[$0].words, lines[$0].structure) }, mine = box.isSites ? nil : place.map { lines[$0].line.line.source }
                if let place { apart.remove(place) }
                let line: HandLine? = if let mine, let asks = box.asks, let holds = box.holds { HandLine(asks, row: box.onSheet, under: box.heading, on: form.page, holds, mine) }
                    else if form.isSearch { nil } else {
                        {
                            let its = RunHold.left(in: box, of: form, orWritten: true) { whose($0, in: $1, by: Self.hand(entered, in: box, of: form)) }
                            return home.sets.map { $0.line(its, for: box, on: form.page) } ?? its
                        }()
                    }
                return RunHold.Sent(question: question, key: box.key, holds: box.holds, isWritten: mine != nil || box.isWritten, line: line)
            }
        }
        let sent = apart.sorted().map { [RunHold.Sent(question: .init(FormBox("", .words), on: "\n\($0)"), key: "", isWritten: true, line: lines[$0].line)] }
        return RunHold.sheet(sent + gone, last)
    }

    /// What the site had set in the forms that went and nobody touched, looked at for the sheet (`TakesOut`): nobody holds a form on an
    /// outline, so nothing comes out of one there. Once every agent's part is over.
    func readsWhatWasSet() async throws {
        guard let sets = home.sets else { return }
        for form in forms?.sent ?? [] where !form.isSearch {
            for box in form.boxes + form.drawn where sets.isNew(box, on: form.page) && RunHold.left(in: box, of: form, over: { _, _ in .chosen })?.line.source == .site {
                _ = try await sets.settle(box, of: form, home.askedOfHome, by: nil)
            }
        }
    }

    /// Whose an answer is that `by` put in a box, with nobody for an agent: the person's where they gave it or the ask says it, and
    /// from their notes where home took it and one says it. Anything else was chosen for them, home's picks for what the ask has in
    /// other words among them: those are the ones to look at.
    private func whose(_ holds: BoxValue, in box: FormBox, by: OutlineHandlers.Decider?) -> SheetLines.Entered.Source {
        func says(_ text: String) -> Bool { BoxPicks.says(text, holds, of: box, today: home.asked.today, calendar: home.asked.calendar) }
        if by == .person || home.hasCrossed(holds, in: box) || says(home.asked.ask) { return .said }
        return (by == .localLayer || by == .code) && home.asked.notes.contains(where: says) ? .note : .chosen
    }

    /// What Threshold's hand entered in the forms that went, where nobody else entered anything there and `last`, the last page as it waits for
    /// its yes, says all of it: what a form that comes back empty once home went back may go with again (`OutlineHandlers.PutRight.record`).
    func record(of entered: [OutlineHandlers.Entry], by last: Commitment?) -> [OutlineHandlers.Entry]? { forms.flatMap { Self.record(of: entered, in: $0.sent, by: last) } }
    static func record(of entered: [OutlineHandlers.Entry], in sent: [HeldForm], by last: Commitment?) -> [OutlineHandlers.Entry]? {
        var record: [OutlineHandlers.Entry] = []
        for form in sent where !form.isSearch && !form.asksForAPassword {
            for box in form.boxes + form.drawn where box.isWritten {
                guard let its = entered.last(where: { Self.isAt($0.place, box, of: form) && $0.value == box.sends }), RunHold.isListed(box, of: form, by: last) else { return nil }
                record.append(its)
            }
        }
        return record
    }

    /// Who decided what `box` of `form` went with, where Threshold's own hand put it there last.
    private static func hand(_ entered: [OutlineHandlers.Entry], in box: HeldBox, of form: HeldForm) -> OutlineHandlers.Decider? {
        guard let its = entered.last(where: { isAt($0.place, box, of: form) }), its.value == box.sends else { return nil }
        return its.by
    }

    private static func isAt(_ place: OutlineHandlers.Entry.Place, _ box: HeldBox, of form: HeldForm) -> Bool {
        switch place {
        case .field(let action, let name), .query(let action, let name): name == box.field && [form.path, form.sentTo + form.path].contains(action)
        case .link: false
        }
    }

    /// Whether `words`, which went in where `structure` is, are what `box` of `form` went with.
    private static func isIn(_ box: HeldBox, of form: HeldForm, _ words: String, _ structure: PageStructure?) -> Bool {
        guard let structure, let action = structure.action, let name = structure.name, !name.isEmpty, name == box.field, [form.path, form.sentTo + form.path].contains(action) else { return false }
        return switch box.holds {
        case .text: HoldAct.isSame(box.holds, .text(words))
        case .answer(let place): box.asks.map { $0.answers.indices.contains(place) && SheetLines.oneLine($0.answers[place]) == SheetLines.oneLine(words) } ?? false
        case .tick: true
        case nil: false
        }
    }

    /// Whether the site's own preset stands in `box`, which its form would send for an answer though the agent found it wants another one
    /// (`RunHold.isPreset`). What home let in there, or the outside agent was told, is no preset, and nor is
    /// what stands in a search or a detail of the person's.
    private func isPreset(_ box: PageElement, on page: PageRead) -> Bool {
        guard !Self.isSearch(box), !Self.isDetail(box), let now = Self.words(in: box) else { return false }
        let holds = BoxValue.text(now)
        if let mine = lines.last(where: { $0.place == [page.address, box.text] }), HoldAct.isSame(holds, .text(mine.words)) { return false }
        return !home.hasCrossed(holds, in: Self.asks(box))
    }

    /// Which of the page's boxes asks `question`; nil where that isn't one alone.
    private static func structure(asking question: String, on page: PageRead) -> PageStructure? {
        let asking = page.elements.filter { ($0.text == question || $0.structure.legend == question) && $0.structure.name != nil }.map(\.structure)
        return Set(asking.map { [$0.action, $0.name] }).count == 1 ? asking.first : nil
    }
    /// What stands in `box`; nil where that's nothing.
    private static func words(in box: PageElement) -> String? { if case .text(let now) = box.value, now.contains(where: { !$0.isWhitespace }) { now } else { nil } }
    private static func heading(_ page: PageRead) -> String { page.elements.first { if case .heading = $0.kind { true } else { false } }?.text ?? "" }
    private static func isDetail(_ box: PageElement) -> Bool { !box.structure.autocomplete.allSatisfy(["on", "off"].contains) || ["email", "tel", "password"].contains(box.structure.control) }
    private static func isSearch(_ box: PageElement) -> Bool { box.structure.apart || box.structure.control == "search" }
    private static func asks(_ box: PageElement) -> FormBox { FormBox(box.text, box.kind == .field(.number) ? .number : .words, isRequired: box.structure.required) }

    private func answer(_ typed: String, _ box: PageElement, on page: PageRead) async throws -> (words: String, line: HandLine?)? {
        // A detail of the person's is for their approval.
        guard !Self.isDetail(box) else { return nil }
        let asks = Self.asks(box), holds = BoxValue.text(typed)
        // Nothing is filled in in a search: what the outside agent was told it may have typed there itself.
        let isSearch = Self.isSearch(box)
        if isSearch, home.hasCrossed(holds, in: asks) { return (typed, nil) }
        let asked = asked(on: page)
        guard let pick = try await picks(for: [asks], asked)?[0], let answer = home.answer(pick, to: asks, from: asked), !answer.by.waits, case .text(let words) = answer.value else { return nil }
        func goesIn(_ its: String) -> (String, HandLine?) { (its, isSearch ? nil : HandLine(asks, on: asked.page, .text(its), answer.source)) }
        if isSame(typed, answer.value, pick, in: asks, from: asked) { return goesIn(typed) }
        return isSearch ? nil : goesIn(words)
    }

    /// Whether `typed` says what home's reader found for a box. An outline doesn't say that a box of words takes a number: "60" is what
    /// "60 dollars" says.
    private func isSame(_ typed: String, _ value: BoxValue, _ pick: BoxPick, in asks: FormBox, from asked: FormAsk) -> Bool {
        var number = asks
        number.kind = .number
        return HoldAct.isSame(.text(typed), value) || home.answer(pick, to: number, from: asked).map { HoldAct.isSame(.text(typed), $0.value) } == true
    }

    /// What home's reader reads `page`'s boxes against.
    private func asked(on page: PageRead) -> FormAsk {
        var asked = home.asked
        (asked.page, asked.shown) = (Self.heading(page), String(page.elements.map(\.text).joined(separator: "\n").prefix(Self.shown)))
        return asked
    }

    /// Home's reader's picks for `boxes`; nil where it fails.
    private func picks(for boxes: [FormBox], _ asked: FormAsk) async throws -> [BoxPick?]? {
        do {
            let found = try await home.picker.picks(for: boxes, asked)
            return found.count == boxes.count ? found : nil
        } catch where !(error is CancellationError) { return nil }
    }

    /// The report's line: counts alone.
    func report(_ run: RoomCheck) {
        if !cards.isEmpty {
            let kinds = Dictionary(grouping: cards, by: { $0 }).map { "\($0.value.count) \($0.key.rawValue)" }.sorted()
            run.note("     \(cards.count) form\(cards.count == 1 ? "" : "s") on the outline needed what nobody had said: " + kinds.joined(separator: "; "))
        }
        let (its, over) = (carried, carried.right + carried.gaveWay + carried.keptOut + carried.stood)
        if over > 0 {
            run.note("     carried over from the page the outside agent was shown: \(over) answer\(over == 1 ? "" : "s"), \(its.right) as home's reader has it, \(its.gaveWay) gave way to that, \(its.keptOut) kept out, \(its.stood) as the agent had it")
        }
        if let forms, !forms.sent.isEmpty || forms.unread > 0 {
            let set = forms.sent.filter { !$0.isSearch }.flatMap { $0.boxes + $0.drawn }.count { $0.wasSet && $0.isSites && $0.holds != nil }
            run.note("     forms heard going on the outline: \(forms.sent.count), with \(set) box\(set == 1 ? "" : "es") as the site had set \(set == 1 ? "it" : "them"); \(forms.unread) couldn't be read")
        }
        guard goesOn else { return }
        let all = right + gaveWay + keptOut
        run.note("     typed at home on the outline: \(all) time\(all == 1 ? "" : "s"), \(right) as home's reader has it, \(gaveWay) gave way to that, \(keptOut) kept out")
    }
}
