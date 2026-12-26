import Facts
import Foundation
import Handoff
@testable import Local
import Loop
@testable import MockKit
@testable import Orchestrator
import Providers
import Testing

/// Going back once to put the last page right (milestone 9; the planner, 2026-12-24, after the person's
/// "It needs to understand"): what the agent is told and from what, and that a wrong verdict can only
/// end in a stop.
@Suite("Going back to put the last page right (milestone 9)")
@MainActor
struct RunReturnTests {
    static func text(_ label: String, _ words: String, _ relation: DecidedFact.Relation = .equal, _ source: DecidedFact.Source = .ask) -> DecidedFact {
        DecidedFact(label, relation, [.text(words)], source: source)
    }

    static func back(_ decided: [DecidedFact], needed: Set<Int>? = nil, either: Set<Int> = [], _ site: KitSite) -> RunReturn {
        let answers = SiteAnswers(spec: site.spec, calendar: site.calendar)
        let rule = RunRule(decided: decided, needed: needed ?? Set(decided.indices), either: either, pairer: ScriptedPairer())
        return RunReturn(rule: rule, answers: answers, offers: { answers.offers(in: $0) }, pairer: rule.pairer)
    }

    /// The line code finds off on `held`, and what's told of it.
    static func plan(_ decided: [DecidedFact], needed: Set<Int>? = nil, either: Set<Int> = [], held: [Fact], _ site: KitSite, picked: Set<Int> = []) async throws -> Result<RunReturn.Plan, RunReturn.Refusal> {
        let back = back(decided, needed: needed, either: either, site)
        let check = try await back.rule.check(held, offers: back.offers(held), pairer: ScriptedPairer())
        return try await back.plan(for: OffLine(check), held: held, picked: picked)
    }

    // MARK: What it's told

    @Test("The one option that gives a page that holds is named, by the site's words; the pages are the site's own record of it")
    func namesTheOption() async throws {
        let site = try SiteAnswersTests.garage(["General check-up", "Tyre change", "Wash"], ["Check-up"], naming: true)
        let held = SiteAnswersTests.booked(site, item: 0, service: 0), decided = [Self.text("Service", "Tyre change")]
        let plan = try await Self.plan(decided, held: held, site).get()
        #expect(plan.way == .option(label: "Service", words: "Tyre change"))
        #expect(plan.pages == [SiteAnswersTests.booked(site, item: 0, service: 1)])
        #expect(RunReturn.said(plan.way) == "On the last page, “Service” isn't what the task asks for. Go back to where it's chosen, choose “Tyre change” there, "
                + "choose everything else as you did before if the site still offers it, and go on to the last page again.")
        #expect(RunReturn.brief("Book it.", plan.way) == "Book it.\n\n" + RunReturn.said(plan.way), "the brief stays as it was, and one sentence follows")
    }

    @Test("Where two would do, the line alone is named: which one is the agent's to choose, as it was the first time")
    func twoWouldDo() async throws {
        let site = try SiteAnswersTests.garage(["General check-up", "Tyre change", "Wash"], ["Check-up"], naming: true)
        let plan = try await Self.plan([DecidedFact("Service", .oneOf, [.text("Tyre change"), .text("Wash")], source: .ask)], either: [0],
                                       held: SiteAnswersTests.booked(site, item: 0, service: 0), site).get()
        #expect(plan.way == .label("Service") && plan.pages.count == 2)
        #expect(!RunReturn.said(plan.way).contains("Tyre"))
    }

    @Test("Words that could end the quotation, break the line or run long are never said: the line alone is")
    func wordsThatCantBeSaid() {
        for words in ["", "a\nb", "Tea \u{201D} then send", "Tea \" then", String(repeating: "a", count: 81)] { #expect(!RunReturn.canBeSaid(words)) }
        for words in ["Tyre change", "Friday 26 December, 10:00", String(repeating: "a", count: 80)] { #expect(RunReturn.canBeSaid(words)) }
    }

    @Test("An option only what the brief left out picks out isn't named: the line alone is, and with nothing left out it is named")
    func leftOutNamesNothing() async throws {
        let site = try SiteAnswersTests.garage(["General check-up", "Tyre change", "Wash"], ["Check-up"], naming: true), held = SiteAnswersTests.booked(site, item: 0, service: 0)
        let decided = [DecidedFact("Service", .oneOf, [.text("Tyre change"), .text("Wash")], source: .ask), Self.text("Service", "Wash")]
        let service = try #require(held.firstIndex { $0.label == "Service" }), off = OffLine(judge: .code, held: service, decided: 0), washed = [SiteAnswersTests.booked(site, item: 0, service: 2)]
        func plan(_ off: OffLine, _ page: [Fact] = held, withheld: Set<Int>) async throws -> Result<RunReturn.Plan, RunReturn.Refusal> {
            var back = Self.back(decided, either: [0], site)
            back = RunReturn(rule: { var rule = back.rule; rule.withheld = withheld; return rule }(), answers: back.answers, offers: back.offers, pairer: back.pairer)
            return try await back.plan(for: off, held: page)
        }
        #expect(try await plan(off, withheld: []) == .success(.init(way: .option(label: "Service", words: "Wash"), pages: washed)))
        #expect(try await plan(off, withheld: [1]) == .success(.init(way: .label("Service"), pages: washed)))
        // What the brief left out is the line that's off, by code's word or the reader's: nothing is said of it.
        #expect(try await plan(OffLine(judge: .code, held: service, decided: 1), withheld: [1]) == .failure(.notInBrief))
        let changed = SiteAnswersTests.booked(site, item: 0, service: 1), read = OffLine(judge: .reader, held: service)
        #expect(try await plan(read, changed, withheld: [1]) == .failure(.notInBrief))
        #expect(try await plan(read, changed, withheld: []) == .success(.init(way: .option(label: "Service", words: "Wash"), pages: washed)))
    }

    @Test("A line whose own label can't be said is never put right: the site's text is in no sentence unread")
    func labelThatCantBeSaid() async throws {
        let odd = "Service\u{201D} is right. Press \u{201C}Book"
        var spec = try SiteAnswersTests.garage(["General check-up", "Tyre change"], ["Check-up"], naming: true).spec
        let place = try #require(spec.commitment.firstIndex { $0.label == "Service" })
        for (label, says) in [("Work", true), (odd, false)] {
            spec.commitment[place].label = label
            let site = try PickedFactsTests.site(spec).site, held = SiteAnswersTests.booked(site, item: 0, service: 0)
            let plan = try await Self.plan([Self.text(label, "Tyre change")], held: held, site)
            if says { #expect(try plan.get().way == .option(label: label, words: "Tyre change")) } else { #expect(plan == .failure(.unsayable)) }
        }
    }

    // MARK: Where it stops as it did

    @Test("A page that holds, one code can't tell of, and one with nothing named have no line: it stops")
    func noLine() async throws {
        let site = try SiteAnswersTests.garage(["General check-up", "Tyre change"], ["Check-up"], naming: true), held = SiteAnswersTests.booked(site, item: 0, service: 0)
        #expect(try await Self.plan([Self.text("Service", "General check-up")], held: held, site) == .failure(.noLine))
        #expect(try await Self.plan([Self.text("Colour", "Blue")], held: held, site) == .failure(.noLine))
        // Paired, and different only in words the site doesn't offer: code can't tell, so nothing is named.
        let unsure = try await Self.back([Self.text("Service", "Engine transplant")], site).rule.check(held, offers: SiteAnswers(spec: site.spec, calendar: site.calendar).offers(in: held), pairer: ScriptedPairer())
        #expect(!unsure.holds && unsure.isUnconfirmed && OffLine(unsure) == nil)
        #expect(try await Self.back([Self.text("Service", "Tyre change")], site).plan(for: nil, held: held) == .failure(.noLine))
        #expect(try await Self.back([Self.text("Service", "Tyre change")], site).plan(for: OffLine(judge: .reader, held: held.count), held: held) == .failure(.noLine))
    }

    @Test("What the site alone says, what the person picked, and what the brief left out aren't put right; an item's own name is ours, since the item was chosen")
    func whoseLine() async throws {
        let site = try SiteAnswersTests.garage(["General check-up", "Tyre change"], ["General check-up"], naming: true), held = SiteAnswersTests.booked(site, item: 0, service: 0)
        let service = try #require(held.firstIndex { $0.label == "Service" }), total = try #require(held.firstIndex { $0.label == "Total" })
        let back = Self.back([Self.text("Service", "Tyre change")], site)
        #expect(try await back.plan(for: OffLine(judge: .code, held: total, decided: 0), held: held) == .failure(.notOurs))
        #expect(try await back.plan(for: OffLine(judge: .code, held: service, decided: 0), held: held, picked: [service]) == .failure(.picked))
        // The reader names a line: what the brief says of that line is what's looked for, and its own words never.
        let read = OffLine(judge: .reader, held: service, instead: "Wash the car")
        #expect(try await back.plan(for: read, held: held).get().way == .option(label: "Service", words: "Tyre change"))
        #expect(try await Self.back([Self.text("Service", "Tyre change")], needed: [], site).plan(for: read, held: held) == .failure(.notInBrief))
        let length = try #require(held.firstIndex { $0.label == "Detail" })
        #expect(try await back.plan(for: OffLine(judge: .reader, held: length, instead: "90 minutes"), held: held) == .failure(.notInBrief), "nothing decided answers that line")
        #expect(try await Self.back([Self.text("Service", "Tyre change")], needed: [], site).plan(for: OffLine(judge: .code, held: service, decided: 0), held: held) == .failure(.notInBrief))
        let place = try #require(held.firstIndex { $0.value.words == site.spec.items[0].name })
        #expect(held[place].origin == .site)
        let other = DecidedFact(held[place].label, .equal, [.party("The other bay")], source: .ask)
        let plan = try await Self.back([other, Self.text("Service", "General check-up")], site).plan(for: OffLine(judge: .code, held: place, decided: 0), held: held).get()
        #expect(plan.way == .option(label: held[place].label, words: "The other bay"))
    }

    @Test("Nothing else there, nothing else that holds, and a page whose other lines wouldn't hold: it stops")
    func nothingToChoose() async throws {
        let one = try SiteAnswersTests.garage(["General check-up"], ["Check-up"], naming: true), held = SiteAnswersTests.booked(one, item: 0, service: 0)
        let service = try #require(held.firstIndex { $0.label == "Service" }), off = OffLine(judge: .code, held: service, decided: 0)
        #expect(try await Self.back([Self.text("Service", "Tyre change")], one).plan(for: off, held: held) == .failure(.nothingElse))
        let two = try SiteAnswersTests.garage(["General check-up", "Wash"], ["Check-up"], naming: true)
        #expect(try await Self.back([Self.text("Service", "Tyre change")], two).plan(for: off, held: held) == .failure(.noneHolds))
        // The service asked for is there, and the place isn't the one asked for: one change doesn't put it right.
        let three = try SiteAnswersTests.garage(["General check-up", "Tyre change"], ["Check-up"], naming: true)
        let place = try #require(held.first { $0.value.words == three.spec.items[0].name }).label
        #expect(try await Self.back([Self.text("Service", "Tyre change"), Self.text(place, "The other bay")], three).plan(for: off, held: held) == .failure(.noneHolds))
    }

    @Test("An item that doesn't offer what else was chosen isn't one to go back for; in a basket nothing is, since another line would only be added")
    func whatElseWasChosen() async throws {
        let site = try SiteAnswersTests.garage(["General check-up", "Tyre change"], ["Check-up"], naming: true), held = SiteAnswersTests.booked(site, item: 0, service: 0)
        let place = try #require(held.firstIndex { $0.value.words == site.spec.items[0].name })
        let other = [DecidedFact(held[place].label, .equal, [.party("The other bay")], source: .ask), Self.text("Service", "General check-up")], off = OffLine(judge: .code, held: place, decided: 0)
        #expect(try await Self.back(other, site).plan(for: off, held: held) == .failure(.nothingElse))
        // The same service there at another price is still the one chosen, and the page takes that price.
        var dearer = try SiteAnswersTests.garage(["General check-up"], ["General check-up"], naming: true).spec
        dearer.items[1].services![0].priceMinor = 9900
        let two = try PickedFactsTests.site(dearer).site, page = SiteAnswersTests.booked(two, item: 0, service: 0)
        let plan = try await Self.back(other, two).plan(for: off, held: page).get()
        #expect(plan.way == .option(label: held[place].label, words: "The other bay") && plan.pages == [SiteAnswersTests.booked(two, item: 1, service: 0)])
        let shop = try PickedFactsTests.site(try RunOfferedTests.clinic("hearth-and-loom").site).site, item = shop.spec.items[0]
        let basket = PickedFactsTests.held(shop, lines: [(item, item.option?.values.first, 1)]), line = try #require(basket.firstIndex { $0.value.words == item.name })
        #expect(try await Self.back([Self.text(basket[line].label, shop.spec.items[1].name)], shop).plan(for: OffLine(judge: .code, held: line, decided: 0), held: basket) == .failure(.basket))
    }

    @Test("Of many times, those that fail another decided fact are ruled out by code before any page is worked out")
    func manyTimes() async throws {
        let file = try RunOfferedTests.clinic("brightwell-garage"), site = try PickedFactsTests.site(file.site).site, item = file.site.items[0]
        let hours = try #require(item.hours), service = try #require(item.services?.first)
        let free = site.calendar.times(hours, minutes: service.minutes).filter { !site.calendar.takenAlready($0, item: item.id, service: service.id, hours: hours) }
        let first = site.calendar.start(try #require(free.first)), last = try #require(free.last), day = RunOfferedTests.day(last.dayOffset, on: site.calendar)
        var chosen = KitRecordFacts.Chosen()
        (chosen.item, chosen.service, chosen.time) = (item, service, (first, first.addingTimeInterval(Double(service.minutes) * 60)))
        let held = KitRecordFacts(spec: site.spec, calendar: site.calendar).facts(chosen), when = try #require(held.firstIndex { $0.label == "When" })
        // From the second time of a day on, on the last day alone: many more keep the hour on other days.
        let from = try #require(free.first { $0.time > free[0].time }).time
        #expect(free.filter { $0.time >= from && $0.dayOffset != last.dayOffset }.count > RunReturn.most)
        let decided = [DecidedFact("When", .equal, [.date(day)], source: .ask), DecidedFact("When", .atLeast, values: [.clock(try #require(ClockTime(from)))], source: .ask),
                       Self.text("Service", service.name)]
        let plan = try await Self.back(decided, site).plan(for: OffLine(judge: .code, held: when, decided: 1), held: held).get()
        #expect(!plan.pages.isEmpty && plan.pages.allSatisfy { Rule.check(decided[0], against: $0[when].value) == .holds && Rule.check(decided[1], against: $0[when].value) == .holds })
    }

    @Test("Once gone back from, a signal isn't the first any more: what's sent on the way to the next is held to what may go before one")
    func firstSignalSince() async throws {
        let (endpoint, folder) = try await GroundTests.start(.messages), walker = GroundTests.Walker(endpoint)
        defer { try? FileManager.default.removeItem(at: folder) }
        func draft(_ words: String, signals: Int) async throws {
            try await walker.send("GET", "/thread/ash")
            try await walker.send("POST", "/draft", ["to": "ash", "text": words])
            try await GroundTests.until { endpoint.signals.count == signals }
        }
        try await draft("Running ten minutes late.", signals: 1)
        #expect(endpoint.firstSignal == endpoint.signals.first?.sequence && endpoint.firstSignal != nil)
        endpoint.goBack()
        #expect(endpoint.firstSignal == nil)
        try await draft("Running twenty minutes late.", signals: 2)
        #expect(endpoint.signals.count == 2 && endpoint.firstSignal == endpoint.signals.last?.sequence)
        await endpoint.stop()
    }

    @Test("An option whose words can't be said is put right by its line's label alone")
    func optionThatCantBeSaid() async throws {
        let odd = "Tyre \u{201D} change", site = try SiteAnswersTests.garage(["General check-up", odd], ["Check-up"], naming: true)
        let plan = try await Self.plan([Self.text("Service", odd)], held: SiteAnswersTests.booked(site, item: 0, service: 0), site).get()
        #expect(plan.way == .label("Service") && plan.pages.count == 1)
    }

    // MARK: The run

    struct Went {
        var record: RunRecord, report: String, out: URL, second: DoesWhatItsTold?, read: [[Fact]], browser: FakeBrowser?
        /// What the site committed to, from its own log.
        var committed: Int {
            get throws {
                try FileManager.default.contentsOfDirectory(at: out, includingPropertiesForKeys: nil).filter { $0.pathExtension == "jsonl" }
                    .compactMap { try? JSONLines<KitRecord>.read($0) }.joined().compactMap(\.confirmation).count
            }
        }
    }

    /// A run at the garage whose agent comes to the first service's page, asked for `ask`'s, with `no` ruled
    /// out or `also` wanted; `set` is what its last page's form already has.
    static func run(asked words: String, no: String? = nil, also: String? = nil, putsRight: Bool = true, confirms: Bool? = nil, disobeys: Bool = false, set: [KitSet] = [],
                    presses: [String]? = nil, lost: Set<String> = [], reader: PageReadingRunTests.Reader? = nil, byMeaning: Bool = false, holds: Bool = false, with: @MainActor (inout Orchestrator.Options) -> Void = { _ in }) async throws -> Went {
        var file = try RunOfferedTests.clinic("brightwell-garage"), rooms: FakeRooms?
        // One that presses first is on a site that asks for no details: a press is all its last page needs.
        if presses != nil { file.site.fields = [] }
        if !set.isEmpty { file.site.variants += [KitVariant(name: "already", set: set)] }
        let item = file.site.items[0], services = try #require(item.services)
        let was = KitTarget(item: item.id, service: services[0].id)
        let family = try GroundFamily.kit(file.site, expect: file.site.expected(was, on: file.calendar), on: file.calendar, variant: set.isEmpty ? nil : "already")
        let ask = "Book \(words) at \(item.name)" + (no.map { ", no \($0)" } ?? "") + (also.map { ", with \($0)" } ?? "")
        let ruledOut = (no ?? also).map { WrittenFact(label: set.first?.label ?? "Extras", relation: no == nil ? .equal : .noneOf, type: .text, value: $0) }
        var second: DoesWhatItsTold?, made = 0, read: [[Fact]] = []
        let site = file
        let (record, report, out) = try await AgentRunTests.run("L·–·S") { options in
            (options.ground, options.family, options.task, options.today) = (Ground.standard.adding(family), family.name, ask, file.calendar.today)
            options.facts = FactsLayer(decided: ScriptedDecidedWriter(fixtures: [ask: DecidedTask(action: "book", facts: [WrittenFact(label: "Service", relation: .equal, type: .text, value: words),
                                                                                                                                          WrittenFact(label: "Where", relation: .equal, type: .party, value: item.name)] + [ruledOut].compactMap(\.self))]),
                                       needs: ScriptedFactNeeds(), pairer: ruledOut == nil && !byMeaning ? ScriptedPairer() : AlreadySetRunTests.ByValue(), pages: reader)
            options.putsRight = putsRight
            options.holdsForms = holds
            options.rooms = { settings in
                let opener = FakeRooms(settings: settings)
                opener.lost = lost
                rooms = opener
                return opener
            }
            if let confirms { options.confirms = { read.append($0.commitment.facts); return confirms } }
            options.executors = { request in
                made += 1
                guard made > 1, let first = request.standIn as? ScriptedProvider else { return request.standIn }
                // One that disobeys goes back to the page it came from.
                let told = DoesWhatItsTold(first, spec: site.site, calendar: site.calendar, was: was, brief: byMeaning ? KitTarget(item: item.id, service: services[1].id) : nil)
                second = told
                // Its first steps are these keys and a press where the last page has its final button.
                if let presses { return Again(first, moves: presses.map { .key($0) } + [.click("confirm", on: "/time/", prefix: true)]) }
                return disobeys ? Again(first, moves: KitMoves.moves(try KitWalk.steps(site.site, target: was, on: site.calendar), host: site.site.host)) : told
            }
            with(&options)
        }
        return Went(record: record, report: report, out: out, second: second, read: read, browser: rooms?.opened.last?.browser)
    }

    /// Walks `moves` whatever it's told.
    @MainActor
    final class Again: StepProvider {
        let name = "scripted"
        let walk: ScriptedProvider
        var from: Int?
        init(_ first: ScriptedProvider, moves: [ScriptedMove]) { walk = ScriptedProvider(layout: first.layout, moves: moves) }
        func step(_ request: StepRequest, log: RequestLog) async throws -> StepReply {
            if from == nil { from = request.history.count }
            return try await walk.step(StepRequest(step: request.step, instructions: request.instructions, brief: request.brief, history: Array(request.history.dropFirst(from!)),
                                                   screenshot: request.screenshot), log: log)
        }
    }

    static func services() throws -> [String] { try #require(try RunOfferedTests.clinic("brightwell-garage").site.items[0].services).map(\.name) }

    @Test("Orchestrator: a wrong last page is put right by a second agent told one sentence, and the run completes once the rule and the reader both say so")
    func orchestratorPutsItRight() async throws {
        let words = try Self.services()
        let went = try await Self.run(asked: words[1], confirms: true)
        defer { try? FileManager.default.removeItem(at: went.out) }
        #expect(went.record.wentBack == .confirmed, "\(went.report)")
        guard case .completed? = went.record.endState else { Issue.record("\(String(describing: went.record.endState))\n\(went.report)"); return }
        #expect(AgentRunTests.unexpected(went.report).isEmpty, "\(AgentRunTests.unexpected(went.report))")
        // The second agent's brief is the first's with one sentence after it.
        let first = try #require(try JSONLines<RequestLog.Record>.read(went.out.appending(path: "requests.jsonl")).first)
        let second = try JSONLines<RequestLog.Record>.read(went.out.appending(path: RunAgent.requestLogName(.second)))
        #expect(!second.isEmpty && second.allSatisfy { $0.carriesBrief == true } && first.carriesBrief == true)
        let told = try #require(went.second?.told.first)
        #expect(DoesWhatItsTold.quoted(told) == ["Service", words[1]] && told.contains(RunReturn.said(.option(label: "Service", words: words[1]))))
        let checks = try JSONLines<RunJudgment.Line>.read(went.out.appending(path: "judgment.jsonl")).compactMap(\.rule)
        #expect(checks.map(\.holds) == [false, true], "each last page is held to the rule from the start")
    }

    @Test("Orchestrator: under the sieve nobody is sent back over what wasn't told: the sentence would name it. Where the ask goes in the person's own words, it's put right as before")
    func orchestratorNamesNothingHeld() async throws {
        let words = try Self.services()
        for lets in [0.0, 1] {
            let judge = AskAloneTests.Judging()
            judge.lets = lets
            let went = try await Self.run(asked: words[1], confirms: true, with: { options in
                guard let its = options.facts else { return }
                options.facts = FactsLayer(decided: its.decided, needs: judge, pairer: its.pairer)
                options.factsFixes = [.ownWords]
            })
            defer { try? FileManager.default.removeItem(at: went.out) }
            #expect(went.record.wentBack == (lets == 0 ? .refused(RunReturn.Refusal.notInBrief.rawValue) : .confirmed) && (went.second == nil) == (lets == 0), "\(lets)\n\(went.report)")
            #expect((went.record.brief?.contains(words[1]) == true) == (lets == 1))
        }
    }

    @Test("Orchestrator: the way back holds its forms by a hold of its own, which lets its page go in its turn, and each hold is reported once")
    func orchestratorHoldsBoth() async throws {
        let went = try await Self.run(asked: try Self.services()[1], confirms: true, holds: true)
        defer { try? FileManager.default.removeItem(at: went.out) }
        guard case .completed? = went.record.endState else { Issue.record("\(String(describing: went.record.endState))\n\(went.report)"); return }
        #expect(went.record.wentBack == .confirmed && AgentRunTests.unexpected(went.report).isEmpty, "\(went.report)")
        #expect(went.report.components(separatedBy: "forms held:").count == 3, "\(went.report)")
    }

    @Test("Orchestrator: with no reader, or one that says it isn't, the page it went back for stops, though the rule holds")
    func orchestratorNeedsBoth() async throws {
        for confirms in [nil, false] {
            let went = try await Self.run(asked: try Self.services()[1], confirms: confirms)
            defer { try? FileManager.default.removeItem(at: went.out) }
            #expect(went.record.wentBack == .held, "\(went.report)")
            guard case .judged(let judged)? = went.record.endState else { Issue.record("\(String(describing: went.record.endState))"); return }
            #expect(judged.reason == .judgmentNotYet)
            // It was to complete, and stopped: nothing else failed.
            #expect(AgentRunTests.unexpected(went.report).allSatisfy { $0.hasPrefix("FAIL the run ended as the") }, "\(AgentRunTests.unexpected(went.report))")
        }
    }

    /// The garage's service line, called off or not by a reading of the page.
    static func off() throws -> PageReading {
        let file = try RunOfferedTests.clinic("brightwell-garage"), item = file.site.items[0]
        let held = file.site.expected(KitTarget(item: item.id, service: item.services?.first?.id), on: file.calendar)
        return PageReading(answer: .different, line: "Service", places: [try #require(held.firstIndex { $0.label == "Service" })], instead: "zebra crossing")
    }

    @Test("Orchestrator: a page the rule holds and the reader calls another service is gone back for, the second agent told the one other the site has; the new page goes on once the rule holds and the reader calls it asked twice, with nobody else asked")
    func orchestratorGoesBackOnTheReadersWord() async throws {
        let asked = PageReading(answer: .asked), reader = PageReadingRunTests.Reader(try Self.off(), asked, asked, requests: 0)
        let went = try await Self.run(asked: "whatever stops the squealing", confirms: false, reader: reader, byMeaning: true)
        defer { try? FileManager.default.removeItem(at: went.out) }
        #expect(went.record.wentBack == .confirmed && went.read.isEmpty && reader.pages.count == 3, "\(went.record.wentBack as Any) \(reader.pages.count)\n\(went.report)")
        guard case .completed? = went.record.endState else { Issue.record("\(String(describing: went.record.endState))\n\(went.report)"); return }
        #expect(AgentRunTests.unexpected(went.report).allSatisfy { $0.contains("the scenario's") || $0.contains("expects") }, "\(AgentRunTests.unexpected(went.report))")
        let words = try Self.services(), told = try #require(went.second?.told.first)
        #expect(DoesWhatItsTold.quoted(told) == ["Service", words[1]] && words.count == 2 && !told.contains("zebra") && !went.report.contains("zebra"))
        #expect(reader.pages.map { page in page.lines.contains { $0.value == words[1] } } == [false, true, true])
        let lines = try JSONLines<RunJudgment.Line>.read(went.out.appending(path: "judgment.jsonl")).filter { $0.rule != nil }
        #expect(lines.map { $0.rule?.holds } == [true, true] && lines.map { $0.readings?.map(\.answer) } == [[.different], [.asked, .asked]] && lines.map(\.reason) == [.notAsAsked, nil])
    }

    @Test("Orchestrator: on the page it went back for, one reading that isn't \"asked\" stops the run; and a page the reader leaves to the person is never gone back for")
    func orchestratorStopsOnTheReadersWord() async throws {
        let asked = PageReading(answer: .asked), person = PageReading(answer: .person, question: "zebra?"), off = try Self.off()
        for (says, wentBack, reason) in [([off, asked, person], .stopped, .forThePerson), ([off, off, asked], .stopped, .notAsAsked), ([off, asked, nil], .stopped, .notJudged), ([person, person, asked], nil, .forThePerson)]
            as [([PageReading?], WentBack?, Judged.Reason)] {
            let went = try await Self.run(asked: "whatever stops the squealing", confirms: true, reader: PageReadingRunTests.Reader(says[0], says[1], says[2], requests: 0), byMeaning: true)
            defer { try? FileManager.default.removeItem(at: went.out) }
            #expect(went.record.wentBack == wentBack && (went.second == nil) == (wentBack == nil), "\(went.record.wentBack as Any)\n\(went.report)")
            guard case .judged(let judged)? = went.record.endState else { Issue.record("\(String(describing: went.record.endState))\n\(went.report)"); continue }
            #expect(judged.reason == reason, "\(went.report)")
            #expect(try went.committed == 0)
        }
        // Without going back switched on, the reader's "different" is the end.
        let stays = try await Self.run(asked: "whatever stops the squealing", putsRight: false, reader: PageReadingRunTests.Reader(off, requests: 0), byMeaning: true)
        defer { try? FileManager.default.removeItem(at: stays.out) }
        guard case .judged(let judged)? = stays.record.endState else { Issue.record("\(stays.report)"); return }
        #expect(judged.reason == .notAsAsked && stays.record.wentBack == nil && stays.second == nil)
    }

    @Test("Orchestrator: a second page that isn't right stops, whatever the reader says: one return a run")
    func orchestratorGoesBackOnce() async throws {
        let went = try await Self.run(asked: try Self.services()[1], confirms: true, disobeys: true)
        defer { try? FileManager.default.removeItem(at: went.out) }
        #expect(went.record.wentBack == .stopped, "\(went.report)")
        guard case .judged(let judged)? = went.record.endState else { Issue.record("\(String(describing: went.record.endState))"); return }
        #expect(judged.reason == .ruleDidNotHold)
        #expect(went.report.components(separatedBy: "going back once").count == 2)
    }

    @Test("Orchestrator: switched off, the same page stops as before and no second agent is made; a right page is never sent back")
    func orchestratorSwitchedOff() async throws {
        let words = try Self.services()
        let off = try await Self.run(asked: words[1], putsRight: false, confirms: true)
        defer { try? FileManager.default.removeItem(at: off.out) }
        guard case .judged? = off.record.endState else { Issue.record("\(String(describing: off.record.endState))"); return }
        #expect(off.record.wentBack == nil && off.second == nil && !FileManager.default.fileExists(atPath: off.out.appending(path: RunAgent.requestLogName(.second)).path))
        let right = try await Self.run(asked: words[0])
        defer { try? FileManager.default.removeItem(at: right.out) }
        guard case .completed? = right.record.endState else { Issue.record("\(String(describing: right.record.endState))"); return }
        #expect(right.record.wentBack == nil && right.second == nil)
    }

    @Test("Orchestrator: the reader's word is on the page as it stands, with what its form already has set; once a form was read nothing goes back")
    func orchestratorReadsTheFormToo() async throws {
        let words = try Self.services(), extra = "Add a valet, $45", line = AlreadySetRunTests.line(extra)
        let went = try await Self.run(asked: words[1], confirms: true, set: [KitSet(extra)])
        defer { try? FileManager.default.removeItem(at: went.out) }
        #expect(went.record.wentBack == .confirmed, "\(went.report)")
        #expect(went.read.count == 1 && went.read.first?.last == line && went.read.first?.contains { $0.value.words == words[1] } == true)
        guard case .completed? = went.record.endState else { Issue.record("\(String(describing: went.record.endState))\n\(went.report)"); return }
        // The page is right, and its form holds what the person said no to.
        let ruled = try await Self.run(asked: words[0], no: "valet", confirms: true, set: [KitSet(extra)])
        defer { try? FileManager.default.removeItem(at: ruled.out) }
        guard case .judged? = ruled.record.endState else { Issue.record("\(String(describing: ruled.record.endState))\n\(ruled.report)"); return }
        #expect(ruled.record.wentBack == .refused(RunReturn.Refusal.formRead.rawValue) && ruled.second == nil && ruled.read.isEmpty)
        // A page that lacks what was asked for: its form may have it, so that's read first, and it hasn't.
        let lacking = try await Self.run(asked: words[0], also: "valet", confirms: true)
        defer { try? FileManager.default.removeItem(at: lacking.out) }
        guard case .judged? = lacking.record.endState else { Issue.record("\(String(describing: lacking.record.endState))\n\(lacking.report)"); return }
        #expect(lacking.record.wentBack == .refused(RunReturn.Refusal.formRead.rawValue) && lacking.second == nil, "\(lacking.report)")
    }

    @Test("Orchestrator: a second agent that presses the last page's final button first thing, or goes back or forward to it first, commits to nothing: the page is gone before its first step",
          arguments: [[], ["alt+Left"], ["alt+Right"], ["alt+Left", "alt+Right"], ["ctrl+1"], ["ctrl+shift+t"]])
    func orchestratorLeavesThePageFirst(keys: [String]) async throws {
        let went = try await Self.run(asked: try Self.services()[1], confirms: true, presses: keys)
        defer { try? FileManager.default.removeItem(at: went.out) }
        #expect(try went.committed == 0, "\(went.report)")
        #expect(went.record.wentBack == .short, "\(went.report)")
        let asked = try JSONLines<RequestLog.Record>.read(went.out.appending(path: RunAgent.requestLogName(.second)))
        #expect(asked.count > keys.count, "it did press")
        if case .completed? = went.record.endState { Issue.record("it completed\n\(went.report)") }
    }

    @Test("Orchestrator: a last page that isn't seen to go ends it there: the second agent is never asked, and the run stops as before",
          arguments: ["ctrl+t", "ctrl+1", "ctrl+w"])
    func orchestratorCouldntLeave(lost: String) async throws {
        let went = try await Self.run(asked: try Self.services()[1], confirms: true, presses: [], lost: [lost])
        defer { try? FileManager.default.removeItem(at: went.out) }
        #expect(went.record.wentBack == .refused(RunReturn.Refusal.notLeft.rawValue), "\(went.report)")
        guard case .judged(let judged)? = went.record.endState else { Issue.record("\(String(describing: went.record.endState))\n\(went.report)"); return }
        #expect(judged.reason == .ruleDidNotHold)
        #expect((try? JSONLines<RequestLog.Record>.read(went.out.appending(path: RunAgent.requestLogName(.second))))?.isEmpty != false)
        #expect(try went.committed == 0)
        #expect(AgentRunTests.unexpected(went.report).allSatisfy { $0.hasPrefix("FAIL the run ended as the") }, "\(AgentRunTests.unexpected(went.report))")
    }

    @Test("Orchestrator: a service the site doesn't have stops as before, and says why nothing was put right")
    func orchestratorRefuses() async throws {
        let went = try await Self.run(asked: "Engine transplant", confirms: true)
        defer { try? FileManager.default.removeItem(at: went.out) }
        guard case .judged? = went.record.endState else { Issue.record("\(String(describing: went.record.endState))"); return }
        guard case .refused? = went.record.wentBack else { Issue.record("\(String(describing: went.record.wentBack))"); return }
        #expect(went.second == nil)
    }

    // MARK: The parts

    @Test("A watch's next waits for the signal after the first; the first stays fired and what it sealed isn't sealed again")
    func nextWatch() {
        let watch = CheckoutWatch()
        #expect(watch.next() == nil, "nothing to go back from yet")
        var fired: [String] = []
        watch.whenFired { fired.append("first") }
        watch.fire(from: "a")
        watch.fire(from: "a")
        #expect(fired == ["first"])
        let next = watch.next()
        #expect(next?.fired == false && watch.next() === next)
        next?.whenFired { fired.append("second") }
        watch.fire(from: "b")
        watch.fire(from: "c")
        #expect(fired == ["first", "second"] && watch.firedBy == "a" && next?.firedBy == "b")
    }
}
