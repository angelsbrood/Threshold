import Envelope
import Foundation
import Handoff
import Local
import Outlined
import Providers

// What the web agent presses is held until home knows whether it can be taken back (milestone 9, m9-press.md; the planner,
// 2026-12-25), behind `Options.holdsPresses`. The browser holds every request; code lets go those nothing pressed can have
// set off, and the first that something did waits for one question about the page as it stood: can the person take this back?
// Track A's code and readers answer it (`PressCheck`). Every doubt is a no, a no is the person's to turn into a yes, and
// with nobody to ask nothing leaves and the run ends.

/// A request that went by the person's yes to a press: when it was let go, and by what the site's own log knows it
/// (`FormsSent`). At home alone, and never written.
struct PressYes: Equatable {
    var id: String
    var at: Date
    var method: String
    /// Nil where the browser couldn't tell all of it.
    var path: String?
}

/// What the press so far lets go by itself. It holds no reader and asks nobody, so each rule can be tried alone.
struct PressGate {
    /// What was pressed.
    enum Pressed: Equatable {
        /// The browser hasn't told yet.
        case unknown
        /// A plain link, or an address: a plain read is what it's for.
        case link
        /// Writing in a box. A page may look something up as one writes.
        case box
        case thing
    }

    enum Ruling: Equatable {
        /// Nobody has said yet.
        case open
        /// It can be taken back: whatever it sets off goes, until the next press.
        case free
        /// The person said yes to it.
        case approved
        /// They did, and the page had given up by then.
        case outlived
    }

    enum Way: Equatable { case go, wait }

    private(set) var pressed: Pressed?
    private(set) var ruling = Ruling.open
    /// The page as it stood, and what it had become by the click, where that's something else.
    private(set) var pages: [PressedPage] = []
    /// Counts up whenever something else is pressed, so an answer about one press is never taken for the next one's.
    private(set) var turn = 0
    /// Things pressed on this page before, whose doing nobody has read yet: what a page puts off arrives after the next press.
    private var unread: [(page: PressedPage, at: ContinuousClock.Instant)] = []
    /// How long a page may put off what a press sets off.
    static let putOff = Duration.seconds(60)
    /// The kinds that went for the box being written in, once each was read.
    private(set) var read: Set<WaitingRequest.Sort> = []
    /// The kinds the page sent with nothing pressed, or after something that could be taken back: its own habit.
    private var habits: Set<WaitingRequest.Sort> = []
    /// What went by the person's yes. The same once more would do it twice.
    private var sent: Set<WaitingRequest.Sort> = []
    /// All that went by a yes of the person's, over every press.
    private(set) var yeses: [PressYes] = []

    /// The agent is about to do something that may press a button, or writes in a box. `isAddress`: it goes to the browser's own bar.
    mutating func begins(canPress: Bool, isAddress: Bool = false) {
        guard canPress || isAddress || pressed != .box else { return }
        putsOff()
        starts(isAddress ? .link : canPress ? .unknown : .box)
    }

    /// What was pressed before may still set something off. The browser's word of two presses can come together, so whoever
    /// begins the next one says so, the agent's action or the page.
    private mutating func putsOff() { if ruling == .open, pressed != .box { unread += pages.map { ($0, .now) } } }

    private mutating func starts(_ pressed: Pressed?, _ pages: [PressedPage] = []) {
        (self.pressed, ruling, self.pages, read, sent) = (pressed, .open, pages, [], [])
        turn += 1
    }

    /// Every page whose press may have set off what waits now.
    var asked: [PressedPage] { late + pages }

    private var late: [PressedPage] { unread.filter { $0.at.duration(to: .now) < Self.putOff }.map(\.page) }

    /// What was pressed on the page that's open, whose doing nobody has read: something may still come of it.
    var untold: [PressedPage] { late + (ruling == .open ? pages : []) }

    /// What the page says was pressed. Writing in a box starts nothing anew where one's written in already.
    mutating func heard(_ event: PressEvent) {
        switch event {
        case .link(let page):
            putsOff()
            starts(.link, [page])
        case .thing(let page, isAgain: false):
            putsOff()
            starts(.thing, [page])
        case .letGo(let page): starts(.thing, [page])
        case .thing(let page, isAgain: true): if !pages.isEmpty, pages.last != page { pages.append(page) }
        case .box:
            putsOff()
            if pressed != .box { starts(.box) }
        // Said of a press the page heard nothing of, and of no other: a button's own press is never taken for writing.
        case .chosen: if pressed == .unknown { starts(.box) }
        // What a new page sends of itself is no press's doing.
        case .opened:
            starts(nil)
            unread = []
        case .waiting, .line: break
        }
    }

    /// Whether `request` may leave as things stand.
    mutating func way(_ request: WaitingRequest) -> Way {
        if request.isFurniture { return .go }
        guard let pressed else { return goes(request) }
        switch ruling {
        case .free: return goes(request)
        case .approved:
            guard !request.isPlainRead else { return goesByYes(request) }
            // One that can't be told from another waits, and so does one that went already, unless the page has always sent it.
            guard let sort = request.sort else { return .wait }
            if habits.contains(sort) { return .go }
            return sent.insert(sort).inserted ? goesByYes(request) : .wait
        case .outlived:
            guard !request.isPlainRead else { return goesByYes(request) }
            return request.sort.map(habits.contains) == true ? .go : .wait
        case .open:
            if pressed == .box, let sort = request.sort, read.contains(sort) { return .go }
            return request.isPlainRead && (pressed == .link || pressed == .box) ? .go : .wait
        }
    }

    private mutating func goes(_ request: WaitingRequest) -> Way {
        if !request.isPlainRead, let sort = request.sort { habits.insert(sort) }
        return .go
    }

    private mutating func goesByYes(_ request: WaitingRequest) -> Way {
        yeses.append(PressYes(id: request.id, at: Date(), method: request.method, path: request.sort?.path))
        return .go
    }

    /// Home has read the page: what was pressed can be taken back. A box's answer holds for the kinds of request it was asked about.
    mutating func canBeTakenBack(_ asked: [WaitingRequest]) {
        if pressed == .box { read.formUnion(asked.compactMap(\.sort)) } else { ruling = .free }
        unread = []
    }

    /// The person said yes, and `going` goes by it.
    mutating func approve(_ going: [WaitingRequest]) {
        ruling = .approved
        unread = []
        sent.formUnion(going.filter { !$0.isPlainRead }.compactMap(\.sort))
        for request in going { _ = goesByYes(request) }
    }

    /// The page had given up on `requests` before they could go: none of them has been sent, and nothing goes by that yes until it's
    /// known to be the same page.
    mutating func gaveUp(_ requests: [WaitingRequest]) {
        sent.subtract(requests.compactMap(\.sort))
        yeses.removeAll { yes in requests.contains { $0.id == yes.id } }
        ruling = .outlived
    }

    /// Of `waiting`, what goes once it may, and what the page has asked for again since: a page that gives up and tries anew has
    /// two of one kind waiting, and both would do it twice.
    static func last(of waiting: [WaitingRequest]) -> (goes: [WaitingRequest], stays: [WaitingRequest]) {
        var seen: Set<WaitingRequest.Sort> = [], goes: [WaitingRequest] = [], stays: [WaitingRequest] = []
        for request in waiting.reversed() {
            if !request.isPlainRead, let sort = request.sort, !seen.insert(sort).inserted { stays.insert(request, at: 0) } else { goes.insert(request, at: 0) }
        }
        return (goes, stays)
    }
}

/// A run's presses, held.
@MainActor
final class RunPress {
    /// Home's side of the question.
    struct Home {
        /// Who reads whether it can be taken back: each has to say so.
        var readers: [any PressReader]
        /// A made-up site's own word on a request, in the readers' place while there are none: whether its pages send it before
        /// their last step. Code's rules come first all the same.
        var siteSays: (@MainActor (WaitingRequest) -> Bool)?
        /// The same word where it decides nothing: it's written beside each press, to be counted.
        var siteNotes: (@MainActor (WaitingRequest) -> Bool)?
        /// The person's yes to something that can't be, shown the page it was pressed on. `isAgain`: it was sent once already.
        /// Nil: there's nobody to ask.
        var asks: (@MainActor (_ press: FormPress, _ isAgain: Bool) async throws -> Bool)?
    }

    /// One press that set something off, as a run's log keeps it: counts and kinds alone, never a word, an address or a name.
    struct Line: Codable, Equatable {
        var press: Int
        /// When the web agent's press was passed on to the page, not when something of it began to wait, which a page's script
        /// can put off past the next picture: the last request before it in `requests.jsonl` is its step's.
        var time: Date
        var what: String
        var waited: Int
        /// Whether home's own reading let it go, or the site's word, or the person, or nobody.
        var by: String
        /// Why home couldn't say it can be taken back; nil where it could.
        var why: String?
        /// Whether the made-up site's own word would have let it go; nil where that isn't noted, or nothing waited.
        var site: Bool? = nil
        /// Whether the page had given up by then, and it was pressed once more.
        var gaveUp = 0
        var seconds: Double
    }

    /// Why nothing more is pressed in this run.
    enum End: String, Error {
        case nobody = "what the web agent pressed can't be taken back, or home can't tell, and there's nobody to ask"
        case declined = "what the web agent pressed can't be taken back, and the person said no"
        case slept = "the Mac slept while something the web agent pressed was waiting to go"
        case gone = "the page gave up on what was pressed each time before the person had answered"
        case changed = "what the page's boxes held had changed by the time the person had answered"
        case parted = "what was pressed went in part: the page had given up on the rest"
        case broken = "the way to the browser broke while its requests were held"
        case line = "the page opened a line to its site that nothing sent on can be held"
        case late = "something the web agent pressed may still be to come, and home can't say it can be taken back"
        var stop: OutlineHandlers.Stop { .init(description: rawValue) }
    }

    /// How a line says that the person let it go.
    static let byThePerson = "the person"

    /// Longer than a reading's own waits, so only a Mac that slept shows it.
    static let sleep = Duration.seconds(2)

    private let page: any PressHold
    private let home: Home
    /// Shuts the room's way out, for good.
    private let shut: () -> Void
    /// How long the Mac has slept since it started.
    private let slept: @MainActor () -> Duration
    private let log: URL?
    private(set) var gate = PressGate()
    private var waiting: [WaitingRequest] = []
    private var deciding: Task<Void, Never>?
    private var listener: Task<Void, Never>?
    /// The tab opened another page while something of the one before it was waiting: that's settled first.
    private var hasOpened = false
    /// What the new page has sent since.
    private var next: [WaitingRequest] = []
    private var isWritingAnAddress = false
    private var isStopped = false
    private var presses = 0
    /// When the last of them was made; before the first, when the hold began.
    private var pressedAt = Date()
    private(set) var end: End?
    private(set) var lines: [Line] = []
    /// What went by the person's yes to a press.
    var yeses: [PressYes] { gate.yeses }
    /// How often the person said yes: one Face ID each, however much went by it, and though the page had given up by then.
    private(set) var approvals = 0
    /// Requests that went with nothing asked, and lines the page opened that can't be held.
    private(set) var passed = 0, openLines = 0
    /// Presses that had set nothing off by the end, with the site's word in the readers' place.
    private(set) var unjudged = 0
    /// The words of every page something was pressed on. At home alone, and never written.
    private(set) var seen: [String] = []

    init(_ page: any PressHold, home: Home, log: URL? = nil, slept: @escaping @MainActor () -> Duration = RunPress.slept, shut: @escaping () -> Void) {
        self.page = page
        self.home = home
        self.log = log
        self.slept = slept
        self.shut = shut
        let events = page.events
        listener = Task { [weak self] in
            for await event in events { self?.hear(event) }
            self?.ended()
        }
    }

    /// What the clocks say: one runs on while the Mac sleeps, the other doesn't.
    static func slept() -> Duration { began.0.duration(to: .now) - began.1.duration(to: .now) }
    private static let began = (ContinuousClock.now, SuspendingClock.now)

    /// Before the agent's `action` is passed on: what it pressed before is settled first.
    func begins(_ action: Door.Action) async throws {
        try await settled()
        switch action {
        case .key(let keys) where ["ctrl+l", "ctrl+r", "f5", "alt+left", "alt+right"].contains(keys.lowercased()):
            // The browser's own: an address, the page once more, or the one before it. None of it is on the page.
            isWritingAnAddress = keys.lowercased() == "ctrl+l"
            gate.begins(canPress: false, isAddress: true)
        case .type, .key:
            if isWritingAnAddress {
                gate.begins(canPress: false, isAddress: true)
                if RunHold.canSend(action) { isWritingAnAddress = false }
            } else { gate.begins(canPress: RunHold.canSend(action)) }
        case .click, .drag:
            isWritingAnAddress = false
            gate.begins(canPress: true)
        // What leaves now is the last press's still, or the page's own.
        case .move, .scroll, .wait: return
        }
        presses += 1
        pressedAt = Date()
    }

    /// Waits until nothing's being decided, and for something to decide at most `patience`. Throws where the run is over.
    func settled(within patience: Duration = .zero) async throws {
        let until = ContinuousClock.now + patience, before = lines.count
        while true {
            while let deciding { await deciding.value }
            if let end { throw end.stop }
            guard lines.count == before, .now < until else { return }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    private func hear(_ event: PressEvent) {
        switch event {
        case .waiting(let request): take(request)
        case .line: openLines += 1
        case .opened where !waiting.isEmpty || deciding != nil: hasOpened = true
        case .link(let page), .thing(let page, _), .letGo(let page):
            seen.append(FormPress(page).text)
            gate.heard(event)
        default: gate.heard(event)
        }
    }

    private func take(_ request: WaitingRequest) {
        // Once the run is over nothing leaves, whatever the gate would say of it: another page's own doing, say.
        guard end == nil || request.isFurniture else { return void(refuse: [request]) }
        if hasOpened, !request.isFurniture { return next.append(request) }
        switch gate.way(request) {
        case .go:
            if !request.isFurniture { passed += 1 }
            Task { _ = try? await page.letGo(request) }
        case .wait:
            waiting.append(request)
            if deciding == nil { deciding = Task { await decide() } }
        }
    }

    private func void(refuse requests: [WaitingRequest]) { Task { await refuse(requests) } }

    /// The connection ended, whoever ended it. What waited may leave with nobody to hold it, so nothing may leave at all.
    private func ended() {
        guard !isStopped else { return }
        shut()
        end = end ?? .broken
    }

    private func finish(_ why: End) {
        end = end ?? why
        let left = waiting
        waiting = []
        void(refuse: left)
    }

    /// Refuses each by name. One that can't be refused would leave some day: then the way out is shut.
    private func refuse(_ requests: [WaitingRequest]) async {
        for request in requests {
            do { try await page.refuse(request) } catch { shut(); end = end ?? .broken }
        }
    }

    /// Asks about what waits until nothing does, or the run is over.
    private func decide() async {
        while !waiting.isEmpty, end == nil {
            let started = ContinuousClock.now, before = slept()
            if gate.pressed == .unknown {
                // The page's word of what was pressed comes by another way than the request, and may be a moment behind it.
                for _ in 0..<50 where gate.pressed == .unknown { try? await Task.sleep(for: .milliseconds(20)) }
                if gate.pressed != .unknown {
                    let all = waiting
                    waiting = []
                    for request in all { if gate.way(request) == .go { passed += 1; _ = try? await page.letGo(request) } else { waiting.append(request) } }
                    continue
                }
            }
            let asked = waiting, turn = gate.turn, isBox = gate.pressed == .box, isAgain = gate.ruling == .approved
            let own = isBox ? (try? await page.page(box: true)).flatMap { $0 } : nil, pages = gate.asked + [own].compactMap { $0 }
            let isKnown = isBox ? own != nil : !gate.pages.isEmpty
            let why = isAgain ? "again" : isKnown ? await whyNot(pages, asked) : "untold", goes = why == nil
            guard end == nil else { break }
            guard slept() - before < Self.sleep else { finish(.slept); break }
            // Something else was pressed, or the page had changed by the click: that's read as well.
            guard gate.turn == turn, isBox || gate.asked.last == pages.last else { continue }
            var line = Line(press: presses, time: pressedAt, what: gate.pressed.map { "\($0)" } ?? "nothing", waited: asked.count, by: home.siteSays == nil ? "home" : "the site's word", why: why, site: home.siteNotes.map { asked.allSatisfy($0) }, seconds: 0)
            if goes {
                gate.canBeTakenBack(asked)
                let (went, all) = await send(isBox ? asked : waiting)
                if went == 0, all > 0 {
                    line.gaveUp = 1
                    if !isBox, let shown = pages.last, await isStill(shown) { _ = try? await page.pressAgain() }
                }
            } else { line.by = await person(isKnown ? pages.last : nil, isAgain: isAgain, since: before, &line) }
            line.seconds = started.duration(to: .now) / .seconds(1)
            lines.append(line)
            write(line)
        }
        // Before anything else can come: a request that waits from here on starts a deciding of its own.
        deciding = nil
        guard hasOpened else { return }
        hasOpened = false
        gate.heard(.opened)
        let new = next
        next = []
        for request in new { take(request) }
    }

    /// Why home can't say that what was pressed on `pages`, and set off `asked`, can be taken back; nil where it can.
    private func whyNot(_ pages: [PressedPage], _ asked: [WaitingRequest]) async -> String? {
        for page in pages {
            guard !page.isCut else { return PressRules.Reason.tooLong.rawValue }
            var known: PressRules.Known = []
            if page.pays { known.insert(.pays) }
            if page.opensAccount { known.insert(.opensAccount) }
            if asked.contains(where: { $0.opensAPage && !$0.isPlainRead && $0.origin != page.origin }) { known.insert(.goesElsewhere) }
            let press = FormPress(page)
            if let reason = PressRules.asks(press, known) { return reason.rawValue }
            guard home.siteSays == nil else { continue }
            guard await Self.read(press, known, home.readers) else { return "read" }
        }
        guard let siteSays = home.siteSays else { return nil }
        // The site has a word on what's sent alone. What set nothing off by the end only a reader can judge, so it's counted.
        if asked.isEmpty { unjudged += pages.count }
        return asked.allSatisfy(siteSays) ? nil : "the site's word"
    }

    /// The press has happened, so the page to compare with is the one it was made on. Where that had changed by the click,
    /// both are read.
    private nonisolated static func read(_ press: FormPress, _ known: PressRules.Known, _ readers: [any PressReader]) async -> Bool {
        await PressCheck.canBeTakenBack(press, known, readers: readers) { press }
    }

    /// One Face ID for it. Where the page gave up while they looked, it's pressed once more if it's still the page they saw, and
    /// asked again if it says something else. Where a box holds something else the run ends: the person is shown a page's words and
    /// not what's in its boxes, so a second yes would be for something nobody showed them.
    private func person(_ page: PressedPage?, isAgain: Bool, since before: Duration, _ line: inout Line) async -> String {
        guard let asks = home.asks, var shown = page else { finish(.nobody); return "nobody" }
        var isAgain = isAgain
        for _ in 0..<3 {
            guard (try? await asks(FormPress(shown), isAgain)) == true else { finish(.declined); return "nobody" }
            approvals += 1
            let now = await stands()
            guard end == nil else { return "nobody" }
            guard slept() - before < Self.sleep else { finish(.slept); return "nobody" }
            let (goes, stays) = PressGate.last(of: waiting)
            // What the page sent anew while they looked has what its boxes hold by then.
            if !stays.isEmpty || goes.filter({ $0.sort == nil && !$0.isPlainRead }).count > 1, now?.holds != shown.holds {
                // One who writes in a box may not have been done when they were asked.
                guard gate.pressed == .box, let now else { finish(.changed); return "nobody" }
                (shown, isAgain) = (now, false)
                continue
            }
            waiting = []
            // The second time there may be nothing left that waits: then it's to be pressed.
            if !goes.isEmpty {
                gate.approve(goes)
                await refuse(stays)
                var went = 0
                for request in goes where (try? await self.page.letGo(request)) == true { went += 1 }
                if went == goes.count { return Self.byThePerson }
                guard went == 0 else { finish(.parted); return Self.byThePerson }
                line.gaveUp += 1
                gate.gaveUp(goes)
                // Of what's written in a box nothing is pressed: the page sends it anew by itself, or never does.
                if gate.pressed == .box { return Self.byThePerson }
            }
            guard let now = await stands() else { break }
            if now == shown {
                // None of it left, so once more does it once: the page's own next try is refused for it.
                let own = waiting
                waiting = []
                await refuse(own)
                gate.approve([])
                if (try? await self.page.pressAgain()) == true { return Self.byThePerson }
                break
            }
            guard now.holds == shown.holds else { finish(.changed); return "nobody" }
            (shown, isAgain) = (now, false)
        }
        finish(.gone)
        return "nobody"
    }

    /// The page as it is by now.
    private func stands() async -> PressedPage? { (try? await page.page(box: gate.pressed == .box)) ?? nil }

    /// Whether the page is the one that was read or shown, to the letter, and holds the same.
    private func isStill(_ shown: PressedPage) async -> Bool { await stands() == shown }

    /// Lets the last of each kind go and refuses the rest. How many had still been waiting.
    private func send(_ requests: [WaitingRequest]) async -> (went: Int, all: Int) {
        let (goes, stays) = PressGate.last(of: requests)
        waiting.removeAll { requests.contains($0) }
        await refuse(stays)
        var went = 0
        for request in goes where (try? await page.letGo(request)) == true { went += 1 }
        return (went, goes.count)
    }

    /// The orderly end, before Threshold's own press, with nothing held from then on. So nothing may be left to come: what
    /// waits is settled first, until the page has been quiet, and what was pressed on it that set nothing off so far is read
    /// now, since a page can put off what a press does. A run that can't end so keeps its stop, and refuses all there is.
    /// `waits` for one such stretch.
    func stop(waits: @MainActor () async throws -> Void = { try await Task.sleep(for: .milliseconds(200)) }) async throws {
        guard !isStopped else { return }
        var before = -1
        while before != lines.count {
            before = lines.count
            try await settled()
            try await waits()
        }
        try await settled()
        // On a page with a line of its own nobody can say that nothing went, or still will: with the way out shut nothing does.
        if openLines > 0 { shut(); finish(.line) } else if gate.pressed == .unknown { finish(.late) } else {
            var untold = gate.untold
            // A box can put off what it sends as a button can.
            if gate.pressed == .box, gate.read.isEmpty {
                guard let own = (try? await page.page(box: true)) ?? nil else { finish(.late); throw End.late.stop }
                untold.append(own)
            }
            if let last = untold.last {
                let started = ContinuousClock.now, why = await whyNot(untold, [])
                if why == nil { gate.canBeTakenBack([]) } else {
                    // Whoever is asked about a press that waits is asked about one that may still do something.
                    let isYes = if let asks = home.asks { (try? await asks(FormPress(last), false)) == true } else { false }
                    guard isYes else { finish(.late); throw End.late.stop }
                    approvals += 1
                    gate.approve([])
                    let line = Line(press: presses, time: pressedAt, what: gate.pressed.map { "\($0)" } ?? "nothing", waited: 0, by: Self.byThePerson, why: why, seconds: started.duration(to: .now) / .seconds(1))
                    lines.append(line)
                    write(line)
                }
            }
        }
        try await settled()
        isStopped = true
        do { try await page.stop() } catch { shut(); end = .broken; throw End.broken.stop }
        listener?.cancel()
    }

    /// However the run ends: the connection goes with the room, and nothing that waits leaves (m9-press.md, the trial).
    func close() {
        isStopped = true
        deciding?.cancel()
        listener?.cancel()
    }

    private func write(_ line: Line) {
        guard let log, let data = try? JSONLines<Line>.encoder.encode(line) + Data("\n".utf8) else { return }
        if let handle = try? FileHandle(forWritingTo: log) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else { try? data.write(to: log) }
    }

    /// The report's lines: counts alone.
    func report(_ run: RoomCheck) {
        let by = Dictionary(grouping: lines, by: \.by).map { "\($0.value.count) by \($0.key)" }.sorted().joined(separator: ", ")
        let whys = Dictionary(grouping: lines.compactMap(\.why), by: { $0 }).map { "\($0.value.count) \($0.key)" }.sorted().joined(separator: ", ")
        run.note("     presses held: \(lines.count) of \(presses) set something off that waited" + (by.isEmpty ? "" : "; let go: \(by)")
                 + (whys.isEmpty ? "" : "; why it wasn't home's to let go: \(whys)") + (unjudged > 0 ? "; \(unjudged) set nothing off by the end, which a site's word can't judge" : "")
                 + "; the page gave up \(lines.reduce(0) { $0 + $1.gaveUp }) times; \(passed) requests went with nothing asked" + (end.map { "; it ended: \($0.rawValue)" } ?? ""))
        run.check(openLines == 0, "every request the agent's page sent could be held" + (openLines == 0 ? "" : ": it opened \(openLines) line\(openLines == 1 ? "" : "s") that can't be"))
    }
}

extension FormPress {
    /// The page as the site showed it, for track A's question.
    init(_ page: PressedPage) {
        self.init(site: URL(string: page.origin)?.host() ?? "", title: page.title, lines: page.lines.map { line in
            switch line {
            case .text(let words): .text(words)
            case .button(let words): .button(words)
            case .pressed(let words): .pressed(words)
            case .box(let box, let held):
                .box(box, State(held))
            }
        }, form: page.form, thing: Thing(rawValue: page.thing.rawValue) ?? .other)
    }
}

extension FormPress.State {
    init(_ held: PressedPage.Held) {
        self = switch held {
        case .empty: .empty
        case .filled: .filled
        case .ticked: .ticked
        case .answer(let place): .answer(place)
        }
    }
}
