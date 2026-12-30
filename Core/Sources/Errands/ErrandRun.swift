import Foundation
import Mask

/// What the person sees before a press that can't be undone: the real page's own facts.
public struct Sheet: Sendable, Codable, Equatable {
    public var site: String
    /// What's pressed, by its own words.
    public var press: String
    /// The page as it stands, by its lines: what it says, and what its boxes hold.
    public var title: String
    public var lines: [String]
    /// What it's paid with, where it's paid.
    public var pays: String?
    /// What they chose themselves in this errand, each with what they were asked, in the page's words of then. Prices and days are for them to compare.
    public var picked: [String]?
    /// What they asked for or noted themselves that this may go against, by home's last look at it.
    public var noted: [String]?
    /// Those of them that say what it may go against, and not only that nothing could be compared.
    public var warnings: [String] { (noted ?? []).filter { $0 != Talk.notCompared } }

    init(site: String, press: Line, page: Page, pays: String? = nil, picked: [String] = []) {
        self.site = site
        self.picked = picked.isEmpty ? nil : picked
        self.pays = pays
        self.press = press.said
        title = page.lines.first { $0.kind == .heading }?.words ?? page.title
        lines = page.lines.compactMap { line in
            switch line.kind {
            case .heading, .text: line.said
            case .box where OwnSteps.isCard(line): nil
            case .box: line.holds.flatMap { $0.isEmpty ? nil : "\(line.said): \($0)" }
            case .tick: line.isOn == true ? line.said : nil
            case .choice: line.isOn == true ? [line.question, line.said].compactMap(\.self).joined(separator: ": ") : nil
            case .link, .button, .picture: nil
            }
        }
    }
}

/// What Claude asks the person: its words with the real details in them, and what they can choose from as the real page has it.
public struct Inquiry: Sendable, Codable, Equatable {
    public var site: String
    public var words: String
    /// None where they answer in words of their own.
    public var choices: [String]
}

/// What the person says to it.
public enum Reply: Sendable, Codable, Equatable {
    /// One of the choices, by where it stands among them.
    case choice(Int)
    case words(String)
}

/// The person, by Face ID on their phone; or a stand-in.
@MainActor
public protocol Approving: AnyObject {
    func says(_ sheet: Sheet) async throws -> Bool
    /// The code `site` has just sent the person; nil when they give none.
    func code(from site: String) async throws -> String?
    /// Nil when they don't answer.
    func answers(_ inquiry: Inquiry) async throws -> Reply?
}

extension Approving {
    public func answers(_ inquiry: Inquiry) async throws -> Reply? { nil }
    public func code(from site: String) async throws -> String? { nil }
}

/// How an errand ended.
public enum Ending: Sendable, Codable, Equatable {
    /// Claude's closing words, with the real details in them: for the person.
    case done(String)
    /// The person said no.
    case declined
    /// By these words of the person's own, nothing that Claude named was right, and they took none of it.
    case against([String])
    /// The local model gave no answer, so what the person noted couldn't be read. Nothing more was done.
    case unread
    /// Something was about to leave that mustn't, and didn't.
    case heldBack(HeldBack.Why)
    /// After a private choice the ways parted, and what Claude asked for on the one it saw isn't on the real one.
    case parted
    /// It took more requests than an errand may.
    case tooLong
    /// The site wants something only the person can do, such as opening an account, or it turned the sign-in down.
    case needsThePerson
    /// Something of ours, the site's or Claude's line went wrong. Its words stay home.
    case broke(String)
}

/// An errand from the ask to its last page. Claude gets the errand as told, the page as shown and Threshold's own fixed
/// words, and nothing else. What it writes reaches the page only through the mask.
@MainActor
public final class ErrandRun {
    public static let mostTurns = 30

    private let errand: Errand
    private let site: String
    private let mask: any Masking
    private let page: any SitePage
    private let claude: any Doing
    private let person: any Approving
    private let judge: (any Judging)?
    private let record: Record
    private let own: Own
    private let mostTurns: Int
    private var soFar: [Talk.Done] = []
    /// What was entered to sign in, and the codes among it.
    private var entered: Set<String> = []
    private var codes: [String] = []
    /// The way Claude is shown where a private choice parted them. It goes along with the real one until they join again.
    private var decoy: (any SitePage)?
    /// Whether the decoy was opened for the press that's just being made.
    private var isFresh = false
    /// The person's own words that the last look has held a press up for because the page left them out, each once; and what Claude is to hear
    /// of that.
    private var reminded: Set<String> = [], reminder: String?
    /// What the person has answered, in their own words and the page's: the last look reads it with what they asked for. And how often they were asked.
    private var answers: [String] = [], questions = 0, foundAlready: Set<Settled> = []
    /// Those of the answers that they chose from a page.
    private var picks: [Picked] = []
    private static let mostQuestions = 3
    /// The lists home has answered, each with what's said of it: which answer it is, Claude doesn't see.
    private var filled: [[String]: String] = [:]
    /// Whether Claude has been asked once to say whom its things would be wrong for.
    private var wasAskedForWhom = false

    /// `site` is its address as the person sees it on the sheet. Without a `judge` the person is asked before every press that sends something.
    public init(_ errand: Errand, site: String, mask: any Masking, page: any SitePage, claude: any Doing, person: any Approving, judge: (any Judging)? = nil, record: Record, own: Own = Own(),
                mostTurns: Int = ErrandRun.mostTurns) {
        self.errand = errand
        self.site = site
        self.mask = mask
        self.page = page
        self.claude = claude
        self.person = person
        self.judge = judge
        self.record = record
        self.own = own
        self.mostTurns = mostTurns
    }

    /// The first request, as it would go. Nothing is asked.
    public func firstAsking() async throws -> Asking {
        let real = try await signedIn(), told = try await told(at: real), shown = try await shown(real)
        return Asking(instructions: Talk.instructions(for: mask), words: Talk.words(errand: told, today: today, soFar: [], page: shown), isOpen: isOpen)
    }

    public func run() async throws -> Ending {
        let ending: Ending
        do { ending = try await turns() } catch let held as HeldBack { ending = held.why == .declined ? .declined : .heldBack(held.why) } catch Key.Refusal.cantReadNotes { ending = .unread } catch is OnlyThePerson { ending = .needsThePerson } catch is Parted { ending = .parted } catch let none as NothingSuits { ending = .against(none.words) } catch { ending = .broke("\(error)") }
        await decoy?.leave()
        try record.end(ending)
        return ending
    }

    private struct OnlyThePerson: Error {}
    private struct Parted: Error {}
    /// By the person's own `words` nothing Claude named was right, and they took none of it.
    private struct NothingSuits: Error { let words: [String] }
    /// Which presses can't be undone, by what home says; nil when nobody can say.
    private typealias Finals = Task<Set<Int>?, any Error>
    /// What can't be undone on a page. Links by themselves: the quick model has long been done with them when the careful one still reads the buttons.
    private struct Ahead { let page: Page, links: Finals, buttons: Finals; func cancel() { links.cancel(); buttons.cancel() } }
    private var ahead: Ahead?

    /// Judged once for a page, whatever its boxes hold by then: only what stands on it says what a press does. Where it couldn't be said, it's
    /// asked again on the next turn.
    @discardableResult
    private func judged(_ page: Page) -> Ahead {
        if let ahead, Self.isSame(ahead.page, page) { return ahead }
        ahead?.cancel()
        func finals(_ kind: Line.Kind) -> Finals {
            Finals { [judge, weak self] in
                do { return try await judge?.final(page.lines.filter { $0.kind == kind }, on: page) } catch {
                    if self?.ahead?.page == page { self?.ahead = nil }
                    throw error
                }
            }
        }
        let its = Ahead(page: page, links: finals(.link), buttons: finals(.button))
        ahead = its
        return its
    }

    private var today: String { errand.today.formatted(Date.FormatStyle(locale: Locale(identifier: "en_GB"), timeZone: .gmt).weekday(.wide).day().month(.wide).year()) }

    /// What Claude sees of a page: without the boxes that are Threshold's, without what it entered in them, and through the mask.
    private func shown(_ page: Page, isDecoy: Bool = false) async throws -> Page {
        var page = own.hidden(in: OwnSteps.without(page), codes: codes, told: errand.details.values), lists: [Int: String] = [:]
        for index in page.lines.indices where !filled.isEmpty && page.lines[index].kind == .choice {
            guard let said = filled[page.list(of: page.lines[index]).asList] else { continue }
            lists[page.lines[index].place] = said
            page.lines[index].isOn = nil
        }
        var shown = if isDecoy, let mask = mask as? any DecoyMasking { try await mask.decoy(page) } else { try await mask.shown(page) }
        for index in shown.lines.indices { if let said = lists[shown.lines[index].place] { shown.lines[index].question = (shown.lines[index].question ?? "Answers") + said } }
        return shown
    }

    private var isOpen: Bool? { mask is any HidingNothing ? true : nil }

    /// The errand as Claude is told it. The key sees the first page before that, so that what it makes up for a fact is something the site has.
    /// It learns the facts only in telling them, so what it showed until then is no use and goes nowhere.
    private func told(at first: Page) async throws -> String {
        _ = try await shown(first)
        return try await mask.told()
    }

    private func turns() async throws -> Ending {
        defer { ahead?.cancel() }
        var told: String?, lookAt: Int?, wasLate = false, wasUnsaid = false, hadNoStep = false
        for turn in 1...mostTurns {
            let real = try await signedIn(), its = try await decoy?.read()
            if told == nil { told = try await record.timing("mask") { try await self.told(at: real) } }
            // While Claude thinks.
            judged(real)
            let shown = try await record.timing("mask") { try await shown(its ?? real, isDecoy: its != nil) }
            try record.page(real, shown: shown, decoy: its, turn: turn)
            if let mask = mask as? any Filling { try record.tellings(mask.tellings()) }
            var asking = Asking(instructions: Talk.instructions(for: mask), words: Talk.words(errand: told!, today: today, soFar: soFar, page: shown), isOpen: isOpen)
            if let place = lookAt {
                asking.words += "\n\n" + Talk.picture
                asking.picture = try await record.timing("page") { try await (decoy ?? page).picture(of: shown, around: place) }
                lookAt = nil
            }
            try record.asked(asking, turn: turn)
            let answer: Answer
            do { answer = try await record.timing("claude") { try await claude.answer(asking, turn: turn) } } catch let none as NoStep {
                // It's asked once more.
                guard !hadNoStep else { throw none }
                hadNoStep = true
                soFar.append(Talk.Done(note: Talk.inWords, went: Talk.nothingAsked))
                continue
            }
            hadNoStep = false
            try record.answered(answer, turn: turn)
            if let ask = answer.ask {
                soFar.append(Talk.Done(note: answer.note, went: try await asked(ask, among: answer.among ?? [], of: shown, on: real)))
                continue
            }
            if let done = answer.done, answer.steps.isEmpty {
                if let reminder {
                    self.reminder = nil
                    soFar.append(Talk.Done(note: answer.note, went: reminder))
                    continue
                }
                // A page may send only a while after its press: the person's no to that ends the errand, and Claude gets to see, once, what came of a yes.
                let (last, late) = try await record.timing("page") { try await read() }
                if let late { soFar.append(Talk.Done(note: answer.note, went: late)); continue }
                if wasLate || Self.isSame(last, real) {
                    do { return .done(try await mask.real(done, for: nil)) } catch let refusal as Key.Refusal where refusal != .cantReadNotes {
                        // It gets to say it once more.
                        if wasUnsaid { return .done(Talk.unsaid) }
                        wasUnsaid = true
                        soFar.append(Talk.Done(note: answer.note, went: refusal.description))
                        continue
                    }
                }
                wasLate = true
                soFar.append(Talk.Done(note: answer.note, went: Talk.leftOver))
                continue
            }
            var went = answer.steps.isEmpty ? [Talk.nothingAsked] : []
            for (index, step) in answer.steps.enumerated() {
                if step.kind == .look { lookAt = step.number.flatMap(shown.line)?.place ?? -1; break }
                let (before, late) = try await record.timing("page") { try await read() }
                if let late { went.append(Talk.went(index, of: answer.steps.count, late)); break }
                // The page Claude looked at has to be the one that's there: only what these steps did to its boxes may differ.
                guard Self.isSame(before, real) else { went.append(Talk.went(index, of: answer.steps.count, Talk.leftOver)); break }
                if let why = try await take(step, on: before, shown: shown) { went.append(Talk.went(index, of: answer.steps.count, why)); break }
                if step.kind == .pick { went.append(Talk.picked) }
            }
            soFar.append(Talk.Done(note: answer.note, went: went.isEmpty ? nil : went.joined(separator: "; ")))
        }
        return .tooLong
    }

    /// Does one step on the real page. Returns why not, in Threshold's own words, where it couldn't.
    private func take(_ step: Answer.Step, on real: Page, shown: Page) async throws -> String? {
        do {
            if step.kind == .back { try await both(.back, .back); return nil }
            if step.kind == .pick { return try await pick(step.order ?? [], on: real, shown: shown) }
            guard let line = step.number.flatMap(shown.line) else { return Talk.noSuchLine }
            let place = decoy == nil ? line.place : try await match(line, on: real)
            guard let own = real.lines.first(where: { $0.place == place }) else { return Talk.noSuchLine }
            switch (step.kind, own.kind) {
            case (.press, .link), (.press, .button):
                if own.kind == .button, real.lines.contains(where: OwnSteps.isCard) {
                    let isFinal = step.canUndo == false ? true : await isFinal(own, judged(real).buttons)
                    if isFinal != false { return try await pay(own, on: real) }
                }
                // A link whose words the key exchanged with another's is a private choice: the other's page is what Claude expects.
                if decoy == nil, mask is any DecoyMasking, own.kind == .link, own.words != line.words, let other = real.lines.first(where: { $0.kind == .link && $0.words == line.words }) {
                    decoy = try await page.beside(place: other.place)
                    isFresh = true
                }
                try await both(.press(place: place), .press(place: line.place), mayLeave: asked(about: own, on: real, isPress: true, isForGood: step.canUndo == false))
            case (.choose, .choice) where mask is any Filling && Named.isOne(step.words):
                let list = real.list(of: own)
                guard let pick = try await answer(step.words!, for: line, in: list) else { return Talk.noSuchAnswer }
                let there = decoy == nil ? pick : try await decoy?.read().lines.first { $0.kind == .choice && $0.question == pick.question && $0.words == pick.words }
                guard let there else { throw Parted() }
                filled[list.asList] = Talk.filledIn(step.words!.trimmingCharacters(in: .whitespaces))
                try await both(.choose(place: pick.place), .choose(place: there.place), mayLeave: asked(about: pick, on: real))
            // Pressing an answer or a tick box can only mean choosing it.
            case (.choose, .tick), (.choose, .choice), (.press, .tick), (.press, .choice): try await both(.choose(place: place), .choose(place: line.place), mayLeave: asked(about: own, on: real))
            case (.write, .box):
                let words = try await mask.real(step.words ?? "", for: line)
                // Before it's even on the page: a page's own script may send a box as it's written in.
                guard mask.madeUp(in: words).isEmpty else { throw HeldBack(.madeUp) }
                try await both(.write(words, place: place), .write(words, place: line.place), mayLeave: asked(about: own, on: real))
            default: return Talk.noSuchLine
            }
            return nil
        } catch let snag as Snag { return Talk.went(snag) } catch let refusal as Key.Refusal where refusal != .cantReadNotes { return refusal.description } catch let held as HeldBack {
            return try why(held)
        }
    }

    /// What Claude hears where home held a press up once for something it may put right; everything else that's held back ends the errand.
    private func why(_ held: HeldBack) throws -> String {
        guard held.why == .declined, let reminder else { throw held }
        self.reminder = nil
        return reminder
    }

    /// The page at rest. A page may send only a while after its press, and is held up then: `late` is what Claude hears of that.
    private func read() async throws -> (page: Page, late: String?) {
        do { return (try await page.read(), nil) } catch let held as HeldBack {
            let late = try why(held)
            return (try await page.read(), late)
        }
    }

    /// The answer of a list that's right by what's kept at home: the one that says just that, or else the one home's judge is sure of.
    private func answer(_ name: String, for line: Line, in list: [Line]) async throws -> Line? {
        let kept = try await mask.real(name, for: line), same = list.filter { Spelling.folded($0.words) == Spelling.folded(kept) }
        if same.count == 1 { return same[0] }
        guard mask.madeUp(in: kept).isEmpty, let judge else { return nil }
        return await record.timing("home") { try? await judge.answer(kept, called: name, to: line.question ?? "", among: list.map(\.said), today: today) }.map { list[$0] }
    }

    /// Whether what a deed sends may leave: at once where home clearly says that it can be undone, and otherwise after the person's yes. That
    /// holds for all of the deed, as a no does, whoever says it. `isForGood`: Claude says that it can't be, and then they're asked too.
    /// An answer or a box, which isn't pressed, is only judged where it does send something of itself.
    private func asked(about own: Line, on real: Page, isPress: Bool = false, isForGood: Bool = false) -> MayLeave {
        var isAgreed: Bool?, isFree: Set<Bool> = []
        return { isPlainRead in
            if !isPress && isPlainRead || isFree.contains(isPlainRead) { return true }
            if let isAgreed { return isAgreed }
            // A link that sends something is looked at as a button is.
            var line = own
            if own.kind == .link, !isPlainRead { line.kind = .button }
            let its = isPress && line == own ? (own.kind == .link ? self.judged(real).links : self.judged(real).buttons) : Finals { [judge = self.judge, line] in try await judge?.final([line], on: real) }
            // Nobody can say: then whatever sends something is asked about.
            let isFinal = isForGood ? true : await self.isFinal(own, its) ?? (line.kind == .button || !isPlainRead)
            if !isFinal { isFree.insert(isPlainRead); return true }
            let agrees = (try? await self.agrees(to: own, on: real)) ?? false
            isAgreed = agrees
            return agrees
        }
    }

    // MARK: - Where home picks

    /// Takes the first of the things in Claude's `order` that by the person's own words would be wrong for nobody. Claude hears the same
    /// whichever that is. Where home isn't sure, or none is right, the person says, and Claude hears nothing of that either.
    private func pick(_ order: [Answer.Thing], on real: Page, shown: Page) async throws -> String? {
        var things: [(number: Int, own: Line)] = [], its = HomePick(things: [])
        guard isOpen == nil else { return Talk.noSuchLine }
        for thing in order where !things.contains(where: { $0.number == thing.number }) {
            guard let line = shown.line(thing.number), [.link, .button, .choice].contains(line.kind) else { return Talk.noSuchLine }
            let place = decoy == nil ? line.place : try await match(line, on: real)
            guard let own = real.lines.first(where: { $0.place == place }) else { return Talk.noSuchLine }
            // All before the first is looked at: what Claude hears of its own words mustn't hang on the person's.
            var wrongFor: [String] = []
            for words in thing.wrongFor ?? [] { wrongFor.append(try await mask.real(words, for: nil)) }
            things.append((thing.number, own))
            let block = real.block(of: own)
            its.things.append(.init(words: block.map(\.said).joined(separator: " | "), wrongFor: wrongFor, under: block[0].kind == .heading ? nil : real.heading(over: own)))
        }
        guard let first = things.first else { return Talk.noSuchLine }
        let list = real.list(of: first.own)
        guard things.allSatisfy({ $0.own.kind == .choice ? list.contains($0.own) : first.own.kind != .choice }) else { return Talk.notOneQuestion }
        if order.contains(where: { $0.wrongFor == nil }), !wasAskedForWhom { wasAskedForWhom = true; return Talk.forWhom }

        var hasLooked = true
        for index in things.indices {
            its.things[index].against = await record.timing("home") { await against(its.things[index], &hasLooked) }
            if its.things[index].suits { its.taken = index; break }
        }
        let open = things.indices.filter { its.things[$0].against?.isEmpty == false && !its.things[$0].isWrong }
        if its.taken == nil || !open.isEmpty {
            let offered = open.isEmpty ? Array(things.indices) : open + [its.taken].compactMap(\.self), notes = notes(offered.map { its.things[$0] })
            let under = Set(offered.map { its.things[$0].under }), question = first.own.question ?? (under.count == 1 ? under.first! : nil)
            let inquiry = Inquiry(site: site, words: open.isEmpty ? Talk.noneSuits(notes, to: question) : Talk.whichSuits(notes, to: question), choices: offered.map { its.things[$0].words })
            let reply = try await record.timing("person") { try await person.answers(inquiry) }
            try record.question(inquiry, reply, home: .init(hasLooked: hasLooked, found: notes))
            its.wasAsked = true
            if case .choice(let index)? = reply, offered.indices.contains(index) {
                its.taken = offered[index]
                answers.append("(\(inquiry.words) \(inquiry.choices[index]))")
            }
        }
        try record.pick(its)
        guard let taken = its.taken else { throw NothingSuits(words: notes(its.things)) }

        let thing = things[taken], passed = its.things[..<taken].filter(\.isWrong)
        // Whether the last page names it is only looked at where another one would have been wrong.
        var pick = Picked(taken, of: things.map { real.named($0.own) }, shown: nil, said: its.things[taken].words, asked: Talk.pickedFor(passed.map { ($0.words.components(separatedBy: " | ")[0], notes([$0])) }))
        pick.isHeld = passed.isEmpty && !its.wasAsked
        return try await take(pick, thing, among: things.map(\.own), on: real, shown: shown)
    }

    /// Takes what home has found to be the right one of `all`, so that no page tells Claude which it was.
    private func take(_ pick: Picked, _ thing: (number: Int, own: Line), among all: [Line], on real: Page, shown: Page) async throws -> String? {
        picks.removeAll { $0.isAbout(theSameAs: pick) }
        picks.append(pick)
        if let mask = mask as? any PickMasking { await record.timing("mask") { await mask.picked(real.block(of: thing.own), among: all.filter { $0 != thing.own }.map(real.block)) } }
        if thing.own.kind == .choice { filled[real.list(of: thing.own).asList] = Talk.pickedHere }
        return try await take(.init(thing.own.kind == .choice ? .choose : .press, thing.number), on: real, shown: shown)
    }

    /// Which of the person's own words speak against `thing`, by the cases Claude gave with it and by home's own.
    private func against(_ thing: HomePick.Thing, _ hasLooked: inout Bool) async -> [HomePick.Word] {
        let words = [errand.ask] + answers + errand.notes
        // Where nobody at home can tell, only the person can, unless there's nothing to tell.
        var matches = (try? await (mask as? any PickMasking)?.matched(words, among: thing.wrongFor, for: [thing.under, thing.words].compactMap(\.self).joined(separator: " | "))) ?? []
        if matches.count != words.count { (matches, hasLooked) = (words.map { _ in thing.wrongFor.isEmpty ? .none : .unsure }, false) }
        return zip(words, matches).compactMap { note, match in
            switch match {
            case .none: nil
            case .unsure: .init(note: note, wrongFor: nil)
            case .wrong(let its): .init(note: note, wrongFor: its)
            }
        }
    }

    /// The person's words that speak against `things`, each once: where any is sure, only the sure ones. That their ask itself couldn't be
    /// compared is nothing to tell them.
    private func notes(_ things: [HomePick.Thing]) -> [String] {
        things.flatMap { thing in (thing.against ?? []).filter { $0.wrongFor != nil || !thing.isWrong && $0.note != errand.ask }.map(\.note) }.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    // MARK: - What the person is asked

    /// Puts Claude's question to the person, in their real words and the real page's, and says what came of it in words Claude may have. What
    /// their own words say already they're never asked.
    private func asked(_ words: String, among numbers: [Int], of shown: Page, on real: Page) async throws -> String {
        guard numbers.count != 1 else { return Talk.onlyOne }
        var lines: [Line] = [], reals: [Line] = [], choices: [String] = [], owns: [Line] = []
        for number in numbers {
            guard let line = shown.line(number) else { return Talk.noSuchLine }
            let place = decoy == nil ? line.place : try await match(line, on: real)
            guard let own = real.lines.first(where: { $0.place == place }) else { return Talk.noSuchLine }
            lines.append(line)
            owns.append(own)
            reals.append(real.named(own))
            choices.append(real.block(of: own).map(\.said).joined(separator: " | "))
        }
        let inquiry: Inquiry
        do { inquiry = Inquiry(site: site, words: try await mask.real(words, for: nil), choices: choices) } catch let refusal as Key.Refusal where refusal != .cantReadNotes { return refusal.description }
        let details = errand.details.sorted { $0.key < $1.key }, own = [errand.ask] + answers + errand.notes, said = own + details.map { "\($0.key.replacing("-", with: " ")): \($0.value)" }
        var home = Record.Home(hasLooked: false, found: [])
        do {
            let its = try await record.timing("home") { try await judge?.settled(inquiry.words, among: choices, by: said, for: errand.ask, at: errand.site, today: today) }
            home = .init(hasLooked: judge != nil, found: its?.by.map { said[$0] } ?? [])
            // Asked the same again, what home found wasn't it.
            if let its, Self.answers(its.choice.map { choices[$0] }, notes: its.by.count { $0 < own.count }, details: its.by.filter { $0 >= own.count }.map { details[$0 - own.count].value }), foundAlready.insert(its).inserted, let went = try await settled(its, inquiry, home, lines, owns, reals, on: real, shown: shown) { return went }
        } catch let stop as CancellationError { throw stop } catch where !home.hasLooked {}
        guard questions < Self.mostQuestions else { return Talk.askedEnough }
        questions += 1
        let reply = try await record.timing("person") { try await person.answers(inquiry) }
        try record.question(inquiry, reply, home: home)
        switch reply {
        case .choice(let index) where lines.indices.contains(index):
            answers.append("(\(inquiry.words) \(choices[index]))")
            let pick = Picked(index, of: reals, shown: lines[index], said: choices[index], asked: inquiry.words)
            picks.removeAll { $0.isAbout(theSameAs: pick) }
            picks.append(pick)
            return Talk.chose(lines[index])
        case .words(let its) where its.contains(where: { !$0.isWhitespace }):
            answers.append("(\(inquiry.words) \(its))")
            guard let told = try? await record.timing("mask", { try await mask.told(its, isAnswer: true) }) else { return Talk.notTold }
            return Talk.answered(told)
        default: return Talk.noAnswer
        }
    }

    /// Whether what home found may stand for the person's answer. Of several notes nobody can say which one they'd give, and Claude mustn't get more
    /// than was asked for. That they have an address doesn't say that it's to be sent there: details alone give a choice only where it stands in
    /// one, as a year does.
    private static func answers(_ choice: String?, notes: Int, details: [String]) -> Bool {
        func words(_ text: String) -> Set<String> { Set(text.lowercased().components(separatedBy: .alphanumerics.inverted).filter { !$0.isEmpty }) }
        guard let choice else { return notes < 2 }
        return notes > 0 || details.contains { words(choice).isSubset(of: words($0)) }
    }

    /// What home does with an answer that the person's own words gave: one of the page's things it takes itself, and Claude hears nothing of
    /// which. An answer in words Claude gets as if they had said it now, with labels over what's private.
    private func settled(_ its: Settled, _ inquiry: Inquiry, _ home: Record.Home, _ lines: [Line], _ owns: [Line], _ reals: [Line], on real: Page, shown: Page) async throws -> String? {
        guard let choice = its.choice else {
            var told: [String] = []
            for words in home.found { guard let its = try? await record.timing("mask", { try await mask.told(words, isAnswer: true) }) else { return nil }; told.append(its) }
            try record.question(inquiry, .words(home.found.joined(separator: " ")), home: home, wasAsked: false)
            return Talk.saidAlready(told)
        }
        try record.question(inquiry, .choice(choice), home: home, wasAsked: false)
        let pick = Picked(choice, of: reals, shown: nil, said: inquiry.choices[choice], asked: Talk.settled(home.found))
        // What can't be taken, such as a line of text, Claude hears as if they had said it.
        guard owns.allSatisfy({ [.link, .button, .choice].contains($0.kind) }), let number = lines[choice].number else { picks.append(pick); return Talk.chose(lines[choice]) }
        return try await take(pick, (number, owns[choice]), among: owns, on: real, shown: shown) ?? Talk.picked
    }

    // MARK: - Where the ways part

    /// A deed on the real page, and then on the decoy, if there is one, as far as a look goes.
    private func both(_ deed: Deed, _ its: Deed, mayLeave: MayLeave? = nil) async throws {
        try await act(deed, mayLeave: mayLeave)
        guard let decoy else { return }
        do {
            // A decoy that has just been opened stands there already.
            if case .press = its, isFresh { isFresh = false } else { try await decoy.act(its) { $0 } }
            guard Self.isAlike(try await page.read(), try await decoy.read()) else { return }
        } catch is HeldBack {} catch is Snag {}
        // They're alike again, or the decoy would have to send something: from here on it's the real one.
        await decoy.leave()
        self.decoy = nil
    }

    /// The real line that `line` of the decoy stands for: the one that looks the same through the mask.
    private func match(_ line: Line, on real: Page) async throws -> Int {
        // By what the two sites' pages really say, and only then by what the mask makes of it, which may add a word of its own.
        func like(_ line: Line, in lines: [Line]) -> [Line] { lines.filter { $0.kind == line.kind && $0.words == line.words && $0.question == line.question } }
        let its = try await decoy?.read().lines.first { $0.place == line.place }
        var alike = its.map { like($0, in: real.lines) } ?? []
        if alike.count != 1 { alike = like(line, in: try await shown(real).lines) }
        guard alike.count == 1 else { throw Parted() }
        return alike[0].place
    }

    /// Whether both have the same things to act on, whatever their words.
    static func isAlike(_ one: Page, _ other: Page) -> Bool {
        func things(_ page: Page) -> [[String]] { page.lines.filter { ![.heading, .text, .picture].contains($0.kind) }.map { [$0.kind.rawValue] + $0.asks } }
        return things(one) == things(other)
    }

    // MARK: - What Threshold does itself

    /// The page as it stands once Threshold has signed in, where the site asks for that. Claude sees the page after it, and never that there was one before.
    private func signedIn() async throws -> Page {
        guard isOpen == nil || site.hasSuffix(".threshold.test") else { throw OnlyOnDemoSites() }
        var (real, late) = try await record.timing("page") { try await read() }
        if let late, let last = soFar.indices.last { soFar[last].went = (soFar[last].went.map { $0 + "; " } ?? "") + late }
        // Nothing is tried twice in one errand: asked for the same again, the site has turned it down.
        while let step = await signInStep(on: real) {
            switch step {
            case .enter(let boxes, let button):
                guard entered.isDisjoint(with: boxes.values) else { throw OnlyThePerson() }
                entered.formUnion(boxes.values)
                for (place, words) in boxes.sorted(by: { $0.key < $1.key }) { try await act(.write(words, place: place)) }
                try await act(.press(place: button))
            case .code(let box, let button):
                guard codes.isEmpty, let code = try await record.timing("person", { try await person.code(from: site) }) else { throw OnlyThePerson() }
                codes.append(code)
                try await act(.write(code, place: box))
                try await act(.press(place: button))
            case .cant: throw OnlyThePerson()
            }
            real = try await record.timing("page") { try await page.read() }
        }
        return real
    }

    /// The step of signing in that `page` asks for: by its marks, or by what home makes of its only box.
    private func signInStep(on page: Page) async -> OwnSteps.SignIn? {
        if let step = OwnSteps.signIn(on: page, with: own, but: entered) { return step }
        guard let judge, let username = own.username, own.password != nil, !entered.contains(username), let only = OwnSteps.only(on: page),
              (try? await record.timing("home", { try await judge.signsIn(only.box, on: page) })) == true else { return nil }
        return .enter([only.box.place: username], press: only.press)
    }

    /// Whether a press can't be undone; nil when nobody can say.
    private func isFinal(_ line: Line, _ finals: Finals) async -> Bool? { await record.timing("home") { try? await finals.value }?.contains(line.place) }

    private struct Look: Equatable { let page: Page, place: Int, words: [String] }
    private var looked: (Look, (Set<Int>?, Set<Int>?))?

    /// Home reads the person's own words against the real page once more, and then the person sees it, and says yes or no to this press.
    private func agrees(to line: Line, on real: Page, pays: String? = nil) async throws -> Bool {
        var sheet = Sheet(site: site, press: line, page: own.hidden(in: real, codes: codes, told: errand.details.values), pays: pays, picked: picks.map { "\($0.asked) \($0.said)" })
        if let index = picks.firstIndex(where: { !$0.isHeld && !$0.isNamed(on: sheet) }) {
            picks[index].isHeld = true
            reminder = Talk.notPicked(picks[index].shown)
            try record.stopped(sheet, missed: [picks[index].said])
            return false
        }
        if let judge {
            // What they said in this errand is part of what they ask for, and goes before what they noted some time ago.
            let ask = ([errand.ask] + answers).joined(separator: "\n"), words = [ask] + errand.notes, its = OwnSteps.without(real), isReminding = mask is any Reminding
            // The same press on the very same page, as after a reminder that changed nothing there, has been looked at.
            let look = Look(page: its, place: line.place, words: words)
            let (wrong, missed) = if let looked, looked.0 == look { looked.1 } else { await record.timing("home") {
                async let wrong = judge.against(words, pressing: line, on: its)
                // Two questions at once take the model longer, so this one isn't asked where nothing can come of it.
                async let missed = isReminding ? judge.missed(errand.notes, asked: ask, pressing: line, on: its) : []
                return (try? await wrong, try? await missed)
            } }
            looked = wrong == nil || missed == nil ? nil : (look, (wrong, missed))
            // It's wrong too often to stop anything by itself, so the person reads it beside the page.
            let noted = wrong.map { $0.sorted().filter(words.indices.contains).map { $0 == 0 ? Talk.asked(ask) : Talk.noted(words[$0]) } } ?? [Talk.notCompared]
            sheet.noted = noted.isEmpty ? nil : noted
            // Claude may not have known, or not have seen that it belongs here. It hears of each once, and after that the person's yes decides.
            let left = (missed ?? []).sorted().map { $0 + 1 }.filter(words.indices.contains).map { words[$0] }.filter { !reminded.contains($0) }
            reminded.formUnion(left)
            reminder = await remind(of: left, on: real, judge)
            if reminder != nil {
                try record.stopped(sheet, missed: left)
                return false
            }
        }
        let says = try await record.timing("person") { try await person.says(sheet) }
        try record.sheet(sheet, agreed: says)
        return says
    }

    /// What Claude hears of the notes that home's last look found left out; nil where there's nothing, and then nothing is held up. It finds some
    /// that have nothing to do there, so the key has the word on each: one that nothing asks for by its judgement too is let go, and of one that
    /// stays home Claude hears only what on the page to look at again.
    private func remind(of left: [String], on real: Page, _ judge: any Judging) async -> String? {
        guard !left.isEmpty, let mask = mask as? any Reminding else { return nil }
        func saysSomething(_ words: String) -> Bool { words.replacing(covered, with: "").contains(where: \.isLetter) }
        var told: [String] = [], again: [String] = []
        for note in left {
            guard let its = try? await record.timing("mask", { try await mask.reminder(of: note, for: real) }) else { continue }
            if let words = its.words, saysSomething(words) { told.append(words); continue }
            guard let places = try? await record.timing("home", { try await judge.places(for: note, on: OwnSteps.without(real)) }), let page = try? await shown(real) else { continue }
            again += HomeJudge.fields(of: page).filter { places.contains($0.place) && saysSomething($0.words) }.map(\.words)
        }
        return told.isEmpty && again.isEmpty ? nil : Talk.missed(told, fields: again)
    }

    /// Paying: the card goes in only after the yes, and only while it's still the page the person saw.
    private func pay(_ line: Line, on real: Page) async throws -> String? {
        guard !own.card.isEmpty else { throw OnlyThePerson() }
        guard try await agrees(to: line, on: real, pays: own.cardEnds) else { throw HeldBack(.declined) }
        guard try await page.read() == real else { return Talk.leftOver }
        for box in real.lines where OwnSteps.isCard(box) {
            guard let words = own.card(for: box) else { if box.kind == .box { throw OnlyThePerson() } else { continue } }
            if box.kind == .box { try await act(.write(words, place: box.place)) } else if words == box.words { try await act(.choose(place: box.place)) }
        }
        guard Self.isSame(try await page.read(), real) else { return Talk.leftOver }
        try await act(.press(place: line.place))
        return nil
    }

    private func act(_ deed: Deed, mayLeave: MayLeave? = nil) async throws { try await record.timing("page") { try await page.act(deed, mayLeave: mayLeave) } }

    /// Whether both are the same page, whatever its boxes hold.
    static func isSame(_ one: Page, _ other: Page) -> Bool {
        func bare(_ page: Page) -> [Line] { page.lines.map { var line = $0; line.holds = nil; line.isOn = line.isOn.map { _ in false }; return line } }
        return one.title == other.title && bare(one) == bare(other)
    }
}
