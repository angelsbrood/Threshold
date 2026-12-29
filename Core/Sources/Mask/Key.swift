import Foundation
import Synchronization

/// One errand's key (DESIGN-The-Loop, "The key"). It's in memory alone: it can't be written to a file,
/// and printed it says nothing.
public final class Key: Masking {
    /// Why something Claude wrote isn't let through. It names nothing real, so Claude may be told it.
    public enum Refusal: Error, Equatable, CustomStringConvertible {
        case holdsCover, holdsHalf, hasNoSuch
        /// The local model gave no answer, and what the person wrote may be about somebody's safety.
        case cantReadNotes

        public var description: String {
            switch self {
            case .holdsCover: "\(covered) stands for something that can't be told, so it can't be written either."
            case .hasNoSuch: "Nothing at home has that name in brackets. Write one just as it stands in the errand or on the page."
            case .cantReadNotes: "What the person said can't be read at home just now, so this can't go on."
            case .holdsHalf: "A name or a detail in it isn't written as it was given. Write it whole and exactly."
            }
        }
    }

    private let errand: Errand
    private let picker: Remembering?, careful: Remembering?
    private let state: Mutex<State>
    private let pages = Mutex<[Page]>([])
    /// Whether all that's hidden has a label, "[name 1]", and nothing is made up or covered.
    public let isLabelling: Bool

    /// `picker`: without one, the key knows only what a lookup finds, names and details, and no facts.
    /// `careful`: a slower one that reasons, for what's private, what gives it away and what would harm.
    public init(_ errand: Errand, picker: (any Picking)? = nil, careful: (any Picking)? = nil, labels: Bool = false, draw: any RandomNumberGenerator & Sendable = SystemRandomNumberGenerator()) {
        self.errand = errand
        isLabelling = labels
        self.picker = picker.map(Remembering.init)
        self.careful = careful.map(Remembering.init) ?? self.picker
        state = Mutex(State(errand, labels: labels, draw: Draw(source: draw)))
    }

    public func prepare() async {
        await settleNames()
        async let judged: Void = learnPrivate()
        guard let heard = try? await heard() else { return }
        await judged
        if !isLabelling { _ = await alike((try? await privateWords(in: heard.text, guards: heard.guards)) ?? [], in: heard.text) }
    }

    /// Told once, and from then on only added to.
    public func told() async throws -> String {
        if let start = state.withLock({ $0.start }) { return state.withLock { state in ([start] + (state.said.count > state.first ? ["", "Said since then:"] + state.said[state.first...] : [])).joined(separator: "\n") } }
        await settleNames()
        // Each a slow question, and neither needs the other.
        async let judged: Void = learnPrivate()
        let heard = try await heard()
        await judged
        let facts = try await privateWords(in: heard.text, guards: heard.guards) ?? []
        async let read: Void = isLabelling ? () : learnDanger(heard.guards, facts)
        try await learnFacts(in: heard.text, notes: heard.notes, guards: heard.guards)
        await read
        // Both together, and last: a page read in the meantime settles nothing about a note.
        state.withLock { $0.guards = heard.guards; $0.withheld = heard.withheld; $0.untold = errand.notes.filter { !heard.notes.contains($0) } + heard.kept }
        return state.withLock { state in
            state.said = ([heard.ask] + heard.notes).map { state.shown($0, isOwn: true) }
            var told = state.said.prefix(1).map(\.self)
            if !heard.notes.isEmpty { told += ["", "What the person has noted that bears on it:"] + state.said.dropFirst() }
            if state.said.contains(where: { $0.contains(covered) }) { told += ["", "\(covered) is something of the person's own that isn't told here. If it can't be done without, ask them."] }
            if state.hasInvented { told += ["", "A word here that nobody knows stands for something private. The site's pages have it too, so it can be used as it is."] }
            if picker == nil, !errand.notes.isEmpty { told += ["", "The person has noted something that can't be told here."] }
            if !state.kept.isEmpty { told += ["", "The person's details, kept at home for a box that asks: " + state.kept.map { "[\($0.name)]" }.joined(separator: ", ")] }
            (state.start, state.first) = (told.joined(separator: "\n"), state.said.count)
            return state.start!
        }
    }

    /// The person's own words, told while the errand is under way: a note home's last look stopped it for.
    public func told(_ words: String) async throws -> String {
        guard picker != nil else { throw Refusal.cantReadNotes }
        // One about safety is judged already, and all of it that carries the danger is told.
        if state.withLock({ $0.withheld.contains(words) }) { return try await bringIn(words) }
        if state.withLock({ $0.guards.contains(words) }) { return state.withLock { $0.say($0.toldAs[words] ?? words) } }
        return try await tell(needed([words])[0], isGuard: true)
    }

    /// `isAnswer`: it's what the person said when they were asked, and then all of it is needed.
    public func told(_ words: String, isAnswer: Bool) async throws -> String {
        guard isAnswer, picker != nil else { return try await told(words) }
        return try await tell(words, isGuard: true)
    }

    /// What Claude may hear again of `note`, where it's been told, or a page has asked for it. Nil where by the key's own judgement
    /// nothing has, or where it stays home.
    public func heard(of note: String, on page: Page) async -> String? {
        await learnNotes(for: page)
        return state.withLock { state in state.toldAs[note].map { state.shown($0, isOwn: true) } }
    }

    /// What's told of a note about somebody's safety that has stayed home until now.
    private func bringIn(_ note: String) async throws -> String {
        let its = await carrying(note), told = try await tell(its, of: note, isGuard: true)
        state.withLock { $0.withheld.removeAll { $0 == note }; $0.guards.append(note); $0.toldAs[note] = its; $0.cameIn.append(told) }
        return told
    }

    /// The parts of a note about somebody's safety that carry the danger: all of it where nobody can say.
    private func carrying(_ note: String) async -> String {
        let parts = Facts.parts(of: note).map { String(note[$0]) }
        guard parts.count > 1, let picks = try? await picker?.picks(.carries(in: note), from: parts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }), !picks.isEmpty else { return note }
        return joined(parts.enumerated().map { ($1, picks.contains($0)) })
    }

    /// A text of parts, with something else in the place of those that aren't told.
    private func joined(_ parts: [(text: String, isTold: Bool)]) -> String {
        guard isLabelling, parts.contains(where: \.isTold) else { return Facts.told(parts) }
        return Facts.told(parts.map { part in (part.text, part.isTold || state.withLock { $0.saysWho(part.text) }) }) { text in self.state.withLock { $0.label(text) } }
    }

    /// Those of `notes` about somebody's safety that may matter for `what`: all of them where nobody can say.
    private func matter(_ notes: [String], for what: String) async -> [String] {
        guard picker != nil, !notes.isEmpty else { return [] }
        let picks = (try? await judged(.matters(for: what, on: errand.site + ": " + errand.purpose), from: notes)) ?? Set(notes.indices)
        return notes.indices.filter(picks.contains).map { notes[$0] }
    }

    /// The notes about somebody's safety that have stayed home, where they may matter for `page`: they come in with it. Each page with
    /// anything new on it is judged.
    private func mattering(for page: Page) async -> [String] {
        let withheld = state.withLock { state in Set(page.texts).isSubset(of: state.judged) ? [] : state.withheld }
        let notes = await matter(withheld, for: errand.ask + "\nThe page there now:\n" + page.texts.joined(separator: "\n"))
        state.withLock { $0.judged.formUnion(page.texts) }
        return notes
    }
    /// What `page` brings in of the notes: the two are asked at once.
    private func learnNotes(for page: Page) async {
        async let mattering = mattering(for: page)
        await learnAnswers(to: page)
        for note in await mattering { _ = try? await bringIn(note) }
    }

    /// `note`: the one `words` are from, if they're from one.
    private func tell(_ words: String, of note: String? = nil, isGuard: Bool = false) async throws -> String {
        // What a word means in something new isn't settled by what it meant before, unless it was private.
        state.withLock { [isNew = note == nil && !errand.notes.contains(words)] in $0.open(words); $0.hear(words); if isNew { $0.isPrivate = $0.isPrivate.filter(\.value) } }
        await settleNames()
        try await learnFacts(in: words, notes: [words], guards: isGuard ? [words] : [])
        return state.withLock { $0.say(words) }
    }

    /// What `page` asks and no detail of the vault answers: each question, with the first of what there is to choose from.
    static func questions(on page: Page) -> [String] {
        var asked: [String] = [], answers: [String: [String]] = [:]
        for line in page.lines where line.asks.isEmpty && [.box, .tick, .choice].contains(line.kind) {
            let words = line.words.split(separator: "\n").first.map(String.init) ?? "", question = line.question ?? (line.kind == .choice ? "" : words)
            if answers[question] == nil { asked.append(question) }
            answers[question, default: []] += question == words ? [] : [words]
        }
        return asked.map { ([$0] + (answers[$0]!.isEmpty ? [] : [answers[$0]!.prefix(12).joined(separator: ", ")])).joined(separator: ": ") }.filter { !$0.words.isEmpty }
    }

    /// The notes that weren't told, where one answers what `page` asks: then the part that does is told with it.
    private func learnAnswers(to page: Page) async {
        let asked = Self.questions(on: page), (untold, new) = state.withLock { state in (state.untold, asked.filter { state.answers[$0] == nil }) }
        guard let picker, let careful, let untold, !untold.isEmpty, !new.isEmpty else { return }
        let question = Question.answers(new, on: errand.site + ": " + errand.purpose)
        guard let picks = try? await picker.picks(question.sifting!, from: untold) else { return }
        // The careful one reads them all at once: it takes hardly longer than for one.
        let notes = picks.sorted().map { untold[$0] }, parts = notes.map { note in Facts.parts(of: note).map { String(note[$0]) } }
        guard let all = notes.isEmpty ? [] : try? await careful.picks(question, from: Array(parts.joined())) else { return }
        var said: [String] = [], first = 0
        for (note, parts) in zip(notes, parts) {
            let its = Set(parts.indices.filter { all.contains(first + $0) })
            first += parts.count
            let words = joined(parts.enumerated().map { ($1, its.contains($0)) })
            guard !its.isEmpty, let told = try? await tell(words, of: note) else { continue }
            said.append(told)
            state.withLock { $0.untold?.removeAll { $0 == note }; $0.toldAs[note] = words }
        }
        state.withLock { [said] state in for question in new { state.answers[question] = said } }
    }

    /// What's private in a note that stays home, where `page` has a word of it: it may repeat it, "Because you told us of your divorce".
    private func learnKept(on page: Page) async {
        let own = page.texts.joined(separator: "\n"), notes = state.withLock { state in (state.untold ?? []).filter { note in !state.read.contains(note) && Facts.words(in: note) { state.table.pair(real: $0) != nil }.contains { own.has($0) } } }
        for note in notes {
            state.withLock { _ = $0.read.insert(note) }
            try? await learnFacts(in: note, notes: [note], guards: [])
        }
    }

    /// Of the notes about somebody's safety those where Claude can't read what the danger is, since another word stands for it. Only
    /// of these home has to judge what's on offer.
    private func unread() async -> [String] {
        await learnDanger(state.withLock { $0.guards }, state.withLock { $0.facts.map(\.real) })
        return state.withLock { state in state.guards.filter { note in state.hidesDanger[note]?.isSo != false || state.shown(note, isOwn: true).contains(covered) } }
    }

    /// Whether one of `facts` is the danger itself in a note. Where nobody can say, it is.
    private func learnDanger(_ notes: [String], _ facts: [String]) async {
        for note in notes {
            let swapped = facts.filter(note.has), words = Set(swapped.flatMap(\.words).map(\.folded))
            // One that's come to be swapped since is asked about too.
            if let known = state.withLock({ $0.hidesDanger[note] }), known.isSo || words.isSubset(of: known.words) { continue }
            let picks = swapped.isEmpty ? [] : try? await careful?.picks(.isDanger(in: note), from: swapped)
            state.withLock { $0.hidesDanger[note] = (words, picks?.isEmpty != true) }
        }
    }

    public func shown(_ page: Page) async throws -> Page { try await shown(page, isDecoy: false) }

    /// The page of the answer Claude believes it gave, looked at beside the real one. What's exchanged with one of the
    /// site's own answers stays as the site has it, "Elbow" where Claude pressed "Elbow"; all else is hidden as ever.
    public func decoy(_ page: Page) async throws -> Page { try await shown(page, isDecoy: true) }

    private func shown(_ page: Page, isDecoy: Bool) async throws -> Page {
        if !isDecoy { pages.withLock { $0.append(page) } }
        if isDecoy { for note in await mattering(for: page) { _ = try? await bringIn(note) } } else { await learnNotes(for: page) }
        await learnKept(on: page)
        state.withLock { $0.learn(page.texts) }
        await settleNames()
        await learnRelations(on: page)
        if isLabelling { await learnBeside(on: page) }
        let (shown, whole, facts) = state.withLock { [isLabelling] state in
            state.isDecoy = isDecoy
            defer { state.isDecoy = false }
            var shown = page
            shown.title = state.shown(page.title)
            // Two answers that change places do so before their words are read.
            let (lines, exchanged) = isLabelling ? (page.lines, []) : Answers.exchanged(page.lines, facts: state.facts)
            state.chosen = nil
            if isLabelling { state.number(page.lines) }
            for index in shown.lines.indices {
                let isListed = state.isListed(page.lines[index])
                shown.lines[index].words = state.shown(lines[index].words, isExchanged: exchanged.contains(index), isListed: isListed)
                // Which of all countries is chosen would tell what the list doesn't.
                if isListed, state.isHome(page.lines[index]) { shown.lines[index].isOn = false }
                if isListed, page.lines[index].isOn == true, let name = state.called(page.lines[index]) { shown.lines[index].isOn = false; state.chosen = name }
                shown.lines[index].question = page.lines[index].question.map { state.shown($0) }
                shown.lines[index].holds = page.lines[index].holds.map { state.shown(holds: $0, in: shown.lines[index].words) }
            }
            let swapped = shown.lines
            shown.lines = Order.mended(swapped, of: page.lines)
            if isLabelling {
                // "H" goes with the name it stands over, and is numbered there: in its old place it would say how the list was ordered.
                let letters = Dictionary(page.lines.indices.filter { Order.isLetter(page.lines, $0) }.map { (page.lines[$0 + 1].place, $0) }) { one, _ in one }
                shown.lines = shown.lines.flatMap { line in
                    guard let index = letters[line.place] else { return [line] }
                    var letter = swapped[index]
                    if line.words != page.lines[index + 1].words { letter.words = state.labelled(page.lines[index].words, "initial") }
                    return [letter, line]
                }
            }
            // Numbered last, so that a number says nothing of where a line stands on the real page.
            var number = 0
            for index in shown.lines.indices {
                let isNamed = [.link, .button, .box, .tick, .choice].contains(shown.lines[index].kind)
                if isNamed { number += 1 }
                shown.lines[index].number = isNamed ? number : nil
            }
            return (shown, Set(exchanged.map { page.lines[$0].place }), state.facts.map { ($0.real, state.read($0.made)) })
        }
        // The two don't need each other, and a local model answers two at once sooner than one after the other.
        async let dangers: Void = isLabelling ? () : learnDangers(of: page)
        let telling = await withoutTelling(facts, on: shown, but: whole)
        await dangers
        var told = isLabelling ? telling : withDangers(telling, of: page)
        // With each page that asks for it, since Claude may not have the one before any longer.
        let asked = Self.questions(on: page), said = state.withLock { state in asked.flatMap { state.answers[$0] ?? [] } }.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        for (words, why) in [(said, "for what's asked here"), (state.withLock { $0.cameIn }, "for somebody's safety")] where !words.isEmpty {
            told.lines.append(Line(.text, "The person has noted, \(why): " + words.joined(separator: " "), place: (told.lines.map(\.place).max() ?? 0) + 1))
        }
        // The list itself doesn't say it, and whoever chose it has to know that it's done.
        if let chosen = state.withLock({ $0.chosen }) { told.lines.append(Line(.text, "What's chosen in the list above is \(chosen).", place: (told.lines.map(\.place).max() ?? 0) + 1)) }
        return told
    }

    // MARK: - What only a local model can say

    /// Whether a word that may be a name is one. Where nobody can say, it is: a made-up name for a word that's
    /// the site's own costs Claude its sense, and tells nothing.
    private func settleNames() async {
        if case let quotes = state.withLock({ $0.quotes }), !quotes.isEmpty {
            let sites = try? await picker?.picks(.isTheSites(in: errand.ask), from: quotes)
            state.withLock { $0.settle(quotes: quotes, sites: sites ?? []) }
        }
        while case let all = state.withLock({ $0.unsure }), let first = all.first {
            let unsure = all.filter { $0.name.isOrder == first.name.isOrder }
            let picks = try? await picker?.picks(first.name.isOrder ? .isSomebody : .isName, from: unsure.map { "\"\($0.name.words)\" in the line: \($0.line)" })
            // What was asked once isn't asked again, however it's written there.
            let isSettled = state.withLock { state in
                state.settle(unsure, picks, isAlone: picker == nil)
                return !state.unsure.contains { one in unsure.contains { $0.name == one.name && $0.line == one.line } }
            }
            guard isSettled else { return }
        }
    }

    /// What's told of what the person wrote, before any word of it is exchanged. `guards`: what's about somebody's safety,
    /// which is the ask itself where no note is.
    private struct Heard {
        var ask: String, notes: [String] = [], guards: [String] = [], withheld: [String] = []
        /// The parts of the ask that stay home, until a page asks for one.
        var kept: [String] = []
        var text: String { ([ask] + notes).joined(separator: "\n") }
    }

    /// The notes that make a difference to this errand, and every one about somebody's safety that may matter for what's asked. Of that
    /// one all is told that carries the danger, and of all else only the parts the errand can't do without.
    private func heard() async throws -> Heard {
        guard let picker else { return Heard(ask: errand.ask) }
        let all = errand.notes + [errand.ask]
        guard let bear = errand.notes.isEmpty ? [] : try? await picker.picks(.bears(on: errand.ask), from: errand.notes), let safe = try? await picker.picks(.guards, from: all) else { throw Refusal.cantReadNotes }
        // Neither needs the other: which of these matter, and what's needed of the rest.
        async let mattering = matter(errand.notes.indices.filter(safe.contains).map { errand.notes[$0] }, for: errand.ask)
        let open = all.indices.filter { ($0 == errand.notes.count || bear.contains($0)) && !safe.contains($0) }, parts = Dictionary(uniqueKeysWithValues: zip(open, try await needed(open.map { all[$0] })))
        let near = await mattering, told = all.indices.filter { $0 == errand.notes.count || bear.contains($0) || safe.contains($0) && near.contains(all[$0]) }
        let guards = told.dropLast().filter(safe.contains).map { all[$0] }, withheld = errand.notes.indices.filter { safe.contains($0) && !told.contains($0) }.map { all[$0] }
        var texts: [String] = []
        for at in told { if let part = parts[at] { texts.append(part) } else { texts.append(guards.contains(all[at]) ? await carrying(all[at]) : all[at]) } }
        // Of a note that nothing is needed of, nothing is said.
        state.withLock { state in for (at, text) in zip(told, texts).dropLast() where text != covered { state.toldAs[all[at]] = text } }
        return Heard(ask: texts.last!, notes: texts.dropLast().filter { $0 != covered }, guards: guards.isEmpty && safe.contains(errand.notes.count) ? [errand.ask] : guards, withheld: withheld,
                     kept: Facts.parts(of: errand.ask).map { String(errand.ask[$0]) }.filter { !texts.last!.contains($0) })
    }

    /// `texts` with what this errand can do without covered: "I need Thursday evening free ▇▇▇."
    private func needed(_ texts: [String]) async throws -> [String] {
        // What's asked for is the errand itself, and always told; so is an ask of one part.
        let parts = texts.map { text in
            let its = Facts.parts(of: text).map { String(text[$0]) }, isAsk = text == errand.ask
            return zip(its, Facts.requests(among: its)).map { (text: $0, isAsk: isAsk, isErrand: isAsk && $1) }
        }
        let open = parts.filter { !($0.count == 1 && $0[0].isAsk) && !$0.allSatisfy(\.isErrand) }.joined().map(\.text)
        guard let careful, !open.isEmpty else { return texts }
        guard let picks = try? await careful.picks(.isNeeded(for: errand.ask, on: errand.site + ": " + errand.purpose), from: open.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }) else { throw Refusal.cantReadNotes }
        var told = Set(picks.map { open[$0] })
        // "And I'll pick": of the ask only what says something of somebody is covered.
        let rest = parts.joined().filter { $0.isAsk && !$0.isErrand && !told.contains($0.text) }.map(\.text)
        if !rest.isEmpty, let telling = try? await picker?.picks(.isTelling(in: errand.ask), from: rest) { told.formUnion(rest.indices.filter { !telling.contains($0) }.map { rest[$0] }) }
        return parts.map { parts in
            if parts.count == 1, parts[0].isAsk { return parts[0].text }
            return joined(parts.map { ($0.text, $0.isErrand || told.contains($0.text)) })
        }
    }

    /// What the careful model says of `things`, where the quick one suspects any, and of a long list only of those: it reasons
    /// about each, and has no room for a whole page. Where it can't say, what's suspected stands, or `elseSuspects` is false.
    private func judged(_ question: Question, from things: [String], elseSuspects: Bool = true) async throws -> Set<Int> {
        guard let careful, !things.isEmpty else { return [] }
        guard let picker, picker !== careful, let sifting = question.sifting else { return try await careful.picks(question, from: things) }
        guard let suspects = (try? await picker.picks(sifting, from: things))?.sorted() else { return try await careful.picks(question, from: things) }
        guard !suspects.isEmpty else { return [] }
        // Of a short list it reads all: about a line by itself it may reason longer than about the few it stands among.
        let open = things.count <= Self.short ? Array(things.indices) : suspects
        do { return Set(try await careful.picks(question, from: open.map { things[$0] }).map { open[$0] }) } catch {
            guard elseSuspects else { throw error }
            return Set(suspects)
        }
    }
    private static let short = 12

    /// Which words of all that the person wrote are private. It's asked while something else settles what's told of it, and what a page
    /// brings later is known by then.
    private func learnPrivate() async {
        let text = ([errand.ask] + errand.notes).joined(separator: "\n")
        _ = try? await privateWords(in: text, guards: [])
    }

    /// The words of `text` that are private, or nil where no model says; but never then where it's about somebody's safety.
    func privateWords(in text: String, guards: [String]) async throws -> [String]? {
        guard careful != nil else { return [] }
        let text = Labels.plain(text)
        let (words, new) = state.withLock { state in
            let words = Facts.words(in: text) { state.table.pair(real: $0) != nil }
            return (words, words.filter { state.isPrivate[$0.folded] == nil })
        }
        if !new.isEmpty {
            guard let picks = try? await judged(.isPrivate(in: text), from: new, elseSuspects: false) else {
                guard guards.isEmpty else { throw Refusal.cantReadNotes }
                return nil
            }
            state.withLock { state in for (index, word) in new.enumerated() { state.isPrivate[word.folded] = picks.contains(index) || state.isPrivate[word.folded] == true } }
        }
        // What the site is for is no secret: Claude knows which site it's on.
        let own = errand.site + " " + errand.purpose, facts = state.withLock { state in words.filter { state.isPrivate[$0.folded] == true } }
        return Facts.withoutEffects(facts, of: words, in: guards).filter { !own.has($0) }
    }

    /// Others of the same kind as each of `words`, asked about two at once.
    private func alike(_ words: [String], in text: String) async -> [String: [String]] {
        Dictionary(uniqueKeysWithValues: await inPairs(words) { ($0, await self.alike($0, in: text)) })
    }
    /// What `one` gives for each of `things`, two at once: a local model answers those sooner than one after the other.
    private func inPairs<Thing: Sendable, Its: Sendable>(_ things: [Thing], _ one: @Sendable (Thing) async -> Its) async -> [Its] {
        var all: [Its] = []
        for at in stride(from: 0, to: things.count, by: 2) {
            async let first = one(things[at]), next = at + 1 < things.count ? one(things[at + 1]) : nil
            all += [await first] + [await next].compactMap(\.self)
        }
        return all
    }
    /// Those of `others` that the model takes for more of the kind `word` is.
    private func like(_ word: String, among others: [String], in text: String) async -> [String] {
        guard let picker, !others.isEmpty, let picks = try? await picker.picks(.isLike(word, in: text), from: others) else { return [] }
        return others.indices.filter(picks.contains).map { others[$0] }
    }
    func alike(_ word: String, in text: String) async -> [String] {
        guard let picker else { return [] }
        let near = Facts.near(word).filter { !text.has($0) }, like = await like(word, among: near, in: text)
        guard like.isEmpty, let kinds = try? await picker.picks(.isKind(of: word, in: text), from: Facts.ordinary.map(\.kind)) else { return like }
        // The last kind is of what somebody does, and "lunch" may be that too.
        return kinds.filter { kinds.count == 1 || $0 != Facts.ordinary.count - 1 }.sorted().flatMap { Facts.ordinary[$0].words }.filter { !text.has($0) && !near.prefix(3).contains($0) }
    }

    /// Which words of `text` are facts about somebody's life, and what each is exchanged with.
    private func learnFacts(in text: String, notes: [String], guards: [String]) async throws {
        await learnPeoples(in: text)
        guard let facts = try await privateWords(in: text, guards: guards) else {
            // Every one of them may be private, and is covered.
            return state.withLock { state in Facts.words(in: text) { state.table.pair(real: $0) != nil }.forEach { state.hide($0) } }
        }
        if isLabelling {
            // "Blood thinners" is one thing, and so is "blood pressure", where the other word would tell the one.
            let phrases = (Facts.phrases(of: facts, in: text) + Facts.terms(of: facts, in: notes)).map { $0.joined(separator: " ") }
            state.withLock { state in
                for phrase in phrases { state.addFact(phrase, others: []) }
                for word in facts { state.addFact(word, others: [], isPart: phrases.contains { $0.has(word) }) }
            }
            for page in pages.withLock({ $0 }) { await learnBeside(on: page) }
            return
        }
        // One the site itself offers, since Claude can work with that; else one of its kind. "None of these" is offered beside it and
        // is no other of its kind: whoever chose it would be told to have what they haven't.
        let beside = facts.map { word in (word, Facts.offered(for: word, in: pages.withLock { $0 }).filter { !text.has($0) }) }
        let offered = Dictionary(uniqueKeysWithValues: await inPairs(beside.filter { !$0.1.isEmpty }) { ($0.0, await self.like($0.0, among: $0.1, in: text)) }).filter { !$0.value.isEmpty }
        let others = offered.merging(await alike(facts.filter { offered[$0] == nil }, in: text)) { its, _ in its }
        // "Blood thinners" is one thing, unless each of its words has another of its kind: then they'd tell apart. In an ask the
        // word after it may be what's to be got: "a hearing test".
        let runs = Facts.phrases(of: Array(others.keys), in: text).filter { $0.contains { others[$0]!.isEmpty } }
        let phrases = runs + Facts.terms(of: facts.filter { others[$0]!.isEmpty }, in: notes).filter { term in !runs.contains { $0.map(\.folded) == term.map(\.folded) } }
        // A word of one that stands somewhere by itself too, "my knee", has another of its own there.
        let parts = Set(phrases.joined().filter { part in text.words.count { $0.folded == part.folded } == phrases.count { $0.contains(part) } })
        let whole = phrases.map { $0.joined(separator: " ") }.reduce(into: [String]()) { all, phrase in if !all.contains(where: { $0.folded == phrase.folded }) { all.append(phrase) } }, like = await alike(whole, in: text)
        state.withLock { [others, offered] state in
            for phrase in whole { state.addFact(phrase, others: like[phrase]!) }
            for word in facts { state.addFact(word, others: parts.contains(word) ? [] : others[word]!, isOffered: offered[word] != nil, isPart: parts.contains(word)) }
        }
    }

    /// What `page` offers beside something private, "shoulder" and "hip" where the knee is: with labels for those too, the one that has one
    /// doesn't stand out. "None of these" says nothing, and stays.
    private func learnBeside(on page: Page) async {
        // A list of all countries stands as it is.
        let page = Page(title: page.title, lines: state.withLock { state in page.lines.filter { !state.isListed($0) } })
        for word in state.withLock({ $0.besides }) where page.texts.contains(where: { $0.has(word) }) {
            let others = state.withLock { state in Facts.offered(for: word, in: [page]).filter(state.isOpen) }
            guard !others.isEmpty else { continue }
            let picks = try? await picker?.picks(.isBeside(word), from: others)
            state.withLock { state in for index in others.indices { state.settle(others[index], beside: word, isAlike: picks?.contains(index) ?? true) } }
        }
    }

    /// Who somebody is to somebody on `page`, "Kasia (my flatmate)". Where nobody can say, it's private.
    private func learnRelations(on page: Page) async {
        let open = state.withLock { $0.relations(in: page.texts) }
        guard let picker, !open.isEmpty else { return }
        let picks = try? await picker.picks(.isRelation, from: open.map { "\"\($0.word)\" in the line: \($0.line)" })
        // Where nobody can say, each may be one, and none can stand for another.
        state.withLock { state in for (index, one) in open.enumerated() { if let picks { if picks.contains(index) { state.addRelation(one.word) } } else { state.hide(one.word) } } }
    }

    /// Where somebody is from, "I have a Polish passport", but not "a Danish pastry". Where nobody can say, it's private.
    private func learnPeoples(in text: String) async {
        let words = state.withLock { state in text.words.filter { Regions.mayBePeople($0) && state.table.pair(real: [$0.folded]) == nil }.map(\.text) }.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        guard let picker, !words.isEmpty else { return }
        let picks = (try? await picker.picks(.isOrigin(in: text), from: words)) ?? Set(words.indices)
        state.withLock { state in picks.sorted().forEach { state.addPeople(words[$0]) } }
    }

    /// What Claude knows already: which site it is, and the person's words as it was told them.
    private var known: String { state.withLock { state in ([errand.site, errand.purpose].map { state.shown($0) } + state.said).joined(separator: " ") } }

    /// `page` without what gives a fact away by what it means: "for runners", where a knee was.
    /// `whole`: the places of answers that were exchanged whole, whose words are the site's own beside each other.
    private func withoutTelling(_ facts: [(real: String, made: String)], on page: Page, but whole: Set<Int>) async -> Page {
        let known = known
        guard careful != nil, !facts.isEmpty else { return page }
        let pieces = Page(title: page.title, lines: page.lines.filter { !whole.contains($0.place) }).texts.flatMap { $0.split(separator: "\n").map(String.init) }
        // A line that says nothing Claude doesn't know can't tell it anything.
        func says(_ piece: String) -> [String] { Facts.words(in: isLabelling ? Labels.without(piece) : piece) { word in ([known] + facts.map(\.made)).contains { $0.has(Facts.singular(word[0])) } } }
        let question = Question.givesAway(facts, on: errand.site + ": " + errand.purpose), label = "\(covered) (to do with \(facts.map(\.made).joined(separator: " or ")))"
        func hidden(_ text: String) -> String? { isLabelling ? state.withLock { $0.labelled($0.real(text, for: nil)) } : nil }
        let new = Set(pieces).sorted().filter { piece in state.withLock { $0.telling[piece] == nil } && !says(piece).isEmpty }
        let picks = new.isEmpty ? [] : (try? await judged(question, from: new)) ?? Set(new.indices)
        for (index, piece) in new.enumerated() {
            var shown = piece
            // The line with the made-up word is the one Claude looks for, so there only the words that tell are covered.
            if picks.contains(index), facts.contains(where: { isLabelling ? piece.contains($0.made) : piece.has($0.made) }) {
                let words = says(piece), tell = (try? await judged(question, from: words)) ?? Set(words.indices), labels = isLabelling ? Labels.found(in: piece) : []
                shown = piece.words.filter { word in !labels.contains { $0.overlaps(word.range) } }.reversed().reduce(into: piece) { shown, word in if tell.contains(where: { words[$0] == word.text }) { shown.replaceSubrange(word.range, with: hidden(word.text) ?? covered) } }
            } else if picks.contains(index) { shown = hidden(piece) ?? label }
            state.withLock { [shown] in $0.telling[piece] = shown }
        }
        let telling = state.withLock { $0.telling }
        func read(_ text: String) -> String { text.split(separator: "\n", omittingEmptySubsequences: false).map { telling[String($0)] ?? String($0) }.joined(separator: "\n") }
        var page = page
        page.title = read(page.title)
        for index in page.lines.indices where !whole.contains(page.lines[index].place) {
            page.lines[index].words = read(page.lines[index].words)
            page.lines[index].question = page.lines[index].question.map(read)
            page.lines[index].holds = page.lines[index].holds.map(read)
        }
        return page
    }

    /// What's on offer on `page`, since only that can harm, and a day can't. What the person asked for by its name, one or
    /// several, they know of.
    private func offers(on page: Page) -> [Line] {
        let known = errand.site + " " + errand.purpose, asked = Set(errand.ask.words.flatMap { [$0.folded, Facts.plural($0.folded)] })
        return page.lines.filter { line in
            !line.words.split(separator: "\n").prefix(1).joined().words.allSatisfy { asked.contains($0.folded) } && ([.link, .choice, .tick].contains(line.kind) || line.kind == .text && line.words.contains(/[$£€]\s?\d/)) && !Facts.words(in: line.words) { known.has($0[0]) }.isEmpty
        }
    }
    private static func read(_ line: Line) -> String { line.words.replacing("\n", with: ", ") }

    /// Which of them would harm somebody a note is about. Claude knows another allergy than the real one, so what a page
    /// only implies has to be judged here, by the real page and the real note.
    private func learnDangers(of page: Page) async {
        let lines = Set(offers(on: page).map(Self.read)).sorted()
        guard careful != nil, !lines.isEmpty, case let guards = await unread(), !guards.isEmpty else { return }
        for note in guards {
            let new = state.withLock { state in lines.filter { state.dangers[note]?[$0] == nil } }
            guard !new.isEmpty else { continue }
            // Where nobody can say, the page is as it is: home looks at the real one before anything goes.
            // The careful one runs out of room now and then: then only what the quick one is sure of stands, since it suspects a lot.
            var its = try? await judged(.harms(note), from: new, elseSuspects: false)
            if its == nil { its = try? await picker?.picks(.harms(note), from: new) }
            guard let picks = its else { continue }
            state.withLock { state in for index in new.indices { state.dangers[note, default: [:]][new[index]] = picks.contains(index) } }
        }
    }

    /// `shown` with each such thing marked. What it is stays covered, unless the made-up one is in it: "baklava, not with
    /// apricots" would tell.
    private func withDangers(_ shown: Page, of page: Page) -> Page {
        let offers = offers(on: page)
        return state.withLock { state in
            var marked = shown
            for index in marked.lines.indices {
                guard let was = offers.first(where: { $0.place == marked.lines[index].place }) else { continue }
                let against = state.guards.filter { state.dangers[$0]?[Self.read(was)] == true }, words = marked.lines[index].words
                guard !against.isEmpty else { continue }
                let made = state.facts.filter { fact in against.contains { $0.has(fact.real) } }.map(\.made)
                if !made.isEmpty, !made.contains(where: words.has) {
                    marked.lines[index].words = words.split(separator: "\n").map { $0.contains(where: \.isLetter) ? covered : String($0) }.joined(separator: "\n")
                }
                // A link without a price chooses nothing yet, and what it leads to is asked about there.
                let leadsOn = was.kind == .link && !was.words.contains(/[$£€]\s?\d/)
                marked.lines[index].words += " (\(leadsOn ? "may lead to something " : "")not with \(made.isEmpty ? "what's noted" : made.joined(separator: " and ")))"
            }
            return marked
        }
    }

    // MARK: - Towards the site

    public func real(_ words: String, for line: Line?) async throws -> String {
        guard !words.contains(covered.first!) else { throw Refusal.holdsCover }
        // What home has no detail for is no name of one, and mustn't go as it is.
        let named = state.withLock { $0.names(in: words).map(\.range) }
        guard words.matches(of: /\[\p{L}[^\[\]\n]{1,59}\]/).allSatisfy({ one in named.contains(one.range) || errand.ask.contains(one.0) || errand.notes.contains { $0.contains(one.0) } || pages.withLock { $0.contains { $0.texts.contains { $0.contains(one.0) } } } }) else { throw Refusal.hasNoSuch }
        let real = state.withLock { $0.real(words, for: line) }
        guard madeUp(in: real).isEmpty else { throw Refusal.holdsHalf }
        return real
    }

    /// Every made-up detail so far, for the record's own check of what went to the site.
    public var everyMadeUp: [String] { state.withLock { $0.labels?.names.map { "[\($0)]" } ?? $0.marks.anywhere + $0.marks.words } }

    public func madeUp(in sent: String) -> [String] {
        let (marks, names) = state.withLock { state in (state.marks, state.labels?.names ?? (state.kept + state.parts).map(\.name)) }, its = Sent(sent)
        return its.holds(marks.anywhere) + its.says(marks.words) + names.filter { its.holds(name: $0) }.map { "[\($0)]" }
    }
}

extension Key: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public var description: String { "a key of \(state.withLock { $0.table.pairs.count }) entries" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: [:]) }
}

extension Page {
    var texts: [String] { [title] + lines.flatMap { [$0.words, $0.question, $0.holds].compactMap(\.self) } }
}

struct Draw: RandomNumberGenerator, Sendable {
    var source: any RandomNumberGenerator & Sendable
    mutating func next() -> UInt64 { source.next() }
}
