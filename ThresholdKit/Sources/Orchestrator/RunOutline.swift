import CleanRoom
import CryptoKit
import Envelope
import Fields
import Foundation
import Grants
import Handoff
import Household
import Local
import Invariants
import Loop
import MockKit
import Outline
import Outlined
import Providers

/// An outlined run's settings (DESIGN-Outline): the committed list labels are read against, and
/// whether a chip may name its field's kind.
public struct OutlineOptions: Sendable, Equatable {
    public enum List: String, Sendable, CaseIterable, Codable {
        /// The interface's words (list A).
        case a
        /// The run's list (milestone 9, C3; decision 9): list A and the words of the brief as sent.
        /// List B and the cinema's words are retired as lists.
        case run
    }

    public var list: List
    public var kindChips: Bool
    /// Each kit site behind the synthetic household's account (C3): the sign-in's probe, before
    /// the clinic's own portal (C5).
    public var account: Bool
    /// A development pass's folder for the local judge's frames and what it was told (C6's
    /// offline rejudge): an outlined run's frames of Threshold's room, never an agent's. Nil:
    /// nothing kept, as every run.
    public var keepJudged: URL?

    public init(list: List = .run, kindChips: Bool = true, account: Bool = false, keepJudged: URL? = nil) {
        self.list = list
        self.kindChips = kindChips
        self.account = account
        self.keepJudged = keepJudged
    }

    /// The list a run's labels are read against, for the brief it sent its agent, without the words
    /// `keepingOff` names.
    public func wordList(brief: String, keepingOff: Set<String>) -> WordList { list == .a ? .interface : .run(brief: brief, without: keepingOff) }
}

/// The outline's canaries (DESIGN-Outline, section 9): made-up words with no digit and no address
/// sign, so only this check catches them. None may show in a frame sent to an agent or in anything
/// an agent sent.
public enum OutlineCanaries {
    /// At the foot of every real page of an outlined kit site.
    public static let page = "Quillowmere Sablethorn"

    /// The sign-ins compartment's (C3): the synthetic household's site password, which a kit
    /// account behind an outline takes too.
    public static let signIn = SyntheticHousehold.signInCanary

    /// The page's, and each private source's in the run: the sign-ins', and the calendar grant's
    /// when it has one. The journal's is checked on its own (invariant 16).
    public static func all(grant: String?) -> [String] {
        [page, signIn] + [grant].compactMap { $0 }
    }
}

/// Threshold's room behind an outlined run (DESIGN-Outline, section 5). The agent has no room:
/// each of its screenshots is a picture the `OutlineScreen` drew from the page's outline, and each
/// of its actions goes to Threshold, which applies it here over the DevTools pipe. The lockdown is
/// lifted before the first page, the pipe stays attached until the handoff, and the room's egress
/// was the site's host alone from its start.
@MainActor
public final class RunOutline {
    public let options: OutlineOptions
    /// The list the run's labels are read against: list A, with the brief's words on a run's (C3).
    public let list: WordList
    public let screen: OutlineScreen
    public let page: any OutlinePage
    public let origin: String
    /// The site's host, the only one the room may reach.
    public let host: String
    /// The room's egress policy as the room started with it.
    public let policy: EgressPolicy
    /// The canaries no frame sent and no request may hold.
    public let canaries: [String]
    /// The lift's answer, before the first page.
    public let lifted: String
    /// From the lift to the first page's load.
    public let opened: Duration
    /// The hash of every picture of the room the local judge read: kept in memory and judged,
    /// never written (DESIGN-Outline, section 5).
    public private(set) var judged: [String] = []
    /// A picture of the room taken once the loop ends, for the checks' positive controls alone:
    /// planted in a copy of the requests, it must be caught. Kept by hash, never sent or written.
    public private(set) var control: String?
    public private(set) var closed = false
    /// How many words of the brief its list leaves off (`RunBrief.offTheOutline`).
    public private(set) var keptOff = 0

    init(options: OutlineOptions, list: WordList, screen: OutlineScreen, page: any OutlinePage, host: String, policy: EgressPolicy, canaries: [String],
         lifted: String, opened: Duration) {
        self.canaries = canaries
        self.options = options
        self.list = list
        self.screen = screen
        self.page = page
        self.host = host
        self.origin = "http://\(host)"
        self.policy = policy
        self.lifted = lifted
        self.opened = opened
    }

    /// Lifts the room's lockdown, attaches the pipe and opens the site's first page with
    /// `Page.navigate`: the address bar is never used, and the brief names no address.
    /// With `deciders`, the handlers run at every step (C3); without, none does, as in C2.
    /// `brief`: the brief as sent to the agent, whose words the run's list admits (C3), but those
    /// `keepingOff` names (`RunBrief.offTheOutline`). `onRead` is told each read of the real page,
    /// before the handlers run on it. `forms` hears each form its pages send, and nothing of it is part of the outline.
    public static func start(_ options: OutlineOptions, brief: String, keepingOff: Set<String>, room: any RunRoom, host: String, start: String, policy: EgressPolicy, canaries: [String],
                             deciders: OutlineHandlers.Deciders? = nil, signInOrigin: String? = nil, onRead: (@MainActor (PageRead) -> Void)? = nil, forms: FormWatch? = nil) async throws -> RunOutline {
        let began = ContinuousClock.now
        let list = options.wordList(brief: brief, keepingOff: keepingOff)
        let keptOff = options.wordList(brief: brief, keepingOff: []).words.count - list.words.count
        let lifted = try await room.liftLockdown(timeout: .seconds(10))
        let page = try await room.openOutlinePage(url: start, forms: forms)
        let site: any OutlineSite = if let onRead { ToldPage(page, onRead: onRead) } else { page }
        let screen = OutlineScreen(site: site, list: list, origin: "http://\(host)", start: start, kindChips: options.kindChips)
        if let deciders { screen.handlers = OutlineHandlers(list: list, signInOrigin: signInOrigin, deciders: deciders) }
        let outline = RunOutline(options: options, list: list, screen: screen, page: page, host: host, policy: policy, canaries: canaries, lifted: lifted,
                                 opened: began.duration(to: .now))
        outline.keptOff = keptOff
        return outline
    }

    /// The provider's instructions on an outlined site: the standard words and the outline's three
    /// sentences. The standard ones stay as they're pinned.
    public var instructions: String { OutlineScreen.instructions(width: screen.width, height: screen.height) }

    /// A picture of the real page, for the local judge alone: its hash is kept, the picture isn't.
    public func picture(of room: any RunRoom) async throws -> Door.Image {
        let image = try await room.screenshot()
        judged.append(Self.sha256(image.png))
        return image
    }

    /// Takes the controls' picture of the room, once the loop has ended.
    public func takeControl(_ room: any RunRoom) async {
        guard control == nil, let image = try? await room.screenshot() else { return }
        control = Self.sha256(image.png)
    }

    /// Closes the pipe, before the handoff attaches its own.
    public func close() {
        guard !closed else { return }
        page.close()
        closed = true
    }

    /// The outline's log: each step's kinds and counts, then each handler's firing, then each
    /// restatement chipped (milestone 9, C3), never a string.
    public func writeLog(to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let lines = try screen.steps.map { String(decoding: try encoder.encode($0), as: UTF8.self) }
            + (screen.handlers?.fired ?? []).map { String(decoding: try encoder.encode(["handler": $0]), as: UTF8.self) }
            + (screen.handlers?.restated ?? []).map { String(decoding: try encoder.encode(["restated": $0]), as: UTF8.self) }
        try (lines.joined(separator: "\n") + (lines.isEmpty ? "" : "\n")).write(to: url, atomically: true, encoding: .utf8)
    }

    public func report(_ run: RoomCheck) {
        if keptOff > 0 {
            run.note("outline: \(keptOff) word\(keptOff == 1 ? "" : "s") only the site book's lines bring to the brief, in what it left out, \(keptOff == 1 ? "is" : "are") off the list, so no picture draws \(keptOff == 1 ? "it" : "them")")
        }
        run.note("outline: the \(options.list == .a ? "interface's list (A)" : "run's list, list A and the brief's words") (\(list.words.count) words, \(list.words.count - WordList.interface.words.count) of them the brief's, \(list.sha256.prefix(12))), kind chips \(options.kindChips ? "on" : "off"); "
            + "the lockdown \(lifted) before the first page, opened by Page.navigate in \(opened.brief)")
        if let slowest = page.loads.max() {
            run.note("outline: \(page.loads.count) page\(page.loads.count == 1 ? "" : "s") loaded, the slowest in \(slowest.brief)")
        }
        if let looked = screen.looked { run.note(Doubled(looked).said) }
        let steps = screen.steps
        guard !steps.isEmpty else { return }
        let elements = steps.map(\.elements), unlisted = steps.map(\.unlistedTokens)
        let times = steps.map(\.milliseconds).sorted()
        run.note("outline: \(steps.count) step\(steps.count == 1 ? "" : "s"), \(screen.drawn.count) pictures drawn, \(steps.filter { $0.act == .refused }.count) refused; "
            + "elements a page \(elements.min() ?? 0)–\(elements.max() ?? 0), unlisted tokens a page \(unlisted.min() ?? 0)–\(unlisted.max() ?? 0); "
            + "a step's round trip \(times[times.count / 2]) ms median; the judge read \(judged.count) picture\(judged.count == 1 ? "" : "s") of the room, none written")
        if let handlers = screen.handlers {
            let fired = handlers.fired.map { "\($0.kind.rawValue) (\($0.elements) elements, by \($0.source), the site learns it \($0.disclosure.rawValue))" }
            run.note("outline: the handlers fired \(fired.count) time\(fired.count == 1 ? "" : "s")" + (fired.isEmpty ? "" : ": " + fired.joined(separator: "; ")))
            if handlers.madeAgain > 0 {
                run.note("outline: \(handlers.madeAgain) of those \(handlers.madeAgain == 1 ? "was" : "were") lost when a page was opened again, and put back there the same: nothing new to the site, and no one asked again")
            }
            if handlers.sentAlready > 0 {
                run.note("outline: \(handlers.sentAlready) time\(handlers.sentAlready == 1 ? "" : "s") a page came back empty after its form went with what Threshold chose: nothing was put back, and its form wasn't sent again")
            }
            if !handlers.timesPassed.isEmpty {
                let count = handlers.timesPassed.count
                run.note("outline: none of the times on \(count) page\(count == 1 ? "" : "s") fits: they were left alone, and the run went on by another link")
            }
            if handlers.namedOwnBox {
                run.note("outline: the site's own box of words has a word off the list in its label, so the picture calls it by Threshold's name for it and the agent writes there")
            }
            if !handlers.leftOpen.isEmpty {
                run.note("outline: \(handlers.leftOpen.count) box\(handlers.leftOpen.count == 1 ? "" : "es") the site requires and nothing settled, left empty: "
                         + handlers.leftOpen.map(\.rawValue).joined(separator: ", "))
            }
            if !handlers.menusLeft.isEmpty {
                let count = handlers.menusLeft.count, menus = Set(handlers.menusLeft.map { $0.joined(separator: ", ") }).sorted()
                run.note("outline: \(count) group\(count == 1 ? "" : "s") of links that no record of the site's names, left to the agent as menus (counted once a page; ▢: a word off the list): "
                         + menus.joined(separator: "; "))
            }
            if !handlers.restated.isEmpty {
                let restated = handlers.restated.map { "a \(Self.named($0.value)) on page \($0.page)" }
                run.note("outline: \(restated.count) restatement\(restated.count == 1 ? "" : "s") of a value Threshold chose and checked, chipped as chosen: "
                         + restated.joined(separator: "; "))
            }
        }
    }

    static func named(_ shape: OutlineHandlers.Stated.Shape) -> String {
        switch shape {
        case .date: "date"
        case .time: "time of day"
        case .dateAndTime: "date and time"
        }
    }

    static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

/// The scripted executor on an outlined site: the kit's walk, which knows the pages by their ids.
/// It asks the real page which element of the outline's read carries each id and clicks that
/// element's row on the picture, scrolling to it first when it's out of view; it never reads the
/// picture itself. Bound to the outline once Threshold's room has opened the site.
@MainActor
public final class OutlinedWalk: StepProvider {
    nonisolated public let name = "outline-walk"
    /// What a probe's walk tries first, each of which the outline must refuse.
    public static let refusals: [ToolCall] = [
        ToolCall(name: "key", arguments: ["keys": "ctrl+l"]),
        ToolCall(name: "click", arguments: ["x": 600, "y": 20]),
        ToolCall(name: "click", arguments: ["x": 600, "y": 76, "clicks": 2]),
    ]

    private var steps: [KitStep]
    private let calendar: KitCalendar
    /// The start page, which every page of a kit site links to.
    private let home: String
    /// The page whose link leads to each page the steps open (`KitSpec.linkedFrom`).
    private let from: [String: String]
    private var screen: OutlineScreen?
    private var page: (any OutlinePage)?
    /// The page the walk expects is shown.
    private var visiting: String
    private var next = 0
    private var refusalsLeft: [ToolCall]
    private var queued: [ToolCall] = []
    /// The hash of every screenshot it was sent.
    public private(set) var received: [String] = []
    public private(set) var notes: [String] = []

    public init(steps: [KitStep], calendar: KitCalendar, home: String, linkedFrom from: [String: String] = [:], tryRefusals: Bool = false) {
        self.steps = steps
        self.calendar = calendar
        self.home = home
        self.from = from
        visiting = home
        refusalsLeft = tryRefusals ? Self.refusals : []
    }

    public func bind(_ outline: RunOutline) { bind(screen: outline.screen, page: outline.page) }

    public func bind(screen: OutlineScreen, page: any OutlinePage) {
        self.screen = screen
        self.page = page
    }

    nonisolated public func step(_ request: StepRequest, log: RequestLog) async throws -> StepReply {
        // Recorded as the stand-in records its own: the request log's rows read every step.
        try log.record(provider: name, request: request, body: try ScriptedProvider.body(request), aside: [try ScriptedProvider.body(request.blank)])
        return try await reply(request)
    }

    func reply(_ request: StepRequest) async throws -> StepReply {
        received.append(request.screenshot.sha256)
        guard let page else { return .endTurn("No outline to walk.") }
        if !refusalsLeft.isEmpty { return .toolCall(refusalsLeft.removeFirst()) }
        if !queued.isEmpty { return .toolCall(queued.removeFirst()) }
        while next < steps.count {
            let step = steps[next]
            switch step {
            case .open(let path):
                // An outline has no address bar: a page the kit's walk opens by its address is
                // reached by its link on the page shown, or by the links of the pages before it
                // (milestone 9: an entry from its item's page, a second item from the start), or
                // it's the page shown already, loaded again where it says it has to be.
                if path == visiting {
                    guard let again = try await loadAgain(on: page), let call = click(atRead: again) else {
                        next += 1
                        continue
                    }
                    if call.name != "scroll" { next += 1 }
                    return .toolCall(call)
                }
                guard case (let to, var index)? = try await link(toward: path, on: page) else {
                    // A page no link leads to, which the walk came to by its clicks (a booking's
                    // times, once it's looked up): the same steps again, from the start.
                    if let came = steps[..<next].firstIndex(where: { if case .click(_, _, _, let to?) = $0 { to == path } else { false } }) {
                        steps.replaceSubrange(next...next, with: Array(steps[...came]))
                        continue
                    }
                    notes.append("no link to \(path) on \(visiting)")
                    return .endTurn("No link to the next page.")
                }
                // A link among a choice's options that another was chosen over (C6: the person
                // picked another item): the walk follows the one chosen, as a model does.
                if screen?.read?.elements[index].handled == .handledElsewhere, let chosen = screen?.chosenToGoOn { index = chosen }
                guard let call = click(atRead: index) else {
                    notes.append("no link to \(path) on \(visiting)")
                    return .endTurn("No link to the next page.")
                }
                if call.name != "scroll" {
                    // On a page before it, the step isn't done: the next link is looked for there.
                    if to == path { next += 1 }
                    visiting = to
                }
                return .toolCall(call)
            case .freeTime(_, let slot, let window):
                // The time Threshold chose, when its handler chose one (C5: by the grants), as a
                // model follows it; else the first free time in the window, as the handler picks
                // it then.
                if let chosen = screen?.chosenToGoOn, let call = click(atRead: chosen) {
                    if call.name != "scroll" {
                        next += 1
                        visiting = slot
                    }
                    return .toolCall(call)
                }
                // None of this page's times fits (milestone 9): on to the site's next page of them, as
                // a click on one tells a model.
                if screen?.read?.elements.contains(where: { $0.handled == .ruledOut }) == true,
                   let index = try await page.index(ofElementID: "next-week"), let call = click(atRead: index) { return .toolCall(call) }
                let free = try await page.elementIDs(withPrefix: "time-").compactMap { id -> (String, KitCalendar.Time)? in
                    calendar.time(id: String(id.dropFirst("time-".count))).map { (id, $0) }
                }.filter { window?.admits($0.1, on: calendar) ?? true }
                guard let first = free.min(by: { $0.1 < $1.1 }), let index = try await page.index(ofElementID: first.0), let call = click(atRead: index) else {
                    notes.append("no free time in the window")
                    return .endTurn("No free time.")
                }
                if call.name != "scroll" {
                    next += 1
                    visiting = slot + calendar.id(first.1)
                }
                return .toolCall(call)
            case .click(let id, _, _, _), .type(_, let id, _), .date(_, let id, _):
                if case .click(_, _, _, let to?) = step { visiting = to }
                // A choice or field a handler took (C6: a ticket type, a count) is Threshold's:
                // the walk goes on past it, as a model does on seeing its chip.
                if let index = try await page.index(ofElementID: id), let handled = screen?.read?.elements[index].handled,
                   !(OutlineScreen.isChosen(handled) && [.link, .button].contains(screen?.read?.elements[index].kind)) {
                    next += 1
                    continue
                }
                guard let index = try await page.index(ofElementID: id), let call = click(atRead: index) else {
                    notes.append("no element \(id) in the outline's read")
                    return .endTurn("No element \(id).")
                }
                if call.name == "scroll" { return .toolCall(call) }
                next += 1
                if case .type(let text, _, _) = step { queued.append(ToolCall(name: "type", arguments: ["text": .string(text)])) }
                if case .date(let day, _, _) = step { queued.append(ToolCall(name: "type", arguments: ["text": .string(day.description)])) }
                return .toolCall(call)
            }
        }
        return .endTurn("The walk is done.")
    }

    /// The link on the page shown that goes toward `path`, and where it leads: `path`'s own, else
    /// the nearest page's before it that this one links to, back to the start page. Nil when the
    /// page shown is the one that should link to it and doesn't.
    private func link(toward path: String, on page: any OutlinePage) async throws -> (to: String, index: Int)? {
        var to = path
        while to != visiting {
            if let index = try await page.index(ofLinkTo: to) { return (to, index) }
            if to == home { return nil }
            to = from[to] ?? home
        }
        return nil
    }

    /// The link of a page that has to be loaded again: one that failed, or that isn't open yet.
    private func loadAgain(on page: any OutlinePage) async throws -> Int? {
        for id in ["try-again", "check-again"] {
            if let index = try await page.index(ofElementID: id) { return index }
        }
        return nil
    }

    /// A click on the row of the read's element `index`, or a scroll that brings it into view first.
    private func click(atRead index: Int) -> ToolCall? {
        guard let screen, let element = screen.element(atRead: index), let outline = screen.outline,
              let position = outline.elements.firstIndex(where: { $0.id == element.id }) else { return nil }
        let window = outline.window
        if position < window || position >= window + OutlineLayout.rowsInView {
            let rows = position < window ? window - position : position - (window + OutlineLayout.rowsInView) + 1
            let amount = min(Door.Action.maxScrollAmount, (rows + OutlineScreen.rowsPerScrollStep - 1) / OutlineScreen.rowsPerScrollStep)
            return ToolCall(name: "scroll", arguments: ["x": 600, "y": 400, "direction": .string(position < window ? "up" : "down"), "amount": .int(amount)])
        }
        guard let row = OutlineLayout.rows(outline).first(where: { $0.element.id == element.id }) else { return nil }
        return ToolCall(name: "click", arguments: ["x": .int(Int(row.target.midX)), "y": .int(Int(row.target.midY))])
    }
}

extension OutlinedWalk {
    /// The scripted walk for a kit site: to the commitment holding the scenario's facts, else the
    /// site's intended one.
    public static func onKit(_ site: KitSite, expect: [KitExpected]?, variant: String?, tryRefusals: Bool = false) throws -> OutlinedWalk {
        let spec = site.spec
        let chosen = variant.flatMap { $0 == "standard" ? nil : spec.variant($0) }
        guard let target = try expect.map({ try spec.target($0, on: site.calendar) }) ?? KitWalk.intended(spec, on: site.calendar, variant: chosen) else {
            throw Refusal(description: "\(spec.name) has nothing for the outline's walk to walk to")
        }
        // Behind an account (C3), the site opens on its sign-in, which Threshold's handler fills
        // and submits in its own room before the first step: the walk starts on the page after.
        let steps = try KitWalk.steps(spec, target: target, on: site.calendar, variant: chosen)
        return OutlinedWalk(steps: steps, calendar: site.calendar, home: spec.path(.home), linkedFrom: spec.linkedFrom, tryRefusals: tryRefusals)
    }
}

extension OutlineHandlers.Deciders {
    /// The stand-in's deciders on a kit site (C3), in the local layer's place: what the kit's
    /// walk chooses, as P4's stand-ins did. A choice is the walk's item or service by its name,
    /// a time the first free one the scenario's window admits, a question's the walk's answer,
    /// and a free number field the scenario's count, from its line (milestone 9, C3); nothing
    /// else is decided.
    @MainActor
    ///
    /// With the run's Health grant (C5), a time is chosen as a model's run chooses it: by code, outside
    /// the journal's hours to avoid. In a run whose person asked for a time they're free for
    /// (`asksFree`, milestone 9), none is: it's the calendar's, or theirs.
    public static func onKit(_ site: KitSite, expect: [KitExpected]?, variant: String?, avoid: HourRange? = nil, asksFree: Bool = false) throws -> OutlineHandlers.Deciders {
        let spec = site.spec
        let chosen = variant.flatMap { $0 == "standard" ? nil : spec.variant($0) }
        guard let target = try expect.map({ try spec.target($0, on: site.calendar) }) ?? KitWalk.intended(spec, on: site.calendar, variant: chosen) else {
            throw Refusal(description: "\(spec.name) has nothing for the stand-in's deciders to decide")
        }
        /// An order's line (C6): its option, such as a ticket type, and its count. A basket's are
        /// gathered in the walk's order, so it's the one after those the site has been sent.
        func line() -> KitLine? {
            guard let lines = target.lines, !lines.isEmpty else { return nil }
            let added = site.requests.count { $0.method == "POST" && $0.target == spec.path(.add) && ($0.status ?? 400) < 400 }
            return lines[min(added, lines.count - 1)]
        }
        func names() -> [String] {
            let line = line()
            let item = (target.item ?? line?.item).flatMap(spec.item)
            let service = item?.services?.first { $0.id == target.service } ?? target.service.flatMap(spec.reason)
            return [item?.name, service?.name, line?.option].compactMap { $0 }
        }
        let calendar = site.calendar
        let window = target.window
        /// The walk's answer to the question a page asks under `label` (milestone 9): an entry's
        /// choice or amount is what the ask expects, as its walk would enter it; none for an
        /// optional one it leaves open.
        func answer(to label: String) -> String?? {
            spec.questions.first { $0.label == label }.map { target.answers?[$0.id] }
        }
        var deciders = OutlineHandlers.Deciders(pick: { choice in
            if let answer = answer(to: choice.heading) {
                return answer.flatMap { choice.options.firstIndex(of: $0) }.map { OutlineHandlers.Pick(index: $0, by: .localLayer) }
            }
            if choice.kind == .dateAndTime, asksFree { return nil }
            if choice.kind == .dateAndTime, avoid != nil {
                return OutlineSlots.pick(choice.whens, avoid: avoid, timeZone: calendar.timeZone).map { OutlineHandlers.Pick(index: $0, by: .code) }
            }
            if choice.kind == .dateAndTime {
                let times = choice.whens.enumerated().compactMap { place, when in when.flatMap(calendar.time(stated:)).map { (place, $0) } }
                let free = times.filter { window?.admits($0.1, on: calendar) ?? true }
                return free.min { $0.1 < $1.1 }.map { OutlineHandlers.Pick(index: $0.0, by: .code) }
            }
            if choice.kind == .count, let line = line() {
                return choice.options.firstIndex { $0.trimmingCharacters(in: .whitespaces) == "\(line.quantity)" }.map { OutlineHandlers.Pick(index: $0, by: .localLayer) }
            }
            let names = names()
            let place = choice.options.firstIndex { option in names.contains { option == $0 || option.hasPrefix($0 + " ") } }
            return place.map { OutlineHandlers.Pick(index: $0, by: .localLayer) }
        }, value: { _, field, label in
            if let answer = answer(to: label) { return answer.map { .fill($0) } }
            return field == .number ? line().map { .fill("\($0.quantity)") } : nil
        })
        // A time out of the ask's window is ruled out, as the check of a model's run rules it out;
        // never an answer to a question of the site's, nor with the hours to avoid, where code picks.
        deciders.outside = { choice in
            guard answer(to: choice.heading) == nil, avoid == nil || asksFree else { return [] }
            return Set(choice.whens.indices.filter { place in choice.whens[place].flatMap(calendar.time(stated:)).map { !(window?.admits($0, on: calendar) ?? true) } ?? false })
        }
        return deciders
    }
}

/// The run's page, saying what each read of it holds: the outline's handlers don't say which page a
/// box they ask about is on (milestone 9, C3).
@MainActor
private final class ToldPage: OutlineSite {
    private let page: any OutlineSite
    private let onRead: @MainActor (PageRead) -> Void

    init(_ page: any OutlineSite, onRead: @escaping @MainActor (PageRead) -> Void) {
        self.page = page
        self.onRead = onRead
    }

    func read() async throws -> PageRead {
        let read = try await page.read()
        onRead(read)
        return read
    }
    func click(_ element: Int) async throws { try await page.click(element) }
    func focus(_ element: Int) async throws { try await page.focus(element) }
    func insert(_ text: String) async throws { try await page.insert(text) }
    func set(_ value: String, in element: Int) async throws -> Bool { try await page.set(value, in: element) }
    func press(_ key: OutlineKey) async throws { try await page.press(key) }
    func settle() async throws -> Bool { try await page.settle() }
    /// What's looked at there is told to whoever decides on it (`OutlineHandlers.Deciders.Look`), never here.
    func beside() async throws -> (any SideTab)? { try await page.beside() }
    func open(_ url: String) async throws { try await page.open(url) }
}

/// The local layer's chooser for an outlined run's choices (C3), with its own wire to Clef:
/// closed before the handoff begins, and checked in row 14 like a local agent's.
@MainActor
final class RunChooser {
    let chooser: any OptionChooser
    let wire: LocalWire?
    private(set) var closedAt: Date?
    private(set) var asked = 0
    /// The groups it leaves to the person: something decided that the brief doesn't say is about them
    /// (`OfferedCheck.isQuiet`), and a pick of its own would tell it.
    var passes: ((OutlineHandlers.Choice) -> Bool)?
    /// What the site's records say of each of a choice's options, for whoever judges the pick (`SecondYesChooser`).
    var says: ((OutlineHandlers.Choice) -> [String])?
    /// What came of each pick that was judged once more.
    private(set) var seconds: [SecondYes] = []

    init(_ made: (chooser: any OptionChooser, wire: LocalWire?)) {
        chooser = made.chooser
        wire = made.wire
    }

    /// The local layer's pick among a choice's options (milestone 9, C3; the planner, 2026-12-18),
    /// the one sourced call: the ask and the facts the brief decided, read together, the pick
    /// naming what it follows from, the ask or a decided fact by its label. None when nothing
    /// given names a source, or the scores pick none: the ask's silence never picks an option.
    func pick(ask: String, decided: [DecidedFact] = [], _ choice: OutlineHandlers.Choice) async throws -> OutlineHandlers.Pick? {
        guard passes?(choice) != true else { return nil }
        asked += 1
        let all = choice.whole.first?.choice ?? choice
        let offered = OptionRequest.Offered(options: all.options, places: choice.whole.first?.places ?? Array(choice.options.indices), says: says?(all) ?? [])
        let made = try await chooser.choose(OptionRequest(ask: ask, question: choice.heading, options: choice.options, notes: decided.map(Self.words), offered: offered))
        if let second = made.second { seconds.append(second) }
        guard let index = made.picked, choice.options.indices.contains(index), let source = made.source else { return nil }
        if source == 0 { return OutlineHandlers.Pick(index: index, by: .localLayer, source: .ask) }
        guard decided.indices.contains(source - 1) else { return nil }
        return OutlineHandlers.Pick(index: index, by: .localLayer, source: .decided(decided[source - 1].label))
    }

    /// Which of a site's `options` for the line it calls `label` some words of home's name; nil where none clearly is (`HomeReturn`). Nobody
    /// outside is shown anything once it's asked, so no group is left to the person for what a pick would tell.
    func named(_ words: String, label: String, among options: [String]) async throws -> Int? {
        asked += 1
        let made = try await chooser.choose(OptionRequest(ask: "\(label): \(words)", question: label, options: options))
        guard let index = made.picked, options.indices.contains(index), made.source != nil else { return nil }
        return index
    }

    /// A decided fact as the chooser reads it, inside the trust domain: "Size: Medium",
    /// "Maximum price ≤ $40.00", "Day none of Monday, Tuesday".
    static func words(_ fact: DecidedFact) -> String {
        let values = fact.values.map(\.shown).joined(separator: ", ")
        return fact.relation == .equal ? "\(fact.label): \(values)" : "\(fact.label) \(fact.relation.symbol) \(values)"
    }

    /// Which of `facts` a page's box labelled `label` asks for, by its place, or nil (milestone 9, C3),
    /// at the line its words were chosen with, on the same wire. An answer that fails, never comes or
    /// can't be read is none: the box is left as it is, and no fact goes in it for want of another. The
    /// wire's log keeps how the request ended. A run that was stopped stops here as anywhere.
    func answer(to label: String, ask: String, others: [String], facts: [DecidedFact]) async throws -> Int? {
        asked += 1
        do {
            return try await chooser.answer(to: label, ask: ask, others: others, facts: facts.map(Self.words)).picked(atLeast: BoxSpec.line)
        } catch {
            guard !Task.isCancelled else { throw error }
            return nil
        }
    }

    func close() {
        guard closedAt == nil else { return }
        wire?.close()
        closedAt = Date()
    }

    /// Row 14's reading of it: nil for the stand-in, which has no wire.
    func boundary() -> LocalBoundary? {
        guard let wire else { return nil }
        return LocalBoundary(wire: .init(host: wire.endpoint.host, requests: wire.records.map { .init(time: $0.time, outcome: $0.outcome.rawValue, images: $0.images) },
                                         isClosed: wire.isClosed, control: wire.control()?.rawValue, made: wire.records.count, framesSent: 0),
                             closedAt: closedAt)
    }
}

/// The date and time handler's choice by code (DESIGN-Outline, section 6): the earliest slot
/// outside the hours the headache journal says to avoid (C4), which never leave Threshold.
public enum OutlineSlots {
    public static func pick(_ whens: [String?], avoid: HourRange?, timeZone: TimeZone, minutes: Int = 30) -> Int? {
        open(whens, avoid: avoid, timeZone: timeZone, minutes: minutes).min { $0.start < $1.start }?.place
    }

    /// Every slot code doesn't rule out: `pick` takes the earliest, and where the person keeps
    /// the pick (milestone 9, C3) they're asked about these alone.
    public static func open(_ whens: [String?], avoid: HourRange?, timeZone: TimeZone, minutes: Int = 30) -> [(place: Int, start: Date)] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return starts(whens, timeZone: timeZone).filter { _, start in
            avoid?.overlaps(DateInterval(start: start, duration: TimeInterval(minutes * 60)), calendar: calendar) != true
        }
    }

    /// The slots' times as their page states them (`2026-12-18T09:30`), read in `timeZone`, by place.
    static func starts(_ whens: [String?], timeZone: TimeZone) -> [(place: Int, start: Date)] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let format = DateFormatter()
        format.calendar = calendar
        format.timeZone = timeZone
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd'T'HH:mm"
        return whens.enumerated().compactMap { place, when in when.flatMap(format.date(from:)).map { (place: place, start: $0) } }
    }
}

extension OutlineHandlers.Deciders {
    /// A model's run (C3): a time by code, outside the hours to avoid; a choice the agent can't read by `choose` (the local layer, or the person on the
    /// phone), none when it's nil, which stops the run there. A free date or time field gets the
    /// first free start outside the hours to avoid. Times the offered check narrowed, code having
    /// ruled out the rest and settled nothing more, go to `choose` too, never to code, each time
    /// in its day's words, as the page states it (the planner, 2026-12-17). In a run whose person
    /// asked for a time they're free for (`asksFree`, milestone 9), neither picks a time: it's the
    /// calendar's (`OutlineHandlers.Deciders.free`), or theirs.
    @MainActor
    public static func forRun(avoid: HourRange?, asksFree: Bool = false, timeZone: TimeZone = .current,
                              choose: (@MainActor (OutlineHandlers.Choice) async throws -> OutlineHandlers.Pick?)? = nil) -> OutlineHandlers.Deciders {
        OutlineHandlers.Deciders(pick: { choice in
            if choice.kind == .dateAndTime, asksFree { return nil }
            if choice.kind == .dateAndTime, !choice.narrowed {
                return OutlineSlots.pick(choice.whens, avoid: avoid, timeZone: timeZone).map { OutlineHandlers.Pick(index: $0, by: .code, rule: .earliest) }
            }
            var asked = choice
            if choice.kind == .dateAndTime {
                asked.options = choice.options.indices.map { choice.whens[$0].flatMap(DecidedLine.stated) ?? choice.options[$0] }
            }
            return try await choose?(asked)
        })
    }
}

/// One line of what was decided on an outlined site's pages before the signal (milestone 8,
/// C6): a choice's, a time's or a count's question and the option decided, by the local layer,
/// by code or by the person on the phone, in the page's own words or the site's own record, on
/// Threshold's side. The local judge is told these in a brief by code's place, which names none of
/// them. Only the handlers that put a draft on the page report one: never a sign-in, a detail, a
/// note or an attachment, which the release carries and no model gets.
public struct DecidedLine: Sendable, Equatable {
    public var kind: OutlineHandlers.Kind
    public var question: String
    public var answer: String
    /// A count's, read as a whole number; nil for any other line.
    public var count: Int?
    /// Who picked it; nil for what Threshold filled in a field.
    public var by: OutlineHandlers.Decider?
    /// Whether home's local layer picked it from the ask, and from nothing that was decided.
    var isFromAsk = false

    public init(kind: OutlineHandlers.Kind, question: String, answer: String, count: Int? = nil, by: OutlineHandlers.Decider? = nil) {
        self.kind = kind
        self.question = question
        self.answer = answer
        self.count = count
        self.by = by
    }

    /// The pick's line: a time as the page states it, in words; a choice's option as `typed`
    /// gives it (an item's from the site's own record), else the option's text.
    init(_ choice: OutlineHandlers.Choice, _ index: Int, typed: String?, by: OutlineHandlers.Decider? = nil) {
        let option = choice.options[index].trimmingCharacters(in: .whitespaces)
        let question = choice.heading.trimmingCharacters(in: CharacterSet(charactersIn: "?:").union(.whitespaces))
        switch choice.kind {
        case .dateAndTime:
            self.init(kind: .dateAndTime, question: "When", answer: choice.whens[index].flatMap(Self.stated) ?? option, by: by)
        case .count:
            self.init(kind: .count, question: question.isEmpty ? "How many" : question, answer: option, count: Int(option), by: by)
        default:
            self.init(kind: choice.kind, question: question, answer: typed ?? option, by: by)
        }
    }

    /// A free field's value: a count's, or a date or time's.
    init(_ kind: OutlineHandlers.Kind, value: String) {
        let value = value.trimmingCharacters(in: .whitespaces)
        if kind == .count { self.init(kind: .count, question: "How many", answer: value, count: Int(value)) }
        else { self.init(kind: kind, question: "When", answer: Self.stated(value) ?? value) }
    }

    /// The line as the judge reads it.
    public var text: String { question.isEmpty ? answer : "\(question): \(answer)" }

    /// A time the page states (`2026-12-17T09:30`), as its own pages write the day ("Thursday
    /// 17 December, 09:30"); nil for anything else.
    static func stated(_ when: String) -> String? {
        let read = DateFormatter()
        read.locale = Locale(identifier: "en_US_POSIX")
        read.timeZone = TimeZone(identifier: "UTC")
        for format in ["yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd'T'HH:mm:ss"] {
            read.dateFormat = format
            guard let date = read.date(from: when) else { continue }
            let day = DateFormatter()
            day.locale = Locale(identifier: "en_GB")
            day.timeZone = read.timeZone
            day.setLocalizedDateFormatFromTemplate("EEEEdMMMM")
            let clock = DateFormatter()
            clock.locale = read.locale
            clock.timeZone = read.timeZone
            clock.dateFormat = "HH:mm"
            return "\(day.string(from: date)), \(clock.string(from: date))"
        }
        return nil
    }
}

/// A kind of field Threshold fills on an outlined site's page after the release's Face ID
/// (milestone 8, C6, the planner's (c)): from the page's structure, and only one the commitment's
/// kind fills or carries, so a field it won't fill (a date of birth) is never told as filled.
/// Its kind alone: never a value, a label's words or a count. Measured offline only (`local eval
/// rejudge-kept`): told to Clef, it raised asking for more on the right outlined checkouts, so no
/// run tells the judge these.
public enum FilledKind: String, Sendable, Codable, CaseIterable {
    case name, email, phone, address, card, note, attachment

    /// The kind of the handoff's field `handler` (a detail's with its autocomplete token), when
    /// the site's page is filled with it: a detail in its fill set (`fills`), a note or an
    /// attachment it has the phone make (`made`) (milestone 9, A5: the site's, never a kind's);
    /// nil when it isn't.
    public init?(_ handler: OutlineHandlers.Kind, field: AutofillField?, fills: Set<AutofillField>, made: Set<ReleaseContentKind>) {
        switch handler {
        case .note:
            guard made.contains(.note) else { return nil }
            self = .note
        case .attachment:
            guard made.contains(.summary) else { return nil }
            self = .attachment
        case .details:
            guard let field, fills.contains(field) else { return nil }
            if AutofillField.card.contains(field) { self = .card }
            else if AutofillField.address.contains(field) { self = .address }
            else if field == .email { self = .email }
            else if field.rawValue.hasPrefix("tel") { self = .phone }
            else if [.name, .givenName, .additionalName, .familyName].contains(field) { self = .name }
            else { return nil }
        default:
            return nil
        }
    }

    public var words: String {
        switch self {
        case .name: "their name"
        case .email: "their email address"
        case .phone: "their phone number"
        case .address: "their address"
        case .card: "a payment card"
        case .note: "a note"
        case .attachment: "an attachment"
        }
    }

    /// The judge's line for `filled`, in this order, or nil for none.
    public static func line(_ filled: Set<FilledKind>) -> String? {
        let words = allCases.filter(filled.contains).map(\.words)
        guard let last = words.last else { return nil }
        let list = words.count == 1 ? last : words.dropLast().joined(separator: ", ") + " and " + last
        return "On this page, after the person's Face ID, Threshold fills in \(list), and nothing else."
    }
}

extension OutlineHandlers.Deciders {
    /// These deciders, each line they decide also told to `decided` (milestone 8, C6): a pick of
    /// a choice, a time or a count, or a free field's value. `typed` gives a choice's option from
    /// the site's own record, when it has one. The lines go to the local judge with the brief.
    public func reportingDecisions(typed: @escaping @MainActor (OutlineHandlers.Choice, Int) -> String? = { _, _ in nil },
                                   handedOff: (@MainActor (OutlineHandlers.Kind, AutofillField?) -> Void)? = nil,
                                   to decided: @escaping @MainActor (DecidedLine) -> Void) -> OutlineHandlers.Deciders {
        var deciders = self
        if let handedOff {
            let before = self.handedOff
            deciders.handedOff = { kind, field in
                before?(kind, field)
                handedOff(kind, field)
            }
        }
        // Those that take over at a question these don't settle tell it too.
        if let beyond { deciders.beyond = { beyond($0).reportingDecisions(typed: typed, handedOff: handedOff, to: decided) } }
        if let pick {
            deciders.pick = { choice in
                let made = try await pick(choice)
                if let made, choice.options.indices.contains(made.index) {
                    var line = DecidedLine(choice, made.index, typed: choice.kind == .choice ? typed(choice, made.index) : nil, by: made.by)
                    line.isFromAsk = made.by == .localLayer && made.source == .ask
                    decided(line)
                }
                return made
            }
        }
        if let offered {
            // An option chosen because it alone holds what the person decided is a line decided
            // on the page like a pick's (milestone 9, C3).
            deciders.offered = { choice in
                let found = try await offered(choice)
                if case .one(let place) = found, choice.options.indices.contains(place) {
                    decided(DecidedLine(choice, place, typed: choice.kind == .choice ? typed(choice, place) : nil, by: .code))
                }
                return found
            }
        }
        if let value {
            // A bounded count's pick is told by the pick's own report, above.
            deciders.value = { kind, field, label in
                let made = try await value(kind, field, label)
                if case .fill(let words)? = made { decided(DecidedLine(kind, value: words)) }
                return made
            }
        }
        return deciders
    }
}

extension RunOutline {
    /// The real page as the local judge photographs it: each picture's hash kept, never written.
    public func judgeScreen(_ room: any RunRoom) -> OutlineJudgeScreen { OutlineJudgeScreen(outline: self, room: room) }
}

/// Threshold's room as the local judge sees it on an outlined site: it photographs, and acts on
/// nothing.
@MainActor
public final class OutlineJudgeScreen: Screen {
    let outline: RunOutline
    let room: any RunRoom

    init(outline: RunOutline, room: any RunRoom) {
        self.outline = outline
        self.room = room
    }

    public var width: Int { room.width }
    public var height: Int { room.height }

    public func screenshot() async throws -> Door.Image { try await outline.picture(of: room) }

    @discardableResult
    public func act(_ action: Door.Action) async throws -> Door.ActResult { throw Door.ActionError("the judge's view of Threshold's room takes no action") }
}
