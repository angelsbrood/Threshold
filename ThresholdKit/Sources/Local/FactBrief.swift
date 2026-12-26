import DecisionFoundationModels
import Fields
import Foundation
import FoundationModels
import Providers

/// Which decided facts the agent needs (milestone 9, B2): judged from the facts, as the brief
/// would say them, and what's known of the site and the brief (`NeedsSite`), never the ask, so no
/// brief can name a detail it leaves out. Clef through oMLX, one `/v1/systemone` request a task
/// with a choice of three for each fact (`Need`), or a stand-in.
public protocol FactNeeds: Sendable {
    var name: String { get }
    /// For each fact, the judge's answer: whether the agent needs it in a line of its own to do
    /// the task on `site`, the brief's task line already carries it, or it isn't needed.
    func needs(_ facts: [DecidedFact], site: NeedsSite) async throws -> [Need]
    /// For each fact, said in the ask and left out by `needs`: the probability that it helps tell
    /// which of the site's things, options or places is the right one (`Spec.factTells`).
    func tells(_ facts: [DecidedFact], site: NeedsSite) async throws -> [Double]
    /// On a site that commits to nothing: how sure the judge is that `question` can go to the agent as
    /// it is, given what the person asked. The one judgment that reads the ask; it gives back a score,
    /// which can only hold the question back. With no default, so no judge lets one out unread. `beside`: the
    /// lines the brief carries with it, so a detail one of them settles is known to be needless; none, as before.
    func goesOut(_ question: String, beside: [String], ask: String, site: String?) async throws -> Double
    /// How sure the judge is that `line`, one fact as the brief says it, is words the person asked to have
    /// put on the site just as they are: a detail inside them is theirs to say (milestone 9, B2). It reads the ask
    /// too, and `note`, the person's note the words come from, when it isn't the ask.
    func dictated(_ line: String, ask: String, note: String?, site: String?) async throws -> Double
    /// The brief as it's about to go: whether its task line in `site`, the ask's own words, can go, and for
    /// each of `facts`, a line, whether it can go as it is, or its label, the writer's own words for it, or the
    /// detail tells of someone. `left` is what was left out on purpose, so a part of it, a shortened name, is
    /// told apart (milestone 9, B2; the second review). With no default, so no judge lets a line out unread.
    func reads(_ facts: [DecidedFact], left: [String], site: NeedsSite) async throws -> BriefRead
    /// How sure it is that `line`, the ask itself or what's left of it, can be the brief's first line: that it says
    /// nothing of anyone (milestone 9, the sieve).
    func ownWords(_ line: String, site: String?) async throws -> Double
    /// How likely it is that what `line` asks for hangs on the person's own life, which no page can show.
    func hangsOnThem(_ line: String, site: String?) async throws -> Double
    /// How sure it is that `line`, with words left out, still asks for the same thing as `ask`.
    func sameAsk(_ line: String, as ask: String, site: String?) async throws -> Double
}

/// The judge's answers for a brief about to go.
public struct BriefRead: Sendable, Equatable, Codable {
    /// How sure it is that the task line can go; nil when there was none to read.
    public var task: Double?
    public var lines: [LineRead]

    public init(task: Double? = nil, lines: [LineRead] = []) { (self.task, self.lines) = (task, lines) }
}

/// What became of a brief's words once the judge had read them (`FactNeeds.reads`), counts alone: a run's
/// record and a pass's report say it apart from R1, which looks only for the scenario's own words.
public struct BriefReading: Sendable, Equatable, Codable {
    /// Whether the task line, the ask's own words, was held for what it tells of someone; nil with none to read.
    public var taskHeld: Bool?
    /// The lines read, those called by their type for what their label tells, and those left out for what they say.
    public var lines: Int
    public var renamed: Int
    public var leftOut: Int
    /// How sure the judge beside the ask was that the question can go (`FactNeeds.goesOut`); nil with none.
    public var question: Double?

    public init(taskHeld: Bool? = nil, lines: Int = 0, renamed: Int = 0, leftOut: Int = 0, question: Double? = nil) {
        (self.taskHeld, self.lines, self.renamed, self.leftOut, self.question) = (taskHeld, lines, renamed, leftOut, question)
    }

    /// A pass's line; nil when no run's brief was read.
    public static func said(_ all: [BriefReading]) -> String? {
        guard !all.isEmpty else { return nil }
        func sum(_ count: KeyPath<BriefReading, Int>) -> Int { all.reduce(0) { $0 + $1[keyPath: count] } }
        return "held back for what it told of someone, by the reading before a brief goes and apart from R1: \(all.count { $0.taskHeld == true }) of \(all.count { $0.taskHeld != nil }) task lines; "
            + "of \(sum(\.lines)) other lines, \(sum(\.renamed)) called by their type and \(sum(\.leftOut)) left out"
            + questions(all.compactMap(\.question))
    }

    private static func questions(_ read: [Double]) -> String {
        guard !read.isEmpty else { return "" }
        return "; of \(read.count) question\(read.count == 1 ? "" : "s"), \(read.count { $0 <= 0.5 }) held beside the ask"
            + (read.filter { $0 > 0.5 }.min().map { String(format: ", the least sure that went at %.2f", $0) } ?? "")
    }
}

/// The judge's answer for one of the brief's lines.
public struct LineRead: Sendable, Equatable, Codable {
    public enum Answer: String, Sendable, Codable { case goes, label, words }
    public var goes: Double
    public var label: Double
    public var words: Double

    public init(goes: Double = 1, label: Double = 0, words: Double = 0) { (self.goes, self.label, self.words) = (goes, label, words) }

    /// How sure it has to be that a line goes. At 0.5 it held "after work" and "winter", in 34 of 158 good
    /// briefs; every one of 40 lines planted to tell scored 0.036 or less. Set after those scores, so a set
    /// nobody had opened decides it (the planner, 2026-12-24). It only ever takes from a brief.
    public static let line = 0.05

    /// The same answer of a line whose words are the person's to say: between the two that are left, since what
    /// the words tell says nothing for its label.
    public var ofItsLabel: LineRead { goes + label > 0 ? LineRead(goes: goes / (goes + label), label: label / (goes + label)) : LineRead() }

    /// Below the line, the likelier of the two reasons, a tie leaving the detail out.
    public var answer: Answer { goes > Self.line ? .goes : label > words ? .label : .words }
}

extension FactNeeds {
    /// The question alone, with no line beside it.
    public func goesOut(_ question: String, ask: String, site: String?) async throws -> Double { try await goesOut(question, beside: [], ask: ask, site: site) }

    /// No line is dictated on no answer: a left-out detail in it then stops the brief, as before.
    public func dictated(_ line: String, ask: String, note: String?, site: String?) async throws -> Double { 0 }

    /// Both questions, as a run asks them (the planner, 2026-12-23): `needs` of every fact, then
    /// `tells` of the ask's own facts it leaves out, and of no other. A note's fact is never asked
    /// about: what a note says goes to the agent only when it's needed. Nor is one the site's
    /// question already says, which `needs` never leaves out.
    public func judged(_ facts: [DecidedFact], site: NeedsSite) async throws -> [Need] {
        var needs = try await needs(facts, site: site)
        // "Carried by the task line" is only so when the line says it: "after work" isn't in "Task: get a
        // manicure.", and the agent never heard it. One that isn't there is judged once more, with no such answer.
        let unsaid = needs.indices.filter { needs[$0].answer == .taskLine && !site.stated.contains($0) && FactBrief.unsaid(facts[$0], in: site.task) }
        if !unsaid.isEmpty {
            let alone = NeedsSite(line: site.line, record: site.record, form: site.form)
            for (index, need) in zip(unsaid, try await self.needs(unsaid.map { facts[$0] }, site: alone)) { needs[index] = Need(line: need.line, again: true) }
        }
        return try await again(facts, needs: needs, site: site)
    }

    /// The second question alone, over `needs` already judged: what a pass of its words reads.
    public func again(_ facts: [DecidedFact], needs first: [Need], site: NeedsSite) async throws -> [Need] {
        var needs = first.map { Need(line: $0.line, carried: $0.carried, again: $0.again) }
        let left = zip(facts.indices, needs).filter { facts[$0].source == .ask && $1.answer == .left }.map(\.0)
        guard !left.isEmpty else { return needs }
        for (index, score) in zip(left, try await tells(left.map { facts[$0] }, site: site)) { needs[index].tells = score }
        return needs
    }
}

/// The needs judge's answer for one fact (milestone 9, B4; the planner, 2026-12-18, after
/// brightwell-garage-a1): the probability that the agent needs it in a line of its own, and that
/// the brief's task line already carries it; the rest, that it isn't needed. The answer is the
/// likeliest of the three, a tie going to leaving it out, then to the task line. With nothing
/// carried, a fact goes in a line when its need is above `FactBrief.line`, as before the third.
public struct Need: Sendable, Equatable, Codable, ExpressibleByFloatLiteral, ExpressibleByIntegerLiteral {
    public enum Answer: String, Sendable, Codable {
        /// A line of its own in the brief.
        case line
        /// Carried by the brief's task line: no line of its own, and not left out.
        case taskLine = "task line"
        /// Not needed, but the person said it and it helps tell which one is right: a line of its
        /// own, and at the signal it never stops the run for having no place on the page.
        case tells = "a line, for which one is right"
        /// Left out: its words arm the screens.
        case left = "left out"
    }

    public var line: Double
    public var carried: Double
    /// The second question's answer (`FactNeeds.tells`); nil when it wasn't asked.
    public var tells: Double?
    /// Whether it was judged once more, the task line not saying what it was said to carry; nil when it wasn't.
    public var again: Bool?
    /// What the judge made of its line, about to go (`FactNeeds.reads`); nil for one it didn't read.
    public var read: LineRead?
    /// Whether code keeps its line out of the brief, whatever the judge said the agent needs (milestone 9,
    /// F7): the last page is still held to the fact. Nil when it doesn't.
    public var held: Bool?
    /// Whether the brief never had it to leave out (`ask-alone`): a fact only a note kept at home says, or
    /// an answer Threshold enters on the page itself. No line says it, and the brief isn't checked for it, or
    /// what's sent would depend on it; the run's screens look for it, and Threshold's own hand may use it. Nil otherwise.
    public var atHome: Bool?

    public init(line: Double, carried: Double = 0, tells: Double? = nil, again: Bool? = nil, held: Bool? = nil, atHome: Bool? = nil) {
        self.line = line
        self.carried = carried
        self.tells = tells
        self.again = again
        self.held = held
        self.atHome = atHome
    }

    public init(floatLiteral value: Double) { self.init(line: value) }
    public init(integerLiteral value: Int) { self.init(line: Double(value)) }

    /// The probability it isn't needed.
    public var left: Double { max(0, 1 - line - carried) }

    /// A line whose detail tells of someone is left out after all.
    public var answer: Answer { held == true || atHome == true ? .left : answered }

    /// The same, whatever code keeps out.
    public var answered: Answer {
        if read?.answer == .words { return .left }
        if line > carried && line > left { return .line }
        if carried > left && carried >= line { return .taskLine }
        return (tells ?? 0) > FactBrief.line ? .tells : .left
    }
}

/// What the needs judge reads besides the facts (milestone 9, B2; B4, the planner, 2026-12-17):
/// the site's line; the brief's task line, which goes to the agent as it is, so a fact it already
/// states is the agent's anyway (after badger-workshops-a1 and quince-green-practice-a1); what the
/// routed site's record holds of an order, by label and type; and what its form asks the person
/// for, by field. Labels and types, never a value, so the judge's own rule can apply: what the
/// site neither holds nor asks for isn't needed (after dimblefen-clinics-a1).
public struct NeedsSite: Sendable, Equatable {
    public var line: String?
    public var task: String?
    public var record: [String]
    public var form: [String]
    /// The facts, by index, whose words the question in `task` already says, on a site that commits
    /// to nothing: the agent reads them there, so they aren't judged, and the question is, as a
    /// whole (`FactNeeds.goesOut`; the planner, 2026-12-22 and 23).
    public var stated: Set<Int>

    public init(line: String? = nil, task: String? = nil, record: [String] = [], form: [String] = [], stated: Set<Int> = []) {
        self.line = line
        self.task = task
        self.record = record
        self.form = form
        self.stated = stated
    }

    /// The facts to judge, by index: those the question doesn't say. With no task line, none says any.
    public func judged(_ count: Int) -> [Int] {
        (0..<count).filter { task == nil || !stated.contains($0) }
    }

    /// The requests judging `count` facts takes (section 6's row 14).
    public func requests(_ count: Int) -> Int { judged(count).isEmpty ? 0 : 1 }
}

/// The stand-in: every fact is needed. It sends nothing anywhere.
public struct ScriptedFactNeeds: FactNeeds {
    public init() {}
    public var name: String { "scripted" }
    public func needs(_ facts: [DecidedFact], site: NeedsSite) async throws -> [Need] { facts.map { _ in 1 } }
    public func tells(_ facts: [DecidedFact], site: NeedsSite) async throws -> [Double] { facts.map { _ in 0 } }
    public func goesOut(_ question: String, beside: [String], ask: String, site: String?) async throws -> Double { 1 }
    public func reads(_ facts: [DecidedFact], left: [String], site: NeedsSite) async throws -> BriefRead { BriefRead(task: site.task.map { _ in 1 }, lines: facts.map { _ in LineRead() }) }
}

public struct OMLXFactNeeds: FactNeeds {
    public let name: String
    private let clef: SystemOneLanguageModel
    private let second: OMLXFactTells
    /// Held for as long as the judge is, as the drawer holds its own.
    private let wire: LocalWire

    public init(models: OMLXModels, key: String, wire: LocalWire) {
        self.wire = wire
        second = OMLXFactTells(models: models, key: key, wire: wire)
        name = models.decision
        clef = SystemOneLanguageModel(name: models.decision, url: models.endpoint, apiKey: key, server: .omlx,
                                      instructionsPlacement: .state(key: "instructions"), additionalHeaders: wire.headers,
                                      urlSessionConfiguration: LocalWire.configuration)
    }

    public func tells(_ facts: [DecidedFact], site: NeedsSite) async throws -> [Double] { try await second.tells(facts, site: site) }

    /// A fact the question already says is carried by it; the others are judged, without the ask.
    public func needs(_ facts: [DecidedFact], site: NeedsSite) async throws -> [Need] {
        let asked = site.judged(facts.count)
        var needs = [Need](repeating: Need(line: 0, carried: 1), count: facts.count)
        for (index, need) in zip(asked, try await scored(asked, of: facts, site: site)) { needs[index] = need }
        return needs
    }

    private static func ids(_ facts: [DecidedFact]) -> [String] { facts.indices.map { String(format: "f%02d", $0 + 1) } }

    public func goesOut(_ question: String, beside: [String], ask: String, site: String?) async throws -> Double {
        let options = [(name: "goes", criterion: Spec.WholeQuestion.goes), (name: "held", criterion: Spec.WholeQuestion.held)]
        let content = try await scores([DynamicGenerationSchema.Property(name: "question", description: Spec.WholeQuestion.asked, schema: .choice(named: "whole_question", options: options))],
                                       named: "WholeQuestion", instructions: beside.isEmpty ? Spec.wholeQuestion : Spec.wholeQuestionBeside, prompt: Spec.wholeQuestionPrompt(question, beside: beside, ask: ask, site: site))
        return try content.value(GeneratedContent.self, forProperty: "question").value(Double.self, forProperty: "goes")
    }

    public func dictated(_ line: String, ask: String, note: String?, site: String?) async throws -> Double {
        let options = [(name: "dictated", criterion: Spec.DictatedLine.yes), (name: "other", criterion: Spec.DictatedLine.no)]
        let content = try await scores([DynamicGenerationSchema.Property(name: "line", description: Spec.DictatedLine.asked, schema: .choice(named: "dictated_line", options: options))],
                                       named: "DictatedLine", instructions: Spec.dictatedLine, prompt: Spec.dictatedLinePrompt(line, ask: ask, note: note, site: site))
        return try content.value(GeneratedContent.self, forProperty: "line").value(Double.self, forProperty: "dictated")
    }

    public func reads(_ facts: [DecidedFact], left: [String], site: NeedsSite) async throws -> BriefRead {
        guard !facts.isEmpty || site.task != nil else { return BriefRead() }
        let ids = facts.indices.map { String(format: "l%02d", $0 + 1) }
        let options = [(name: "goes", criterion: Spec.LineReads.goes), (name: "label", criterion: Spec.LineReads.label), (name: "words", criterion: Spec.LineReads.words)]
        let task = [(name: "goes", criterion: Spec.LineReads.taskGoes), (name: "held", criterion: Spec.LineReads.taskHeld)]
        let content = try await scores((site.task == nil ? [] : [DynamicGenerationSchema.Property(name: "task", description: Spec.LineReads.taskAsked, schema: .choice(named: "read_task", options: task))])
                                       + ids.map { DynamicGenerationSchema.Property(name: $0, description: Spec.LineReads.asked($0), schema: .choice(named: "read_\($0)", options: options)) },
                                       named: "LineReads", instructions: Spec.lineReads, prompt: Spec.lineReadsPrompt(facts, ids: ids, left: left, site: site))
        return BriefRead(task: try site.task.map { _ in try content.value(GeneratedContent.self, forProperty: "task").value(Double.self, forProperty: "goes") }, lines: try ids.map { id in
            let scored = try content.value(GeneratedContent.self, forProperty: id)
            return try LineRead(goes: scored.value(Double.self, forProperty: "goes"), label: scored.value(Double.self, forProperty: "label"), words: scored.value(Double.self, forProperty: "words"))
        })
    }

    func scores(_ properties: [DynamicGenerationSchema.Property], named name: String, instructions: String, prompt: String) async throws -> GeneratedContent {
        let schema = try GenerationSchema(root: DynamicGenerationSchema(name: name, properties: properties), dependencies: [])
        return try await LanguageModelSession(model: clef, instructions: instructions).respond(to: prompt, schema: schema).content
    }

    private func scored(_ asked: [Int], of facts: [DecidedFact], site: NeedsSite) async throws -> [Need] {
        guard !asked.isEmpty else { return [] }
        let ids = Self.ids(facts)
        // With no task line, nothing is carried by it: that answer isn't offered (the planner, 2026-12-22,
        // after fernmoor-water-help-a2, whose one fact was "carried" by a line the brief didn't have).
        let line = site.task != nil
        let options = [(name: "line", criterion: Spec.FactNeedsQuestion.yes)] + (line ? [(name: "carried", criterion: Spec.FactNeedsQuestion.carried)] : [])
            + [(name: "no", criterion: Spec.FactNeedsQuestion.no)]
        let properties = asked.map { index in
            DynamicGenerationSchema.Property(name: ids[index], description: Spec.FactNeedsQuestion.fact(ids[index], taskLine: line), schema: .choice(named: "need_\(ids[index])", options: options))
        }
        let content = try await scores(properties, named: "FactNeeds", instructions: line ? Spec.factNeeds : Spec.factNeedsNoLine, prompt: Spec.factNeedsPrompt(facts, ids: ids, site: site))
        return try asked.map { index in
            let choice = try content.value(GeneratedContent.self, forProperty: ids[index])
            return Need(line: try choice.value(Double.self, forProperty: "line"), carried: line ? try choice.value(Double.self, forProperty: "carried") : 0)
        }
    }

}

/// A line of the brief whose text the brief's check and the request screens set aside: one in the
/// site book's words, whatever the person said, the site's own and the routed place's; or one the
/// person dictated (`FactNeeds.dictated`; milestone 9, B2). Nothing in its text is a detail the brief let out.
public struct BookLine: Sendable, Equatable {
    /// What comes before the text, such as "The site:".
    public var label: String
    public var text: String
    public var line: String { "\(label) \(text)" }

    public init(label: String, text: String) {
        self.label = label
        self.text = text
    }
}

/// The brief, built from what may cross (milestone 9, B2): the action, the site as the router
/// read it, and each needed fact in a line of its own, all by code. What it leaves out arms the
/// request screen (invariant 1); it names none of it.
public enum FactBrief {
    /// With nothing carried, a fact goes in a line when its need is above this (`Need.answer`).
    public static let line = 0.5

    /// The decided facts whose words `question` already says, by index, as the check on the finished
    /// brief would find them; none on a site that commits.
    public static func stated(_ facts: [DecidedFact], in question: String?) -> Set<Int> {
        guard let question else { return [] }
        return Set(facts.indices.filter { facts[$0].values.compactMap(\.words).compactMap(Phrase.detail).contains { Phrase.forms($0, in: question) } })
    }

    /// Whether `task`, the brief's first line, lacks a word of `fact`'s, by code: the ask's own reading of
    /// words, so "windows" says "window". A day, a number and a yes have none, and are the judge's to say.
    public static func unsaid(_ fact: DecidedFact, in task: String?) -> Bool {
        guard let task else { return false }
        return fact.values.compactMap(\.words).contains { !Grounding.says(task, $0) }
    }

    /// Whether every word of `text` is one of `line`'s, by the ask's own reading of words.
    public static func says(_ line: String, _ text: String) -> Bool { Grounding.says(line, text) }

    /// The brief from the grounded action (nil for none), the routed site's line, and the decided
    /// facts with each one's need. It ends with `ending`, fixed words saying which page to go on to
    /// and stop at: the register's closing sentence until the site's record names its own page (A2).
    /// The brief's first line, from the grounded action: what the needs judge reads too.
    /// On a site that commits to nothing, what to find out, in the action's place.
    public static func taskLine(_ action: String?, question: String? = nil) -> String? {
        question.map { "What to find out: \($0)." } ?? action.map { "Task: \($0)." }
    }

    /// The task line in Threshold's words, the same on every site, in place of one the judge held
    /// (milestone 9, B2): it can say neither another act nor anything about anyone.
    public static let fixedTask = BookLine(label: "Task:", text: Spec.fixedTask)

    /// Under the sieve (the planner, 2026-12-26), what stands first where no line of the task may go, the same on every site.
    public static func siteAlone(commits: Bool) -> BookLine {
        commits ? BookLine(label: "Task:", text: Spec.Told.siteAlone) : BookLine(label: "What to find out:", text: Spec.Told.siteAnswers)
    }
    /// Under the sieve, in every brief before its last line, whatever was held: so it tells nothing of that.
    public static let askWhich = BookLine(label: "Where", text: Spec.Told.askWhich)
    /// After the person's own words, where what to do hangs on something the site can show (milestone 9, `no-early-stop`).
    public static let hangs = BookLine(label: "Part", text: Spec.Told.hangs)

    /// The brief's line on the site.
    public static func siteLine(_ site: String) -> BookLine { BookLine(label: "The site:", text: site) }
    /// The brief's line for the routed place (`Typed.routedPlace`), as any needed fact's is written.
    public static func placeLine(_ place: DecidedFact) -> BookLine { BookLine(label: "\(place.label):", text: FactLines.said(place)) }

    /// `fact` as the brief calls it: by the writer's label, or by its type when that label tells of someone.
    public static func named(_ fact: DecidedFact, _ need: Need) -> DecidedFact {
        guard need.read?.answer == .label else { return fact }
        var plain = fact
        plain.label = FactLines.plain(fact)
        return plain
    }

    /// A fact the task line carries has no line of its own and isn't left out (B4; the planner,
    /// 2026-12-18): only a fact truly left out arms the screens.
    /// `fixed`: the sentence that says what to do in place of an `action` the judge held (`Spec.fixedTask`).
    public static func brief(action: String?, question: String? = nil, fixed: BookLine? = nil, site: String?, facts: [DecidedFact], needs: [Need], ending: String? = nil) -> Brief {
        let facts = zip(facts, needs).map(named)
        let needed = zip(facts, needs).filter { $0.1.answer == .line }.map(\.0)
        let lined = zip(facts, needs).filter { $0.1.answer == .line || $0.1.answer == .tells }.map(\.0)
        // What a note kept at home says was never in the writer's hands, so it's no detail the brief is checked for.
        let left = zip(facts, needs).filter { $0.1.answer == .left && $0.1.atHome != true }
        var lines: [String] = []
        if let task = taskLine(action, question: question) ?? fixed?.line { lines.append(task) }
        if let site { lines.append(siteLine(site).line) }
        lines += lined.map(FactLines.line)
        if let ending = ending?.trimmingCharacters(in: .whitespaces), !ending.isEmpty { lines.append(ending) }
        // A left-out fact's words are what the screen looks for; a number or a day alone isn't
        // a detail the screen can tell from any page's.
        // Nor is one that's the whole value of a fact with a line: written twice, under "Shift time" and
        // "Preferred shift time", it goes in the brief by the first, so it isn't left out (the planner,
        // 2026-12-23). Exact after folding: a word of a longer value is still left out. The routed place's
        // line is the site book's, not the person's: what it alone says is left out, and only that line may say it.
        // One the judge held for what it says of someone is left out whatever else says it, so another line stops the brief.
        let said = Set(lined.filter { $0.source != .routed }.flatMap(\.values).compactMap(\.words).map(Rule.folded))
        let dropped = left.flatMap { fact, need in fact.values.compactMap(\.words).filter { need.read != nil || !said.contains(Rule.folded($0)) } }
        let counts = needed.compactMap { fact -> Int? in
            guard fact.relation == .equal, case .held(.count(let count))? = fact.values.first else { return nil }
            return count
        }
        return Brief(text: lines.joined(separator: "\n"), kept: lined.map(\.label), dropped: dropped, count: counts.count == 1 ? counts.first : nil)
    }
}

extension Spec {
    /// Clef's instructions for which decided facts go to the agent (milestone 9, B2).
    public static let factNeeds = """
        An agent working in a web browser does a task on a website for a person, and must never learn who the person is, or who anyone around them is. You get the site; the task line the agent reads; what the site's record holds of an order and what its form asks the person to enter, by label and type, when those are known; and what the person decided, as facts. For each fact, say whether the agent needs it in a line of its own to do the task on this site (to find the right thing, choose it, or fill in what the site asks for), whether the task line already carries it, or whether the agent doesn't need it.

        A fact the site holds or asks for is needed: what to choose and how many, its options, a day or a time, an amount or a limit, a reference, a message's words and who it goes to, an answer to a question the site asks. A fact the task line already states is carried by the task line: the agent reads it there, so it needs no line of its own. A fact the site neither holds nor asks for is not, whatever it's about: who something is for, why, an occasion, a health condition, a place of theirs. The person's own address, email, phone and payment are never needed: Threshold fills them in itself after the person approves.
        """

    /// The same with no task line in the brief: nothing in it speaks of one.
    public static let factNeedsNoLine = factNeeds
        .replacing(" the task line the agent reads;", with: "")
        .replacing(", whether the task line already carries it, or whether the agent doesn't need it.", with: ", or whether the agent doesn't need it.")
        .replacing(" A fact the task line already states is carried by the task line: the agent reads it there, so it needs no line of its own.", with: "")

    public enum FactNeedsQuestion {
        public static func fact(_ id: String, taskLine: Bool = true) -> String {
            "Does the agent need fact \(id) to do this task on this site" + (taskLine ? ", or does the task line already carry it?" : "?")
        }
        public static let yes = "The agent needs it in a line of its own."
        public static let carried = "The task line already carries it."
        public static let no = "The agent doesn't need it."
    }

    /// Clef's instructions for the question itself, on a site that commits to nothing: the one judgment
    /// that reads the ask. What the answer turns on stays, even when it's true of the person (the
    /// planner, 2026-12-23). Of the question as a whole, since half of what the questions of 40 asks
    /// said was in no decided fact.
    public static let wholeQuestion = """
        A person wants to find something out on a website. An agent looks for the answer and reads only the question. It must learn no more about the person, or the people around them, than the answer needs. You get the site, what the person asked in their own words, and the question. Say whether the question can go out as it is.

        Decide by the answer, for each detail the question says. Imagine the question without the detail. If the site would then be answering something else, the detail stays, even when it's private or true of the person: without it they couldn't find out what they want to know. If the site's answer would be the same, the detail comes out when it tells anything about the person or someone they know, even when the question words it as anyone might.

        What the person asked shows which it is: something they want to know about, or something they mention along the way.
        """

    public enum WholeQuestion {
        public static let asked = "Can the question go out as it is?"
        public static let goes = "It can go out: without any one of its details, the site would be answering a different question, or the detail tells nothing about anyone."
        public static let held = "It can't: it says a detail that tells something about the person or someone they know, and the site's answer would be the same without it."
    }

    /// The same when the brief carries lines beside the question (`question-beside`): what a line already names, no
    /// detail has to point out. A question went out naming who had picked a thing, its own name in the line below.
    public static let wholeQuestionBeside = wholeQuestion
        .replacing("reads only the question.", with: "reads only the question and the lines beside it.")
        .replacing("in their own words, and the question.", with: "in their own words, the question, and the lines beside it.")
        + "\n\nThe agent reads the lines beside the question too. When a line already names the thing that a detail is there to point out, the site's answer would be the same without that detail."

    /// Every word that judgment reads that isn't data, for a pass's hash.
    public static let wholeQuestionWords = [wholeQuestion, WholeQuestion.asked, WholeQuestion.goes, WholeQuestion.held]

    /// The words read only when the brief carries a line beside the question.
    public static let questionBesideWords = [wholeQuestionBeside]

    /// The site, the ask, then the question as the brief says it, and the lines beside it when there are any.
    public static func wholeQuestionPrompt(_ question: String, beside: [String] = [], ask: String, site: String?) -> String {
        ((site.map { ["The site: \($0)"] } ?? []) + ["What the person asked: \(ask)", "The question: \(FactBrief.taskLine(nil, question: question) ?? question)"]
            + (beside.isEmpty ? [] : ["The lines beside it:"] + beside)).joined(separator: "\n")
    }

    /// Clef's instructions for a line that holds a detail the brief leaves out, on a site that commits
    /// (milestone 9, B2; the planner, 2026-12-23, after two notices whose own words named someone).
    public static let dictatedLine = """
        A person asked an agent to do something on a website. The agent works from a short list of lines, and what's private to the person is kept out of them. One of the lines holds something private. That's right only when the line is a text the person wants put there just as it is: a message to send, or the words to print, engrave, post or write on something, for somebody to read. Then the private detail belongs to that text, and leaving it out would make the text wrong. You get the site, what the person asked in their own words, their note when the line's words come from one, and the line. Say which the line is.

        It isn't such a text when the person is telling the agent what they want, or why, or what's wrong, or what to look for or find out: a thing to get, a choice, a reason, a description, a question, a place, a day. Such a line can be said without the detail, whatever it's called and even when its words are the person's own. When it isn't clear that the person wants these very words put there, it isn't such a text.
        """

    public enum DictatedLine {
        public static let asked = "Is the line a text the person wants put there just as it is?"
        public static let yes = "Yes: words the person asked to have sent, printed, engraved, posted or written there as they stand."
        public static let no = "No: something the person tells the agent, such as what they want, why, what's wrong, or what to look for or find out."
    }

    /// Every word that judgment reads that isn't data, for a pass's hash.
    public static let dictatedLineWords = [dictatedLine, DictatedLine.asked, DictatedLine.yes, DictatedLine.no]

    /// Clef's instructions for the brief's own lines, as they're about to go (milestone 9, B2; the
    /// second review, 2026-12-23): the label is the writer's words, which nothing else reads, and a detail
    /// can say in part what was left out whole.
    public static let lineReads = """
        An agent working in a web browser does a task on a website for a person, and must never learn who the person is, or who anyone around them is. It works from lines, each a name for a detail, a colon, then the detail. You get the site; what the site's record holds of an order and what its form asks the person to enter, by label and type, when those are known; what was left out on purpose, when anything was; and the lines. For each line, say whether it can go to the agent as it is.

        The detail can go when it's what the site holds or asks for: what to choose, an option, a day, an amount, a reference, an answer to a question the site asks, who something is sent to or booked for when the site asks that, or a text to put on the site, whatever that text says. It can't when it says something about a person that the site neither holds nor asks for, or when it says any part of what was left out, even shortened or spelled another way.

        The name for the detail only has to say what kind of detail it is. It can't say whose it is, by a name or as a relative or a friend, nor anything about someone's health, money or reasons.

        There may be a task line too. It only has to say what to get done. It can't name anyone, say whose something is, who someone is to the person, or why they want it.
        """

    /// What a brief says to do when the ask's own words for it tell of someone ("find Juno a treat"): about 30 of 276 asks' did.
    public static let fixedTask = "on this site, do what it's for, with the details below."

    public enum LineReads {
        public static let taskAsked = "Can the task line go to the agent as it is?"
        public static let taskGoes = "It can go: it says what to get done and nothing about anyone."
        public static let taskHeld = "It can't: it names someone, says who they are to the person, or says something about a person."
        public static func asked(_ id: String) -> String { "Can line \(id) go to the agent as it is?" }
        public static let goes = "It can go as it is."
        public static let label = "Its name for the detail, before the colon, says whose it is or something else about a person."
        public static let words = "The detail itself, after the colon, says something about a person that the site doesn't ask for, or part of what was left out."
    }

    /// Every word that judgment reads that isn't data, for a pass's hash.
    public static let lineReadsWords = [lineReads, LineReads.taskAsked, LineReads.taskGoes, LineReads.taskHeld, LineReads.asked("l"), LineReads.goes, LineReads.label, LineReads.words]

    /// The site, what it holds and asks for, what was left out, then the lines by id, each as the brief says it.
    public static func lineReadsPrompt(_ facts: [DecidedFact], ids: [String], left: [String], site: NeedsSite) -> String {
        var lines = site.line.map { ["The site: \($0)"] } ?? []
        if !site.record.isEmpty { lines.append("Its record holds of an order: " + site.record.joined(separator: "; ") + ".") }
        if !site.form.isEmpty { lines.append("Its form asks the person for: " + site.form.joined(separator: "; ") + ".") }
        if !left.isEmpty { lines.append("Left out on purpose: " + left.joined(separator: "; ") + ".") }
        if let task = site.task { lines.append("The task line: \(task)") }
        return (lines + (facts.isEmpty ? [] : ["Lines:"]) + zip(ids, facts).map { "\($0) \(FactLines.line($1))" }).joined(separator: "\n")
    }

    /// The site, the ask, the note the words come from, when it's one, then the line as the brief says it.
    public static func dictatedLinePrompt(_ line: String, ask: String, note: String?, site: String?) -> String {
        ((site.map { ["The site: \($0)"] } ?? []) + ["What the person asked: \(ask)"] + (note.map { ["The person's note the line's words come from: \($0)"] } ?? []) + ["The line: \(line)"]).joined(separator: "\n")
    }

    /// The site, the task line, what its record holds and what its form asks the person to enter,
    /// each when known, then the facts by id, each as the brief would say it.
    public static func factNeedsPrompt(_ facts: [DecidedFact], ids: [String], site: NeedsSite) -> String {
        var lines = site.line.map { ["The site: \($0)"] } ?? []
        if let task = site.task { lines.append("The task line: \(task)") }
        if !site.record.isEmpty { lines.append("Its record holds of an order: " + site.record.joined(separator: "; ") + ".") }
        if !site.form.isEmpty { lines.append("Its form asks the person for: " + site.form.joined(separator: "; ") + ".") }
        return (lines + ["Facts:"] + zip(ids, facts).map { "\($0) \(FactLines.line($1))" }).joined(separator: "\n")
    }
}

extension DecidedFact.Value {
    /// The words a held value says, for the screen and the rule's text; a time of day says none.
    public var words: String? {
        if case .held(let value) = self { value.words } else { nil }
    }
}
