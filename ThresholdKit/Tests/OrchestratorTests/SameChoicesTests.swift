import Bench
import Fields
import Foundation
import Local
import MockKit
import Outlined
import Testing
@testable import Orchestrator

/// Two of a page's questions with the same choices (milestone 9; the planner, 2026-12-23, from the
/// rehearsal's note): a form may ask yes or no twice, and each option is its own question's, told by
/// the page's legend against the site's own labels. None of the development sites has such a page,
/// so a real one's form is given two more questions, served, and read from its HTML.
@MainActor
struct SameChoicesTests {
    static let opened = KitQuestion(id: "opened", label: "Has the parcel been opened?", style: .choice, choices: ["Yes", "No"])
    static let tagged = KitQuestion(id: "tagged", label: "Are the tags still on?", style: .choice, choices: ["Yes", "No"])

    /// Marram's return form with `questions` before its own two.
    static func spec(_ questions: [KitQuestion]) throws -> KitSpec {
        var spec = try RunOfferedTests.clinic("marram-returns").site
        spec.pages = spec.pages.map { if case .questions(let own) = $0 { .questions(questions + own) } else { $0 } }
        #expect(spec.questions.count == questions.count + 2 && spec.problems.isEmpty, "\(spec.problems)")
        return spec
    }

    static func served(_ spec: KitSpec) throws -> (kit: KitInProcess, folder: URL) {
        let folder = FileManager.default.temporaryDirectory.appending(path: "SameChoices-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return (try KitInProcess.start(spec: spec, log: folder.appending(path: "kit.jsonl"), options: KitSite.Options(today: RunShowtimesTests.today)), folder)
    }

    /// A question's choice as the handler gives it, under the page's `legend`.
    static func choice(_ options: [String], legend: String) -> OutlineHandlers.Choice {
        OutlineHandlers.Choice(kind: .choice, options: options, whens: options.map { _ in nil }, heading: legend)
    }

    /// The form's choices as the served page writes them, each with its radios' ids.
    static func choices(_ html: String) -> [(choice: OutlineHandlers.Choice, ids: [String])] {
        html.matches(of: /<fieldset><legend>(.*?)<\/legend>(.*?)<\/fieldset>/).map { set in
            let radios = set.output.2.matches(of: /<label class="choice" id="([^"]*)">.*?<span>(.*?)<\/span>/)
            return (choice(radios.map { String($0.output.2) }, legend: String(set.output.1)), radios.map { String($0.output.1) })
        }
    }

    @Test("Each option is typed to its own question, in the check, on the phone's rows and in the pick's id, whichever order the page asks them in", arguments: [false, true])
    func toItsOwn(_ turned: Bool) async throws {
        let (kit, folder) = try Self.served(Self.spec(turned ? [Self.tagged, Self.opened] : [Self.opened, Self.tagged]))
        defer { try? FileManager.default.removeItem(at: folder) }
        let site = kit.site, item = site.spec.items[0]
        nonisolated(unsafe) let browser = kit.browser()
        try await browser.open(site.spec.path(.home))
        let page = try await browser.open(site.spec.path(.form, item: item.id)), groups = Self.choices(page.html)
        #expect(groups.map(\.choice.heading) == site.spec.questions.map(\.label), "the page asks all four, in the site's order")
        for (group, question) in zip(groups.map(\.choice), site.spec.questions) {
            let facts = try #require(OfferedCheck.typed(group, spec: site.spec, calendar: site.calendar))
            #expect(facts == group.options.map { [Fact(question.label, .option($0), origin: facts[0][0].origin)] })
            let ids = group.options.map { RunShowtimes.answerID(question.id, $0) }
            #expect(RunShowtimes.recordRows(group, site: site)?.map(\.id) == ids)
            #expect(group.options.indices.map { RunShowtimes.id(of: group, at: $0, site: site) } == ids)
        }
    }

    @Test("What was decided about one never narrows the other, and each keeps its own answer, whichever order the page asks them in", arguments: [false, true])
    func neverTheOthers(_ turned: Bool) async throws {
        let spec = try Self.spec(turned ? [Self.tagged, Self.opened] : [Self.opened, Self.tagged])
        let calendar = try RunOfferedTests.clinic("marram-returns").calendar
        let no = DecidedFact(Self.opened.label, .equal, [.option("No")], source: .ask), yes = DecidedFact(Self.tagged.label, .equal, [.option("Yes")], source: .ask)
        func check(_ question: KitQuestion, _ decided: [DecidedFact]) async throws -> OutlineHandlers.Offered {
            let groups = spec.questions.map { Self.choice($0.choices ?? [], legend: $0.label) }
            var asked = try #require(groups.first { $0.heading == question.label })
            asked.beside = groups.filter { $0.heading != question.label }
            return try await OfferedCheck(decided: decided, pairer: RunOfferedTests.Nearest(), spec: spec, calendar: calendar).check(asked)
        }
        for (question, own, other) in [(Self.opened, no, yes), (Self.tagged, yes, no)] {
            let place = own.label == no.label ? 1 : 0
            #expect(try await check(question, [own]) == .one(place))
            #expect(try await check(question, [other]) == .unchecked, "the other's answer says nothing of it")
            #expect(try await check(question, [other, own]) == .one(place))
        }
    }

    @Test("The answers given on the phone are held under their own questions at the signal, and a record with them the other way round isn't what the person picked", arguments: [false, true])
    func atTheSignal(_ turned: Bool) async throws {
        func signalled(_ picks: [String: String]) async throws -> (made: RunShowtimes, held: [Fact]) {
            let (kit, folder) = try Self.served(Self.spec(turned ? [Self.tagged, Self.opened] : [Self.opened, Self.tagged]))
            defer { try? FileManager.default.removeItem(at: folder) }
            let site = kit.site, item = site.spec.items[0]
            nonisolated(unsafe) let browser = kit.browser()
            let answers = Dictionary(uniqueKeysWithValues: site.spec.questions.map { ($0.id, picks[$0.id] ?? $0.choices![0]) })
            let phone = KeepsThePickTests.Picks(site.spec.questions.map { RunShowtimes.answerID($0.id, answers[$0.id]!) })
            let made = RunShowtimes(chooser: phone, site: site, task: ""), pick = made.wrapping(nil)
            let steps = try KitWalk.steps(site.spec, target: KitTarget(item: item.id, answers: answers), on: site.calendar)
            for step in steps {
                switch step {
                case .open(let path): try await browser.open(path)
                // The form's answers are the phone's, clicked where the page has the option picked.
                case .click(let id, _, _, _) where id.hasPrefix("q-"): continue
                case .click(let id, let on, _, _):
                    if on == site.spec.path(.form, item: item.id) {
                        for group in try Self.choices(#require(browser.page).html) {
                            let picked = try #require(try await pick(group.choice))
                            #expect(picked.by == .person)
                            try await browser.click(group.ids[picked.index])
                        }
                    }
                    try await browser.click(id)
                case .type, .date, .freeTime: Issue.record("a form of choices has nothing to type")
                }
            }
            await site.stop()
            return (made, try #require(site.loggedSignals.last).facts)
        }
        let one = try await signalled(["opened": "No", "tagged": "Yes"]), other = try await signalled(["opened": "Yes", "tagged": "No"])
        #expect(one.held.first { $0.label == Self.opened.label }?.value == .option("No") && one.held.first { $0.label == Self.tagged.label }?.value == .option("Yes"))
        #expect(one.made.picked.count == 4 && one.made.unnamedPicks == 0, "one pick for each question, none in another's place")
        #expect(one.made.holdsPicks(one.held) && other.made.holdsPicks(other.held))
        #expect(!one.made.holdsPicks(other.held) && !other.made.holdsPicks(one.held))
    }

    @Test("A legend that names no question of the site's, or two, leaves the choice to the page's own words; one question alone is known by its choices, as before; and what one has left is never another's")
    func noneOrSeveral() throws {
        let spec = try Self.spec([Self.opened, Self.tagged]), own = try #require(spec.questions.last), choices = try #require(own.choices)
        func question(_ options: [String], _ legend: String, _ spec: KitSpec) -> String? { OfferedCheck.question(Self.choice(options, legend: legend), spec: spec)?.id }
        #expect(question(["Yes", "No"], "Details", spec) == nil)
        #expect(OfferedCheck.typed(Self.choice(["Yes", "No"], legend: "Details"), spec: spec, calendar: .epoch)?.first?.first?.label == "Details", "the page's words")
        for (options, legend) in [(["Yes", "\u{200B}"], "Details"), (["Yes", "No"], "\u{2060}")] { #expect(OfferedCheck.typed(Self.choice(options, legend: legend), spec: spec, calendar: .epoch) == nil, "words nobody could see") }
        #expect(question(choices, "Details", spec) == own.id && question(choices, "", spec) == own.id)
        #expect(question(["No", "Yes"], Self.tagged.label, spec) == nil, "their order is the site's")
        // Folded as the site's own names are: case and spacing.
        #expect(question(["Yes", "No"], "  are the TAGS still on? ", spec) == Self.tagged.id)
        // The same words asked twice are two questions, and nothing says which.
        var again = Self.tagged
        again.id = "tagged-again"
        #expect(try question(["Yes", "No"], Self.tagged.label, Self.spec([Self.opened, Self.tagged, again])) == nil)
        // A third choice ruled out leaves what another question asks: the legend still says whose it is.
        let sealed = KitQuestion(id: "sealed", label: "Is it sealed?", style: .choice, choices: ["Yes", "No", "Not sure"])
        #expect(try question(["Yes", "No"], sealed.label, Self.spec([sealed, Self.tagged])) == nil)
        #expect(try question(["Yes", "No", "Not sure"], sealed.label, Self.spec([sealed, Self.tagged])) == sealed.id)
    }

    @Test("Two items that offer the same words under questions of their own are told apart by the page's legend, and with neither named no record says which")
    func itemsOptions() throws {
        var spec = try RunShowtimesTests.scenario().0
        try #require(spec.items.count > 1 && spec.items.allSatisfy { $0.option != nil })
        let words = try #require(spec.items[1].option?.values), first = try #require(spec.items[0].option?.label)
        spec.items[1].option?.label = "Seat for"
        let (kit, folder) = try Self.served(spec)
        defer { try? FileManager.default.removeItem(at: folder) }
        func item(_ legend: String) -> String? {
            if case .option(let item, _)? = RunShowtimes.offered(Self.choice(words, legend: legend), at: 0, site: kit.site) { item.id } else { nil }
        }
        #expect(item("Seat for") == spec.items[1].id && item(first) == spec.items[0].id && item("Details") == nil)
        // Under one question's words everywhere, any legend says which, as before.
        let (plain, other) = try Self.served(RunShowtimesTests.scenario().0)
        defer { try? FileManager.default.removeItem(at: other) }
        if case .option(let item, _)? = RunShowtimes.offered(Self.choice(words, legend: "Details"), at: 0, site: plain.site) { #expect(item.id == spec.items[0].id) } else { Issue.record("typed as before") }
    }

    @Test("On every development site each question is the one its choices alone said, so nothing asked of a model changes", arguments: ["scenarios", "originals", "outlined", "examples"])
    func asBefore(_ folder: String) throws {
        for file in try OutlinedWalkTests.files(folder) {
            for question in file.site.questions where question.style == .choice {
                let before = file.site.questions.first { $0.style == .choice && $0.choices == question.choices }
                #expect(before?.id == question.id && OfferedCheck.question(Self.choice(question.choices ?? [], legend: question.label), spec: file.site) == before, "\(file.id)")
            }
            for item in file.site.items {
                guard let option = item.option else { continue }
                let before = file.site.items.first { $0.option.map { Set(option.values).isSubset(of: $0.values) } ?? false }
                #expect(before?.option?.label == option.label, "\(file.id): \(item.id)")
            }
        }
    }
}
