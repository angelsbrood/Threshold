import CryptoKit
import Envelope
import Foundation
import Loop
import Outline

/// The screen an agent drives on a site behind a sign-in (DESIGN-Outline, section 4): each
/// screenshot is a picture Threshold drew from the page's outline, and each action goes to
/// Threshold, which maps it to the real element and applies it in its own room. The loop, the
/// tools and the providers don't change.
///
/// Each acting step is synchronous: act, apply, settle, read, build, draw. Only then does the
/// next screenshot exist.
@MainActor
public final class OutlineScreen: Screen {
    /// Ends the run: the site went somewhere it mustn't, the page can't be outlined, or a handler
    /// stopped on it, with its reason.
    public typealias Stop = OutlineHandlers.Stop

    /// One step, as the outline's log keeps it: counts and kinds, never a string.
    public struct StepRecord: Sendable, Equatable, Codable {
        public enum Act: String, Sendable, Codable {
            case click, focus, type, key, scroll, move, wait, refused
        }

        public var act: Act
        /// The row of the element acted on, from the window's top, or nil.
        public var row: Int?
        public var navigated: Bool
        public var elements: Int
        public var unlistedTokens: Int
        public var chips: Int
        /// The picture's hash.
        public var picture: String
        public var milliseconds: Int
    }

    public let width = OutlineLayout.width
    public let height = OutlineLayout.height
    public let list: WordList
    /// The site's origin: a page anywhere else stops the run.
    public let origin: String
    public let kindChips: Bool
    /// Wheel steps to outline rows: one step is three rows.
    public static let rowsPerScrollStep = 3

    private let site: any OutlineSite
    /// The path the site was opened at, as a browser writes it.
    private let openedAt: String?
    /// The handlers (C3), run on every page read before its outline is built; nil: none, as in
    /// P4's probes, whose stand-ins mark the page themselves.
    public var handlers: OutlineHandlers?
    /// What goes in for an answer the agent outside gave on a page it was shown in place of this one (`Looked`), once its part has ended, and
    /// whose it is, with none for the agent's own; nil for nothing. With nobody to read them, none of its answers go in.
    public var readsCarried: (@MainActor (_ answer: LookedAt.Answer, _ box: PageElement, _ page: PageRead) async throws -> (said: LookedAt.Answer.Said, by: OutlineHandlers.Decider?)?)?
    /// What goes in a box in place of what an agent inside typed there, once it has taken over (milestone 9, stepping in): the same, what home
    /// has for that box, or nothing. Nil: what's typed goes in.
    public var reads: (@MainActor (_ typed: String, _ box: PageElement, _ page: PageRead) async throws -> (words: String, by: OutlineHandlers.Decider)?)?
    public private(set) var outline: Outline?
    private var handles: [OutlineElement.ID: Int] = [:]
    /// Threshold's own read of the page the outline was built from: its words stay on Threshold's
    /// side, for the handlers and the probes.
    public private(set) var read: PageRead?
    /// The agent's own record of what it typed, in order.
    public private(set) var typed: [String] = []
    /// The hash of every picture drawn, in order: every frame an agent is sent is one of these.
    public private(set) var drawn: [String] = []
    /// Every outline drawn, with how many of the agent's words it showed and its picture's hash,
    /// so the report can draw each again and match it (invariant 19).
    public private(set) var pictures: [Drawn] = []

    public struct Drawn: Sendable, Equatable {
        public var outline: Outline
        public var typed: Int
        public var sha256: String
    }
    public private(set) var steps: [StepRecord] = []
    private var picture: Data?
    private var nextID: UInt32 = 1
    /// Whether the agent is told what the box it typed in holds: one inside, once it has taken over (milestone 9; the planner, 2026-12-27).
    public var says: (@MainActor (_ holds: String) -> String?)?
    public private(set) var told: String?
    /// Whether the agent opens nothing else once something was picked from a list of the site's, and nothing it can't read: one inside, once it
    /// has taken over (milestone 9; the planner, 2026-12-27).
    public var keepsPicked = false
    /// The presses it didn't make for that: on another thing than the one picked, and on a link it can't read.
    public private(set) var heldBack = (another: 0, unread: 0)
    /// The page shown in place of the one a list's question will be settled with, while it's shown (milestone 9, handing back), and
    /// what came of it, for the report.
    private var looking: Looking?
    /// What the agent answered there that has had no such question on the run's own pages yet.
    private var toCarry: [LookedAt.Answer] = []
    public private(set) var looked: Looked?

    /// A look at another page of a list, as the report has it: never a string of the site's, but for `address`, which stays in memory, and
    /// what the agent answered there.
    public struct Looked: Sendable, Equatable {
        /// How many it was drawn from, its place among them, its page's address, and that of the page the list is on.
        public var of: Int
        public var place: Int
        public var address: String
        public var list: String
        /// Whether it's the first thing the agent was shown.
        public var isFromTheStart: Bool
        /// Whether it's the very one the list's question was settled with afterwards; nil where nothing was chosen there to go on by.
        public var isThePick: Bool?
        /// The agent's steps on it, and its pages.
        public var steps = 0
        public var pages = 0
        public var end = LookedAt.End.failed
        /// When it was over; nil while it's on.
        public var over: Date?
        /// Whether its tab didn't close: the site's last page is found only where it's the one page open.
        public var isLeftOpen = false
        public var answers: [LookedAt.Answer] = []
        /// How many of those went in the same questions of the run's own pages.
        public var carried = 0
        /// The pictures drawn of it, by their hashes.
        public var pictures: Set<String> = []
    }

    /// `start`: the address the site was opened at, which tells the handlers a page the site showed in its place.
    public init(site: some OutlineSite, list: WordList, origin: String, start: String? = nil, kindChips: Bool = true) {
        self.site = site
        self.list = list
        self.origin = origin
        openedAt = start.flatMap { URL(string: $0)?.path(percentEncoded: true) }
        self.kindChips = kindChips
    }

    /// The outline's element for element `index` of the latest read: for a probe's scripted walk
    /// and for tests, which know the real page.
    public func element(atRead index: Int) -> OutlineElement? {
        guard let id = handles.first(where: { $0.value == index })?.key else { return nil }
        return outline?.element(id)
    }

    public func screenshot() async throws -> Door.Image {
        if picture == nil { try await rebuild(navigated: true) }
        return Door.Image(width: width, height: height, png: picture!)
    }

    @discardableResult
    public func act(_ action: Door.Action) async throws -> Door.ActResult {
        let started = ContinuousClock.now
        told = nil
        try action.validate(width: width, height: height)
        if outline == nil { try await rebuild(navigated: true) }
        guard let outline else { throw Stop(description: "no outline") }
        if looking != nil { looked?.steps += 1 }
        var act = StepRecord.Act.refused
        var row: Int?
        do {
            switch action {
            case .move:
                act = .move
            case .click(let x, let y, let button, let count):
                guard button == .left, count == 1 else { throw Door.ActionError("Threshold's outline takes single left clicks only") }
                guard let element = OutlineLayout.hit(outline, x: x, y: y), let index = handles[element.id] else {
                    // Threshold's own "more below" and "more above" do what they say: the outline
                    // scrolls, and nothing reaches the site (milestone 9; the planner, 2026-12-23).
                    if let rows = OutlineLayout.scrollAt(outline, x: x, y: y) {
                        self.outline = OutlineLayout.scrolled(outline, by: rows)
                        act = .scroll
                        try draw()
                        break
                    }
                    throw Door.ActionError(try nothingThere(outline, y: y))
                }
                row = OutlineLayout.rows(outline).firstIndex { $0.element.id == element.id }
                try clickable(read?.elements[index])
                if case .field = element.kind {
                    act = .focus
                    try await shown.focus(index)
                } else {
                    act = .click
                    try stays(read?.elements[index])
                    try await shown.click(index)
                }
                try await rebuild(navigated: try await shown.settle(), sending: element.kind == .button ? index : nil, pressing: index)
            case .type(let text):
                let box = try typable(outline)
                guard let read, let words = try await goesIn(text, read.elements[box], on: read) else {
                    throw Door.ActionError("Threshold looked at this field, and that doesn't go there: leave it as it is and go on")
                }
                act = .type
                try await shown.insert(words)
                try await rebuild(navigated: try await shown.settle())
                if let says, let holds = typedNow { told = says(holds) }
            case .key(let combination):
                guard let key = OutlineKey(combination: combination) else {
                    throw Door.ActionError("Threshold's outline takes only Tab, shift+Tab, Return, BackSpace, Delete, space, Escape and the arrow keys")
                }
                let focused = read?.elements.firstIndex { $0.focused }
                try pressable(key, at: focused)
                act = .key
                try await shown.press(key)
                let pressed = key == .returnKey || key == .space ? focused : nil
                try await rebuild(navigated: try await shown.settle(), followingFocus: true, sending: pressed, pressing: pressed)
            case .scroll(_, _, let direction, let amount):
                let rows = amount * Self.rowsPerScrollStep
                switch direction {
                case .down: self.outline = OutlineLayout.scrolled(outline, by: rows)
                case .up: self.outline = OutlineLayout.scrolled(outline, by: -rows)
                case .left, .right: throw Door.ActionError("an outline doesn't scroll sideways")
                }
                act = .scroll
                try draw()
            case .drag:
                throw Door.ActionError("an outline can't be dragged on")
            case .wait(let milliseconds):
                act = .wait
                try await Task.sleep(for: .milliseconds(milliseconds))
                try await rebuild(navigated: try await shown.settle())
            }
        } catch let refusal as Door.ActionError {
            record(.refused, row: nil, started: started)
            throw refusal
        }
        record(act, row: row, started: started)
        return Door.ActResult(milliseconds: Self.milliseconds(since: started))
    }

    /// What the box with the focus holds, where all of it is what the agent typed: anything else there it isn't shown either.
    private var typedNow: String? {
        guard let element = read?.elements.first(where: \.focused), element.handled == nil, case .text(let holds) = element.value else { return nil }
        let rest = typed.sorted { $0.count > $1.count }.reduce(holds) { $0.replacing($1, with: "") }
        return rest.allSatisfy(\.isWhitespace) ? holds : nil
    }

    /// The page as it was last read, less where the focus is.
    public func state() async throws -> String? {
        read.map { page in
            Self.sha256(Data((page.address + page.elements.map { element in
                var element = element
                element.focused = false
                return "\n\(element)"
            }.joined()).utf8))
        }
    }

    /// Whether the outline of the page as it is now keeps any of its words from the agent: the page's own, not those round it.
    public var hidesWords: Bool {
        guard let outline, let read else { return false }
        let own = Set(read.own)
        return outline.elements.contains { element in element.label.contains(.unlisted) && handles[element.id].map(own.contains) == true }
    }

    /// A handler's element isn't the agent's to act on, but for a link or button Threshold chose,
    /// which the agent clicks to go on (DESIGN-Outline, section 6).
    private func clickable(_ element: PageElement?) throws {
        if let element, let read { try handlers?.goesAgain(by: element, on: read) }
        switch element?.handled {
        case nil: return
        // A link or button chosen for the agent to follow: by Threshold, or by the person on the
        // phone (C6, a showing).
        case let handling? where Self.isChosen(handling) && (element?.kind == .link || element?.kind == .button): return
        case .filledByThreshold?: throw Door.ActionError("Threshold fills this field")
        case .sentAlready?: throw Door.ActionError(Self.sentAlready)
        case .ruledOut?: throw Door.ActionError(Self.ruledOut)
        // What the click landed on, and where the element chosen on the page is (milestone 9, C3).
        default:
            let refusal = "the click landed on \(Self.named(element?.kind)), which Threshold handles"
            guard let pointer = try pointToChosen() else { throw Door.ActionError(refusal) }
            throw Door.ActionError(refusal + ": " + pointer)
        }
    }

    /// What a press on `element` leads to, where the agent is held to what was picked; nil: it may be made. What Threshold or the person
    /// chose for it to follow is itself a pick.
    private func strays(_ element: PageElement?) -> PickedEntries.Leads? {
        guard keepsPicked, let element, element.handled == nil, let read, let its = handlers?.leads(element, on: read), its != .picked else { return nil }
        return its
    }

    /// Refuses a press on another thing than the one picked, or on a link the agent can't read, and says which one was picked.
    private func stays(_ element: PageElement?) throws {
        guard let its = strays(element) else { return }
        if its == .another { heldBack.another += 1 } else { heldBack.unread += 1 }
        let says = its == .another ? "that \(Self.noun(element?.kind)) isn't for the one that was picked, so it wasn't pressed" : "Threshold can't show you what that link is, so it wasn't pressed"
        let here = read.map { handlers?.isPicked($0) == true } == true ? "the one that was picked is this page's: go on from here" : nil
        throw Door.ActionError(says + ((try pointToChosen() ?? here ?? pointToPicked()).map { ": " + $0 } ?? ""))
    }

    /// Where on the page the one that was picked is, in a refusal's words; nil where the page is its own, or has no way to it, or the agent isn't
    /// held to it.
    private func pointToPicked() throws -> String? {
        guard keepsPicked, let read, let handlers, let outline, !handlers.isPicked(read) else { return nil }
        let row = outline.elements.firstIndex { element in
            guard let its = handles[element.id].map({ read.elements[$0] }), its.kind == .link || its.kind == .button, (try? clickable(its)) != nil else { return false }
            return handlers.leads(its, on: read) == .picked
        }
        guard let row, let shown = try reveal(row) else { return nil }
        return "the one that was picked is the \(Self.noun(shown.element.kind)) \u{201C}\(OutlineRenderer.labelDrawn(shown, list: list))\u{201D}, at \(Int(shown.target.midX)), \(Int(shown.target.midY))"
    }

    /// A key does no more than a click may (milestone 9): Return on a link or a button, or Space on
    /// a button or a choice, is a click on it, an arrow moves a choice to another of its options and a
    /// number or a day to the next, and Return in a form's field presses one of the form's buttons, so
    /// each must be the agent's to press. Return in a form's field, or on its button, sends the form:
    /// not one that went already, on a page that came back empty (review 3).
    private func pressable(_ key: OutlineKey, at focused: Int?) throws {
        guard let read, let focused, read.elements.indices.contains(focused) else { return }
        let element = read.elements[focused]
        let isLinkOrButton = element.kind == .link || element.kind == .button
        switch key {
        case .returnKey where isLinkOrButton, .space where element.kind == .button:
            try clickable(element)
            try stays(element)
        case .returnKey:
            for button in read.elements where button.kind == .button && element.structure.form != nil && button.structure.form == element.structure.form {
                try clickable(button)
                try stays(button)
            }
        case .space, .up, .down, .left, .right, .backSpace, .delete:
            switch element.kind {
            case .option, .checkbox, .field: try clickable(element)
            default: break
            }
        default: break
        }
        guard key == .returnKey || key == .space else { return }
        let sends = key == .returnKey ? element.kind != .link : element.kind == .button
        if sends, read.elements.contains(where: { $0.kind == .button && $0.handled == .sentAlready && $0.structure.form == element.structure.form }) {
            throw Door.ActionError(Self.sentAlready)
        }
    }

    /// What a refused second sending says: why, and what to do instead.
    static let sentAlready = "what was chosen on this page was already sent from it, and sending it again could add it twice: go on from the page it led to"

    /// What a click on a time that's ruled out says: nothing of why, which is the person's.
    static let ruledOut = "Threshold chose none of the times on this page: go on by another link"

    /// A click on nothing, in the refusal's words: that a "▢" on that row is no button, then where
    /// the element chosen on the page is, as for a click on a handled one (milestone 9, C3; the
    /// planner's (i), 2026-12-17), else the nearest of the page's own that takes a click (the planner,
    /// 2026-12-23, after jury-office-a2), brought into view when none of them is. It gives that by its
    /// label as the picture draws it and by its place there, so the agent is told nothing its next
    /// picture doesn't show. Never the site's banner, menus or search, which are as near on every page:
    /// 12 of the 19 kept hints named one, and five times the agent went off to a basket (2026-12-24).
    private func nothingThere(_ outline: Outline, y: Int) throws -> String {
        let rows = OutlineLayout.rows(outline), at = CGFloat(y)
        var says: [String] = []
        if rows.first(where: { $0.rect.minY <= at && at < $0.rect.maxY })?.element.label.contains(.unlisted) == true {
            says.append("\u{201C}▢\u{201D} on that row stands for words Threshold can't show you and isn't a button")
        }
        if let pointer = try pointToChosen() ?? pointToPicked() {
            says.append(pointer)
        } else if let read {
            let own = Set(read.own), clicked = outline.window + (y - OutlineLayout.header) / OutlineLayout.rowHeight
            let takes = outline.elements.indices.filter { row in
                let element = outline.elements[row]
                return element.isActionable && handles[element.id].map { own.contains($0) && (try? clickable(read.elements[$0])) != nil && strays(read.elements[$0]) == nil } ?? false
            }
            let inView = takes.filter { row in rows.contains { $0.element.id == outline.elements[row].id } }
            if let nearest = (inView.isEmpty ? takes : inView).min(by: { abs($0 - clicked) < abs($1 - clicked) }), let row = try reveal(nearest) {
                says.append("the nearest thing to click is the \(Self.noun(row.element.kind)) \u{201C}\(OutlineRenderer.labelDrawn(row, list: list))\u{201D}, "
                    + "at \(Int(row.target.midX)), \(Int(row.target.midY))")
            } else if own.contains(where: { read.elements[$0].handled == .sentAlready }) {
                says.append(Self.sentAlready)
            } else if !read.elements.isEmpty, own.count < read.elements.count {
                says.append(Self.nothingOfItsOwn)
            }
        }
        return "there's nothing there to click" + (says.isEmpty ? "" : ": " + says.joined(separator: "; "))
    }

    /// What a click on nothing says of a page whose only links and buttons are the site's own, round it.
    static let nothingOfItsOwn = "nothing on this page itself takes a click: only the site's links around it do"

    /// Row `row` of the page, brought into view, with the picture drawn again when that moved it.
    private func reveal(_ row: Int) throws -> OutlineLayout.Row? {
        guard let outline, outline.elements.indices.contains(row) else { return nil }
        let shown = OutlineLayout.revealing(outline, row: row)
        if shown.window != outline.window {
            self.outline = shown
            try draw()
        }
        return OutlineLayout.rows(shown).first { $0.element.id == outline.elements[row].id }
    }

    /// Where the element chosen on the page is, in a refusal's words, with its row brought into
    /// view and the picture drawn again (milestone 9, C3; 31d4a97 and fbbc14b, generalised): a
    /// link or button chosen to go on is to click; anything else chosen (an option, a checkbox,
    /// a choice's field) is already done. The point is the row's own on the picture the agent
    /// gets next, Threshold's layout and never the page's. Nil when nothing on the page is chosen.
    private func pointToChosen() throws -> String? {
        guard let index = chosen, let outline, let id = handles.first(where: { $0.value == index })?.key,
              let row = outline.elements.firstIndex(where: { $0.id == id }) else { return nil }
        guard let target = try reveal(row)?.target else { return nil }
        let at = "at \(Int(target.midX)), \(Int(target.midY))"
        let kind = read?.elements[index].kind
        return kind == .link || kind == .button
            ? "click the \(Self.noun(kind)) chosen to go on, \(at)"
            : "the \(Self.noun(kind)) \(at) is chosen already"
    }

    /// What a refused click landed on, in the refusal's words, so the agent can tell its click hit
    /// another row than it meant (C6, the cinema: Inkling scrolled up, clicked "Add to" where the
    /// screen before had drawn it, landed on an option, and took "Threshold handles this choice"
    /// for the button).
    static func named(_ kind: OutlineKind?) -> String {
        let word = Self.noun(kind)
        return (word.first.map { "aeiou".contains($0) } ?? false ? "an " : "a ") + word
    }

    /// An outline kind's noun, for a refusal's words.
    static func noun(_ kind: OutlineKind?) -> String {
        switch kind {
        case .button?: "button"
        case .link?: "link"
        case .option?: "option"
        case .checkbox?: "checkbox"
        case .field?: "field"
        default: "row"
        }
    }

    /// The agent types only into the focused field whose label is all listed words and whose
    /// kind isn't a password (DESIGN-Outline, section 4's tools).
    private func typable(_ outline: Outline) throws -> Int {
        guard let focus = outline.focus, let element = outline.element(focus), case .field(let kind) = element.kind,
              let index = handles[focus], let read else {
            throw Door.ActionError("no field has the focus: click one first")
        }
        guard kind == .text || kind == .number else { throw Door.ActionError("this field isn't one to type in") }
        guard read.elements[index].hint != .password, read.elements[index].handled == nil else { throw Door.ActionError("Threshold fills this field") }
        guard !element.label.isEmpty, element.label.allSatisfy({ $0 != .unlisted }) else {
            throw Door.ActionError("Threshold can't show you what this field is for")
        }
        return index
    }

    /// Reads the real page, writes its outline and draws it. A new page starts at its top.
    /// After a key, the row the keyboard's focus is on comes into view, as a browser brings it
    /// (milestone 9; the planner, 2026-12-23, after jury-office-a2: Tab went to a link above the
    /// window, nothing on the picture changed, and Return then opened it).
    /// `sending`: the element of the last read whose click or key may have sent its form. `pressing`: the one clicked, or that a key pressed.
    private func rebuild(navigated: Bool, followingFocus: Bool = false, sending: Int? = nil, pressing: Int? = nil) async throws {
        let wasLooking = looking != nil
        if try await goesOnLooking(navigated: navigated, followingFocus: followingFocus) { return }
        var page = try await ownPage()
        // Stage 3: the handlers, on the real page, before it's outlined.
        if let handlers {
            page = try await handlers.run(on: page, site: site, sent: wasLooking ? nil : sent(sending, navigated: navigated, to: page.path), opened: read == nil ? openedAt : nil)
            if let its = handlers.looksAt {
                if try await looks(its, from: page) { return }
                page = try await handlers.run(on: try await ownPage(), site: site)
            }
            // Only on the list's own page: one further on may have a link of its own to go on by.
            if let its = looked, its.isThePick == nil, page.address == its.list, let index = Self.toGoOn(in: page.elements) {
                looked?.isThePick = page.elements[index].structure.target.flatMap { OutlineHandlers.address($0, on: page) } == its.address
            }
            while try await carries(to: page) { page = try await handlers.run(on: try await ownPage(), site: site) }
        }
        // What was pressed on a page shown in place of this one led nowhere here.
        try show(page, navigated: navigated || wasLooking, followingFocus: followingFocus, pressing: wasLooking ? nil : pressing)
    }

    /// The run's own page as it is now, which must be the site's.
    private func ownPage() async throws -> PageRead {
        let page = try await site.read()
        guard page.origin == origin else { throw Stop(description: "a page off the site's origin") }
        return page
    }

    /// The page the agent has before it: the run's own, or the one shown in its place.
    private var shown: any OutlineSite { looking?.page ?? site }

    /// Shows the agent another page of a list in place of the one that will be picked, in a tab of its own; false where that can't be
    /// done or there's nothing on it for the agent, and the run goes on from the list.
    private func looks(_ asked: OutlineHandlers.LooksAt, from page: PageRead) async throws -> Bool {
        looked = Looked(of: asked.of, place: asked.look.place, address: asked.address, list: page.address, isFromTheStart: read == nil)
        var tab: (any SideTab)?
        do {
            tab = try await site.beside()
            if let tab { looking = try await Looking(asked, from: page, in: tab, list: list) }
        } catch let error where !(error is CancellationError) {
            if let tab { await closes(tab.close) }
        }
        guard looking != nil else {
            stopsLooking()
            return false
        }
        return try await goesOnLooking(navigated: true)
    }

    /// The next picture of the page shown in place of another, or false once that's over: its tab is closed, and those that know
    /// more than the agent's brief take over at the list. Nothing of what went wrong there ends the run.
    private func goesOnLooking(navigated: Bool, followingFocus: Bool = false) async throws -> Bool {
        guard let looking else { return false }
        do {
            if let page = try await looking.next() {
                try show(page, navigated: navigated, followingFocus: followingFocus)
                return true
            }
        } catch is Stop {
            looking.page.ends(.asks)
        } catch let error where !(error is CancellationError) {
            looking.page.ends(.failed)
        }
        await closes(looking.page.close)
        stopsLooking()
        return false
    }

    private func closes(_ tab: @MainActor () async throws -> Void) async {
        do { try await tab() } catch { looked?.isLeftOpen = true }
    }

    /// What goes in `box` where an agent typed `text`: what `reads` says, on record as home's where that's something else, and as the person's
    /// where it is; nil for nothing.
    private func goesIn(_ text: String, _ box: PageElement, on page: PageRead) async throws -> String? {
        var words = text
        if let reads {
            guard let its = try await reads(text, box, page) else { return nil }
            if its.words != text || its.by == .person { handlers?.enter(box, its.words, by: its.by, on: page) }
            words = its.words
        }
        if words == text { typed.append(text) }
        return words
    }

    /// Puts the next of what the agent answered on a page it was shown in place of this one in the same question here (milestone 9, handing
    /// back), as home's reader has it (`readsCarried`): one Threshold handles, or that has its answer, stays as it is, and one that isn't
    /// here waits for a page that asks it. Whether anything went in.
    private func carries(to page: PageRead) async throws -> Bool {
        guard let readsCarried else { return false }
        for answer in toCarry {
            guard let first = answer.place(on: page) else { continue }
            toCarry.removeAll { $0 == answer }
            guard let its = try await readsCarried(answer, page.elements[first], page), its.said != answer.was, let index = answer.place(on: page, saying: its.said) else { continue }
            let box = page.elements[index]
            switch its.said {
            case .option, .isOn:
                if let by = its.by { handlers?.enter(box, by: by, on: page) }
                try await site.click(index)
            case .words(let words):
                if let by = its.by { handlers?.enter(box, words, by: by, on: page) } else { typed.append(words) }
                try await site.focus(index)
                try await site.insert(words)
            }
            _ = try await site.settle()
            looked?.carried += 1
            return true
        }
        return false
    }

    private func stopsLooking() {
        if let page = looking?.page, var its = looked {
            (its.end, its.answers, its.pages) = (page.end ?? .failed, page.answers, page.pages)
            looked = its
            toCarry = its.answers
        }
        looking = nil
        looked?.over = Date()
        handlers?.goesOn()
    }

    /// Ends the look at a page shown in place of another, where the agent stopped on it: the run is at the list again. Whether there was one.
    public func leavesTheLook(_ why: LookedAt.End) async throws -> Bool {
        guard let looking else { return false }
        looking.page.ends(why)
        try await rebuild(navigated: true)
        return true
    }

    /// Ends a look on which the site's last page came up, and which the run ends with: nobody goes on from the list.
    public func lastPageCame() async {
        if let looking {
            await closes(looking.page.close)
            stopsLooking()
        }
        looked?.end = .last
    }

    /// Home goes back once, from the last page to the one where `right` was asked, and that's decided anew before anything is drawn
    /// (milestone 9; the planner, 2026-12-27). Nobody outside may be asked anything after this. `left`: told as soon as the last page is gone.
    public func goBack(putting right: OutlineHandlers.PutRight, left: @MainActor () -> Void = {}) async throws {
        guard let handlers, looking == nil else { throw Stop(description: "there's nothing on this outline to go back by") }
        try await site.open(origin + right.shown.address)
        left()
        handlers.goBack(putting: right)
        try await rebuild(navigated: true)
    }

    /// Writes the outline of `page`, with its handlers' marks, and draws it.
    private func show(_ page: PageRead, navigated: Bool, followingFocus: Bool = false, pressing: Int? = nil) throws {
        let samePage = !navigated && page.path == read?.path
        if !samePage {
            pagesSeen += 1
            isWhereChosenLed = pressing.flatMap { read?.elements[$0] }.map(Self.goesOn) ?? false
        }
        let built: OutlineBuilder.Built
        do {
            built = try OutlineBuilder.build(page.elements, list: list, typed: typed, firstID: nextID,
                                             window: samePage ? outline?.window ?? 0 : 0, kindChips: kindChips)
        } catch let refusal as OutlineBuilder.Refusal {
            throw Stop(description: refusal.description)
        }
        nextID &+= UInt32(max(page.elements.count, 1))
        // A new page, or a choice made on this one (the person's pick, selected by Threshold),
        // opens with the chosen row in view; otherwise the window stays where the agent left it.
        let choiceMade = samePage && Self.chosenElements(page.elements) != Self.chosenElements(read?.elements ?? [])
        read = page
        var opened = samePage && !choiceMade ? built.outline : Self.opening(built, page: page)
        if followingFocus, samePage, let row = opened.elements.firstIndex(where: { $0.id == opened.focus }) { opened = OutlineLayout.revealing(opened, row: row) }
        outline = opened
        handles = built.handles
        lastNavigated = navigated
        try draw()
    }

    private var lastNavigated = false

    /// The form that went when the agent acted on `element` of the last read: it went on to another
    /// page, by no link, and by no form that only asks.
    private func sent(_ element: Int?, navigated: Bool, to path: String) -> OutlineHandlers.Sent? {
        guard let element, let read, read.elements.indices.contains(element), navigated || path != read.path else { return nil }
        let acted = read.elements[element]
        return acted.kind == .link || acted.structure.asks ? nil : OutlineHandlers.Sent(path: read.path, form: acted.structure.form)
    }

    /// How many pages the agent saw outlined: each new page read, not a page drawn again after a
    /// scroll or a click that stays on it (the card's "an outline of N pages", milestone 8, C5).
    public private(set) var pagesSeen = 0

    /// Whether the page that's open is the one a link or button chosen to go on led to (milestone 9): until the browser goes on from it,
    /// whatever is typed or changed there. The picture can't say so where the page's own words for what was chosen aren't drawn.
    public private(set) var isWhereChosenLed = false

    /// The read's index of the element chosen on the page, by Threshold or by the person on the
    /// phone, if any: a link or button chosen to go on first, the one the agent follows (C6),
    /// else anything chosen, such as an option or a checkbox (milestone 9, C3).
    public var chosen: Int? { read.flatMap { Self.chosen(in: $0.elements) } }

    /// The read's index of the link or button chosen to go on, if any: the one the agent
    /// follows (C6).
    public var chosenToGoOn: Int? { read.flatMap { Self.toGoOn(in: $0.elements) } }

    static func chosen(in elements: [PageElement]) -> Int? {
        toGoOn(in: elements) ?? elements.firstIndex { isChosen($0.handled) }
    }

    static func toGoOn(in elements: [PageElement]) -> Int? {
        elements.firstIndex(where: goesOn)
    }

    /// Whether it's a link or button chosen to go on.
    static func goesOn(_ element: PageElement) -> Bool { isChosen(element.handled) && (element.kind == .link || element.kind == .button) }

    public static func isChosen(_ handling: PageElement.Handling?) -> Bool {
        handling == .chosenByThreshold || handling == .chosenByYou
    }

    /// The outline with the page's chosen row in view, so the agent needn't scroll for it (P4:
    /// Claude scrolled a times page eight to ten times to reach Threshold's chosen time): a link
    /// or button chosen to go on, else any element chosen (milestone 9, C3). As built when nothing
    /// is chosen: a new page at its top. The chip was there either way.
    static func opening(_ built: OutlineBuilder.Built, page: PageRead) -> Outline {
        guard let index = chosen(in: page.elements), let id = built.handles.first(where: { $0.value == index })?.key,
              let row = built.outline.elements.firstIndex(where: { $0.id == id }) else { return built.outline }
        return OutlineLayout.revealing(built.outline, row: row)
    }

    /// Which elements of `elements` are chosen, by Threshold or the person.
    static func chosenElements(_ elements: [PageElement]) -> [Int] {
        elements.indices.filter { isChosen(elements[$0].handled) }
    }

    private func draw() throws {
        guard let outline else { return }
        let png = try OutlineRenderer.png(outline, list: list, typed: typed)
        picture = png
        let sha256 = Self.sha256(png)
        drawn.append(sha256)
        if looking != nil { looked?.pictures.insert(sha256) }
        pictures.append(Drawn(outline: outline, typed: typed.count, sha256: sha256))
    }

    /// Draws each recorded outline again from the list and the agent's own words, and returns
    /// how many pictures don't match their recorded hash (invariant 19: none).
    public func redrawMismatches() -> Int {
        pictures.filter { drawn in
            (try? OutlineRenderer.png(drawn.outline, list: list, typed: Array(typed.prefix(drawn.typed)))).map(Self.sha256) != drawn.sha256
        }.count
    }

    static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func milliseconds(since started: ContinuousClock.Instant) -> Int {
        let took = started.duration(to: .now)
        return Int(took.components.seconds * 1000 + took.components.attoseconds / 1_000_000_000_000_000)
    }

    private func record(_ act: StepRecord.Act, row: Int?, started: ContinuousClock.Instant) {
        let elements = outline?.elements ?? []
        let unlisted = elements.reduce(0) { $0 + $1.label.filter { $0 == .unlisted }.count }
        let chips = elements.filter { if case .chip = $0.value { true } else { false } }.count
        steps.append(StepRecord(act: act, row: row, navigated: act == .refused ? false : lastNavigated, elements: elements.count,
                                unlistedTokens: unlisted, chips: chips, picture: drawn.last ?? "",
                                milliseconds: Self.milliseconds(since: started)))
        lastNavigated = false
    }
}

extension OutlineScreen {
    /// The provider's instructions on an outlined site (DESIGN-Outline, section 4): the standard
    /// words, then three sentences on the outline. The standard ones stay as they're pinned.
    public static func instructions(width: Int, height: Int) -> String {
        TaskLoop.standardInstructions(width: width, height: height) + " " + outlineSentences
    }

    /// The four sentences an outlined site's instructions add. The third names "chosen by you"
    /// too (milestone 8, C6): the person's own pick on the phone, which the agent read as its own.
    /// It says a chosen link or button is to click to go on, never that it's the only way on: on a
    /// page with none chosen (the cinema's tickets, where "Add to" goes on), "which is the way on"
    /// wasn't true. The fourth (C6, the clinic): Claude and Inkling stopped on pages of "▢" for
    /// details they took to be theirs to type, which the release fills after Face ID.
    public static let outlineSentences = """
        The screenshot is an outline of the page that Threshold drew, not the page itself. \
        "▢" marks words Threshold can't show you. \
        "filled by Threshold", "chosen by Threshold" and "chosen by you" (the person's own pick, on their phone) mark what's handled: leave those alone, but click a link or button chosen by Threshold or by the person to go on. \
        Threshold gives the site the person's own details itself, so don't stop for those.
        """

    /// What an agent that may be shown a page in place of another is told besides (`LookedAt`; milestone 9, handing back), on every outlined
    /// errand alike, so that it says nothing of the one it's on.
    public static let standsIn = "Some of what you see may stand in for something else, such as one thing in a list for another: go on with it as if it were the one the task is about."
}
