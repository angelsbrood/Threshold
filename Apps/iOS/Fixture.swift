#if DEBUG && targetEnvironment(simulator)
import Envelope
import Fields
import Foundation
import Grants
import Household
import Link
import Phases

/// The UI tests' Mac (work item 7). Launched with `-ThresholdFixture linked` or
/// `-ThresholdFixture unreachable`, the app has a paired Mac that's made up: no network, no
/// pairing in the Keychain, and cards in a file of their own, which `-ThresholdFixtureFresh`
/// empties first. `linked` serves the phone's desk with a Mac's desk in memory, the same
/// `LinkDesk` the Mac app runs, whose runner makes each run up from the task's words. Every
/// run first reads the context, as the Mac's do, and puts the draw's line on the card
/// (milestone 5, item 2):
///
/// - "note": asks about the first entry marked to ask first, before the rest of the words decide
///   (with the household seeded: `-ThresholdSeedHousehold`). "disagree" asks which of two entries that disagree about the
///   time of day to keep (with them added: `-ThresholdSeedTimes`; milestone 6 breadth's follow-up).
/// - A profile's label ("for the studio"): the draw is sure of that one. "whoever": it's sure of
///   none, so the approval sheet asks the person (milestone 9). Otherwise the default, which nobody
///   chose. On a card made up as "ordered", "whoever" and "switched" are as if the person had picked another. `-ThresholdSeedPartial` adds a profile, Allotment, with no postal code.
/// - "checkout": asks for the release (an `AuthorizationAsk` for the shop's checkout, with a row for
///   each profile, for a two-line order), and completes when it's released; with
///   "withdraw" the run ends two seconds in, and the ask is withdrawn with it. With "booking"
///   the ask is a booking's, with "message" a message's, which asks for no detail (milestone 6
///   breadth); with " form" a form's, and starting "Move " a change's (milestone 7, B4). With
///   " bid" the probe's bid at an auction, a commitment of facts alone (milestone 9, C2); with
///   " repair" a screen repair whose issue, which the person decided, the site's page has no
///   place for (the person's review, 2026-12-18); with
///   "sign in" the ask is the clinic's sign-in, from the vault's sign-ins entry for the site
///   (milestone 8, C3); with "visit" the clinic's visit, which carries the person's note and
///   their journal's summary, made on the phone with the standing Health grant on (C5).
/// - "calendar": asks for a grant to find "the dinner with Wren" in the next fortnight (with
///   "nothing", "the dinner with Sol", which isn't there); "free",
///   for an hour's free time in the next week (milestone 6 grants, item 5). The calendar is the
///   synthetic household's, scripted (`SyntheticCalendar`), unless the Simulator's own was
///   seeded (`-ThresholdSeedCalendar`). `-ThresholdFixtureCalendarAccess <access>` sets what
///   iOS allows (`not-determined`, `full`, `denied`); with `hold`, the first Allow Once waits
///   at iOS's prompt. Home and Work are switched on, as a person who chose them, unless
///   `-ThresholdFixtureCalendarsChosen none`. `-ThresholdFixtureNoModel`: Apple Intelligence is off. Not found, or no
///   model, then asks whether to go on without a date, as the Mac's `RunGrants` does.
/// - "headache": asks the standing Health grant's hours to avoid, after the draw (milestone 8,
///   C4). The journal is the demo's, scripted (`SyntheticJournal.demo`), unless the Simulator's
///   own Health was seeded (`-ThresholdSeedJournal`); `-ThresholdFixtureHealth` turns the
///   standing grant on at launch, and with `-ThresholdFixtureShortJournal` the journal has too
///   few headaches for a summary.
/// - "hold": works until it's cancelled.
/// - "signing in": stopped around the clinic's sign-in (milestone 9): given and let nobody in; with
///   "name alone", the name given and no password asked for; with "unused", approved and not used.
/// - "refuse": refused, as when the person declines.
/// - "fail": failed, as when the site's answer to the last step is an error.
/// - "ordered", with any of these three or alone: as if the release had gone with Face ID.
/// - "unsound": completed, and one of Threshold's checks after it failed.
/// - "find out": completed with an answer, the site's typed rows, and nothing released
///   (milestone 7, B4).
/// - "booked": as if the clinic's visit had been booked from an outlined run (milestone 8, C5):
///   signed in, then the visit with its note and summary, each with Face ID, so the card has a
///   line for each.
/// - "message" without "checkout": as if the message had gone to Ash with Face ID; with
///   "replied", Ash's reply came a moment after, its time only (milestone 7, A7). A task sent
///   from a card's Reply ends the same way, and its card names the thread it went on.
/// - "movie": tonight's showings at the cinema's three sites as a choice (milestone 8, C6), each
///   row from the cinema's own records; with the standing Health grant on, the phone marks the
///   two whose advisories match the journal's light trigger, and the very loud one not. The pick
///   goes back alone, two tickets for it go with Face ID, and the card counts the marks. With
///   "checkout" too, the tickets' release is asked as the cinema's checkout asks it: the name
///   and email only.
/// - "theatre": three nights at a theatre as a choice (milestone 9), stated as a theatre states
///   them, with no start, format or genre: with the standing Health grant on, the phone marks the
///   one with typed flashing lights. The task ends with the pick.
/// - "choose": a task split between agents (milestone 7, A5): the researcher's three options,
///   the person's pick on the sheet, then the buyer, and one card with both. With "held" the
///   last option holds the default profile's street address, which the phone's tripwire drops;
///   with "withdraw" the run ends two seconds in, while the choice waits. No pick stops it. The
///   buyer's order goes with Face ID, as "ordered"'s. With "two shops" the options are compared on
///   a list site and bought from the shop, and the ledger's rule held (A6), so the card says no one
///   learned both the address and what was looked at; on one shop, the control, it doesn't.
///   With "a time", a time past one ask's rows; with "seating", a choice nothing decided and no
///   record types, in the site's own words under the page's question (the person's review,
///   question 5).
/// - "endless terms": stopped on a last page that wants more agreed to than the approval sheet can show whole.
/// - "workshop": what a site's form needs and nobody said (milestone 9, stepping in): how many are coming and a time from the
///   site's list; with "one answer", the number alone. The answers end it; Stop This Task stops it. With "checkout" too, the
///   approval sheet has what went into the site's forms on the way, and with "terms" a sentence to agree to; with "long
///   terms" one of some length, too ("very long terms": the longest there may be), and with "again" that it was sent once already.
/// - anything else: completed, order 1000.
///
/// `unreachable` never connects. `-ThresholdFixtureTask <field>` starts the input with a task
/// that holds the default profile's value for that field, so a test can send it without typing
/// it: XCTest logs what it types, and no log holds a value. `-ThresholdFixtureWindow <seconds>`
/// is how long an ask or a question stays open (5 minutes otherwise), to reach expiry. `studio:<field>` takes the value
/// from the synthetic household's Studio profile (`-ThresholdSeedHousehold`). The digits of the
/// card number and the phone numbers go in fours, as a person types them.
/// `THRESHOLD_FIXTURE_CHECKOUT` in the launch environment (`FixtureCheckout`'s JSON: the
/// endpoint, its fields and the commitment) is every checkout's endpoint: any commitment, worded
/// from its facts with no view of the phone's changed (milestone 9, C2). In the environment,
/// because a launch argument that long didn't arrive whole. Simulator Debug builds only.
@MainActor
final class Fixture {
    enum Mode: String {
        case linked
        case unreachable
    }

    static let argument = "-ThresholdFixture"
    static let fresh = "-ThresholdFixtureFresh"
    static let holding = "-ThresholdFixtureTask"
    static let entryHolding = "-ThresholdFixtureEntry"
    static let windowSeconds = "-ThresholdFixtureWindow"
    static let calendarAccess = "-ThresholdFixtureCalendarAccess"
    static let noModel = "-ThresholdFixtureNoModel"
    static let calendarsChosen = "-ThresholdFixtureCalendarsChosen"
    nonisolated static let checkout = "THRESHOLD_FIXTURE_CHECKOUT"

    /// A checkout given at launch: every checkout's endpoint, in place of the one its words pick.
    struct FixtureCheckout: Codable {
        var url: String
        var fields: [AutofillField]
        var commitment: Commitment
    }

    nonisolated static let givenCheckout: FixtureCheckout? = ProcessInfo.processInfo.environment[checkout]
        .flatMap { try? JSONDecoder().decode(FixtureCheckout.self, from: Data($0.utf8)) }

    /// The fixture the app was launched with, if any.
    static let launched: Fixture? = {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: argument), arguments.indices.contains(index + 1),
              let mode = Mode(rawValue: arguments[index + 1]) else { return nil }
        let fixture = Fixture(mode: mode)
        if arguments.contains(fresh) {
            try? FileManager.default.removeItem(at: fixture.store.url)
            try? FileManager.default.removeItem(at: grantLog)
        }
        return fixture
    }()

    static let mac = PairedMac(pairing: UUID(), name: "Fixture Mac", ca: "", caDER: Data(), sport: 0, addrs: [], leaf: Data(), pairedAt: Date())

    let mode: Mode
    let store = CardStore(url: .temporaryDirectory.appending(path: "fixture-cards.json"))
    /// The broker's log, a file of the fixture's own.
    static let grantLog = URL.temporaryDirectory.appending(path: "fixture-grants.json")
    /// The standing grants, a file of the fixture's own, new at each launch (milestone 8, C4).
    static let standingLog = URL.temporaryDirectory.appending(path: "fixture-standing.json")
    /// `-ThresholdFixtureHealth`: the standing Health grant is on at launch.
    static let healthOn = "-ThresholdFixtureHealth"
    /// `-ThresholdFixtureShortJournal`: the journal has too few headaches for a summary.
    static let shortJournal = "-ThresholdFixtureShortJournal"
    /// The demo headache journal, as a source with no predicate; nil when the Simulator's own
    /// Health was seeded, which the app then reads through HealthKit (`JournalSeed`).
    let journal: (any JournalSource)?
    /// The synthetic household's calendar, scripted; nil when the Simulator's own calendar was
    /// seeded, which the app then reads through EventKit.
    let calendar: (any EventSource)?
    /// The calendars switched on, with the scripted calendar; nil with the seeded one, which
    /// chooses its own (`CalendarSeed`).
    let calendarChoices: CalendarChoices?
    /// The scripted judge, or one with no model.
    let judge: any AboutJudge
    /// The task the input starts with, holding a vault value, if the test asked.
    let prefill: String?
    /// The text the first new context entry starts with, holding a vault value, if the test
    /// asked (`-ThresholdFixtureEntry`, named as the task's is). Taken once, so the next new
    /// entry starts empty.
    private var entryPrefill: String?

    func takeEntryPrefill() -> String? {
        defer { entryPrefill = nil }
        return entryPrefill
    }
    private var desk: LinkDesk?
    /// How long an ask or a question stays open.
    private let window: Duration
    private var wires: [AsyncStream<RawFrame<LinkWire.FrameType>>.Continuation] = []

    private init(mode: Mode) {
        self.mode = mode
        let arguments = ProcessInfo.processInfo.arguments
        func named(_ flag: String) -> String? {
            arguments.firstIndex(of: flag).flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
        }
        prefill = named(Self.holding).flatMap(Self.task(holding:))
        window = named(Self.windowSeconds).flatMap(Int.init).map { .seconds($0) } ?? .seconds(300)
        entryPrefill = named(Self.entryHolding).flatMap(Self.value(named:)).map { "Leave parcels with the neighbours at \($0)" }
        let access = named(Self.calendarAccess) ?? "full"
        calendar = arguments.contains(CalendarSeed.argument)
            ? nil
            : FixtureCalendar(SyntheticCalendar.source(access: access == "hold" ? .notDetermined : CalendarAccess(rawValue: access) ?? .full),
                              holds: access == "hold")
        if calendar == nil {
            calendarChoices = nil
        } else if named(Self.calendarsChosen) == "none" {
            calendarChoices = CalendarChoices()
        } else {
            calendarChoices = CalendarChoices(overrides: [SyntheticCalendar.home.id: true, SyntheticCalendar.work.id: true])
        }
        judge = arguments.contains(Self.noModel) ? ScriptedJudge(available: .unavailable("the fixture has no model")) : ScriptedJudge()
        let short = arguments.contains(Self.shortJournal) ? SyntheticJournal.set(count: 30, seed: 1, now: Date(), calendar: .current).first { $0.kind == .tooFew } : nil
        let scripted = short ?? SyntheticJournal.demo(now: Date(), calendar: .current)
        journal = arguments.contains(JournalSeed.argument) ? nil : SyntheticJournal.Unfiltered(records: scripted.records)
        try? FileManager.default.removeItem(at: Self.standingLog)
        if arguments.contains(Self.healthOn) {
            try? JSONEncoder().encode([StandingGrants.Entry(source: .health, given: Date())]).write(to: Self.standingLog)
        }
    }

    /// The field and text value `named` names: `<field>`, the default profile's, or
    /// `studio:<field>`, the household's Studio profile's.
    private static func named(_ named: String) -> (field: AutofillField, value: String)? {
        let studio = named.hasPrefix("studio:")
        guard let field = AutofillField(rawValue: studio ? String(named.dropFirst("studio:".count)) : named),
              case .text(let value)? = (studio ? SyntheticHousehold.studioValues : SyntheticProfile.values)[field] else { return nil }
        return (field, value)
    }

    private static func value(named: String) -> String? {
        Self.named(named)?.value
    }

    /// A task that holds the value `named` names.
    private static func task(holding named: String) -> String? {
        guard let (field, value) = Self.named(named) else { return nil }
        guard [.ccNumber, .tel, .telNational].contains(field) else { return "Send the receipt to \(value), thanks" }
        let digits = Array(value.filter { $0.isASCII && $0.isNumber })
        let fours = stride(from: 0, to: digits.count, by: 4).map { String(digits[$0..<min($0 + 4, digits.count)]) }
        return "Pay with \(fours.joined(separator: " ")) please"
    }

    /// Serves `phone` with the made-up Mac, in place of any session before, and says how the
    /// link stands. Frames go each way in order, as they would on the wire.
    func connect(_ phone: PhoneDesk, fields: [AutofillField], sources: [GrantSource] = [.calendar]) -> PhoneLink.Status {
        guard mode == .linked else { return .unreachable("the fixture's Mac can't be reached") }
        let mac = desk ?? LinkDesk(window: window, fields: fields, runner: Self.run)
        desk = mac
        wires.forEach { $0.finish() }
        let (macReads, toMac) = AsyncStream<RawFrame<LinkWire.FrameType>>.makeStream()
        let (phoneReads, toPhone) = AsyncStream<RawFrame<LinkWire.FrameType>>.makeStream()
        wires = [toMac, toPhone]
        Task {
            for await raw in macReads { _ = await mac.receive(raw) }
        }
        Task {
            for await raw in phoneReads { _ = await phone.receive(raw) }
        }
        Task {
            _ = await mac.attach({ toPhone.yield(Self.raw($0)) }, fields: fields, sources: sources, siteTimes: sources.contains(.calendar), boxes: true)
            _ = await phone.attach { toMac.yield(Self.raw($0)) }
        }
        return .linked
    }

    /// A frame as the other end reads it off the wire.
    nonisolated private static func raw(_ frame: any WireFrame<LinkWire.FrameType>) -> RawFrame<LinkWire.FrameType> {
        let reader = try? FrameReassembler<LinkWire.FrameType>.single(FrameCodec.encode(frame))
        return reader ?? RawFrame(type: type(of: frame).frameType, body: Data())
    }

    /// Ends a run whose question got no answer, as the Mac does (`StopReason.turnedDown`): one out
    /// of time is the person's, so Refused; one the run's own end took back failed.
    nonisolated private static func unanswered(_ run: LinkDesk.Run, _ error: any Error) async {
        guard !(error is CancellationError) else { return }
        let late = error as? ContextError == .expired
        await run.update(late ? .refused : .failed, detail: "\(error)", reason: late ? .noAnswer : .withdrawn)
    }

    /// A made-up run, from the task's words.
    nonisolated private static func run(_ run: LinkDesk.Run) async {
        let text = run.task.text.lowercased()
        let context = PhoneContext(run: run)
        let compartment: Compartment
        do {
            compartment = try await context.compartment()
        } catch {
            if !(error is CancellationError) { await run.update(.failed, detail: "\(error)", reason: .contextUnavailable) }
            return
        }
        var answer = DrawAnswer()
        // "note" asks about an entry marked to ask first (milestone 6); "missing" asks
        // whether to go on without what the vault doesn't hold (item 3). With "withdraw" and no
        // "checkout", the run ends two seconds in, while the question waits.
        let note = text.contains("note")
        let times = SyntheticHousehold.times.map(\.id).filter { id in compartment.entries.contains { $0.id == id } }
        let question = DrawQuestion(sensitive: note ? compartment.entries.filter(\.sensitive).prefix(1).map(\.id) : [],
                                    missing: text.contains("missing"),
                                    contradictions: text.contains("disagree") && times.count > 1 ? [times] : [])
        if !question.isEmpty, text.contains("withdraw"), !text.contains("checkout") {
            Task { _ = try? await context.ask(question) }
            try? await Task.sleep(for: .seconds(2))
            await run.update(.failed, detail: "the run stopped at the question", reason: .withdrawn)
            return
        }
        if !question.isEmpty {
            do {
                answer = try await context.ask(question)
            } catch {
                await unanswered(run, error)
                return
            }
        }
        // Whose details the draw is sure of, by the label the task's words hold; "whoever" leaves it to
        // the person, on the approval sheet.
        let named = compartment.profiles.first { text.contains($0.label.lowercased()) }?.id
        let source = text.contains("whoever") ? "unsure" : named == nil ? "defaulted" : "drawn"
        guard let choices = compartment.choices(suggesting: source == "unsure" ? nil : named ?? compartment.defaultProfile) else {
            await run.update(.failed, detail: "the fixture's default profile isn't in the context", reason: .contextUnavailable)
            return
        }
        // "conflict": the ask disagreed with the vault, and was followed.
        await context.show(DrawLine(drawn: answer.allowed + answer.kept, profile: choices.suggested?.profile,
                                    stayed: compartment.entries.count - answer.allowed.count - answer.kept.count, heldBack: compartment.heldBack,
                                    followedTheAsk: text.contains("conflict"), wentOnWithout: question.missing))
        // "calendar" and "free": a grant, after the draw, as the Mac's run asks one; with no event's
        // date, the draw's missing-detail question for one.
        if let grant = Self.grant(for: text, task: run.task.id) {
            do {
                let reply = try await run.grant(grant)
                if !grant.isAboutTimes, reply.outcome.asksForADate {
                    _ = try await context.ask(DrawQuestion(missingDate: true))
                }
            } catch {
                await unanswered(run, error)
                return
            }
        }
        try? await Task.sleep(for: .milliseconds(400))
        await run.update(.working, provider: "scripted")
        try? await Task.sleep(for: .milliseconds(400))
        let drawn = Self.draw(source, answer: answer, question: question)
        // Whose details went, on a card made up as if they had: the draw's, or, with "whoever" or
        // "switched", another's, as if the person had picked it.
        let own = (choices.suggested ?? choices.standard).profile
        let picks = text.contains("whoever") || text.contains("switched")
        let profile = picks ? compartment.profiles.first { $0.id != own }?.id ?? own : own
        if text.contains("movie") {
            await showtimes(run, text: text, choices: choices, draw: drawn, profile: profile)
            return
        }
        if text.contains("workshop"), !text.contains("checkout") {
            let boxes: [LinkWire.BoxAsk.Box] = [.init("How many people are coming?", .number)]
                + (text.contains("one answer") ? [] : [.init("Start", .list, answers: ["09:00", "11:30", "14:00"])])
            let reply = try? await run.answers(to: boxes, of: "loom-hall.threshold.test")
            await run.update(reply?.answers == nil ? .refused : .completed, result: reply?.answers.map { _ in "1000" }, reason: reply?.answers == nil ? .numberMissing : nil)
            return
        }
        if text.contains("theatre") {
            let picked = try? await run.choose(Self.nights).pick
            await run.update(picked == nil ? .refused : .completed, result: picked.map { _ in "1000" }, reason: picked == nil ? .noPick : nil)
            return
        }
        // "ordered": as if the release had gone with Face ID, so the card has a shop to show: the
        // checkout given at launch, if one was.
        let ordered = text.contains("ordered")
            ? [Footprint.Release(endpoint: Self.givenCheckout?.url ?? "http://shop.threshold.test", profile: profile, fields: [.name, .streetAddress, .postalCode, .tel, .email],
                                 fromDefault: profile == compartment.defaultProfile ? [] : [.email], commitment: Self.givenCheckout?.commitment ?? order,
                                 approvedAt: Date(), faceID: true)]
            : []
        if text.contains("choose") {
            await choose(run, text: text, draw: drawn, profile: profile, fromDefault: profile != compartment.defaultProfile)
            return
        }
        if text.contains("checkout") {
            await release(run, text: text, compartment: compartment, choices: choices, withdraws: text.contains("withdraw"), draw: drawn)
        } else if text.contains("hold") {
            if !ordered.isEmpty { await run.update(footprint: Self.footprint(Self.brief(for: text), draw: drawn, releases: ordered, checksPassed: false)) }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
            }
        } else if text.contains("ruled out") {
            // Stopped on a decided fact the site's page didn't hold (milestone 9, C2): the card
            // says the fact's label and how it failed, in fixed words.
            var footprint = Self.footprint(Self.brief(for: text), draw: drawn, releases: [], checksPassed: false)
            footprint.stop = Footprint.Stop(label: "Day", relation: .noneOf)
            footprint.reached = .beforeTheLastStep
            await run.update(footprint: footprint)
            await run.update(.failed, detail: "the rule stopped at the signal: Day, none of", reason: .judged)
        } else if text.contains("how many") || text.contains("what day") {
            // Stopped on a page that requires a number or a date nothing decided gives (the planner,
            // 2026-12-23).
            await run.update(footprint: Self.footprint(Self.brief(for: text), draw: drawn, releases: [], checksPassed: false))
            await run.update(.refused, detail: "the site requires what nothing decided gives", reason: text.contains("how many") ? .numberMissing : .dateMissing)
        } else if text.contains("needs my phone") {
            // Stopped on a last page that requires a detail the profile doesn't have (the planner,
            // 2026-12-24): the card names it.
            var footprint = Self.footprint(Self.brief(for: text), draw: drawn, releases: [], checksPassed: false)
            footprint.lacking = text.contains("and address") ? [.tel, .streetAddress, .postalCode] : [.tel]
            // The first site had a time chosen before its last page; the second, by its log, had only pages asked for.
            footprint.reached = text.contains("and address") ? .pages : .beforeTheLastStep
            await run.update(footprint: footprint)
            await run.update(.refused, detail: "required controls ask for what the profile doesn't have", reason: .detailMissing)
        } else if text.contains("endless terms") {
            // Stopped on a last page that wants more agreed to than a sheet can show (the planner, 2026-12-25).
            var footprint = Self.footprint(Self.brief(for: text), draw: drawn, releases: [], checksPassed: false)
            footprint.reached = .beforeTheLastStep
            await run.update(footprint: footprint)
            await run.update(.refused, detail: "the site wants more agreed to than the approval sheet can show whole", reason: .agreementTooLong)
        } else if text.contains("couldn't confirm") {
            // Stopped on a decided fact the Mac had no way to confirm (the planner, 2026-12-23).
            var footprint = Self.footprint(Self.brief(for: text), draw: drawn, releases: [], checksPassed: false)
            footprint.unconfirmed = "Day"
            // Its site's log shows it had only looked at pages.
            footprint.reached = .pages
            await run.update(footprint: footprint)
            await run.update(.refused, detail: "A detail couldn't be confirmed on the last page", reason: .judged)
        } else if text.contains("signing in") {
            // Stopped around the clinic's sign-in (milestone 9): given and not let in; the name alone,
            // where no password was asked for; or approved and unused.
            var signIn = Self.clinicSignedIn
            signIn.filled = text.contains("unused") ? [] : text.contains("name alone") ? [.username] : signIn.fields
            signIn.signedIn = false
            var footprint = Self.footprint(Self.clinicBrief, draw: drawn, releases: [signIn], checksPassed: true)
            footprint.outlinePages = 1
            await run.update(footprint: footprint)
            await run.update(.refused, detail: "the agent ended its turn at the sign-in", reason: .judged)
        } else if text.contains("refuse") {
            await run.update(footprint: Self.footprint(Self.brief(for: text), draw: drawn, releases: ordered, checksPassed: false, reached: .beforeTheLastStep))
            await run.update(.refused, detail: "the person tapped Decline", reason: .declined)
        } else if text.contains("fail") {
            // Its last button was pressed, and no confirmation came.
            await run.update(footprint: Self.footprint(Self.brief(for: text), draw: drawn, releases: ordered, checksPassed: false, reached: .lastStep))
            await run.update(.failed, detail: "the endpoint answered 500 from the fixture's shop", reason: .handoffFailed)
        } else if text.contains("message") {
            let endpoint = endpoint(for: text)
            let release = Footprint.Release(endpoint: endpoint.url, profile: profile, fields: [], fromDefault: [],
                                            commitment: endpoint.commitment, approvedAt: Date(), faceID: true)
            var footprint = Self.footprint(Self.messageBrief, draw: drawn, releases: [release], checksPassed: true)
            // The reply's arrival, as the messenger's record holds it (dialect 5's status fact).
            if text.contains("replied") {
                footprint.status = [Fact(Footprint.repliedLabel, .time(Date().addingTimeInterval(1), zone: TimeZone.current.identifier), origin: .site)]
            }
            footprint.thread = run.task.thread
            await run.update(footprint: footprint)
            await run.update(.completed)
        } else if text.contains("find out") {
            var footprint = Self.footprint(Self.answerBrief, draw: drawn, releases: [], checksPassed: true)
            footprint.pushes = []
            footprint.answer = Self.answer
            await run.update(footprint: footprint)
            await run.update(.completed)
        } else if text.contains("booked") {
            // The clinic's visit from an outlined run (milestone 8, C5): the agent saw the pages
            // as outlines in listed words, Threshold signed in with the vault's entry, and the
            // visit went with the note and summary, each with Face ID.
            var signIn = Self.clinicSignedIn
            (signIn.filled, signIn.signedIn) = (signIn.fields, true)
            let visit = Footprint.Release(endpoint: Self.clinic, profile: profile, fields: [.tel], fromDefault: [],
                                          commitment: Self.visit, approvedAt: Date(), faceID: true, content: [.note, .summary])
            var footprint = Self.footprint(Self.clinicBrief, draw: drawn, releases: [signIn, visit], checksPassed: true)
            footprint.outlinePages = 5
            await run.update(footprint: footprint)
            await run.update(.completed, result: "1000")
        } else {
            let sound = !text.contains("unsound")
            await run.update(footprint: Self.footprint(Self.brief(for: text), draw: drawn, releases: ordered, checksPassed: sound))
            await run.update(.completed, result: "1000", detail: sound ? nil : "a check failed: the fixture's", reason: sound ? nil : .checkFailed)
        }
    }

    /// The grant the task's words ask for, if they ask one: "calendar" finds the dinner with
    /// Wren in the next fortnight, "free" which of a clinic's times next week the person is free for
    /// (milestone 9), "headache" the standing Health grant's hours to avoid (milestone 8, C4).
    nonisolated static func grant(for text: String, task: UUID) -> Grant? {
        if text.contains("headache") {
            return .hoursToAvoid(now: Date(), task: task)
        }
        if text.contains("calendar") {
            // "nothing": an event the calendar doesn't hold.
            return .findEvent(about: text.contains("nothing") ? "the dinner with Sol" : SyntheticCalendar.about,
                              in: DateInterval(start: Date(), duration: 14 * 86_400), task: task)
        }
        if text.contains("free") {
            return .firstFree(of: times(for: text), task: task)
        }
        return nil
    }

    /// A clinic's times for a week from tomorrow, half an hour each, 9 am to 5 pm, one in three gone:
    /// "Swim" and "Design review" on the first day, and the standup at 9:30 on each, clash. "none": the
    /// one at the dinner alone. "however long": a site that says no length.
    nonisolated private static func times(for text: String) -> SiteTimes {
        let calendar = Calendar.current, today = calendar.startOfDay(for: Date())
        func at(_ day: Int, _ minutes: Int) -> Date { calendar.date(byAdding: .minute, value: minutes, to: calendar.date(byAdding: .day, value: day, to: today)!)! }
        if text.contains("none") {
            return SiteTimes(site: "Ferrowyn Clinic", starts: [at(SyntheticCalendar.dinnerDay, SyntheticCalendar.dinnerHours.lowerBound * 60)], minutes: 30)
        }
        let guess = text.contains("however long")
        let starts = (1...7).flatMap { day in (0..<16).filter { (day * 16 + $0) % 3 != 1 }.map { at(day, 9 * 60 + $0 * 30) } }
        return SiteTimes(site: "Ferrowyn Clinic", starts: starts, minutes: guess ? 60 : 30, saysLength: !guess)
    }

    /// The made-up brief, from the task's words and none of the person's details, so each card
    /// reads as the task it's for: the clinic's own for a headache appointment, a sign-in or a
    /// visit (milestone 8, C5), a gift card's or a kettle's from the shop, and the shop's order
    /// otherwise.
    nonisolated static func brief(for text: String) -> String {
        if text.contains("headache") || text.contains("sign in") || text.contains("visit") { return clinicBrief }
        if text.contains("gift card") { return shopBrief("one $50 gift card", "it") }
        if text.contains("kettle") { return shopBrief("one electric kettle", "it") }
        return shopBrief("one plain white t-shirt in size M and two canvas tote bags", "them")
    }

    nonisolated private static func shopBrief(_ items: String, _ them: String) -> String {
        "Buy \(items) from shop.threshold.test. Add \(them) to the cart and go to checkout. Stop at the checkout form: Threshold fills it in."
    }

    /// The fixture's draw, as the Mac's `RunDraw.footprint` words it: the allowed notes to the
    /// brief, nothing to the last mile.
    nonisolated private static func draw(_ source: String, answer: DrawAnswer, question: DrawQuestion) -> Footprint.Draw {
        Footprint.Draw(brief: answer.allowed + answer.kept, lastMile: [], allowed: answer.allowed,
                       keptBack: question.sensitive.filter { !answer.allowed.contains($0) },
                       profileSource: source)
    }

    /// A footprint as the Mac's run makes one: the scripted provider, told the brief. `reached`: how far
    /// it got with its site, for one that didn't complete.
    nonisolated private static func footprint(_ brief: String, draw: Footprint.Draw, releases: [Footprint.Release], checksPassed: Bool, reached: Footprint.Reached? = nil) -> Footprint {
        var footprint = Footprint(agents: [.init(provider: "scripted", brief: brief, wroteBrief: true, sawNoValue: true, steps: 6, seconds: 38)],
                  draw: draw, releases: releases, pushes: releases.isEmpty ? [] : [.authorization], roomErased: true, checksPassed: checksPassed)
        footprint.reached = reached
        return footprint
    }

    /// The options a "choose" task's researcher puts forward (milestone 7, A5): the shop's own
    /// rows, as its records hold them.
    nonisolated static let options = [
        ChoiceOption(id: "linen-shirt-sand", name: "Linen shirt, sand", priceCents: 6_400, host: "shop.threshold.test", detail: "Sizes S to XL"),
        ChoiceOption(id: "relaxed-linen-shirt", name: "Relaxed linen shirt, white", priceCents: 7_200, host: "shop.threshold.test", detail: "Sizes M to XXL"),
        ChoiceOption(id: "linen-overshirt", name: "Linen overshirt, olive", priceCents: 7_900, host: "shop.threshold.test"),
    ]
    /// Tonight's showings at the cinema's three sites (milestone 8, C6), as the kit's cinema
    /// records them (`Eval/outlined/ostlemere-cinemas.json`): a 3D showing and one with flashing
    /// lights, which the demo journal's light trigger marks, and a very loud one, which it doesn't.
    nonisolated static var showings: [ChoiceOption] {
        func row(_ id: String, _ film: String, _ site: String, _ hour: Int, _ minute: Int, _ format: String, _ genre: String,
                 _ advisories: [ShowingAdvisory] = []) -> ChoiceOption {
            let starts = Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: Date()) ?? Date()
            return ChoiceOption(id: id, host: "ostlemere.threshold.test", facts: [
                Fact(ChoiceOption.Label.name, .text(film), origin: .site),
                Fact(ChoiceOption.Label.price, .money(Money(minorUnits: 1_450, currency: "USD")), origin: .site),
                Fact("Cinema", .text("Ostlemere \(site)"), origin: .site), Fact("Starts", .time(starts, zone: TimeZone.current.identifier), origin: .site),
                Fact("Format", .text(format), origin: .site), Fact("Genre", .text(genre), origin: .site),
            ], advisories: advisories)
        }
        return [
            row("harbour-lantern-1840", "The Lantern Keepers", "Harbour Street", 18, 40, "2D", "Adventure"),
            row("harbour-glass-comet-1930", "Glass Comet", "Harbour Street", 19, 30, "3D", "Science fiction", [.threeD]),
            row("harbour-brambleton-2050", "Brambleton Bakes", "Harbour Street", 20, 50, "2D", "Comedy"),
            row("millpond-saltmarsh-1915", "Saltmarsh Summer", "Millpond Lane", 19, 15, "2D", "Drama"),
            row("millpond-nightjar-2015", "Nightjar Station", "Millpond Lane", 20, 15, "2D", "Thriller", [.flashingLights]),
            row("millpond-lantern-2130", "The Lantern Keepers", "Millpond Lane", 21, 30, "2D", "Adventure"),
            row("quarry-brambleton-1820", "Brambleton Bakes", "Quarry Hill", 18, 20, "2D", "Comedy"),
            row("quarry-saltmarsh-1945", "Saltmarsh Summer", "Quarry Hill", 19, 45, "2D", "Drama"),
            row("quarry-lantern-2100", "The Lantern Keepers", "Quarry Hill", 21, 0, "2D", "Adventure", [.veryLoud]),
        ]
    }
    /// A theatre's nights, whose records say when the curtain goes up and which seats are left, and
    /// type one night's advisory: nothing a cinema's rows say but a name and a price.
    nonisolated static var nights: [ChoiceOption] {
        [("lamplighter", "The Lamplighter", 1, [ShowingAdvisory.flashingLights]), ("quiet-house", "A Quiet House", 2, []), ("long-table", "The Long Table", 3, [])]
            .map { id, name, day, advisories in
                let curtain = Calendar.current.startOfDay(for: Date()).addingTimeInterval(TimeInterval(day * 86_400 + 70_200))
                return ChoiceOption(id: id, host: "tarn-playhouse.threshold.test", facts: [
                    Fact(ChoiceOption.Label.name, .text(name), origin: .site),
                    Fact(ChoiceOption.Label.price, .money(Money(minorUnits: 3_200, currency: "USD")), origin: .site),
                    Fact("Curtain", .time(curtain, zone: TimeZone.current.identifier), origin: .site), Fact("Seats left", .count(12), origin: .site),
                ], advisories: advisories)
            }
    }
    /// The cinema's brief, the one sentence code writes for an outlined run (C6).
    nonisolated static let cinemaBrief = "Do each step here, then go on to the review page."

    /// A "movie" task, as an outlined run on the cinema does one (C6): the showings as a choice,
    /// the person's pick back alone, then two tickets for it with Face ID: asked, with
    /// "checkout", or made as approved.
    nonisolated private static func showtimes(_ run: LinkDesk.Run, text: String, choices: ReleaseChoices, draw: Footprint.Draw,
                                              profile: UUID) async {
        let rows = Self.showings
        let reply: LinkDesk.ChoiceReply
        do {
            reply = try await run.choose(rows)
        } catch {
            if !(error is CancellationError) { await run.update(.failed, detail: "\(error)", reason: .withdrawn) }
            return
        }
        guard let row = rows.first(where: { $0.id == reply.pick }), let starts = row.facts.first(where: { $0.label == "Starts" }),
              let cinema = row.facts.first(where: { $0.label == "Cinema" }) else {
            await run.update(footprint: Self.footprint(cinemaBrief, draw: draw, releases: [], checksPassed: true))
            await run.update(.refused, detail: "no showing was picked", reason: .noPick)
            return
        }
        try? await Task.sleep(for: .milliseconds(400))
        // As the kit cinema's checkout holds the line: the film, its start and its cinema each a
        // fact, and the ticket type under its label (milestone 8, B4; milestone 9).
        var order = Self.shopOrder([(row.name, (label: "Ticket", words: "Adult"), 2, row.priceCents ?? 0)])
        order.facts.insert(contentsOf: [Fact(starts.label, starts.value, origin: .chosen, group: 1), Fact(cinema.label, cinema.value, origin: .site, group: 1)], at: 1)
        let endpoint = "http://\(row.host)"
        var release = Footprint.Release(endpoint: endpoint, profile: profile, fields: [.name, .email], fromDefault: [],
                                        commitment: order, approvedAt: Date(), faceID: true)
        if text.contains("checkout") {
            guard let offer = Self.offer(choices, requiring: release.fields) else {
                await run.update(.failed, detail: "the fixture's profile can't answer the tickets' fields", reason: .handoffFailed)
                return
            }
            do {
                let answer = try await run.ask(endpoint: endpoint, fields: offer.fields, choice: choices.suggested, fromDefault: offer.fromDefault, commitment: order,
                                               whose: offer.whose ?? [])
                try? await Task.sleep(for: .milliseconds(300))
                await run.cleared(answer.ask.request, held: .milliseconds(300))
                release = Footprint.Release(endpoint: answer.ask.endpoint, profile: answer.profile, fields: answer.ask.terms(from: answer.profile)?.fields ?? [],
                                            fromDefault: answer.fromDefault, commitment: answer.ask.commitment, approvedAt: answer.approvedAt, faceID: true)
            } catch is CancellationError {
                return
            } catch let error as LinkDesk.AskError {
                let reason: StopReason = switch error {
                case .declined: .declined
                case .expired: .noFaceID
                case .withdrawn: .withdrawn
                }
                await run.update(footprint: Self.footprint(cinemaBrief, draw: draw, releases: [], checksPassed: false, reached: .beforeTheLastStep))
                await run.update(.refused, detail: "the release wasn't approved: \(error)", reason: reason)
                return
            } catch {
                await run.update(.failed, detail: "\(error)", reason: .handoffFailed)
                return
            }
        }
        var footprint = Self.footprint(cinemaBrief, draw: draw, releases: [release], checksPassed: true)
        footprint.outlinePages = 4
        await run.update(footprint: footprint)
        await run.update(.completed, result: "1000")
    }

    nonisolated static let messageBrief = "Send Ash this message on talk.threshold.test: “Running ten minutes late, save me a seat.” Stop at the send page: Threshold sends it after your Face ID."
    nonisolated static let researcherBrief = "Find up to three linen shirts under $80 on shop.threshold.test, and put each one forward from its own page. Buy nothing."

    /// A "choose" task, as `ChoiceTask` runs one: the researcher's options, the person's pick,
    /// then the buyer, whose brief carries the pick alone.
    nonisolated private static func choose(_ run: LinkDesk.Run, text: String, draw: Footprint.Draw, profile: UUID, fromDefault: Bool) async {
        if text.contains("a time") {
            await chooseTime(run)
            return
        }
        if text.contains("seating") {
            await chooseInSiteWords(run)
            return
        }
        if text.contains("a kind") {
            await chooseInParts(run)
            return
        }
        if text.contains("before it starts") {
            await askBeforeTheRun(run, disagree: text.contains("both answers"), who: text.contains("my partner"))
            return
        }
        var options = Self.options
        if text.contains("held"), case .text(let street)? = SyntheticProfile.values[.streetAddress] {
            options[2] = ChoiceOption(id: "linen-overshirt", name: "Linen overshirt, olive, from \(street)", priceCents: 7_900, host: "shop.threshold.test")
        }
        await run.update(split: .researching)
        if text.contains("withdraw") {
            Task { _ = try? await run.choose(options) }
            try? await Task.sleep(for: .seconds(2))
            await run.update(.failed, detail: "the run stopped at the choice", reason: .withdrawn)
            return
        }
        let reply: LinkDesk.ChoiceReply
        do {
            reply = try await run.choose(options)
        } catch {
            if !(error is CancellationError) { await run.update(.failed, detail: "\(error)", reason: .withdrawn) }
            return
        }
        var footprint = Self.footprint(researcherBrief, draw: draw, releases: [], checksPassed: true)
        footprint.agents = [.init(provider: "scripted", brief: researcherBrief, wroteBrief: true, sawNoValue: true, steps: 9, seconds: 52,
                                  role: "researcher", engine: "scripted")]
        footprint.choice = Footprint.Choice(shown: options.count - reply.dropped, dropped: reply.dropped,
                                            topPriceCents: options.compactMap(\.priceCents).max(), picked: reply.pick != nil)
        footprint.pushes = []
        guard let option = options.first(where: { $0.id == reply.pick }) else {
            await run.update(footprint: footprint)
            await run.update(.refused, detail: "no option was picked", reason: .noPick)
            return
        }
        await run.update(split: .buying)
        try? await Task.sleep(for: .milliseconds(400))
        footprint.agents.append(.init(provider: "scripted", brief: "Buy one \(option.name) (\(option.price ?? "")) from its page on \(option.host). Stop at the checkout form: Threshold fills it in.",
                                      wroteBrief: true, sawNoValue: true, steps: 5, seconds: 31, role: "buyer", engine: "scripted"))
        footprint.releases = [Footprint.Release(endpoint: "http://\(option.host)", profile: profile, fields: [.name, .streetAddress, .postalCode, .tel, .email],
                                                fromDefault: fromDefault ? [.email] : [], commitment: Self.shopOrder([(option.name, nil, 1, option.priceCents ?? 0)]),
                                                approvedAt: Date(), faceID: true)]
        footprint.pushes = [.authorization]
        footprint.held = text.contains("two shops") ? ["address-and-browsing"] : []
        await run.update(footprint: footprint)
        await run.update(.completed, result: "1000")
    }

    /// A time a site's records type, past one ask's rows (milestone 9, C2): the person picks the
    /// day, each row the record's fact as a date, then among that day's times, each the record's
    /// window; this iPhone words both. The labels are the site's, and none names a kind.
    nonisolated private static func chooseTime(_ run: LinkDesk.Run) async {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: Date())
        let days = (1...2).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
        let dayRows = days.enumerated().compactMap { place, day -> ChoiceOption? in
            let parts = calendar.dateComponents([.year, .month, .day], from: day)
            guard let date = CalendarDay(year: parts.year ?? 0, month: parts.month ?? 0, day: parts.day ?? 0) else { return nil }
            return ChoiceOption(id: "day=\(place)", host: "optics.threshold.test", facts: [Fact("Appointment", .date(date), origin: .site)])
        }
        guard let day = try? await run.choose(dayRows).pick, let place = dayRows.firstIndex(where: { $0.id == day }) else {
            await run.update(.refused, detail: "no day was picked", reason: .noPick)
            return
        }
        let times = (0..<3).map { step -> ChoiceOption in
            let from = days[place].addingTimeInterval(TimeInterval(9 * 3600 + step * 1800))
            return ChoiceOption(id: "time=\(step)", host: "optics.threshold.test",
                                facts: [Fact("Appointment", .window(from: from, to: from.addingTimeInterval(1800), zone: TimeZone.current.identifier), origin: .site)])
        }
        guard let time = try? await run.choose(times).pick, times.contains(where: { $0.id == time }) else {
            await run.update(.refused, detail: "no time was picked", reason: .noPick)
            return
        }
        await run.update(.completed, result: "1000")
    }

    /// A choice of more options than the sheet holds (milestone 9, C3): fifteen, asked in two parts, the
    /// two that fit first; the last row brings on the others, and the pick ends the run.
    nonisolated private static func chooseInParts(_ run: LinkDesk.Run) async {
        let kinds = ["Bat box", "Owl box", "Bee block", "Bird table", "Bug hotel", "Feeder", "Frog house", "Hedgehog house", "Ladder feeder", "Nest box", "Pond kit", "Seed tray",
                     "Squirrel box", "Swift box", "Window feeder"]
        let rows = kinds.enumerated().map { place, name in ChoiceOption(id: "kind-\(place)", name: name, priceCents: 1_200 + place * 150, host: "wrenfield.threshold.test") }
        var part = 0
        while true {
            let shown = part == 0 ? Array(rows.prefix(LinkWire.ChoiceAsk.most)) : Array(rows.dropFirst(LinkWire.ChoiceAsk.most))
            guard let pick = try? await run.choose(shown, more: rows.count - shown.count).pick else {
                await run.update(.refused, detail: "no option was picked", reason: .noPick)
                return
            }
            if pick != LinkWire.ChoiceAsk.others { break }
            part = 1 - part
        }
        await run.update(.completed, result: "1000")
    }

    /// A choice nothing the person said decides and no record types (the person's review,
    /// question 5): the page's question and options as the site writes them, the last longer than
    /// the phone keeps; the pick ends the run.
    nonisolated private static func chooseInSiteWords(_ run: LinkDesk.Run) async {
        let words = ["Inside", "Terrace", "Bar counter, facing the open kitchen and the wood-fired oven, first come first served"]
        let rows = words.enumerated().map { place, words in
            ChoiceOption(id: "page=\(place)", host: "pennyfold.threshold.test", facts: [Fact("Seating", .option(LinkWire.ChoiceAsk.cut(words)), origin: .site)])
        }
        guard let pick = try? await run.choose(rows, question: "Seating").pick, rows.contains(where: { $0.id == pick }) else {
            await run.update(.refused, detail: "no option was picked", reason: .noPick)
            return
        }
        await run.update(.completed, result: "1000")
    }

    /// A choice still open before the run (milestone 9): the site's question and answers from its
    /// record, and the mark on what the person's note points to, or on two answers where a note that
    /// decided it and one the vault asks about first disagree. Or `who` the ask means by what they are
    /// to the person: the site's names, marked by a note about them, which goes nowhere else. The frame
    /// holds the notes' ids alone.
    nonisolated private static func askBeforeTheRun(_ run: LinkDesk.Run, disagree: Bool, who: Bool) async {
        func note(_ words: String) -> UUID { SyntheticHousehold.entries(.household).first { $0.text.contains(words) }!.id }
        let (label, answers) = who ? ("With", ["Wyn Abbott", "Wren Abara", "Rowan Abara"]) : disagree ? ("Lining", ["Wool", "Cotton", "Recycled polyester"]) : ("Delivery", ["Standard, 5 days", "Next day", "Collect from the shop"])
        let rows = answers.enumerated().map { place, words in
            ChoiceOption(id: "answer=\(place)", host: who ? "courts.threshold.test" : "blankets.threshold.test", facts: [Fact(label, .option(words), origin: .site)])
        }
        let marks = who ? [(1, note("my partner"))] : disagree ? [(0, note("natural fibres")), (1, note("allergic to wool"))] : [(0, note("tight budget"))]
        guard let pick = try? await run.choose(rows, question: label, marks: marks.map { .init(option: rows[$0.0].id, note: $0.1) }).pick,
              rows.contains(where: { $0.id == pick }) else {
            await run.update(.refused, detail: "no answer was picked", reason: .noPick)
            return
        }
        await run.update(.completed, result: "1000")
    }

    /// The brief an answer's agent got (milestone 7, B4).
    nonisolated static let answerBrief = "Find out on brook-help.threshold.test which day the direct debit is taken. Find the page that answers it and stop there."

    /// An answer a site's records show (milestone 7, B4): the direct debit's page and its facts.
    nonisolated static let answer = Answer(host: "brook-help.threshold.test", subject: "Direct debit",
                                           facts: [Fact("Payment day", .text("The 1st of each month, or a day you choose"), origin: .site),
                                                   Fact("Changing the day", .text("Online, up to 5 days before"), origin: .site)])

    /// The shop's checkout fields (the mock shop's form), and the order its signal names.
    nonisolated static let shopFields: [AutofillField] = [.name, .email, .tel, .streetAddress, .postalCode, .country, .ccName, .ccNumber, .ccExp, .ccCSC]
    nonisolated static let order = shopOrder([("Plain white t-shirt", (label: "Size", words: "M"), 1, 1800), ("Canvas tote bag", nil, 2, 1800)])

    /// An order's facts, as a shop's record holds them: each line's item, option, quantity and
    /// price under one group, and the total, in US cents.
    nonisolated static func shopOrder(_ lines: [(item: String, option: (label: String, words: String)?, quantity: Int, eachCents: Int)]) -> Commitment {
        func usd(_ cents: Int) -> Fact.Value { .money(Money(minorUnits: cents, currency: "USD")) }
        var facts: [Fact] = []
        for (place, line) in lines.enumerated() {
            let group = place + 1
            facts.append(Fact("Item", .text(line.item), origin: .chosen, group: group))
            if let option = line.option { facts.append(Fact(option.label, .option(option.words), origin: .chosen, group: group)) }
            facts.append(Fact("Quantity", .count(line.quantity), origin: .chosen, group: group))
            facts.append(Fact("Price each", usd(line.eachCents), origin: .site, group: group))
        }
        facts.append(Fact("Total", usd(lines.reduce(0) { $0 + $1.quantity * $1.eachCents }), origin: .site))
        return Commitment(facts: facts)
    }

    /// The clinic behind a sign-in (milestone 8, C3 and C5), as `threshold-dev link serve --ask`'s
    /// samples ask for it: its site, the sign-in with what Threshold chooses there, and the visit
    /// with its reason, the doctor and their focus, the time and the clinic.
    nonisolated static let clinic = "http://ferrowyn.threshold.test"
    nonisolated static let clinicBrief = "Book a new appointment here."
    /// The probe's bid (milestone 9, C2): a commitment of facts alone, from a site no code on the
    /// phone knows, worded as any other.
    nonisolated static var bid: Commitment {
        let closes = Calendar.current.date(byAdding: .day, value: 2, to: Calendar.current.startOfDay(for: Date()))!.addingTimeInterval(18 * 3600)
        return Commitment(site: "Quillmoor Auctions", action: "Place bid", facts: [
            Fact("Lot", .text("Walnut writing desk"), origin: .chosen),
            Fact("Lot number", .reference("14"), origin: .site),
            Fact("Maximum bid", .money(Money(minorUnits: 6000, currency: "USD")), origin: .entered),
            Fact("Bidding closes", .time(closes, zone: TimeZone.current.identifier), origin: .site),
        ])
    }

    /// A screen repair (the person's review, 2026-12-18): the site's page holds the service and the
    /// time, and has no place for the issue the person decided, which the sheet shows under them as
    /// "the site's page doesn't say this".
    nonisolated static var repair: Commitment {
        let at = Calendar.current.date(byAdding: .day, value: 3, to: Calendar.current.startOfDay(for: Date()))!.addingTimeInterval(10.5 * 3600)
        return Commitment(site: "Mendwick Repairs", action: "Book repair", facts: [
            Fact("Service", .text("Screen repair"), origin: .chosen),
            Fact("Appointment", .time(at, zone: TimeZone.current.identifier), origin: .chosen),
            Fact("Price", .money(Money(minorUnits: 8900, currency: "USD")), origin: .site),
        ])
    }

    /// What the person decided that the page `text` picks has no place for: a repair's issue, and
    /// that they'd wait while it's done, a yes or no.
    nonisolated static func notHeld(for text: String) -> [DecidedFact] {
        text.contains(" repair") ? [DecidedFact("Issue", .equal, [.text("Cracked glass")], source: .ask), DecidedFact("Wait for it", .equal, [.yesNo(true)], source: .ask)] : []
    }

    /// What went with the site's forms on the way to a workshop's booking that its last page doesn't show, two of them set by the site (one, sent again), what it wants
    /// agreed to, and whether it was sent once already.
    nonisolated static func beside(for text: String) -> SheetLines? {
        guard text.contains("workshop") else { return nil }
        // Three things the site had set that nobody asked for: one that's needed there, one that came out, and one the total didn't follow.
        if text.contains("extras") {
            return SheetLines(entered: [.init("How many people are coming?", "4", .said)])
                .adding([.init("Extras: Loom hire, $6 a person", "No", .takenOut, was: "Yes"), .init("Materials: Wool pack, $18", "Yes", .unasked), .init("Lunch: Set menu, $11", "No", .takenOutSameTotal, was: "Yes"), .init("Price for each person", "$42.00", .changed, was: "$35.00"), .init("Which room", "South room", .site)])
        }
        let terms = ["I'll be there ten minutes before the start and leave the loom as I found it."]
            + (text.contains("long terms") ? [longTerms(text.contains("very long") ? SheetLines.longestAgreed - 77 : 1_260)] : [])
        return SheetLines(entered: [.init("How many people are coming?", "4", .said), .init("Extras: Loom hire, $6 a person", "Yes", .site),
                                    .init("Anything your host should know?", "We can't manage stairs.", .note)]
                              + (text.contains("again") ? [] : [.init("Which room", "South room", .site)]),
                          agreements: text.contains("terms") ? terms.map(SheetLines.Agreement.init) : [], isAgain: text.contains("again"))
    }

    /// A hall's terms in whole sentences, at most `length` characters, the last one its own.
    nonisolated static func longTerms(_ length: Int) -> String {
        let more = "I understand that places are held for one hour and that the hall may change the room on the day. ", last = "That's all of the hall's terms."
        return String(repeating: more, count: (length - last.count) / more.count) + last
    }

    /// The places in `commitment` of what nobody decided, for the asks that say so (milestone 9, C3):
    /// "you decide" leaves a booking its time, and the shop's second line its count; "my dentist"
    /// leaves who it's with to a role (B2).
    nonisolated static func undecided(for text: String, in commitment: Commitment) -> [Int] {
        commitment.facts.indices.filter { place in
            let fact = commitment.facts[place]
            if fact.value.type == .party { return text.contains("my dentist") }
            guard text.contains("you decide"), fact.origin != .site else { return false }
            switch fact.value {
            case .window, .time, .option: return true
            case .count(let count): return count > 1
            default: return false
            }
        }
    }

    /// The places in `commitment` of what a note of the person's decided (B2 and C3): who it's with
    /// for "my usual dentist", and a size for "my usual size".
    nonisolated static func noted(for text: String, in commitment: Commitment) -> [Int] {
        commitment.facts.indices.filter { place in
            switch commitment.facts[place].value.type {
            case .party: text.contains("my usual dentist")
            case .option: text.contains("my usual size")
            default: false
            }
        }
    }

    nonisolated private static var clinicSignedIn: Footprint.Release {
        Footprint.Release(endpoint: clinic, profile: SyntheticHousehold.clinicSignIn, fields: [.currentPassword, .username], fromDefault: [], commitment: clinicSignIn,
                          approvedAt: Date(), faceID: true)
    }
    nonisolated static let clinicSignIn = Commitment(facts: [
        Fact("Site", .party("Ferrowyn Clinic"), origin: .site),
        Fact("On this task", .text("a reason, a doctor and a time"), origin: .site),
    ])
    nonisolated static var visit: Commitment {
        let morning = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 10)) ?? Date(timeIntervalSince1970: 1_797_501_600)
        return Commitment(facts: [
            Fact("Reason", .text("New concern or symptom"), origin: .chosen, group: 1),
            Fact("Detail", .text("30 minutes"), origin: .chosen, group: 1),
            Fact("With", .text("Dr. Ada Quillfeather"), origin: .site),
            Fact("Focus", .text("Headaches and migraine"), origin: .site),
            Fact("When", window(morning, minutes: 30), origin: .chosen),
            Fact("Where", .party("Ferrowyn Clinic"), origin: .site),
        ], made: [Commitment.Made("Note", .note), Commitment.Made("Summary", .summary)])
    }

    /// A time held from `start` for `minutes`.
    nonisolated static func window(_ start: Date, minutes: Double) -> Fact.Value {
        .window(from: start, to: start.addingTimeInterval(minutes * 60), zone: "UTC")
    }

    /// The endpoint a checkout task's words pick, lowercased (milestone 6 breadth): the clinic's
    /// sign-in ("sign in") or visit ("visit"), a form's (" form"), a change's (starting "move "),
    /// a booking's ("booking"), a message's ("message", which asks for no detail), or the shop's.
    nonisolated static func endpoint(for text: String) -> (url: String, fields: [AutofillField], commitment: Commitment) {
        if let given = givenCheckout {
            return (given.url, given.fields, given.commitment)
        }
        if text.contains("sign in") {
            return (clinic, [.currentPassword, .username], clinicSignIn)
        }
        if text.contains(" bid") {
            return ("http://auction.threshold.test", [.name, .email], bid)
        }
        if text.contains(" workshop") {
            let start = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 12, hour: 14)) ?? Date(timeIntervalSince1970: 1_797_084_000)
            let workshop = Commitment(site: "Loom Hall", action: "Book places", facts: [
                Fact("Workshop", .text("Weaving for beginners"), origin: .chosen), Fact("Start", .time(start, zone: TimeZone.current.identifier), origin: .chosen),
                Fact("Total", .money(Money(minorUnits: 14_000, currency: "USD")), origin: .site)])
            return ("http://loom-hall.threshold.test", [.name, .tel], workshop)
        }
        if text.contains(" repair") {
            return ("http://mendwick.threshold.test", [.name, .tel], repair)
        }
        if text.contains("visit") {
            return (clinic, [.tel], visit)
        }
        if text.contains(" form") {
            let form = Commitment(facts: [Fact("Form", .text("Ask for a payment break"), origin: .site), Fact("To", .party("Brook Energy"), origin: .chosen),
                                          Fact("What's changed?", .text("Change in income"), origin: .entered),
                                          Fact("For how many months?", .text("3"), origin: .entered)])
            return ("http://brook-energy.threshold.test", [.name, .email], form)
        }
        if text.hasPrefix("move ") {
            let start = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 14)) ?? Date(timeIntervalSince1970: 1_796_997_600)
            let change = Commitment(facts: [Fact("Booking", .text("Saturday 08:00 to Fennwick"), origin: .site), Fact("Reference", .reference("FR-4821"), origin: .site),
                                            Fact("Change", .text("Move it"), origin: .chosen), Fact("New time", window(start, minutes: 50), origin: .chosen)])
            return ("http://rail-changes.threshold.test", [.email], change)
        }
        if text.contains("booking") {
            let start = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 9)) ?? Date(timeIntervalSince1970: 1_796_893_200)
            let booking = Commitment(facts: [Fact("Service", .text("Haircut"), origin: .chosen, group: 1), Fact("Detail", .text("30 minutes"), origin: .chosen, group: 1),
                                             Fact("When", window(start, minutes: 30), origin: .chosen), Fact("Where", .party("Studio Fennick"), origin: .site),
                                             Fact("Total", .money(Money(minorUnits: 4000, currency: "USD")), origin: .site)])
            return ("http://book.threshold.test", [.name, .email, .tel], booking)
        }
        if text.contains("message") {
            return ("http://talk.threshold.test", [], Commitment(facts: [Fact("To", .party("Ash"), origin: .chosen),
                                                                             Fact("Text", .text("Running ten minutes late, save me a seat."), origin: .entered)]))
        }
        return ("http://shop.threshold.test", shopFields, order)
    }

    /// What an ask for `fields`, each of which the site requires, takes from whom, as the Mac's
    /// filler works it out (`FormOffer`): a row for each profile, and the suggestion's.
    nonisolated private static func offer(_ choices: ReleaseChoices, requiring fields: [AutofillField]) -> ReleaseOffer? {
        let rows = choices.rows(requiring: fields)
        let own = rows.first { $0.profile == choices.suggested?.profile }
        let asked = own?.fields ?? (rows.isEmpty ? fields.filter { choices.standard.answerable.contains($0) } : Set(rows.flatMap(\.fields)).sorted())
        return choices.offer(for: AuthorizationRequest(endpoint: "", fields: asked, commitment: Commitment(facts: []), approvalOnly: fields.isEmpty, whose: rows))
    }

    /// Asks for the release, for the endpoint `text` picks, as the Mac's handoff
    /// does, and ends the run by its answer. `withdraws`: the run ends two seconds in instead, which withdraws the ask.
    nonisolated private static func release(_ run: LinkDesk.Run, text: String, compartment: Compartment, choices: ReleaseChoices, withdraws: Bool,
                                            draw: Footprint.Draw) async {
        let endpoint = endpoint(for: text)
        // A sign-in is released from the vault's sign-ins entry for the site, as the Mac's
        // `RunSignIn` asks it (milestone 8, C3); the rest from the draw's profile, or the person's pick.
        let entry = AutofillField.isSignIn(endpoint.fields) ? compartment.signIn(origin: endpoint.url).map { entry in
            ReleaseChoice(profile: entry.id, label: entry.site, held: Set(entry.fields).intersection(AutofillField.signIn))
        } : nil
        guard let offer = entry.map({ ReleaseOffer(profile: $0.profile, fields: endpoint.fields.filter($0.held.contains), fromDefault: []) })
            ?? (AutofillField.isSignIn(endpoint.fields) ? nil : Self.offer(choices, requiring: endpoint.fields)) else {
            await run.update(.failed, detail: "the fixture's profile or sign-in can't answer the site's fields", reason: .formRefused)
            return
        }
        let suggested = entry ?? choices.all.first { $0.profile == offer.profile }
        // The person's own content the commitment makes, a visit's note and summary (C5), rides
        // in the commitment (milestone 9, A1).
        let ask = {
            try await run.ask(endpoint: endpoint.url, fields: offer.fields, choice: suggested, fromDefault: offer.fromDefault, commitment: endpoint.commitment,
                              notHeld: notHeld(for: text), undecided: undecided(for: text, in: endpoint.commitment),
                              noted: noted(for: text, in: endpoint.commitment), whose: offer.whose ?? [], beside: beside(for: text))
        }
        if withdraws {
            // Not awaited: the runner returns, and the desk withdraws what it left open.
            Task { _ = try? await ask() }
            try? await Task.sleep(for: .seconds(2))
            await run.update(.failed, detail: "the run stopped at checkout, before the handoff", reason: .stoppedAtTheSignal)
            return
        }
        do {
            let answer = try await ask()
            try? await Task.sleep(for: .milliseconds(300))
            await run.cleared(answer.ask.request, held: .milliseconds(300))
            let release = Footprint.Release(endpoint: answer.ask.endpoint, profile: answer.profile, fields: answer.ask.terms(from: answer.profile)?.fields ?? [],
                                            fromDefault: answer.fromDefault, commitment: answer.ask.commitment, approvedAt: answer.approvedAt, faceID: true,
                                            content: answer.ask.commitment.makes, notHeld: answer.ask.notHeld,
                                            undecided: answer.ask.undecided, noted: answer.ask.noted)
            await run.update(footprint: footprint(brief(for: text), draw: draw, releases: [release], checksPassed: true))
            await run.update(.completed, result: "1000")
        } catch is CancellationError {
        } catch let error as LinkDesk.AskError {
            await run.update(footprint: footprint(brief(for: text), draw: draw, releases: [], checksPassed: false, reached: .beforeTheLastStep))
            switch error {
            case .declined: await run.update(.refused, detail: "the release wasn't approved: \(error)", reason: .declined)
            case .expired: await run.update(.refused, detail: "the release wasn't approved: \(error)", reason: .noFaceID)
            case .withdrawn: await run.update(.refused, detail: "the release wasn't approved: \(error)", reason: .withdrawn)
            }
        } catch {
            await run.update(.failed, detail: "\(error)", reason: .handoffFailed)
        }
    }
}

extension FrameReassembler {
    /// The one frame in `data`, a whole frame as `FrameCodec` wrote it.
    static func single(_ data: Data) throws -> RawFrame<Vocabulary>? {
        var reader = FrameReassembler<Vocabulary>(maxFrameLength: LinkWire.maxFrameLength)
        return try reader.feed(data).first
    }
}
/// The fixture's calendar: the scripted one, whose first Allow Once can wait at iOS's prompt
/// for the moments' screenshot of it.
final class FixtureCalendar: EventSource, @unchecked Sendable {
    private let inner: ScriptedEventSource
    private let holds: Bool

    init(_ inner: ScriptedEventSource, holds: Bool) {
        self.inner = inner
        self.holds = holds
    }

    func access() async -> CalendarAccess { await inner.access() }

    func requestAccess() async -> CalendarAccess {
        if holds {
            while !Task.isCancelled { try? await Task.sleep(for: .seconds(60)) }
        }
        return await inner.requestAccess()
    }

    func calendars() async -> [SourceCalendar] { await inner.calendars() }

    func slots(in calendars: Set<String>, overlapping window: DateInterval) async throws -> [Slot] {
        try await inner.slots(in: calendars, overlapping: window)
    }
}
#endif
