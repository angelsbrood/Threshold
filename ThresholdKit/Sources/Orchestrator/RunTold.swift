import Facts
import Foundation
import Local
import Outlined
import Providers

/// What the provider is told of an ask under the sieve, line by line (milestone 9; the planner, 2026-12-26): a first line,
/// the site, details the ask itself gives, and Threshold's fixed words. Nothing of it is from home, nor does anything at home
/// change it: it's made from a brief that was given none (`RunBrief.ofTheAsk`). The first line and the details stand apart, so a pass can count
/// the line without them.
public struct Told: Sendable, Equatable, Codable {
    /// Whose words the first line is.
    public enum First: String, Sendable, Codable {
        /// The person's own, the ask word for word or with words left out (`OwnWords`).
        case whole, cut
        /// The writer's, written from the ask alone.
        case line
        /// Threshold's: the site alone.
        case site
    }

    /// One detail the ask gives that the agent needs in a line of its own, and whether the line goes.
    public struct Detail: Sendable, Equatable, Codable {
        /// Which of that brief's decided facts it is.
        public var place: Int
        public var label: String
        public var line: String
        /// How sure the judge is that it says nothing of anyone; nil when no answer came.
        public var goes: Double?
        public var went = false
    }

    public var first = First.site
    /// The first line, as the provider reads it.
    public var line: String
    /// The writer's line where the person's own words don't go, and how sure the judge is of it.
    public var wrote: String?
    public var wroteGoes: Double?
    public var details: [Detail] = []
    /// The facts of that brief the person answered otherwise before the start, by place: it no longer says them, and a line in such a place
    /// says their answer (`RunBrief.heed`); nil with none.
    public var answered: Set<Int>?
    /// How likely it is that what to do hangs on something open, as the ask alone says (`no-early-stop`), whatever settles it at home;
    /// nil without that switch, or when no answer came.
    public var depends: Double?
    /// The site's line.
    public var site: String?
    /// The brief's last line, which page to stop at.
    public var closing: String
    /// Whether an answer didn't come: what it was asked of stays at home.
    public var failed = false
    /// The requests it took, an unanswered one too: section 6's row 14 counts them.
    public var requests = 0

    public init(line: String, site: String?, closing: String) { (self.line, self.site, self.closing) = (line, site, closing) }

    /// The brief: its lines in order. `first` stands in for its first line, none for "", and without `details` the line goes alone.
    /// `hangs`: with the sentence that says so, where there is one.
    public func text(first: String? = nil, details: Bool = true, hangs: Bool = true) -> String {
        var lines = lines(first ?? line, details: details)
        if hangs, saysItHangs { lines.insert(FactBrief.hangs.line, at: (first ?? line).isEmpty ? 0 : 1) }
        return (lines + [FactBrief.askWhich.line, closing]).joined(separator: "\n")
    }

    /// Whether what to do hangs on something, by the ask alone: a detail written of it may be of a way the writer picked unseen, so none goes.
    var hangs: Bool { (depends ?? 0) > DependsSpec.line }
    /// Whether it says so: beside the person's own words alone, which say what on.
    var saysItHangs: Bool { hangs && (first == .whole || first == .cut) }

    /// What it says of the task: all but Threshold's sentences on what to do.
    func lines(_ first: String, details: Bool = true) -> [String] {
        ([first, site ?? ""] + (details ? went.map(\.line) : [])).filter { !$0.isEmpty }
    }

    /// What it says of the task as the sieve's judge read it, line by line: nothing where that's the site alone.
    var ofTheTask: [String] {
        let first = self.first == .site ? nil : line.wholeMatch(of: /Task: (.*)/).map { String($0.1) } ?? line
        return [first].compactMap(\.self) + went.map(\.line)
    }

    public var went: [Detail] { details.filter(\.went) }
    /// Those of the ask's own, without the person's answers.
    var asksWent: [Detail] { went.filter { answered?.contains($0.place) != true } }
    /// Whether it names the site and nothing more.
    public var isSiteAlone: Bool { first == .site && went.isEmpty }

    /// Whether it says `fact`, the one at `place` of the brief it's made from, if it's there: in a line of its own, or in the first line, when the ask gives it. The
    /// routed place is said by the site's line, or it isn't. The act is no detail (`RunBrief.act`).
    func says(_ fact: DecidedFact, at place: Int?) -> Bool {
        if let place, answered?.contains(place) == true { return went.contains { $0.place == place } }
        func isIn(_ line: String?) -> Bool { line != nil && fact.values.contains { $0.words != nil } && !FactBrief.unsaid(fact, in: line) }
        return switch fact.source {
        case .ask: went.contains { $0.place == place } || first == .whole || isIn(first == .site ? nil : line)
        case .routed: isIn(site)
        case .entry, .granted, .person, .act: false
        }
    }
}

extension RunBrief {
    /// What the provider is told, once it's settled whether the person's `own` words may go. Where they don't, the writer's
    /// line for a task does, if the sieve's judge lets it; else, and for any question, the site alone. The details are the ask's by their recorded source, never a yes or a no,
    /// and each goes by the same judge. Whatever gets no answer stays at home.
    func told(_ own: OwnWords, _ made: Decided, by facts: FactsLayer) async throws -> Told {
        let alone = FactBrief.siteAlone(commits: register.commits)
        var told = Told(line: alone.line, site: siteLine.map { FactBrief.siteLine($0).line }, closing: register.checks.closing.trimmingCharacters(in: .whitespaces))
        func answered<Answer>(_ asked: () async throws -> Answer?) async throws -> Answer? {
            do { return try await asked() } catch {
                if error is CancellationError || Task.isCancelled { throw error }
                told.failed = true
                return nil
            }
        }
        func goes(_ line: String) async throws -> Double? {
            told.requests += 1
            return try await answered { try await facts.needs.ownWords(line, site: siteLine) }
        }
        // Read from the ask alone, so that nobody is told whether something at home settles it.
        if checks.contains(.noEarlyStop) {
            told.requests += 1
            told.depends = try await answered { try await facts.asks.depends(task, notes: []) }
        }
        if let line = own.line {
            (told.first, told.line) = (own.went == .whole ? .whole : .cut, firstLine(line))
        } else {
            // A held question isn't said in the writer's words either: they may be anything of the ask the answer turns on, a person too,
            // where a task's are a few with nobody in them (the planner, 2026-12-26).
            if register.commits, let line = made.wrote.flatMap(Self.asALine).map(firstLine) {
                told.wrote = line
                told.wroteGoes = try await goes(line)
                if let goes = told.wroteGoes, goes > OwnWords.sure, leftOut(beside: line) != nil { (told.first, told.line) = (.line, line) }
            }
        }
        // Where what to do hangs on something, no detail goes: it may be of the other way.
        for (place, (fact, need)) in zip(decided, needs).enumerated() where !told.hangs && fact.source == .ask && need.answer == .line && !FactLines.isAYesOrANo(fact) {
            let named = FactBrief.named(fact, need), line = FactLines.line(named)
            var detail = Told.Detail(place: place, label: named.label, line: line)
            detail.goes = try await goes(line)
            if let goes = detail.goes, goes > OwnWords.sure, check(Brief(text: line, kept: [], dropped: brief.dropped)) == nil { detail.went = true }
            told.details.append(detail)
        }
        return told
    }

    /// What the person answered before the start goes before anything a model wrote (the planner, 2026-12-27, after lindenvale-translations-a3,
    /// whose agent was told "Certified", which nobody had said, while the person had answered otherwise). Of what an agent outside is told, a
    /// detail that says anything else of a question they answered is taken out, and so is a first line in the writer's words that says another
    /// answer. The person's own words stay as they wrote them. Their answer goes in such a detail's place where the sieve lets it, as any
    /// detail does, and no note had a say in it; else nothing stands there, and it's home's to enter (`RunHold.Home.given`).
    mutating func heed(by facts: FactsLayer) async throws {
        guard var its = outside, var told = its.told, let made, !made.answered.isEmpty else { return }
        let home = self, noted = noted(made)
        var gone: Set<Int> = []
        for place in its.decided.indices {
            guard let mine = made.answered.first(where: { $0.isOtherwise(its.decided[place], among: made.choices) }) else { continue }
            gone.insert(place)
            guard let index = told.details.firstIndex(where: { $0.place == place && $0.went }) else { continue }
            told.details[index].went = false
            let fact = DecidedFact(mine.choice.label, .equal, [mine.choice.values[mine.option]], source: .person), line = FactLines.line(fact)
            guard !noted.contains(mine.choice.label), !told.went.contains(where: { $0.line == line }), !FactLines.isAYesOrANo(fact),
                  [home, its].allSatisfy({ $0.check(Brief(text: line, kept: [], dropped: $0.brief.dropped)) == nil }) else { continue }
            told.requests += 1
            do {
                let goes = try await facts.needs.ownWords(line, site: its.siteLine)
                its.decided[place] = fact
                (told.details[index].label, told.details[index].line, told.details[index].goes, told.details[index].went) = (fact.label, line, goes, goes > OwnWords.sure)
            } catch {
                if error is CancellationError || Task.isCancelled { throw error }
                told.failed = true
            }
        }
        if !gone.isEmpty { told.answered = gone }
        if told.first == .line, made.answered.contains(where: { $0.isOtherwise(in: told.line) }) {
            (told.first, told.line) = (.site, FactBrief.siteAlone(commits: register.commits).line)
            its.ownDropped = its.brief.dropped
        }
        its.told = told
        (self.told, ownDropped, outside) = (told, its.ownDropped, its)
    }

    /// The details told in a line whose words the ask doesn't say: a model picked or wrote them. A form's reader isn't handed them as what the
    /// person asked for (the planner, 2026-12-27).
    var toldUnsaid: [Told.Detail] {
        guard let told, let its = outside?.decided else { return [] }
        return told.asksWent.filter { detail in its[detail.place].values.compactMap(\.words).contains { !BoxPicks.stands($0, in: task) } }
    }

    /// Words on one line, without their closing mark; nil for none.
    private static func asALine(_ words: String) -> String? {
        let line = words.split(whereSeparator: \.isWhitespace).joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: " ?.!"))
        return line.isEmpty ? nil : line
    }

    /// `line` as the brief's first, with its label and a closing mark.
    func firstLine(_ line: String) -> String {
        (register.commits ? "Task: " : "What to find out: ") + line + (".?!".contains(line.last ?? " ") ? "" : ".")
    }

    /// The decided facts the provider is told, and those it isn't, by place, never the act; nil without the sieve. At home a fact is told
    /// where the very same one of the brief outside is, or the only one of the ask's that says the same under another name: each draft names
    /// for itself. One that brief hasn't is told by the first line, or it isn't; an option of the site's it didn't pick itself never is.
    var toldPlaces: Set<Int>? {
        guard let told else { return nil }
        guard let its = outside?.decided else { return Set(decided.indices.filter { told.says(decided[$0], at: $0) }) }
        return Set(decided.indices.filter { place in
            let fact = decided[place], same = its.indices.filter { its[$0] == fact }
            if !same.isEmpty { return same.contains { told.says(its[$0], at: $0) } }
            if made?.picks.facts.contains(fact) == true { return false }
            let renamed = fact.source != .ask ? [] : its.indices.filter { its[$0].source == .ask && its[$0].relation == fact.relation && its[$0].values == fact.values && !decided.contains(its[$0]) }
            return renamed.count == 1 ? told.says(its[renamed[0]], at: renamed[0]) : told.says(fact, at: nil)
        })
    }
    var untold: Set<Int>? {
        toldPlaces.map { told in Set(decided.indices.filter { decided[$0].source != .act && !told.contains($0) }) }
    }

    /// What a page's options and boxes are read with for the provider, whatever picks one of them out: the ask; under the sieve what the
    /// provider was told of the task, never the ask, and nil where that's the site alone, when nothing is picked out. `atHome`: whether
    /// nobody outside sees what's picked, as where a run is finished at home (`Finisher`): the ask, whatever anybody was told.
    func forPicks(atHome: Bool = false) -> String? {
        guard !atHome, let told else { return task }
        return told.isSiteAlone ? nil : told.lines(told.line).joined(separator: "\n")
    }

    /// Threshold's own lines set aside by the check and the screens: the site book's, those the person dictated, and under the sieve its
    /// sentences. Of the dictated ones only what the provider is told, as it's told.
    var asideLines: [BookLine] {
        guard let told else { return bookLines + dictated.lines + (checks.contains(.askAlone) ? [] : [notSettledLine].compactMap(\.self)) }
        if let outside { return bookLines + outside.asideLines.filter { !bookLines.contains($0) } }
        return bookLines + told.went.filter { dictated.facts.contains($0.place) }.map { BookLine(label: "\($0.label):", text: FactLines.said(decided[$0.place])) } + fixedLines
    }

    /// The labels of what the provider is told in lines of their own: what a sentence to it may name.
    var toldLabels: [String] { told?.went.map(\.label) ?? brief.kept }

    /// Threshold's own lines in what it's told.
    var fixedLines: [BookLine] {
        guard let told else { return [] }
        return [FactBrief.askWhich] + (told.first == .site ? [FactBrief.siteAlone(commits: register.commits)] : []) + (told.saysItHangs ? [FactBrief.hangs] : [])
    }

    /// What the report says of it: whose the first line is and how sure the judge was, never a word of it; the
    /// details by their labels.
    var ownSaid: String? {
        guard let own, let told else { return nil }
        func number(_ score: Double?) -> String { score.map { String(format: "%.2f", $0) } ?? "no answer" }
        let first = switch told.first {
        case .whole: "its first line is the ask, word for word: nothing in it says anything about anyone, as the judge read it"
        case .cut: "its first line is the ask with words left out, each word of it the ask's and in its order: what's left says nothing about anyone, as the judge read it"
        case .line: "its first line is the writer's, from the ask alone, and says nothing about anyone, as the judge read it (\(number(told.wroteGoes)))"
        case .site: "it names the site and nothing of the task: no line of it may go" + (told.wrote == nil ? "" : " (the writer's, from the ask alone, \(number(told.wroteGoes)))")
        }
        let held = told.details.filter { !$0.went && told.answered?.contains($0.place) != true }, home = decided.count { fact in switch fact.source { case .entry, .granted, .person: true; case .ask, .routed, .act: false } }
        func labels(_ details: [Told.Detail]) -> String { details.isEmpty ? "" : " (" + details.map { "\($0.label) \(number($0.goes))" }.joined(separator: ", ") + ")" }
        let cut = own.cut.map { _ in ", with words left out " + number(own.cutGoes) + (own.same.map { ", the same thing " + number($0) } ?? "") } ?? ""
        let theirs = told.went.filter { told.answered?.contains($0.place) == true }, unsaid = toldUnsaid
        return "what the provider is told: \(first); \(told.asksWent.count) of the ask's own details in a line\(labels(told.asksWent)), \(held.count) held\(labels(held)); "
            + "\(home) from home, \(theirs.isEmpty ? "none" : "\(theirs.count)") of them told"
            + (unsaid.isEmpty ? "" : "; told and not in the ask's words: \(unsaid.count) (\(unsaid.map(\.label).joined(separator: ", ")))")
            + (told.answered.map { places in "; no longer told, as the person answered otherwise: \(places.count) (\((outside ?? self).decided.indices.filter(places.contains).map { (outside ?? self).decided[$0].label }.joined(separator: ", ")))" } ?? "")
            + (theirs.isEmpty ? "" : "; their answer told in its place: \(theirs.count)\(labels(theirs))")
            + (told.hangs ? "; by the ask alone what to do hangs on something (\(number(told.depends)))" + ", so no detail of the ask's goes in a line" + (told.saysItHangs ? ", and one fixed sentence says that it does" : "") : "")
            + (own.failed || told.failed ? "; an answer didn't come, so what it was asked of stays" : "")
            + (own.heldByCode ? "; code held back words of the person's own that the judge let go" : "")
            + " (the ask whole \(number(own.goes))\(cut)\(own.hangsOnThem.map { ", hangs on the person's own life " + number($0) } ?? ""); it takes \(OwnWords.sure))"
    }
}

extension RunChooser {
    /// The local layer's picks on a model's run (C3): the sourced one reads what's `forPicks` with the facts the brief decided, less what no
    /// mark may tell, and never the act; with nothing to read there's none, and the person is asked.
    func picks(for brief: RunBrief?, task: String, fixes: LocalFixes?, check: OfferedCheck?, atHome: Bool = false) -> @MainActor (OutlineHandlers.Choice) async throws -> OutlineHandlers.Pick? {
        let ask = brief.map { $0.forPicks(atHome: atHome) } ?? task, quiet = brief?.quiet(under: fixes, atHome: atHome) ?? []
        let decided = brief?.factsDecided == true ? (brief?.decidedForPages ?? []).enumerated().filter { !quiet.contains($0.offset) }.map(\.element) : []
        return { choice in
            guard let ask, let pick = try await self.pick(ask: ask, decided: decided, choice), try await check?.stands(pick, of: choice) != false else { return nil }
            return pick
        }
    }
}
