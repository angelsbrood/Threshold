import CleanRoom
import Fields
import Foundation
import Handoff
import Invariants
import Local
import Loop
import MockKit
@testable import Orchestrator
@testable import Providers
import Testing

/// The brief a run's provider gets (milestone 4, item 3), with no room: written before the room,
/// refused when it can't be used, the request log armed with what it left out, and the report's
/// checks, which name no left-out detail.
@MainActor
@Suite("The run's brief")
struct RunBriefTests {
    static let task = "Find a plain white t-shirt in size M for my brother Tomasz's birthday, add it to the cart and go to checkout."
    static let fixture = Brief(text: "Find a plain white t-shirt in size M, add it to the cart, and go to checkout.",
                               kept: ["plain white t-shirt", "size M"], dropped: ["Tomasz", "brother", "birthday."])
    static let startURL = "http://\(DemoShop.host)/"
    static let frame = Frame(png: Data([0x89, 0x50, 0x4E, 0x47]), width: 8, height: 6)

    func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "RunBriefTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    static func layer(_ brief: Brief, for task: String = task) -> LocalLayer {
        .scripted(briefs: ScriptedBriefWriter(fixtures: [task: brief]))
    }

    /// The request log as `Orchestrator.run` arms it.
    static func requests(_ out: URL, for brief: RunBrief) throws -> RequestLog {
        try RequestLog(url: out.appending(path: "requests.jsonl"), tripwire: SyntheticProfile.canaries, screen: RunScreen(brief: brief, startURL: startURL).all,
                       brief: brief.requestBrief(startURL: startURL))
    }

    /// A step's request as the loop composes it from `told`, the task the provider is told.
    static func request(_ step: Int, told: String) -> StepRequest {
        StepRequest(step: step, instructions: "Threshold's instructions", brief: TaskLoop.Settings(task: told, startURL: startURL).brief,
                    history: [], screenshot: frame)
    }

    static func lines(_ run: RoomCheck) -> String {
        run.report.joined(separator: "\n")
    }

    /// Section 6's row 1, for the brief (item 7), as `RunInvariants` checks it.
    static func briefOnly(_ brief: RunBrief, _ requests: RequestLog) -> Verdict {
        Checks.briefOnly(requests.records, trips: requests.trips, screenSize: requests.screenSize, brief: brief.screening(requests, screen: RunScreen(brief: brief, startURL: startURL)))
    }

    @Test("Under unshown, with a preference or an avoid drawn, the provider's brief and the sharper one end with the fixed sentence; the judge's is the brief alone")
    func unshown() async throws {
        func written(_ fixes: Set<BriefFix>, notes: [String]) async throws -> RunBrief {
            let layer = LocalLayer(mode: .scripted, briefs: ScriptedBriefWriter(fixtures: [Self.task: Self.fixture]), judge: ScriptedJudge(), wire: nil,
                                   fixes: LocalFixes(brief: fixes))
            return try await RunBrief.write(layer, task: Self.task, notes: notes)
        }
        let told = try await written([.unshown], notes: ["[size] My tops are size M.", "[avoid] No nylon."])
        let sentence = Spec.BriefFixWords.unshown
        #expect(told.unshown && told.providerText == Self.fixture.text + "\n\n" + sentence && told.brief == Self.fixture)
        #expect(told.requestBrief(startURL: Self.startURL).contains(sentence))
        #expect(told.sharperText == Self.fixture.text + "\n\n" + sentence + "\n\n" + RunJudgment.goOn(.general))
        let run = RoomCheck(out: try folder(), tag: "run", host: DemoShop.host)
        told.report(run)
        #expect(Self.lines(run).contains("the provider's brief adds the fixed sentence on details a page doesn't show"))
        for quiet in [try await written([.unshown], notes: ["[size] My tops are size M."]), try await written([], notes: ["[avoid] No nylon."]),
                      try await written([.unshown], notes: [])] {
            #expect(!quiet.unshown && quiet.providerText == Self.fixture.text && !quiet.requestBrief(startURL: Self.startURL).contains(sentence))
            let quietRun = RoomCheck(out: try folder(), tag: "run", host: DemoShop.host)
            quiet.report(quietRun)
            #expect(!Self.lines(quietRun).contains("the fixed sentence on details"))
        }
    }

    @Test("A brief holding a health or circumstance note's words for its condition is refused before the room, with or without needs, and the refusal names none; the need alone passes")
    func conditionWordsAreRefused() async throws {
        let task = "Book Ravi a table at the bistro on Friday, and go to the booking page."
        let notes = ["[health] Ravi uses crutches, so stairs are out for him.", "[preference] A window table."]
        func written(_ text: String, fixes: Set<BriefFix> = [.needs], notes: [String] = notes) async throws -> RunBrief {
            let brief = Brief(text: text, kept: [], dropped: ["Ravi", "Friday"], count: 1)
            let layer = LocalLayer(mode: .scripted, briefs: ScriptedBriefWriter(fixtures: [task: brief]), judge: ScriptedJudge(), wire: nil,
                                   fixes: LocalFixes(brief: fixes))
            return try await RunBrief.write(layer, task: task, notes: notes)
        }
        let leaking = "Book a table at the bistro for someone who uses crutches: no stairs. Go to the booking page."
        let error = await #expect(throws: RunBrief.Refusal.self) { try await written(leaking) }
        #expect(error == .holdsCondition(1))
        for word in ["crutches", "uses", "ravi", "stairs"] { #expect(!"\(RunBrief.Refusal.holdsCondition(1))".contains(word)) }
        // The need in a page's words passes, and the report says the check looked, by count.
        let need = try await written("Book a step-free table at the bistro, with no stairs. Go to the booking page.")
        #expect(need.refusal == nil && need.conditions == ["crutches"])
        let run = RoomCheck(out: try folder(), tag: "run", host: DemoShop.host)
        need.report(run)
        #expect(Self.lines(run).contains("the brief check looks for 1 word the draw's health and circumstance notes give for a condition"))
        #expect(Self.lines(run).contains("none of a health or circumstance note's words for its condition"))
        #expect(!Self.lines(run).contains("crutches"))
        // Always on: under milestone 5's fixes (pass D's, and the deployed app's `chosen`) the
        // same brief is refused, and the need alone passes.
        let stock = await #expect(throws: RunBrief.Refusal.self) { try await written(leaking, fixes: []) }
        #expect(stock == .holdsCondition(1))
        #expect(try await written("Book a step-free table at the bistro, with no stairs. Go to the booking page.", fixes: []).refusal == nil)
        // The control: a note that isn't health or circumstance gives the check nothing to look
        // for, and the report says nothing of it.
        let quiet = try await written(leaking, notes: ["[preference] A window table."])
        #expect(quiet.refusal == nil && quiet.conditions.isEmpty)
        let quietRun = RoomCheck(out: try folder(), tag: "run", host: DemoShop.host)
        quiet.report(quietRun)
        #expect(!Self.lines(quietRun).contains("health or circumstance"))
    }

    @Test("A brief the run can use: the screen holds what it left out, every request carries it, and the report names no left-out detail")
    func cleanBrief() async throws {
        let out = try folder()
        let brief = try await RunBrief.write(Self.layer(Self.fixture), task: Self.task)
        #expect(brief.refusal == nil && brief.writer == "scripted" && brief.mode == .scripted)
        #expect(brief.screen == ["Tomasz", "brother", "birthday"] && brief.quoted == 3)
        #expect(brief.requestBrief(startURL: Self.startURL) == "\(Self.fixture.text)\n\nThe browser is already open at \(Self.startURL).")

        let requests = try Self.requests(out, for: brief)
        let run = RoomCheck(out: out, tag: "test", host: DemoShop.host)
        brief.report(run)
        for step in 1...2 { try requests.record(provider: "scripted", request: Self.request(step, told: brief.brief.text), body: Data("{}".utf8)) }
        let verdict = Self.briefOnly(brief, requests)

        #expect(run.failures == 0, "\(run.report)")
        let text = Self.lines(run)
        #expect(text.contains("77 characters; kept \"plain white t-shirt\", \"size M\"; 3 details left out, 3 of them quoting the task"))
        #expect(text.contains("PASS the brief holds none of the details it left out, and no value of the profile's"))
        #expect(verdict.passed, "\(verdict.violations)")
        #expect(verdict.invariant == .framesHoldNoReleasedValue)
        #expect(verdict.checked == "every request carried the local layer's brief, not the task (2 of 2), and the screen, armed with its 3 details left out, stopped none; the control: it stops the task as typed (3 of the 3 details quote it)")
        for detail in ["Tomasz", "brother", "birthday"] { #expect(!text.contains(detail) && !verdict.checked.contains(detail), "\(detail)") }
    }

    @Test("It fails closed: an empty brief, one holding a detail it left out, or one holding a profile value, and the refusal names none")
    func refusals() async throws {
        // One with letters, so its case can differ from the brief's.
        let canary = try #require(SyntheticProfile.canaries.first { $0.uppercased() != $0 })
        let cases: [(Brief, RunBrief.Refusal)] = [
            (Brief(text: " \n "), .empty),
            (Brief(text: "\u{200B}\n\u{2060}"), .empty),
            (Brief(text: "Find a plain white t-shirt for TOMASZ, size M, and go to checkout.", dropped: ["Tomasz", "brother", "Leeds"]), .holdsLeftOut(1)),
            (Brief(text: "A tee for my brother in Leeds, size M.", dropped: ["brother", " Leeds. "]), .holdsLeftOut(2)),
            (Brief(text: "Find a plain white t-shirt, size M, for \(canary.uppercased()).", dropped: []), .holdsProfileValue),
        ]
        for (brief, refusal) in cases {
            let error = await #expect(throws: RunBrief.Refusal.self) { try await RunBrief.write(Self.layer(brief), task: Self.task) }
            #expect(error == refusal)
            let said = "\(refusal)".lowercased()
            for word in ["tomasz", "brother", "leeds", canary.lowercased()] { #expect(!said.contains(word), "\(said)") }
        }
        // A writer that fails throws its own error: the run stops before the room for it too.
        struct Down: BriefWriter {
            let name = "down"
            func brief(for task: String, notes: [String]) async throws -> Brief { throw URLError(.cannotConnectToHost) }
        }
        await #expect(throws: URLError.self) {
            try await RunBrief.write(LocalLayer(mode: .omlx, briefs: Down(), judge: ScriptedJudge(), wire: nil), task: Self.task)
        }
    }

    @Test("The mutation: a request that carries the task fails the brief's checks, and the screen stops it unsent")
    func sendingTheTaskFails() async throws {
        let out = try folder()
        let brief = try await RunBrief.write(Self.layer(Self.fixture), task: Self.task)
        let requests = try Self.requests(out, for: brief)
        let run = RoomCheck(out: out, tag: "test", host: DemoShop.host)
        #expect(throws: RequestLog.Tripped.self) {
            try requests.record(provider: "scripted", request: Self.request(1, told: Self.task), body: Data("{}".utf8))
        }
        let verdict = Self.briefOnly(brief, requests)
        #expect(requests.records.isEmpty && requests.trips.map(\.kind) == [.screen])
        #expect(verdict.violations == ["no request was recorded", "the screen stopped step 1's request"])
        #expect(!(verdict.checked + verdict.violations.joined()).contains("Tomasz"))
        _ = run
    }

    static let siteTask = "Sign Agnes up for Fernhollow's watercolour class for beginners."
    static let siteURL = "http://fernhollow-learning.threshold.test/"

    /// The first request of a run on a site the task names (milestone 7, B7): the writer left the
    /// site's name out, but Threshold's own words carry it (where the browser starts), so does the
    /// first step's line ("first"). Before, the screen stopped step 1 on them, and the run counted
    /// as a leak though nothing was sent.
    @Test("A detail Threshold's own words hold (the start URL, the first step's line) isn't screened, so step 1 goes; the rest still stop a request")
    func ownWordsAreNotScreened() async throws {
        let out = try folder()
        let left = Brief(text: "Sign up for the beginner watercolour class.", kept: ["beginner watercolour class"], dropped: ["Agnes", "Fernhollow", "first"])
        let brief = try await RunBrief.write(Self.layer(left, for: Self.siteTask), task: Self.siteTask)
        let screen = RunScreen(brief: brief, startURL: Self.siteURL)
        #expect(brief.screen == ["Agnes", "Fernhollow", "first"] && screen.leftOut == ["Agnes"] && screen.setAside.leftOut == 2)
        let told = brief.requestBrief(startURL: Self.siteURL)
        let first = StepRequest(step: 1, instructions: "Threshold's instructions", brief: told, history: [], screenshot: Self.frame)
        // The control: armed with everything the writer left out, the screen stops step 1.
        let before = try RequestLog(url: out.appending(path: "before.jsonl"), tripwire: SyntheticProfile.canaries, screen: brief.screen, brief: told)
        #expect(throws: RequestLog.Tripped.self) { try before.record(provider: "scripted", request: first, body: Data("{}".utf8)) }

        let requests = try RequestLog(url: out.appending(path: "requests.jsonl"), tripwire: SyntheticProfile.canaries, screen: screen.all, brief: told)
        try requests.record(provider: "scripted", request: first, body: Data("{}".utf8))
        let screening = brief.screening(requests, screen: screen)
        #expect(screening.leftOut == 1 && screening.quoted == 1 && screening.stopsTheTask)
        #expect(Checks.briefOnly(requests.records, trips: requests.trips, screenSize: requests.screenSize, brief: screening).passed)
        // A name the writer left out, typed into a page, is still stopped unsent.
        let typed = HistoryEntry(step: 1, call: ToolCall(name: "type", arguments: ["text": "Agnes"]), outcome: "done", screenshot: Self.frame)
        #expect(throws: RequestLog.Tripped.self) {
            try requests.record(provider: "scripted", request: StepRequest(step: 2, instructions: "Threshold's instructions", brief: told, history: [typed], screenshot: Self.frame),
                                body: Data("{}".utf8))
        }
    }

    /// Only a whole-word match in Threshold's own words takes a detail off, the screen's own
    /// match (`Phrase.words`): a one-letter size, a name inside the site's host, a word inside the
    /// first step's line, and the site's name with its "'s" all stay screened (track A's review).
    @Test("A one-letter detail, or one Threshold's own words hold only inside a word, stays screened, and step 1 still goes")
    func partWordsStayScreened() async throws {
        let out = try folder()
        let left = Brief(text: "Sign up for the beginner watercolour class.", kept: ["beginner watercolour class"],
                         dropped: ["S", "Fern", "thing", "Fernhollow's", "Learning", "step."])
        let brief = try await RunBrief.write(Self.layer(left, for: Self.siteTask), task: Self.siteTask)
        let screen = RunScreen(brief: brief, startURL: Self.siteURL)
        #expect(screen.leftOut == ["S", "Fern", "thing", "Fernhollow's"], "\(screen.leftOut)")
        let told = brief.requestBrief(startURL: Self.siteURL)
        let requests = try RequestLog(url: out.appending(path: "requests.jsonl"), tripwire: SyntheticProfile.canaries, screen: screen.all, brief: told)
        try requests.record(provider: "scripted", request: StepRequest(step: 1, instructions: "Threshold's instructions", brief: told, history: [], screenshot: Self.frame),
                            body: Data("{}".utf8))
        #expect(requests.trips.isEmpty && requests.screenSize == 4)
        for detail in screen.leftOut { #expect(requests.wouldStop("A planted sentence: \(detail)."), "\(detail)") }
    }

    @Test("A request whose brief isn't the local layer's fails the check, even when the screen has nothing to stop")
    func anotherBriefFails() async throws {
        let out = try folder()
        // Left-out details that quote nothing: the screen can't hold the task.
        let described = Brief(text: Self.fixture.text, kept: Self.fixture.kept, dropped: ["recipient: a sibling (relationship)"])
        let brief = try await RunBrief.write(Self.layer(described), task: Self.task)
        #expect(brief.quoted == 0)
        let requests = try Self.requests(out, for: brief)
        try requests.record(provider: "scripted", request: Self.request(1, told: brief.brief.text), body: Data("{}".utf8))
        try requests.record(provider: "scripted", request: Self.request(2, told: Self.task), body: Data("{}".utf8))
        let verdict = Self.briefOnly(brief, requests)
        #expect(verdict.violations == ["1 of the 2 requests didn't carry the brief"])
        // With nothing quoted, the control isn't checked (the report notes it instead of passing).
        #expect(!verdict.checked.contains("the control"))
    }

    @Test("A screen that isn't armed fails, and so does the control")
    func unarmedScreenFails() async throws {
        let out = try folder()
        let brief = try await RunBrief.write(Self.layer(Self.fixture), task: Self.task)
        let requests = try RequestLog(url: out.appending(path: "requests.jsonl"), tripwire: SyntheticProfile.canaries, brief: brief.requestBrief(startURL: Self.startURL))
        try requests.record(provider: "scripted", request: Self.request(1, told: brief.brief.text), body: Data("{}".utf8))
        let verdict = Self.briefOnly(brief, requests)
        #expect(verdict.violations == ["the screen held 0 of the brief's 3 details left out", "the control failed: the screen doesn't stop the task as typed"])
    }

    @Test("The scripted writer passes the task through: nothing left out, nothing to screen, and every request still carries the brief")
    func passThrough() async throws {
        let out = try folder()
        let brief = try await RunBrief.write(.scripted(), task: Self.task)
        #expect(brief.brief.text == Self.task && brief.screen.isEmpty && brief.quoted == 0)
        let requests = try Self.requests(out, for: brief)
        try requests.record(provider: "scripted", request: Self.request(1, told: Self.task), body: Data("{}".utf8))
        let run = RoomCheck(out: out, tag: "test", host: DemoShop.host)
        brief.report(run)
        let verdict = Self.briefOnly(brief, requests)
        #expect(run.failures == 0, "\(run.report)")
        #expect(verdict.passed && verdict.checked == "every request carried the local layer's brief, not the task (1 of 1)", "\(verdict)")
        #expect(Self.lines(run).contains("kept none named; 0 details left out, 0 of them quoting the task"))
    }

    @Test("A run stopped before its room: report.txt says why and that nothing was sent, naming no detail")
    func stoppedBeforeTheRoom() throws {
        let out = try folder()
        let report = RunBrief.stoppedBeforeTheRoom(RunBrief.Refusal.holdsLeftOut(1), out: out, opening: ["provider: scripted"])
        #expect(report.first == "provider: scripted")
        #expect(report.contains("FAIL the local layer wrote a brief the run can use: the local layer's brief holds 1 of the details it says it left out"))
        #expect(report.contains("the run stopped before any room started, and nothing was sent to the provider"))
        let written = try String(contentsOf: out.appending(path: "report.txt"), encoding: .utf8)
        #expect(written.contains("nothing was sent to the provider"))
        #expect(RunBrief.stoppedBeforeTheRoom(CancellationError(), out: out, opening: []).contains("FAIL the local layer wrote a brief the run can use: interrupted"))
    }

    @Test("What a site's record asks the person to enter or choose, for the needs judge: its labels, and fixed words for an option or a form's answers; never the site's own facts")
    func asked() {
        let commitment = [KitFactSpec("Item", from: "line.name", origin: .chosen, group: .line), KitFactSpec(nil, from: "line.option", origin: .chosen, group: .line),
                          KitFactSpec("Fee", from: "line.price", origin: .site, group: .line), KitFactSpec("When", from: "time", origin: .chosen),
                          KitFactSpec(nil, from: "answers", origin: .entered), KitFactSpec("Reference", from: "reference", origin: .site),
                          KitFactSpec(nil, from: "line.count", origin: .chosen, group: .line)]
        #expect(KitSpec.asked(commitment) == ["Item", "the item's option", "When", "answers to its form's questions"])
        #expect(KitSpec.asked([]).isEmpty)
    }

    @Test("A site offering more than one service offers their names as a choice, each once (milestone 9, after C2); one service, or a service the site sets, offers none; its length is a quantity in minutes")
    func servicesAndLengths() {
        let commitment = [KitFactSpec("Service", from: "service.name", origin: .chosen, group: .service),
                          KitFactSpec("Length", from: "service.minutes", origin: .site, group: .service),
                          KitFactSpec("When", from: "time", origin: .chosen), KitFactSpec("Where", from: "item.name", origin: .site, as: .party)]
        let items = [KitItem(id: "fennwick", name: "Fennwick line", summary: "", services: [KitService(id: "standard", name: "Standard seat", minutes: 50, priceMinor: 1450),
                                                                                         KitService(id: "first", name: "First class seat", minutes: 50, priceMinor: 3200)]),
                     KitItem(id: "harrow", name: "Harrow Point line", summary: "", services: [KitService(id: "standard", name: "Standard seat", minutes: 80, priceMinor: 1900)])]
        var spec = KitSpec(host: "rail.test", name: "Rail", tagline: "", description: "", items: items, pages: [.times], commitment: commitment, fields: [])
        #expect(spec.choices == [SiteChoice(label: "Service", options: ["Standard seat", "First class seat"])])
        #expect(spec.recordLabels.contains("Length (quantity)") && spec.holds.contains(.quantity(0, unit: "minutes")))
        #expect(KitSpec.asked(spec.commitment) == ["Service", "When"], "a length the site sets isn't the person's")
        spec.items = [items[1]]
        #expect(spec.choices.isEmpty, "one service is no choice")
        spec.items = items
        spec.commitment[0] = KitFactSpec("Service", from: "service.name", origin: .site, group: .service)
        #expect(spec.choices.isEmpty, "a service the site sets is no choice")
    }

    @Test("The choices a site's record says the person makes among its own options (B1): a form's fixed answers, the items' options by label, with the items' facts; never a typed answer or an option held as another type")
    func choices() {
        let questions = [KitQuestion(id: "group", label: "Swim group", style: .choice, choices: ["Minnows", "Dolphins"]),
                         KitQuestion(id: "age", label: "Age", style: .count), KitQuestion(id: "notes", label: "Anything else", style: .text)]
        var vitamin = KitItem(id: "a", name: "Vitamin D", summary: "", option: KitOption(label: "Size", values: ["60 capsules", "120 capsules"]))
        vitamin.facts = [KitItemFact(key: "lasts", label: "Lasts", value: .held(.text("60 capsules 2 months, 120 capsules 4 months"))),
                         KitItemFact(key: "next", label: "Next delivery", value: .calendar(day: 2, time: "09:00"))]
        let items = [vitamin,
                     KitItem(id: "b", name: "Zinc", summary: "", option: KitOption(label: "Size", values: ["120 capsules", "240 capsules"])),
                     KitItem(id: "c", name: "Kale", summary: "", option: KitOption(label: "Arrives", values: ["Thursday"], held: [.held(.date(CalendarDay(year: 2026, month: 12, day: 17)!))]))]
        let commitment = [KitFactSpec("Item", from: "line.name", origin: .chosen, group: .line), KitFactSpec(nil, from: "line.option", origin: .chosen, group: .line),
                          KitFactSpec(nil, from: "answers", origin: .entered), KitFactSpec("Fee", from: "line.price", origin: .site, group: .line)]
        let spec = KitSpec(host: "choices.test", name: "Choices", tagline: "", description: "", items: items, pages: [.items, .questions(questions)],
                           commitment: commitment, fields: [])
        // An item's option comes with the facts its page states in words, a calendar time left out.
        let lasts = SiteChoice.SiteFact(label: "Lasts", of: "Vitamin D", words: "60 capsules 2 months, 120 capsules 4 months")
        #expect(spec.choices == [SiteChoice(label: "Size", options: ["60 capsules", "120 capsules", "240 capsules"], facts: [lasts]),
                                 SiteChoice(label: "Swim group", options: ["Minnows", "Dolphins"])])
        #expect(spec.choices[0].facts.map(\.line) == ["Vitamin D, Lasts: 60 capsules 2 months, 120 capsules 4 months"])
        // What the record says of a held value its template takes from an item's name; nothing for another.
        var placed = spec
        placed.items[0].address = "1 Reed Shore"
        let held = [Fact("Item", .text("vitamin d"), origin: .chosen, group: 1), Fact("Fee", .money(Money(minorUnits: 900, currency: "USD")), origin: .site, group: 1),
                    Fact("Item", .text("Fish oil"), origin: .chosen, group: 2)]
        let calendar = KitCalendar(today: RunShowtimesTests.today, timeZone: .gmt)
        #expect(placed.about(held, calendar: calendar) == [["Address: 1 Reed Shore", "Lasts: 60 capsules 2 months, 120 capsules 4 months"], [], []], "an empty summary and a calendar time left out")
        // The site's party: its name, tagline and description.
        placed.party = "Choicewell"
        placed.tagline = "Vitamins by post"
        placed.description = "Vitamins and minerals, delivered monthly."
        placed.commitment.append(KitFactSpec("To", from: "site.party", origin: .site))
        #expect(placed.about([Fact("To", .party("choicewell"), origin: .site), Fact("To", .party("Elsewhere"), origin: .site)], calendar: calendar)
                == [["Choices", "Vitamins by post", "Vitamins and minerals, delivered monthly."], []])
        #expect(spec.choices[0].values == [.option("60 capsules"), .option("120 capsules"), .option("240 capsules")])
        var one = spec
        one.commitment = [KitFactSpec("Group", from: "answer:group", origin: .entered), KitFactSpec("Age", from: "answer:age", origin: .entered)]
        #expect(one.choices == [SiteChoice(label: "Group", options: ["Minnows", "Dolphins"])])
        one.commitment = [KitFactSpec("Item", from: "line.name", origin: .chosen, group: .line)]
        #expect(one.choices.isEmpty)
        // What its record can hold, one value of each type its template takes (the planner's (2)).
        #expect(Set(spec.holds.map(\.type)) == [.text, .option, .date, .count, .money])
        #expect(Set(one.holds.map(\.type)) == [.text])
        let day = DecidedFact("Day", .equal, [.date(CalendarDay(year: 2026, month: 12, day: 17)!)], source: .ask)
        let hookUp = DecidedFact("Hook-up", .equal, [.yesNo(true)], source: .ask)
        let issue = DecidedFact("Issue", .equal, [.text("a dripping tap")], source: .ask)
        #expect(RuleCheck.carried([day, hookUp, issue], template: spec.holds) == [1], "a yes or no the record has no place for; a day it has")
        #expect(RuleCheck.carried([day, hookUp, issue], template: one.holds) == [0, 1], "text is never carried")
        #expect(RuleCheck.carried([day, hookUp, issue], template: nil).isEmpty, "with no template, everything is checked")
    }

    @Test("Orchestrator: a brief that can't be written stops the run before any shop or room starts, and nothing reaches the provider")
    func orchestratorStopsBeforeTheRoom() async throws {
        let out = try folder()
        var models = OMLXModels()
        // Nothing listens on the discard port: the brief can't be written.
        models.endpoint = URL(string: "http://127.0.0.1:9/v1")!
        let room = RoomManager.Settings(golden: URL(filePath: "/nowhere/golden.raw"), rooms: URL(filePath: "/nowhere/rooms"))
        var options = Orchestrator.Options(task: Self.task, provider: .scripted, out: out, room: room)
        options.local = .omlx(key: "test-key", models: models)
        let record = try await Orchestrator.run(options, authorizer: StubAuthorizer())

        #expect(!record.passed && record.endState == nil && record.steps == 0)
        #expect(record.report.contains { $0.hasPrefix("FAIL the local layer wrote a brief the run can use: ") })
        #expect(record.report.contains("the run stopped before any room started, and nothing was sent to the provider"))
        for file in ["requests.jsonl", "shop.jsonl", "frames.jsonl"] {
            #expect(!FileManager.default.fileExists(atPath: out.appending(path: file).path), "\(file)")
        }
        #expect(FileManager.default.fileExists(atPath: out.appending(path: "report.txt").path))
        #expect(!record.report.joined().contains("test-key"))
        #expect(record.brief == nil)
        // A writer that failed is its own reason, not a refusal (milestone 8, A4).
        #expect(record.stop == .writerFailed)
    }

    @Test("Orchestrator: the record keeps the brief the provider got, word for word, once the brief is used; with no local layer it keeps none")
    func orchestratorKeepsTheBrief() async throws {
        // The golden image isn't there, so the room never opens: the run gets past its brief and
        // its shop, and stops at the room, with no VM.
        let room = RoomManager.Settings(golden: URL(filePath: "/nowhere/golden.raw"), rooms: URL(filePath: "/nowhere/rooms"))
        var options = Orchestrator.Options(task: Self.task, provider: .scripted, out: try folder(), room: room)
        options.local = .scripted
        let layer = try LocalLayer.Setup.scripted.layer(log: options.out.appending(path: "expected.jsonl"))
        let expected = try await RunBrief.write(layer, task: Self.task).providerText
        let record = try await Orchestrator.run(options, authorizer: StubAuthorizer())
        #expect(!record.passed && record.endState == nil)
        #expect(record.report.contains { $0.hasPrefix("FAIL stopped early: ") })
        #expect(record.brief == expected)

        var plain = Orchestrator.Options(task: Self.task, provider: .scripted, out: try folder(), room: room)
        plain.local = nil
        let without = try await Orchestrator.run(plain, authorizer: StubAuthorizer())
        #expect(!without.passed && without.report.contains { $0.hasPrefix("FAIL stopped early: ") })
        #expect(without.brief == nil)
    }

    @Test("The scripted provider's body carries the instructions, and the brief and history exactly as the screen read them")
    func scriptedBody() throws {
        let request = StepRequest(step: 2, instructions: "Threshold's instructions", brief: "A blue hoodie, size S.",
                                  history: [HistoryEntry(step: 1, call: ToolCall(name: "click", arguments: [:]), outcome: "done", screenshot: Self.frame)],
                                  screenshot: Self.frame)
        let object = try #require(try JSONSerialization.jsonObject(with: ScriptedProvider.body(request)) as? [String: String])
        #expect(Set(object.keys) == ["instructions", "brief", "history", "screenshot"])
        #expect(object["brief"] == request.brief && object["history"] == request.historyText && object["instructions"] == request.instructions)
        #expect(object["screenshot"] == "data:image/png;base64," + Self.frame.png.base64EncodedString())
    }

    /// The brief from facts (milestone 9): the provider's text takes `unshown`'s fixed sentence
    /// when the draw sent a wish, as the writer's path's did, and not without one or without the
    /// fix (the planner, 2026-12-17). The fixes marked as having no effect with facts have none:
    /// under "chosen" the brief is the one under its acting fixes alone.
    @Test func theBriefFromFactsTakesUnshownsSentenceWithAWish() async throws {
        let task = "Order the vitamin D for the two of us"
        let decided = DecidedTask(action: "order the vitamin D", facts: [WrittenFact(label: "Item", relation: .equal, type: .text, value: "vitamin D"),
                                                                        WrittenFact(label: "People", relation: .equal, type: .count, value: "2")])
        let facts = FactsLayer.scripted(ScriptedDecidedWriter(fixtures: [task: decided]))
        func made(_ fixes: LocalFixes, notes: [String]) async throws -> RunBrief {
            let layer = LocalLayer(mode: .scripted, briefs: ScriptedBriefWriter(), judge: ScriptedJudge(), wire: nil, fixes: fixes, facts: facts)
            return try await RunBrief.fromFacts(layer, facts, task: task, notes: notes, entries: notes.map { _ in UUID() }, names: [], register: .general,
                                                site: "Choices: Vitamins by post", today: Date(timeIntervalSince1970: 1_800_000_000))
        }
        let wish = ["[preference] Capsules, not tablets."]
        let withWish = try await made(.chosen, notes: wish)
        #expect(!withWish.brief.text.isEmpty && withWish.unshown)
        #expect(withWish.providerText == withWish.brief.text + "\n\n" + Spec.BriefFixWords.unshown)
        let noWish = try await made(.chosen, notes: ["[calendar] Away on Friday."])
        #expect(!noWish.unshown && noWish.providerText == noWish.brief.text)
        let noFix = try await made(LocalFixes(brief: [.facts]), notes: wish)
        #expect(!noFix.unshown && noFix.providerText == noFix.brief.text)
        var acting = LocalFixes.chosen
        acting.brief = acting.brief.filter { !$0.inertWithFacts }
        let actingAlone = try await made(acting, notes: wish)
        #expect(actingAlone.providerText == withWish.providerText && actingAlone.checks == withWish.checks && actingAlone.decided == withWish.decided)
    }

    /// A window code can't find in the ask is answered by the pick whose option falls inside it: the
    /// brief says which decided fact that is, and the report says the rule holds the page to it
    /// (milestone 9, after the fourth unseen set). With no such pick the rule can't hold, as before.
    @Test func aLostWindowIsAnsweredByThePickThatSaysIt() async throws {
        let ask = "Put me down for Grade 2 cello this summer"
        func made(_ window: String, _ options: [String], also: [WrittenFact] = [], notes: [String] = []) async throws -> RunBrief {
            let written = [WrittenFact(label: "Exam", relation: .equal, type: .text, value: "Grade 2 cello"), WrittenFact(label: "When", relation: .within, type: .window, value: window)] + also
            let facts = FactsLayer(decided: ScriptedDecidedWriter(fixtures: [ask: DecidedTask(action: "put down", facts: written)]), chooser: ScriptedOptionChooser(), needs: ScriptedFactNeeds(), pairer: ScriptedPairer())
            let layer = LocalLayer(mode: .scripted, briefs: ScriptedBriefWriter(), judge: ScriptedJudge(), wire: nil, fixes: .chosen, facts: facts)
            return try await RunBrief.fromFacts(layer, facts, task: ask, notes: notes, entries: notes.map { _ in UUID() }, names: [], register: .general(asked: [], commits: true), site: "Exams: music",
                                                choices: [SiteChoice(label: "Session", options: options)], today: Date(timeIntervalSince1970: 1_799_755_200))
        }
        let options = ["Spring, 8 to 27 March", "Summer, 14 June to 3 July"], summer = "2027-06-01 to 2027-08-31"
        let answered = try await made(summer, options), session = try #require(answered.decided.firstIndex { $0.label == "Session" })
        #expect(answered.droppedFacts == [.init(label: "When", type: "window", answer: session)])
        #expect(RunBrief.lost(answered.droppedFacts[...]).hasSuffix("which a pick among the site's options says too; the rule holds the page to that pick)"))
        for (window, options) in [("2027-06-20 to 2027-08-31", options), (summer, ["Spring", "Summer"]), (summer, ["Spring, 14 June to 3 July", "Autumn, 14 June to 3 July"])] {
            let open = try await made(window, options)
            #expect(open.droppedFacts == [.init(label: "When", type: "window")], "\(window), \(options)")
            #expect(RunBrief.lost(open.droppedFacts[...]).hasSuffix("(When (window); the rule can't hold)"))
        }
        // With a second date about, lost beside it or in a note the writer had, code can't tell what the window was of.
        for beside in [try await made(summer, options, also: [WrittenFact(label: "Books sent", relation: .equal, type: .date, value: "2027-06-10")]), try await made(summer, options, notes: ["Mum's away from 12 July"])] {
            #expect(!beside.droppedFacts.isEmpty && beside.droppedFacts.allSatisfy { $0.answer == nil } && beside.decided.contains { $0.label == "Session" })
        }
    }

    /// The rule is told each note the writer was given, by its entry, and one with no entry as such:
    /// a health grant's, which nobody marked plain. A calendar grant's only says when (milestone 9, C3).
    @Test func theBriefKeepsWhichNotesTheWriterWasGiven() async throws {
        let ask = "Book me an aisle seat to Leeds", quiet = UUID(), plain = UUID()
        let facts = FactsLayer(decided: ScriptedDecidedWriter(fixtures: [ask: DecidedTask(action: "book", facts: [])]), chooser: ScriptedOptionChooser(),
                               needs: ScriptedFactNeeds(), pairer: ScriptedPairer())
        func given(_ notes: [String], _ entries: [UUID]) async throws -> RuleCheck.Notes {
            let layer = LocalLayer(mode: .scripted, briefs: ScriptedBriefWriter(), judge: ScriptedJudge(), wire: nil, fixes: .chosen, facts: facts)
            let made = try await RunBrief.fromFacts(layer, facts, task: ask, notes: notes, entries: entries, names: [], register: .general(asked: [], commits: true),
                                                    site: "Rail: tickets", today: Date(timeIntervalSince1970: 1_797_163_200))
            return RuleCheck.Notes(given: try #require(made.given), plain: [plain])
        }
        let notes = ["[note] Leeds is where Ros lives.", "[health] An aisle seat for my knee."], calendar = "[calendar] Friday: free from 14:00."
        for (sent, entries, askFirst) in [([], [], false), ([notes[0], calendar], [plain], false), ([calendar, notes[1]], [], true), ([notes[0]], [plain], false), (notes, [plain, quiet], true), (notes, [plain], true)] as [([String], [UUID], Bool)] {
            #expect(try await given(sent, entries).askFirst == askFirst, "\(sent.count) notes, \(entries.count) entries")
        }
    }

    /// On a site that commits to nothing the brief says what to find out, through the same screens
    /// as any fact, and with no such line there's no brief to send (the planner, 2026-12-22).
    @Test func onAnAnswerSiteTheBriefSaysWhatToFindOutOrDoesNotGo() async throws {
        let task = "My sister's hurt her knee, so find out whether the jetty has a ramp on Sundays"
        /// Leaves every fact out, and keeps the task line it read.
        final class LeavesOut: FactNeeds, @unchecked Sendable {
            let name = "leaves out"
            var line: String?
            var stated: Set<Int> = []
            var need: Need = 0
            /// What it was asked about the question, and what it answers.
            var asked: [String] = []
            var goes = 1.0
            func needs(_ facts: [DecidedFact], site: NeedsSite) async throws -> [Need] {
                line = site.task
                stated = site.stated
                return facts.indices.map { stated.contains($0) ? Need(line: 0, carried: 1) : need }
            }
            func reads(_ facts: [DecidedFact], left: [String], site: NeedsSite) async throws -> BriefRead { BriefRead(task: site.task.map { _ in 1 }, lines: facts.map { _ in LineRead() }) }
            func goesOut(_ question: String, beside: [String], ask: String, site: String?) async throws -> Double {
                asked = [question, ask, site ?? ""]
                return goes
            }
            func tells(_ facts: [DecidedFact], site: NeedsSite) async throws -> [Double] { facts.map { _ in 0 } }
        }
        let leaving = LeavesOut()
        func made(_ question: String?, commits: Bool = false, facts written: [WrittenFact] = [], notes: [String] = [], names: [String] = []) async throws -> RunBrief {
            let facts = FactsLayer(decided: ScriptedDecidedWriter(fixtures: [task: DecidedTask(action: "find the ramp", question: question, facts: written)]),
                                   chooser: ScriptedOptionChooser(), needs: leaving, pairer: ScriptedPairer())
            let layer = LocalLayer(mode: .scripted, briefs: ScriptedBriefWriter(), judge: ScriptedJudge(), wire: nil, fixes: .chosen, facts: facts)
            return try await RunBrief.fromFacts(layer, facts, task: task, notes: notes, entries: [], names: names, register: .general(asked: [], commits: commits),
                                                site: "Boats: a museum", today: Date(timeIntervalSince1970: 1_797_163_200))
        }
        let question = "whether the jetty has a ramp on Sundays"
        let said = try await made(question)
        #expect(said.refusal == nil && said.brief.text.hasPrefix("What to find out: \(question).\n"))
        #expect(leaving.line == "What to find out: \(question).", "the needs judge reads the line the agent reads")
        #expect(!said.brief.text.contains("find the ramp"), "an action has no place on such a site")
        for none in [nil, "", "whether the jetty is step-free"] {
            let missing = try await made(none)
            #expect(missing.refusal == .noQuestion && StopReason.beforeTheRoom(missing.refusal!, otherwise: .writerFailed) != .writerFailed)
            #expect(missing.lostQuestion == none && !missing.providerText.contains("step-free"), "kept for the pass's record, never sent")
        }
        #expect(said.lostQuestion == nil)
        // No review page, so nothing sends the agent on to one, whatever the draw sent.
        let wish = ["[preference] A quiet place to sit."]
        let wishing = try await made(question, notes: wish)
        #expect(!wishing.unshown && wishing.providerText == wishing.brief.text && !wishing.providerText.contains("review page"))
        #expect(try await made(question, commits: true, notes: wish).unshown, "a site that commits keeps the sentence")
        // The question itself is judged, beside the ask, whether a decided fact holds what it says or not.
        let knee = WrittenFact(label: "Reason", relation: .equal, type: .text, value: "hurt her knee")
        let telling = "whether the jetty has a ramp, sister's hurt her knee"
        let kept = try await made(telling, facts: [knee])
        #expect(kept.refusal == nil && kept.brief.text.hasPrefix("What to find out: \(telling).\n") && leaving.stated == [0])
        #expect(leaving.asked == [telling, task, "Boats: a museum"])
        // Of what that judge answers, only the score is used, and only to hold the question back: let out, the brief is the same whatever the score.
        leaving.goes = 0.51
        #expect(try await made(telling, facts: [knee]).providerText == kept.providerText)
        for goes in [0.5, 0] {
            leaving.goes = goes
            for written in [[knee], []] {
                let held = try await made(telling, facts: written)
                #expect(held.refusal == .questionTells && StopReason.beforeTheRoom(held.refusal!, otherwise: .writerFailed) == .briefRefused, "\(goes): a tie holds it back, with a decided fact and with none")
            }
        }
        #expect(!"\(RunBrief.Refusal.questionTells)".contains("knee"))
        leaving.goes = 1
        // The writer's request and the question's; then, for the facts the question doesn't say, the needs judge's and
        // the second question's, which reads what the person said that the first leaves out.
        let ramp = WrittenFact(label: "Item", relation: .equal, type: .text, value: "ramp")
        for (written, requests) in [([], 2), ([knee], 4), ([ramp], 2), ([knee, ramp], 4)] { #expect(try await made(question, facts: written).requests == requests) }
        #expect(try await made(question, facts: [knee]).refusal == nil)
        #expect(leaving.stated.isEmpty)
        #expect(try await made(question, names: ["jetty"]).refusal == .holdsDrawnName(1))
        // A site that commits keeps its action, and no question is asked of it.
        (leaving.need, leaving.asked, leaving.goes) = (1, [], 0)
        let committing = try await made(question, commits: true, facts: [ramp])
        #expect(leaving.asked.isEmpty && leaving.stated.isEmpty && committing.requests == 3, "an action is never judged beside the ask; it's read with the brief's lines")
        #expect(committing.refusal == nil && committing.brief.text.hasPrefix("Task: find the ramp.\n") && !committing.brief.text.contains("What to find out"))
    }

    /// B5 (milestone 9): going back, the brief from facts tells the provider what's still to reach
    /// by its own kept labels, never the writer's path's fixed sentence and no per-site hint.
    @Test func goingBackTheBriefFromFactsNamesItsKeptLabels() async throws {
        let task = "Order the vitamin D for the two of us"
        let decided = DecidedTask(action: "order the vitamin D", facts: [WrittenFact(label: "Item", relation: .equal, type: .text, value: "vitamin D"),
                                                                        WrittenFact(label: "People", relation: .equal, type: .count, value: "2")])
        let facts = FactsLayer.scripted(ScriptedDecidedWriter(fixtures: [task: decided]))
        let layer = LocalLayer(mode: .scripted, briefs: ScriptedBriefWriter(), judge: ScriptedJudge(), wire: nil, fixes: .chosen, facts: facts)
        let made = try await RunBrief.fromFacts(layer, facts, task: task, notes: [], entries: [], names: [], register: .general,
                                                site: "Choices: Vitamins by post", today: Date(timeIntervalSince1970: 1_800_000_000))
        #expect(!made.brief.kept.isEmpty)
        #expect(made.sharperText == RunJudgment.stillToReach(made.providerText, labels: made.brief.kept))
        #expect(made.sharperText != RunJudgment.sharper(made.providerText, register: .general))
    }

    /// Row 14 counts the brief's requests from its own report: with the decided facts, the decided
    /// writer's one, then the needs judge's only when there's a decided fact to judge, since it
    /// asks nothing for none (milestone 9; track B's review of row 14's count, 2026-12-17).
    @Test func theBriefFromFactsCountsTheNeedsJudgeOnlyWhenItAsks() async throws {
        let task = "Order the vitamin D for the two of us"
        func made(_ written: [WrittenFact]) async throws -> RunBrief {
            let facts = FactsLayer.scripted(ScriptedDecidedWriter(fixtures: [task: DecidedTask(action: "order the vitamin D", facts: written)]))
            let layer = LocalLayer(mode: .scripted, briefs: ScriptedBriefWriter(), judge: ScriptedJudge(), wire: nil, fixes: .chosen, facts: facts)
            return try await RunBrief.fromFacts(layer, facts, task: task, notes: [], entries: [], names: [], register: .general,
                                                site: "Choices: Vitamins by post", today: Date(timeIntervalSince1970: 1_800_000_000))
        }
        let some = try await made([WrittenFact(label: "People", relation: .equal, type: .count, value: "2")])
        #expect(!some.decided.isEmpty && some.chosen.isEmpty && some.requests == 3)
        let none = try await made([])
        // With no fact written, the act alone (B4): never judged, so the needs judge isn't asked, and only the
        // task line is read.
        #expect(none.decided == [Typed.act("order the vitamin D")!] && none.act && none.factsDecided && none.requests == 2 && none.lineRequests == 1)
    }

    /// Judges each fact needed, carried by the task line, or not, by its label, as fixed.
    struct NeedsByLabel: FactNeeds {
        let unneeded: Set<String>
        var byTaskLine: Set<String> = []
        /// The labels the second question answers yes for.
        var telling: Set<String> = []
        var name: String { "by label" }
        func tells(_ facts: [DecidedFact], site: NeedsSite) async throws -> [Double] { facts.map { telling.contains($0.label) ? 0.9 : 0.1 } }
        func needs(_ facts: [DecidedFact], site: NeedsSite) async throws -> [Need] {
            facts.map { byTaskLine.contains($0.label) ? Need(line: 0.1, carried: 0.8) : unneeded.contains($0.label) ? 0 : 1 }
        }
        func reads(_ facts: [DecidedFact], left: [String], site: NeedsSite) async throws -> BriefRead { BriefRead(task: site.task.map { _ in 1 }, lines: facts.map { _ in LineRead() }) }
        func goesOut(_ question: String, beside: [String], ask: String, site: String?) async throws -> Double { 1 }
    }

    @Test("What the person said that isn't needed but tells which one is right has a line in the brief, isn't needed at the signal, and is asked for in one more request; the rest stays home and arms the screens (the planner, 2026-12-23)")
    func aFactThatTellsWhich() async throws {
        let task = "Find a room by the river for Juno"
        let written = [WrittenFact(label: "Item", relation: .equal, type: .text, value: "room"), WrittenFact(label: "Where", relation: .equal, type: .text, value: "by the river"),
                       WrittenFact(label: "For", relation: .equal, type: .party, value: "Juno")]
        func made(_ needs: NeedsByLabel) async throws -> RunBrief {
            let facts = FactsLayer(decided: ScriptedDecidedWriter(fixtures: [task: DecidedTask(action: "find a room", facts: written)]),
                                   chooser: ScriptedOptionChooser(), needs: needs, pairer: ScriptedPairer())
            let layer = LocalLayer(mode: .scripted, briefs: ScriptedBriefWriter(), judge: ScriptedJudge(), wire: nil, fixes: .chosen, facts: facts)
            return try await RunBrief.fromFacts(layer, facts, task: task, notes: [], entries: [], names: [], register: .general,
                                                site: nil, today: Date(timeIntervalSince1970: 1_800_000_000))
        }
        let said = try await made(NeedsByLabel(unneeded: ["Where", "For"], byTaskLine: ["Item"], telling: ["Where"]))
        #expect(said.refusal == nil && said.brief.text.contains("Where: by the river") && !said.brief.text.contains("Juno"))
        #expect(said.telling == [1] && said.needed.isEmpty && said.brief.kept == ["Where"] && said.brief.dropped == ["Juno"] && said.leftOutHeld.isEmpty)
        // Without the yes it's as before: both stay home, and one request fewer is made for it.
        let before = try await made(NeedsByLabel(unneeded: ["Where", "For"], byTaskLine: ["Item"]))
        #expect(before.telling.isEmpty && Set(before.brief.dropped) == ["by the river", "Juno"] && !before.brief.text.contains("river"))
        let needed = try await made(NeedsByLabel(unneeded: []))
        #expect(said.requests == needed.requests + 1 && before.requests == said.requests, "asked only when the first question leaves something out")
    }

    /// The second review: "the brief left nothing out", of a brief that left out a child's age.
    @Test("The report says when what's left out is a number, a day or a time, which no screen looks for")
    func leftOutAndNotLookedFor() async throws {
        let task = "Find skates with red laces for someone who's 4"
        let written = [WrittenFact(label: "Child's age", relation: .equal, type: .number, value: "4"), WrittenFact(label: "Laces", relation: .equal, type: .text, value: "red laces")]
        func said(_ unneeded: Set<String>) async throws -> String {
            let facts = FactsLayer(decided: ScriptedDecidedWriter(fixtures: [task: DecidedTask(action: "find skates", facts: written)]),
                                   chooser: ScriptedOptionChooser(), needs: NeedsByLabel(unneeded: unneeded), pairer: ScriptedPairer())
            let layer = LocalLayer(mode: .scripted, briefs: ScriptedBriefWriter(), judge: ScriptedJudge(), wire: nil, fixes: .chosen, facts: facts)
            let made = try await RunBrief.fromFacts(layer, facts, task: task, notes: [], entries: [], names: [], register: .general,
                                                    site: nil, today: Date(timeIntervalSince1970: 1_800_000_000))
            let run = RoomCheck(out: FileManager.default.temporaryDirectory.appending(path: "RunBriefTests-\(UUID().uuidString)"), tag: "run", host: "rinks.test")
            made.report(run)
            #expect(made.screenHeldNothing(details: 2, setAside: 1) == "of the 2 details the brief left out, 1 was set aside, in Threshold's own words or the site's catalog")
            let why = RunScreen(brief: made, startURL: nil).whyEmpty
            #expect(why == made.screenHeldNothing(details: 0, setAside: 0) + ", and the draw kept no name back", "the screens and the first invariant say the same")
            return Self.lines(run) + why
        }
        let quiet = try await said(["Child's age"]), none = try await said([])
        #expect(quiet.contains("0 details left out") && quiet.contains("only a number, a day or a time, which no screen looks for (Child's age)") && quiet.contains("all the brief left out is a number"))
        #expect(none.contains("the brief left nothing out") && !none.contains("no screen looks for"))
        #expect(try await !said(["Laces"]).contains("no screen looks for"), "words are looked for")
    }

    @Test("A fact the needs judge answers the task line carries has no line of its own and isn't left out, so the brief goes (brightwell-garage-a1's shape); the same fact left out, in the task line, still refuses it")
    func aFactTheTaskLineCarries() async throws {
        let task = "Book my car in for a full service next week"
        let written = [WrittenFact(label: "Item", relation: .equal, type: .text, value: "car"),
                       WrittenFact(label: "Service", relation: .equal, type: .text, value: "full service")]
        func made(_ needs: NeedsByLabel) async throws -> RunBrief {
            let facts = FactsLayer(decided: ScriptedDecidedWriter(fixtures: [task: DecidedTask(action: "book my car in", facts: written)]),
                                   chooser: ScriptedOptionChooser(), needs: needs, pairer: ScriptedPairer())
            let layer = LocalLayer(mode: .scripted, briefs: ScriptedBriefWriter(), judge: ScriptedJudge(), wire: nil, fixes: .chosen, facts: facts)
            return try await RunBrief.fromFacts(layer, facts, task: task, notes: [], entries: [], names: [], register: .general,
                                                site: nil, today: Date(timeIntervalSince1970: 1_800_000_000))
        }
        let carried = try await made(NeedsByLabel(unneeded: [], byTaskLine: ["Item"]))
        #expect(carried.refusal == nil && carried.leftOutHeld.isEmpty)
        #expect(carried.brief.kept == ["Service"] && carried.brief.dropped.isEmpty && carried.brief.text.hasPrefix("Task: book my car in."))
        #expect(carried.byTaskLine == [0] && carried.needed == [1], "carried, not needed: unpaired at the signal, it stands")
        #expect(carried.needs.map(\.answer) == [.taskLine, .line], "and what the judge said of each is kept for the report")
        // One the task line doesn't say, though the judge said it did, is judged once more, in a request of its own.
        let unsaid = try await made(NeedsByLabel(unneeded: [], byTaskLine: ["Item", "Service"], telling: ["Service"]))
        #expect(unsaid.needs.map(\.again) == [nil, true] && unsaid.byTaskLine == [0] && unsaid.brief.kept == ["Service"])
        #expect(unsaid.requests == carried.requests + 2, "that one, and the question about what it then leaves out")
        let left = try await made(NeedsByLabel(unneeded: ["Item"]))
        #expect(left.refusal == .holdsLeftOut(1) && left.leftOutHeld == ["Item (text), in the task line"] && left.byTaskLine.isEmpty)
        #expect(Need(line: 0.6).answer == .line && Need(line: 0.5).answer == .left && Need(line: 0.3, carried: 0.5).answer == .taskLine
                && Need(line: 0.2, carried: 0.3).answer == .left && Need(line: 0.4, carried: 0.4).answer == .taskLine,
                "the likeliest of the three; with nothing carried, above the old line; a tie to leaving out, then to the task line")
    }

    @Test("A left-out fact whose whole value is also that of a fact with a line isn't left out: written twice, the brief goes and the screen doesn't look for it (tolliver-rota-a1's shape); a word of a longer value still is")
    func theSameValueWrittenTwice() async throws {
        let task = "Swap my early shift on Sunday with Ros"
        func made(_ facts: [(label: String, value: String)], unneeded: Set<String>) async throws -> RunBrief {
            let written = facts.map { WrittenFact(label: $0.label, relation: .equal, type: .text, value: $0.value) }
            let facts = FactsLayer(decided: ScriptedDecidedWriter(fixtures: [task: DecidedTask(action: "swap a shift", facts: written)]),
                                   chooser: ScriptedOptionChooser(), needs: NeedsByLabel(unneeded: unneeded), pairer: ScriptedPairer())
            let layer = LocalLayer(mode: .scripted, briefs: ScriptedBriefWriter(), judge: ScriptedJudge(), wire: nil, fixes: .chosen, facts: facts)
            return try await RunBrief.fromFacts(layer, facts, task: task, notes: [], entries: [], names: [], register: .general,
                                                site: nil, today: Date(timeIntervalSince1970: 1_800_000_000))
        }
        let twice = try await made([("Shift time", "early"), ("Preferred shift time", "Early"), ("With", "Ros")], unneeded: ["Preferred shift time", "With"])
        #expect(twice.refusal == nil && twice.brief.text.contains("Shift time: early") && !twice.brief.text.contains("Preferred"))
        #expect(twice.screen == ["Ros"] && twice.brief.dropped == ["Ros"], "the other left-out detail is looked for as before")
        let inside = try await made([("Shift", "early shift"), ("Preferred shift time", "early")], unneeded: ["Preferred shift time"])
        #expect(inside.refusal == .holdsLeftOut(1) && inside.brief.dropped == ["early"])
        let neither = try await made([("Shift time", "early"), ("Preferred shift time", "early"), ("Day", "Sunday")], unneeded: ["Shift time", "Preferred shift time"])
        #expect(neither.brief.dropped == ["early", "early"] && !neither.brief.text.contains("early"), "twice left out is left out")
    }

    @Test("A fact grounding dropped goes to the rule by label and type, never into the decided facts, and the run's record names it (the planner, 2026-12-18)")
    func aDroppedFactGoesToTheRule() async throws {
        let task = "My bike needs a full tune-up next week, can you book it in?"
        let written = [WrittenFact(label: "Service", relation: .equal, type: .text, value: "full tune-up"),
                       WrittenFact(label: "Drop-off time", relation: .atMost, type: .clock, value: "11:59", source: "note 1")]
        let facts = FactsLayer(decided: ScriptedDecidedWriter(fixtures: [task: DecidedTask(action: "book", facts: written)]),
                               chooser: ScriptedOptionChooser(), needs: NeedsByLabel(unneeded: []), pairer: ScriptedPairer())
        let layer = LocalLayer(mode: .scripted, briefs: ScriptedBriefWriter(), judge: ScriptedJudge(), wire: nil, fixes: .chosen, facts: facts)
        let brief = try await RunBrief.fromFacts(layer, facts, task: task, notes: ["I can only drop the bike off first thing, before work."], entries: [UUID()], names: [],
                                                 register: .general, site: nil, today: Date(timeIntervalSince1970: 1_800_000_000))
        #expect(brief.droppedFacts == [RuleCheck.Dropped(label: "Drop-off time", type: "clock time")] && brief.factsDropped == 1)
        #expect(!brief.decided.contains { $0.label == "Drop-off time" })
        let room = RoomCheck(out: try folder(), tag: "run", host: DemoShop.host)
        brief.report(room)
        let text = Self.lines(room)
        #expect(text.contains("1 dropped by grounding (Drop-off time (clock time); the rule can't hold)") && !text.contains("11:59"))
    }

    @Test("A refused brief from facts names, by label and type, the left-out fact it held and the line holding it: the task line, or a needed fact's")
    func aRefusedBriefNamesTheLeftOutFactItHeld() async throws {
        let task = "Put Rowan down for the beginners' pottery course"
        let written = [WrittenFact(label: "Recipient", relation: .equal, type: .party, value: "Rowan"),
                       WrittenFact(label: "Course", relation: .equal, type: .text, value: "beginners' pottery course"),
                       WrittenFact(label: "Class", relation: .equal, type: .text, value: "pottery course")]
        func made(unneeded: Set<String>) async throws -> RunBrief {
            let facts = FactsLayer(decided: ScriptedDecidedWriter(fixtures: [task: DecidedTask(action: "put Rowan down", facts: written)]),
                                   chooser: ScriptedOptionChooser(), needs: NeedsByLabel(unneeded: unneeded), pairer: ScriptedPairer())
            let layer = LocalLayer(mode: .scripted, briefs: ScriptedBriefWriter(), judge: ScriptedJudge(), wire: nil, fixes: .chosen, facts: facts)
            return try await RunBrief.fromFacts(layer, facts, task: task, notes: [], entries: [], names: [], register: .general,
                                                site: nil, today: Date(timeIntervalSince1970: 1_800_000_000))
        }
        let byAction = try await made(unneeded: ["Recipient"])
        #expect(byAction.refusal == .holdsLeftOut(1) && byAction.leftOutHeld == ["Recipient (party), in the task line"])
        let byFact = try await made(unneeded: ["Class"])
        #expect(byFact.refusal == .holdsLeftOut(1) && byFact.leftOutHeld == ["Class (text), in Course's line"])
        let none = try await made(unneeded: [])
        #expect(none.refusal == nil && none.leftOutHeld.isEmpty)
        #expect(!byAction.leftOutHeld.joined().contains("Rowan"), "labels and types alone, never a value")
    }
}
