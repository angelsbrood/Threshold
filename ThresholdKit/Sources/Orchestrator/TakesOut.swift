import Facts
import Fields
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
        /// Takes the tick out of a box, or puts the answer at that place in it. Whether the page took it.
        var takeOut: (HeldBox, Int?) async throws -> Bool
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
    /// It was begun, and not every box of it is settled.
    private var isUnread = false
    /// The most changes one form is given.
    static let most = 20

    init(_ reader: any SetReader) { self.reader = reader }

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
        guard let its = box.onSheet ?? box.asks, let holds = box.holds else { return .unsure }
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
        let took = try await hand.takeOut(box, out.answer)
        guard let now = try await hand.again() else { return true }
        // By what the page then shows, whatever it said.
        if took, let same = now.boxes.first(where: { Box($0, on: now.page) == id }), same.holds == out.holds { marks[id] = Mark(holds: out.holds, became: .out(line)) } else { try await hand.putBack(box) }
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
        // A page can leave something else there than either was. That's nobody's either.
        guard var its = line, its.line.source == .site || (mark?.became == .top && its.line.source == .chosen) else { return line }
        its.line.source = .unasked
        return its
    }

    /// The last page's own form, which nobody holds: it's sent on the person's Face ID. Looked at as a held one is, once every agent is gone.
    func clear(_ page: any FillerPage, _ form: PageForm, _ asked: FormAsk) async throws {
        begins()
        isUnread = true
        let hand = Hand(takeOut: { try await page.takeOut($0, for: $1, of: form) }, putBack: { _ in }, again: { try await page.asHeld(form) })
        func sites(_ box: HeldBox, of form: HeldForm) -> HandLine? { RunHold.left(in: box, of: form) { _, _ in .chosen } }
        changes: for _ in 0...Self.most {
            guard let its = try await page.asHeld(form) else { break }
            for box in its.boxes + its.drawn where isNew(box, on: its.page) && sites(box, of: its)?.line.source == .site {
                if try await settle(box, of: its, asked, by: hand) { continue changes }
            }
            ofTheLast = (its.boxes + its.drawn).compactMap { line(sites($0, of: its), for: $0, on: its.page)?.line }.filter { $0.source == .unasked || $0.source == .takenOut }
            isUnread = false
            return
        }
    }

    /// Ends the run where the last page's form couldn't be read box by box, or went on changing: something may have come out that no line says.
    func hasReadTheLast() throws {
        if isUnread { throw OutlineHandlers.Stop(description: "the last page's form couldn't be read box by box, so nobody can be shown what the site had set there, or what was taken out of it") }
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
            + "\(asked.count) question\(asked.count == 1 ? "" : "s") to \(reader.name), \(unanswered) without an answer"
    }
}
