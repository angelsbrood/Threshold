import Foundation
import Outline

/// A page an agent is shown in place of the one that was picked (milestone 9, handing back; the planner, 2026-12-26): one of
/// the same list, drawn without looking at the pick. It's read in a tab of its own (`SideTab`) and nothing more: what's
/// chosen and typed on it stays in this copy, which is what the outline is drawn from, so neither its site nor a script of the
/// page's hears of it. A link to another page of the site's is read the same way. Anything else that would press something
/// ends the look.
@MainActor
public final class LookedAt: OutlineSite {
    /// Why a look was over.
    public enum End: String, Sendable, Codable {
        /// The agent pressed what sends a form, or what code can't tell from it.
        case sends = "a press that would send something"
        /// It pressed a link that may do more than lead to a page to read (`leads`).
        case leads = "a link that may do more than lead on"
        /// The page asked what neither the brief settles nor the agent may answer, or wasn't one to outline.
        case asks = "a question the brief doesn't settle"
        /// There was nothing on it for the agent but a press that sends.
        case nothing = "nothing left to do there"
        /// The agent stopped on it: it ended its turn, or had no step left.
        case turn = "the agent's end of turn"
        case steps = "the step limit"
        /// The site's last page came up on it, for something chosen there before: the run ends.
        case last = "the site's last page"
        case failed = "the page didn't open"
    }

    /// What the agent gave one of the page's questions, for home to give the same one on the page that was picked.
    public struct Answer: Sendable, Equatable {
        public enum Said: Sendable, Equatable {
            case option(String), words(String), isOn(Bool)
        }

        /// Which of the pages it was shown, the first 0.
        public var page: Int
        public var kind: OutlineKind
        /// The question as the page writes it, and the words of its options.
        public var question: String
        public var options: [String]
        public var said: Said
        /// What the site had set there; nil for nothing.
        public var was: Said?

        /// The element of `page` to choose, tick or type in to give the same question this answer, or `other`; nil where the page doesn't ask
        /// it, or asks it twice, and where Threshold handles it or it has another answer than the site had set there. A question without
        /// words of its own is the same as any other's.
        @MainActor func place(on page: PageRead, saying other: Said? = nil) -> Int? {
            let said = other ?? said, asked = question.allSatisfy(\.isWhitespace) ? [] : page.own.filter { LookedAt.question($0, on: page) == (kind, question, options) }
            guard let first = asked.first, LookedAt.says(first, on: page) == was, asked.allSatisfy({ page.elements[$0].handled == nil && !page.elements[$0].structure.disabled }) else { return nil }
            guard case .option(let words) = said else { return asked.count == 1 ? first : nil }
            let group = page.elements[first].structure.group
            return asked.allSatisfy { page.elements[$0].structure.group == group } ? asked.first { page.elements[$0].text == words } : nil
        }
    }

    /// The answer an element's question has on `page`; nil for none.
    static func says(_ index: Int, on page: PageRead) -> Answer.Said? {
        let element = page.elements[index]
        switch element.value {
        case .text(let words): return words.isEmpty ? nil : .words(words)
        case .checked(let isOn): return .isOn(isOn)
        case .selected: return page.elements.first { $0.kind == .option && $0.structure.group == element.structure.group && $0.value == .selected(true) }.map { .option($0.text) }
        case .none: return nil
        }
    }

    /// What the element asks, as the page writes it, with the words of its options where it's one of several.
    static func question(_ index: Int, on page: PageRead) -> (kind: OutlineKind, question: String, options: [String]) {
        let element = page.elements[index], its = element.structure
        guard element.kind == .option else { return (element.kind, element.text, []) }
        return (.option, its.legend ?? OutlineHandlers.heading(above: index, in: page), page.elements.filter { $0.kind == .option && $0.structure.group == its.group }.map(\.text))
    }

    private let tab: any SideTab
    private let onRead: (@MainActor (PageRead) -> Void)?
    private var page: PageRead
    /// The page as it came, and as the handlers left it: what differs from that since is the agent's.
    private var opened: PageRead
    private var left: PageRead
    private var moved = false
    public private(set) var pages = 1
    public private(set) var end: End?
    public private(set) var answers: [Answer] = []

    /// Opens `address` of `origin` in `tab`. `onRead` is told each page read there.
    init(_ address: String, on origin: String, in tab: any SideTab, onRead: (@MainActor (PageRead) -> Void)?) async throws {
        (self.tab, self.onRead) = (tab, onRead)
        page = try await tab.open(address, on: origin)
        (opened, left) = (page, page)
        guard page.origin == origin else { throw OutlineHandlers.Stop(description: "a page off the site's origin") }
    }

    /// Where a link leads that may be opened to look: another page of the same site, by a link of the page's own. Not one
    /// in its banner, menus or footer, where a site has "log out", nor one with anything after its path, which is how
    /// a site writes a thing to do as a link. Whether a site keeps to it that reading a page changes nothing, no code can tell.
    static func leads(_ element: PageElement, on page: PageRead) -> String? {
        let its = element.structure
        guard element.kind == .link, !its.landmark, !its.apart, !its.disabled, let address = its.target.flatMap({ OutlineHandlers.address($0, on: page) }),
              !address.contains("?"), address != page.address else { return nil }
        return address
    }

    /// Whether there's anything on `page` for an agent, once the handlers have marked it: a box whose words it can read, or a link to look
    /// further by, but not back to `from`. A page with only something to press that sends is home's.
    static func offers(_ page: PageRead, from: String, readable: (String) -> Bool) -> Bool {
        page.own.contains { index in
            let element = page.elements[index]
            guard !element.structure.disabled else { return false }
            switch element.kind {
            case .field, .option, .checkbox: return element.handled == nil && readable(element.text)
            case .link: return element.handled.map(OutlineHandlers.isChosen) ?? true && leads(element, on: page).map { $0 != from } ?? false
            default: return false
            }
        }
    }

    func ends(_ why: End) { if end == nil { end = why } }

    /// Keeps what the agent has done on the page since the handlers left it.
    func notes() {
        for index in page.own where left.elements[index].value != page.elements[index].value {
            // One of several is noted by the one that's chosen, and a box that's emptied again has no answer.
            if page.elements[index].value == .selected(false) { continue }
            let asked = Self.question(index, on: page), was = Self.says(index, on: opened)
            answers.removeAll { $0.page == pages - 1 && ($0.kind, $0.question, $0.options) == asked }
            guard let said = Self.says(index, on: page), said != was else { continue }
            answers.append(Answer(page: pages - 1, kind: asked.kind, question: asked.question, options: asked.options, said: said, was: was))
        }
    }

    /// The page as the handlers leave it.
    func leaves() { left = page }

    func close() async throws { try await tab.close() }

    // MARK: A page to act on

    public func read() async throws -> PageRead {
        onRead?(page)
        return page
    }

    public func click(_ element: Int) async throws {
        let its = page.elements[element]
        guard !its.structure.disabled else { return }
        switch its.kind {
        case .option:
            focused(element)
            for index in page.elements.indices where page.elements[index].kind == .option && (index == element || its.structure.group != nil && page.elements[index].structure.group == its.structure.group) {
                page.elements[index].value = .selected(index == element)
            }
        case .checkbox:
            focused(element)
            page.elements[element].value = .checked(its.value != .checked(true))
        case .field: focused(element)
        case .link:
            // One to a place on the page itself goes nowhere.
            if let target = its.structure.target, OutlineHandlers.address(target, on: page) == page.address { return }
            guard let address = Self.leads(its, on: page) else { return ends(.leads) }
            let next: PageRead
            do { next = try await tab.open(address, on: page.origin) } catch let error where !(error is CancellationError) { return ends(.failed) }
            guard next.origin == page.origin else { return ends(.asks) }
            (page, opened, left, moved, pages) = (next, next, next, true, pages + 1)
        default: ends(.sends)
        }
    }

    public func focus(_ element: Int) async throws { focused(element) }

    public func insert(_ text: String) async throws {
        guard let index = page.elements.firstIndex(where: \.focused), case .field(let kind) = page.elements[index].kind, [.text, .number].contains(kind) else { return }
        // A browser's box for a number holds nothing else.
        page.elements[index].value = .text(page.elements[index].structure.control == "number" && Double(text) == nil ? "" : text)
    }

    public func set(_ value: String, in element: Int) async throws -> Bool {
        guard case .field = page.elements[element].kind, !page.elements[element].structure.disabled else { return false }
        page.elements[element].value = .text(value)
        return true
    }

    public func press(_ key: OutlineKey) async throws {
        let at = page.elements.firstIndex(where: \.focused)
        switch key {
        case .tab, .shiftTab:
            let stops = page.elements.indices.filter { OutlineHandlers.isControl(page.elements[$0].kind) && !page.elements[$0].structure.disabled }
            let next = key == .tab ? stops.first { $0 > at ?? -1 } : stops.last { $0 < at ?? page.elements.count }
            if let next { focused(next) }
        case .returnKey:
            guard let at else { return }
            if page.elements[at].kind == .link || page.elements[at].kind == .button { try await click(at) } else if page.elements[at].structure.form != nil { ends(.sends) }
        case .space:
            guard let at, [.button, .checkbox, .option].contains(page.elements[at].kind) else { return }
            try await click(at)
        case .up, .down, .left, .right:
            guard let at, page.elements[at].kind == .option, let group = page.elements[at].structure.group else { return }
            let options = page.elements.indices.filter { page.elements[$0].kind == .option && page.elements[$0].structure.group == group && !page.elements[$0].structure.disabled }
            let next = key == .down || key == .right ? options.first { $0 > at } : options.last { $0 < at }
            if let next { try await click(next) }
        case .backSpace:
            if let at, case .text(let words) = page.elements[at].value { page.elements[at].value = .text(String(words.dropLast())) }
        case .delete, .escape: return
        }
    }

    public func settle() async throws -> Bool {
        defer { moved = false }
        return moved
    }

    private func focused(_ element: Int) {
        for index in page.elements.indices { page.elements[index].focused = index == element }
    }
}

/// A look at a page in place of the one that was picked, while an agent's shown it.
@MainActor
final class Looking {
    let page: LookedAt
    /// Of its own: what they decide there stays there, and the run's own know nothing of it.
    let handlers: OutlineHandlers
    /// The page the list is on.
    let from: String

    init(_ asked: OutlineHandlers.LooksAt, from page: PageRead, in tab: any SideTab, list: WordList) async throws {
        self.page = try await LookedAt(asked.address, on: page.origin, in: tab, onRead: asked.look.onRead)
        handlers = OutlineHandlers(list: list, signInOrigin: nil, deciders: asked.look.deciders)
        from = page.path
    }

    /// The page to draw, with its handlers' marks, or nil: the look is over. `end` says why.
    func next() async throws -> PageRead? {
        page.notes()
        guard page.end == nil else { return nil }
        do {
            let marked = try await handlers.run(on: try await page.read(), site: page)
            page.leaves()
            if LookedAt.offers(marked, from: from, readable: handlers.readable) { return marked }
            page.ends(.nothing)
        } catch is OutlineHandlers.Stop {
            page.ends(.asks)
        }
        return nil
    }
}
