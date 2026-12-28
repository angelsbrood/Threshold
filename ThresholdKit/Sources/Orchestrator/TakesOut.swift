import Facts
import Fields
import Foundation
import Handoff
import Local
import Outlined

// `takes-out` (milestone 9; the planner, 2026-12-27), behind `Options.takesOut`: a site can have an extra ticked or a dearer
// answer chosen before anybody has touched its form. The approval sheet shows it, one line among ten. So it's looked at where
// its box is. What stood set and nobody touched, neither the person nor home nor an agent, is read beside what the person asked
// for, one box at a time (`SetReader`). What they asked for stays, and so does what makes no difference to them. What costs more,
// signs them up or passes something on, and nobody asked for, comes out by home's own hand: a tick comes off, or another of the
// site's own answers stands instead. The model picks and writes nothing; which boxes are looked at, which may be changed and
// whether they were is code's. Whatever isn't taken out and isn't known to be fine stands at the top of the sheet.

/// What a run's site had set by itself, and what became of it.
@MainActor
final class TakesOut {
    private enum Became: Equatable {
        /// It's what they asked for, or makes them no difference: it goes as the site had it.
        case stays
        /// Home's hand took it out, which is its line on the sheet.
        case out(HandLine)
        /// Nobody asked for it, or nobody knows, and it's as it was.
        case top
    }
    /// What became of a box, and what it holds since: with anything else in it, it's to be looked at again.
    private struct Mark {
        var holds: BoxValue?, became: Became
    }

    /// One of a page's boxes, from one look at its form to the next.
    private struct Box: Hashable {
        var page: String, key: String, asks: FormBox?, row: FormBox?
        init(_ box: HeldBox, on page: String) { (self.page, key, asks, row) = (page, box.key, box.asks, box.onSheet) }
    }
    private struct Asked { var box: Box, holds: BoxValue, isTold: Bool, reading: SetReading }

    /// What changes a form's page, and shows how it then stands.
    struct Hand {
        /// Takes the tick out of a box, or puts the answer at that place in it. Whether the page took it is for `again` to show.
        var takeOut: (HeldBox, Int?) async throws -> Void
        var putBack: (HeldBox) async throws -> Void
        var again: () async throws -> HeldForm?
    }

    private let reader: any SetReader
    private var asked: [Asked] = []
    private var marks: [Box: Mark] = [:]
    /// Those home tried to take something out of since the form came: once each.
    private var tried: Set<Box> = []
    /// How often there was no answer, or none in time.
    private(set) var unanswered = 0
    /// What the last page's form has of it, for the approval sheet: that page says neither what came out nor what nobody asked for.
    private(set) var ofTheLast: [SheetLines.Entered] = []
    /// The site's record of the last page, read again after something was changed there. What was read of it before counts for nothing.
    private(set) var reread: Commitment?
    /// Something came out there, and no amount in that record is another.
    private var isSameTotal = false
    /// Why nobody can be shown the last page as it now stands; nil where they can, or it wasn't looked at.
    private var unsaid: String?
    /// How long there is between two looks at a page that's to come to rest, and how long it may take. Past that the run ends, so there's
    /// room for a Mac that's busy with other things: three looks at a page may take it many seconds.
    static let rest: (pause: Duration, patience: Duration) = (.milliseconds(500), .seconds(30))
    private let clock: any Clock<Duration>
    /// The most changes one form is given.
    static let most = 20

    init(_ reader: any SetReader, clock: any Clock<Duration> = ContinuousClock()) { (self.reader, self.clock) = (reader, clock) }

    /// A form has come: what came out of it before may be back.
    func begins() { tried = [] }

    /// Whether what `box` has set is still to be looked at.
    func isNew(_ box: HeldBox, on page: String) -> Bool {
        marks[Box(box, on: page)].map { $0.holds != box.holds } ?? true
    }

    /// Whether home took something out of `box`, and it's as home left it.
    func isOut(_ box: HeldBox, on page: String) -> Bool {
        guard let mark = marks[Box(box, on: page)], case .out = mark.became else { return false }
        return mark.holds == box.holds
    }

    /// It's the person's too, or nothing to them: it goes as the site had it.
    func leave(_ box: HeldBox, on page: String) { marks[Box(box, on: page)] = Mark(holds: box.holds, became: .stays) }

    /// What `box` of `form` has set, beside `asked`. `isTold`: that's what the outside agent was told, and no more.
    func reading(_ box: HeldBox, of form: HeldForm, _ asked: FormAsk, isTold: Bool = false) async throws -> SetReading {
        guard let its = box.alone ?? box.onSheet ?? box.asks, let holds = box.holds else { return .unsure }
        let id = Box(box, on: form.page)
        if let known = self.asked.first(where: { $0.box == id && $0.holds == holds && $0.isTold == isTold }) { return known.reading }
        var reading = SetReading.unsure
        do { reading = try await reader.read(SetQuestion(its, holds: holds, page: form.page, asked: asked)) } catch {
            try Task.checkCancellation()
            unanswered += 1
        }
        self.asked.append(Asked(box: id, holds: holds, isTold: isTold, reading: reading))
        return reading
    }

    /// Settles what `box` of `form` has set. Whether the page may have changed: then it's read again before anything else is done, since what
    /// comes out can bring other boxes on. With no `hand`, the form has gone already and only the sheet can say it.
    func settle(_ box: HeldBox, of form: HeldForm, _ asked: FormAsk, by hand: Hand?) async throws -> Bool {
        let id = Box(box, on: form.page), instead: Int?
        switch try await reading(box, of: form, asked) {
        case .asked, .harmless:
            marks[id] = Mark(holds: box.holds, became: .stays)
            return false
        case .unsure:
            marks[id] = Mark(holds: box.holds, became: .top)
            return false
        case .unasked(let answer): instead = answer
        }
        marks[id] = Mark(holds: box.holds, became: .top)
        guard let hand, let out = Self.out(of: box, instead), let line = Self.line(box, of: form, out), tried.insert(id).inserted else { return false }
        try await hand.takeOut(box, out.answer)
        guard let now = try await hand.again() else { return true }
        // By what the page then shows, whatever it said.
        if let same = now.boxes.first(where: { Box($0, on: now.page) == id }), same.holds == out.holds { marks[id] = Mark(holds: out.holds, became: .out(line)) } else { try await hand.putBack(box) }
        return true
    }

    private struct Out {
        var answer: Int?
        var holds: BoxValue? { answer.map(BoxValue.answer) }
    }

    /// How what the site had set in `box` can be had out of it; nil where it can't. A tick the site needs stays, and so does an answer
    /// there's no other of among the site's own. What the page doesn't show, draws itself or wants typed is nothing for the hand.
    private static func out(of box: HeldBox, _ instead: Int?) -> Out? {
        guard box.isShown, let asks = box.asks else { return nil }
        switch asks.kind {
        case .tick: return asks.isRequired ? nil : Out(answer: nil)
        case .list: return instead.flatMap { asks.answers.indices.contains($0) && box.holds != .answer($0) ? Out(answer: $0) : nil }
        case .words, .number, .day, .time: return nil
        }
    }

    /// The sheet's one line for what came out: what the site had, and what stands there since. Nil where that has no words: then nobody could see it.
    private static func line(_ box: HeldBox, of form: HeldForm, _ out: Out) -> HandLine? {
        guard let asks = box.asks, let holds = box.holds else { return nil }
        func line(_ holds: BoxValue) -> HandLine { HandLine(asks, row: box.onSheet, under: box.heading, on: form.page, holds, .takenOut) }
        let was = line(holds).line.answer
        var now = line(out.holds ?? holds)
        if out.answer == nil { now.line.answer = "No" }
        now.line.was = was
        return was.isEmpty || now.line.answer.isEmpty ? nil : now
    }

    /// `line`, which `box` has on the sheet, once it's known what it is to the person. What the site had set and nobody looked at is as
    /// what nobody asked for: at the top.
    func line(_ line: HandLine?, for box: HeldBox, on page: String) -> HandLine? {
        let mark = marks[Box(box, on: page)]
        if let mark, mark.holds == box.holds {
            if case .out(let mine) = mark.became { return mine }
            if mark.became == .stays { return line }
        }
        // A page can leave something else there than either was, at once or later. That's nobody's either.
        guard var its = line, its.line.source == .site || (mark.map { $0.became != .stays } == true && its.line.source == .chosen) else { return line }
        its.line.source = .unasked
        return its
    }

    /// The last page's own form, which nobody holds: it's sent on the person's Face ID. Looked at as a held one is, once every agent is gone.
    ///
    /// The person approves what stands on that page, its total among it. So once anything was changed there, what was read before counts for
    /// nothing: when the page has come to rest it's read again whole, its words, its form and the site's own record of it (`record`), and
    /// that's what the rule, the page's reader and the sheet get (`reread`). Where that can't be, or more changed than the boxes home was
    /// at, the run ends (`hasReadTheLast`).
    func clear(_ page: any FillerPage, _ form: PageForm, _ asked: FormAsk, signalled: Commitment, record: () -> Commitment?) async throws {
        begins()
        (unsaid, reread, isSameTotal, ofTheLast) = ("the last page's form couldn't be read box by box", nil, false, [])
        guard let first = try await page.asHeld(form) else { return }
        var words: [String]?
        let hand = Hand(takeOut: { box, answer in
            if words == nil {
                guard let said = try await page.words() else { throw OutlineHandlers.Stop(description: "the last page's words couldn't be read") }
                try await page.listens()
                words = said
            }
            _ = try await page.takeOut(box, for: answer, of: form)
        }, putBack: { _ in }, again: { try await page.asHeld(form) })
        func sites(_ box: HeldBox, of form: HeldForm) -> HandLine? { RunHold.left(in: box, of: form) { _, _ in .chosen } }
        var its = first
        while let box = (its.boxes + its.drawn).first(where: { isNew($0, on: its.page) && sites($0, of: its)?.line.source == .site }) {
            guard try await settle(box, of: its, asked, by: hand) else { continue }
            guard let now = try await page.asHeld(form), isSame(now, as: first) else { return unsaid = Self.other }
            its = now
        }
        if let words {
            guard let last = try await atRest(page, form) else { return unsaid = "the last page didn't come to rest after something was taken out of its form" }
            guard isSame(last.form, as: first) else { return unsaid = Self.other }
            guard let now = record(), Self.fit(words, last.words, signalled, now) else {
                return unsaid = "after something was taken out of the last page's form, the page and the site's own record of it don't say the same"
            }
            (its, reread, isSameTotal) = (last.form, now, !Self.amounts(now).isEmpty && Self.amounts(now) == Self.amounts(signalled))
        }
        ofTheLast = (its.boxes + its.drawn).compactMap { line(sites($0, of: its), for: $0, on: its.page)?.line }.filter { $0.source == .unasked || $0.source == .takenOut }.map { line in
            guard isSameTotal, line.source == .takenOut, SheetLines.namesMoney("\(line.question) \(line.was ?? "")") else { return line }
            var line = line
            line.source = .takenOutSameTotal
            return line
        }
        unsaid = nil
    }
    private static let other = "more of the last page's form changed than what was taken out of it"

    /// The last page as it stands once nothing it asked for is still to come and it says the same three times; nil where that takes too long,
    /// or it can't be read.
    private func atRest(_ page: any FillerPage, _ form: PageForm) async throws -> (form: HeldForm, words: [String])? {
        var last: (form: HeldForm, words: [String])?, times = 0
        let isOver = clock.past(Self.rest.patience)
        repeat {
            let wasWaiting = page.isWaiting
            guard let form = try await page.asHeld(form), let words = try await page.words() else { return nil }
            let isSame = last.map { $0.form == form && $0.words == words } ?? false
            times = isSame && !wasWaiting && !page.isWaiting ? times + 1 : 0
            last = (form, words)
            if times == 2 { return last }
            try await clock.sleep(for: Self.rest.pause)
        } while !isOver()
        return nil
    }

    /// Whether `now` is the form `first` was, but for what the boxes home was at hold.
    private func isSame(_ now: HeldForm, as first: HeldForm) -> Bool {
        var now = now
        now.shown = first.shown
        for place in now.boxes.indices where first.boxes.indices.contains(place) && tried.contains(Box(first.boxes[place], on: first.page)) {
            let box = first.boxes[place]
            (now.boxes[place].holds, now.boxes[place].isSites, now.boxes[place].sends) = (box.holds, box.isSites, box.sends)
        }
        return now == first
    }

    /// Whether what the page says since (`now`) and the site's own record of it go together. Where the record is as it was, the page may say
    /// something new, but nothing less and no other amount. Where it isn't, the page has changed too, and shows each of the record's amounts.
    private static func fit(_ before: [String], _ now: [String], _ old: Commitment, _ new: Commitment) -> Bool {
        let priced = now.filter(SheetLines.namesMoney)
        if old == new { return now.difference(from: before).removals.isEmpty && priced == before.filter(SheetLines.namesMoney) }
        return now != before && amounts(new).allSatisfy { amount in priced.contains { stands(amount, in: $0) } }
    }

    private static func amounts(_ commitment: Commitment) -> [Money] { commitment.facts.compactMap { if case .money(let amount) = $0.value { amount } else { nil } } }

    /// Whether `line` has `amount` for one of its numbers, with its smaller unit or, where that's none, without.
    private static func stands(_ amount: Money, in line: String) -> Bool {
        func digits(_ words: some StringProtocol) -> String { String(words.compactMap(\.wholeNumberValue).map(String.init).joined().drop { $0 == "0" }) }
        let shown = amount.shown(locale: Locale(identifier: "en_US")), smaller = shown.lastIndex(of: ".").map { shown.distance(from: $0, to: shown.endIndex) - 1 } ?? 0
        return line.matches(of: /\p{N}+(?:[.,'’\x{A0}\x{202F}]\p{N}+)*/).contains { number in
            let last = number.output.split { !$0.isNumber }
            let hasSmaller = smaller > 0 && last.count > 1 && last.last?.count == smaller
            return digits(number.output) + (hasSmaller ? "" : String(repeating: "0", count: smaller)) == digits(shown)
        }
    }

    /// Ends the run where nobody could be shown the last page as it now stands.
    func hasReadTheLast() throws {
        if let unsaid { throw OutlineHandlers.Stop(description: unsaid + ", so nobody can be shown what it now says") }
    }

    /// For a form's line in the log, in the order of its boxes: what became of each that was looked at.
    func names(_ form: HeldForm) -> [String] {
        (form.boxes + form.drawn).compactMap { box in
            switch marks[Box(box, on: form.page)]?.became {
            case nil: nil
            case .stays: "stays"
            case .out: "taken out"
            case .top: "top"
            }
        }
    }

    /// The report's line: counts alone.
    var said: String {
        let all = marks.values.map(\.became), out = all.count { if case .out = $0 { true } else { false } }
        return "what the site had set by itself: \(all.count) looked at; \(all.count { $0 == .stays }) stay, \(out) taken out, \(all.count { $0 == .top }) at the top of the sheet; "
            + "\(asked.count) question\(asked.count == 1 ? "" : "s") to \(reader.name), \(unanswered) without an answer" + (reread == nil ? "" : "; the last page read again after a change" + (isSameTotal ? ", its amounts as they were" : ""))
    }
}

private extension Clock where Duration == Swift.Duration {
    /// Whether that long has gone by since this was asked for.
    func past(_ time: Duration) -> () -> Bool {
        let end = now.advanced(by: time)
        return { now >= end }
    }
}
