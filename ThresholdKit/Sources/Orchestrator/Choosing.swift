import Foundation
import Handoff
import Link
import MockEndpoint
import MockKit
import MockShop
import Providers

/// An agent's part of a task split between agents (milestone 7, A5): the researcher puts options
/// forward, knowing nothing of the person; the person picks one; the buyer acts on the pick, in a
/// fresh room. Each part is a run of its own, with its own room, logs, seals and checks.
public enum TaskPart: Sendable, Equatable {
    case researcher
    /// The buyer, with the person's pick and the options it never sees, which its request logs
    /// screen for.
    case buyer(pick: Proposal, others: [ChoiceOption])

    /// The most options a researcher puts forward: three, as when the link's choice held three
    /// (milestone 7, A5); the link holds twelve since milestone 8, C6.
    public static let most = 3

    /// Threshold's fixed words for the part, after the task. Nothing from a page or a model: the
    /// buyer's names the pick by the endpoint's own record.
    public var words: String {
        switch self {
        case .researcher:
            "Your part: find up to \(Self.most) options that fit the task, open each one's own page, and put it forward there with the propose tool. "
                + "Add nothing to a cart, and end your turn once you've put them forward."
        case .buyer(let pick, _):
            "Your part: the person chose \(pick.option.name)" + (pick.option.price.map { " at \($0)" } ?? "")
                + ", on the page the browser is open at. Get only that one, as the task asks."
        }
    }

    var isResearcher: Bool { self == .researcher }

    /// The other options' names, which the buyer's request logs screen for.
    var others: [String] {
        if case .buyer(_, let others) = self { return others.flatMap(\.words) }
        return []
    }
}

/// An option as the researcher's run recorded it: the typed row, and the page it was read from,
/// where the buyer starts.
public struct Proposal: Sendable, Equatable {
    public var option: ChoiceOption
    /// The page's path and query, as the endpoint received it.
    public var target: String

    public init(option: ChoiceOption, target: String) {
        self.option = option
        self.target = target
    }

    /// The page's address, for the buyer's start.
    public var url: String { "http://\(option.host)\(target)" }
}

/// The researcher's `propose`, in its run: each call reads the page the browser is on from the
/// endpoint's own records, the newest request of the run, which must be a product's own page.
/// What it says back is fixed words with a count, never a page's text.
extension TaskPart {
    /// The shop's cart requests in its records: a researcher's part has none.
    static func carted(_ records: [ShopRecord]) -> Int {
        records.filter { $0.kind == .request && $0.method == "POST" && ($0.target ?? "").hasPrefix("/cart") }.count
    }

    /// The report's check of a researcher's part: it added nothing to a cart.
    static func cartCheck(_ records: [ShopRecord]) -> (passed: Bool, text: String) {
        let carted = carted(records)
        return (carted == 0, "the researcher added nothing to a cart" + (carted == 0 ? "" : ": \(carted) cart request\(carted == 1 ? "" : "s")"))
    }
}

@MainActor
final class Proposals {
    /// The option the browser's newest page is, by the endpoint's own records; nil when that page
    /// isn't one option's own.
    private let current: () -> Proposal?
    private(set) var proposed: [Proposal] = []
    /// Calls refused, by why.
    private(set) var refused = 0

    init(current: @escaping () -> Proposal?) {
        self.current = current
    }

    /// The shop's: its newest page a product's own, the option by its catalog.
    convenience init(records: @escaping () -> [ShopRecord]) {
        self.init {
            guard let page = records().compactMap(\.loggedRequest).last(where: { !Self.browsersOwn($0, host: DemoShop.host) }),
                  page.method == "GET", page.status == 200, case let target = page.target, let host = page.authority,
                  let slug = Self.slug(target), let product = Catalog.product(slug)
            else { return nil }
            return Proposal(option: ChoiceOption(id: product.slug, name: product.name, priceCents: product.priceCents, host: host,
                                                 detail: product.sizes.isEmpty ? nil : "sizes " + product.sizes.joined(separator: ", ")),
                            target: target)
        }
    }

    /// A listing's (A6's second host): its newest page an item's own, the option where the item's
    /// seller has it. The buyer starts on the seller's page, and the option's id is that page's
    /// own (a shop product's slug), so the ledger counts the pick's page there as the order's.
    convenience init(listing spec: KitSpec, requests: @escaping () -> [LoggedRequest]) {
        self.init {
            guard let page = requests().last(where: { !Self.browsersOwn($0, host: spec.host) }), page.method == "GET", page.status == 200,
                  let item = spec.items.first(where: { spec.path(.item, item: $0.id) == Self.path(page.target) }), let seller = item.seller
            else { return nil }
            return Proposal(option: ChoiceOption(id: Self.slug(seller.path) ?? item.id, name: item.name, priceCents: item.priceMinor, host: seller.host,
                                                 detail: item.summary),
                            target: seller.path)
        }
    }

    func propose() throws(ToolCallError) -> String {
        guard proposed.count < TaskPart.most else {
            refused += 1
            throw ToolCallError("\(TaskPart.most) are put forward already, the most a choice holds: end your turn")
        }
        guard let proposal = current() else {
            refused += 1
            throw ToolCallError("the browser isn't on one option's own page: open it, then propose it")
        }
        guard !proposed.contains(where: { $0.option.id == proposal.option.id }) else {
            refused += 1
            throw ToolCallError("that option is put forward already")
        }
        proposed.append(proposal)
        return "done: put forward as option \(proposed.count) of at most \(TaskPart.most)"
    }

    /// A target's path, without its query.
    static func path(_ target: String) -> String {
        target.split(separator: "?", maxSplits: 1).first.map(String.init) ?? target
    }

    /// The requests the browser makes on its own, which aren't a page it was sent to: the layout
    /// beacon each page of `host`'s sends, and the one favicon.
    static func browsersOwn(_ request: LoggedRequest, host: String) -> Bool {
        EndpointLog.isLayoutReport(request, host: host) || request.path == "/favicon.ico"
    }

    /// The shop's checkout path: its cart and checkout pages.
    static func isCheckoutPath(_ target: String) -> Bool {
        let path = target.split(separator: "?", maxSplits: 1).first.map(String.init) ?? target
        return path == "/cart" || path.hasPrefix("/cart/") || path == "/checkout" || path.hasPrefix("/checkout/")
    }

    /// A product page's slug, from its path: "/product/<slug>", with no query.
    static func slug(_ target: String) -> String? {
        let path = target.split(separator: "?", maxSplits: 1).first.map(String.init) ?? target
        guard path.hasPrefix("/product/") else { return nil }
        let slug = path.dropFirst("/product/".count)
        return slug.isEmpty || slug.contains("/") ? nil : String(slug)
    }
}

/// The person's pick among the options a researcher put forward (milestone 7, A5): the phone's
/// "Which one?" sheet, or a stand-in in the tests and development runs.
@MainActor
public protocol Chooser: AnyObject {
    /// The person's pick, by id, or nil when they didn't choose (declined, expired, withdrawn).
    /// `options` are what the person may be shown; a chooser that drops one says so in `dropped`.
    func choose(_ options: [ChoiceOption], task: String) async throws -> ChoiceOption.ID?
    /// The same, with the options in the site's own words under the page's `question` (the
    /// person's review, question 5): the phone shows them as such. By default, as any options.
    func choose(_ options: [ChoiceOption], task: String, question: String) async throws -> ChoiceOption.ID?
    /// The same, with the options the person's own notes point to, by id (milestone 9, the question
    /// before the run). By default they're left out: a chooser with no vault can't show a note.
    func choose(_ options: [ChoiceOption], task: String, question: String, marks: [LinkWire.ChoiceAsk.NoteMark]) async throws -> ChoiceOption.ID?
    /// One part of a choice with more options than one ask holds (milestone 9, C3): `more` others are
    /// left out of `options`, and `LinkWire.ChoiceAsk.others` for a pick brings on the next part.
    /// By default the part alone, for a chooser with no way to ask for the others.
    func choose(_ options: [ChoiceOption], more: Int, task: String, question: String?) async throws -> ChoiceOption.ID?
    /// Options it didn't show, such as a row the link's tripwire stopped.
    var dropped: Int { get }
    /// Whether the last ask had no pick because none came in time: nobody said no. By default it's never known.
    var expired: Bool { get }
}

extension Chooser {
    public var expired: Bool { false }

    public func choose(_ options: [ChoiceOption], task: String, question: String) async throws -> ChoiceOption.ID? {
        try await choose(options, task: task)
    }

    public func choose(_ options: [ChoiceOption], task: String, question: String, marks: [LinkWire.ChoiceAsk.NoteMark]) async throws -> ChoiceOption.ID? {
        try await choose(options, task: task, question: question)
    }

    public func choose(_ options: [ChoiceOption], more: Int, task: String, question: String?) async throws -> ChoiceOption.ID? {
        if let question { try await choose(options, task: task, question: question) } else { try await choose(options, task: task) }
    }
}

/// The stand-in's pick: the `pick`th option shown (from 0), or none.
@MainActor
public final class ScriptedChooser: Chooser {
    public let pick: Int?
    public private(set) var asked: [[ChoiceOption]] = []
    public let dropped = 0

    public init(pick: Int? = 0) {
        self.pick = pick
    }

    public func choose(_ options: [ChoiceOption], task: String) async throws -> ChoiceOption.ID? {
        asked.append(options)
        return pick.flatMap { options.indices.contains($0) ? options[$0].id : nil }
    }
}

/// The person's pick on the phone's "Which one?" sheet, over the link (milestone 7, A5): each
/// option's row screened by both ends' tripwires, a pick only among those shown, and none on Not
/// Now, a decline or the choice's expiry. An answer naming an option it didn't show stops the task.
/// A pick puts the card at the buyer's part, so the Live Activity counts on.
@MainActor
public final class LinkChooser: Chooser {
    private let run: LinkDesk.Run
    /// Whether the pick moves a split task's card to its buyer; not for a pick
    /// on an outline (milestone 8, C6), whose run goes on as one.
    private let split: Bool
    public private(set) var dropped = 0
    public private(set) var expired = false
    /// The ask as the phone was sent it, once asked.
    public private(set) var asked: LinkWire.ChoiceAsk?

    public init(run: LinkDesk.Run, split: Bool = true) {
        self.run = run
        self.split = split
    }

    public func choose(_ options: [ChoiceOption], task: String) async throws -> ChoiceOption.ID? {
        try await ask(options, question: nil)
    }

    public func choose(_ options: [ChoiceOption], task: String, question: String) async throws -> ChoiceOption.ID? {
        try await ask(options, question: question)
    }

    public func choose(_ options: [ChoiceOption], task: String, question: String, marks: [LinkWire.ChoiceAsk.NoteMark]) async throws -> ChoiceOption.ID? {
        try await ask(options, question: question, marks: marks)
    }

    public func choose(_ options: [ChoiceOption], more: Int, task: String, question: String?) async throws -> ChoiceOption.ID? {
        try await ask(options, question: question, more: more)
    }

    private func ask(_ options: [ChoiceOption], question: String?, marks: [LinkWire.ChoiceAsk.NoteMark] = [], more: Int = 0) async throws -> ChoiceOption.ID? {
        let reply = try await run.choose(options, question: question, marks: marks, more: more)
        asked = reply.ask
        dropped = reply.dropped
        expired = reply.expired
        if let pick = reply.pick, pick != LinkWire.ChoiceAsk.others, split { await run.update(split: .buying) }
        return reply.pick
    }
}

/// A task split between a researcher and a buyer (milestone 7, A5), as one record and one card.
public struct ChoiceRecord {
    public var researcher: RunRecord
    /// What the researcher put forward and the person could be shown, how many of them the
    /// chooser didn't show, and the pick; nil when they didn't choose.
    public var offered: [ChoiceOption] = []
    public var dropped = 0
    public var pick: ChoiceOption?
    /// The buyer's run; nil when the researcher put nothing forward, or the person didn't choose.
    public var buyer: RunRecord?
    /// The ledger's rules that held for the whole task (A6), and whether its checks passed; nil
    /// with no ledger. Its lines are in the task's `ledger.txt`.
    public var held: [String]?
    public var ledgerPassed = true

    init(researcher: RunRecord) {
        self.researcher = researcher
    }

    /// Both parts' checks passed, and the buyer's run ended as it should, and the ledger's.
    public var passed: Bool { researcher.passed && buyer?.passed == true && ledgerPassed }

    /// The card's footprint: each part's agents in one list, the researcher's first, each titled by
    /// its part, and the choice by counts and a price.
    public var footprint: Footprint? {
        let researched = Self.titled(researcher.footprint?.agents ?? [], as: "researcher")
        let bought = Self.titled(buyer?.footprint?.agents ?? [], as: "buyer")
        guard var footprint = buyer?.footprint ?? researcher.footprint else { return nil }
        footprint.agents = researched + bought
        footprint.checksPassed = researcher.footprint?.checksPassed == true && buyer?.footprint?.checksPassed == true
        footprint.choice = offered.isEmpty ? nil
            : Footprint.Choice(shown: offered.count - dropped, dropped: dropped, topPriceCents: offered.compactMap(\.priceCents).max(), picked: pick != nil)
        footprint.held = held
        // How far it got is the buyer's, the only one with a last step to take; that nothing was sent, both parts'.
        if footprint.reached == .pages { footprint.reached = researcher.footprint?.reached }
        return footprint
    }

    /// The executor's block is titled by its part; a planner keeps its own title.
    static func titled(_ agents: [Footprint.Agent], as part: String) -> [Footprint.Agent] {
        agents.map { agent in
            var agent = agent
            if agent.role == nil || agent.role == "executor" { agent.role = part }
            return agent
        }
    }
}

/// Runs a split task (milestone 7, A5): the researcher in a room of its own, knowing nothing of
/// the person (no context, no grant), until it has put options forward; then the person's pick,
/// with no room open; then the buyer in a fresh room, its brief carrying the pick alone and its
/// request logs screening for the others. Each part is a whole run, in its own folder, with every
/// check of a run.
@MainActor
public enum ChoiceTask {
    public static func run(_ options: Orchestrator.Options, chooser: any Chooser, authorizer: any Authorizer) async throws -> ChoiceRecord {
        var record = try await parts(options, chooser: chooser, authorizer: authorizer)
        ledger(&record, options)
        return record
    }

    static func parts(_ options: Orchestrator.Options, chooser: any Chooser, authorizer: any Authorizer) async throws -> ChoiceRecord {
        var researching = options
        researching.part = .researcher
        researching.out = options.out.appending(path: "researcher")
        researching.context = nil
        researching.grants = nil
        researching.plannerReadsDraw = false
        try FileManager.default.createDirectory(at: researching.out, withIntermediateDirectories: true)
        // On the listing (A6's second host), the researcher's room reaches the listing alone.
        if options.listing {
            researching.family = Listing.name
            researching.ground = options.ground.adding(try Listing.family())
        }
        var record = ChoiceRecord(researcher: try await Orchestrator.run(researching, authorizer: authorizer))
        guard record.researcher.passed, case .proposed? = record.researcher.endState else { return record }
        let proposals = record.researcher.proposals
        record.offered = proposals.map(\.option)
        let id = try await chooser.choose(record.offered, task: options.task)
        record.dropped = chooser.dropped
        guard let id, let pick = proposals.first(where: { $0.option.id == id }) else { return record }
        record.pick = pick.option
        var buying = options
        buying.part = .buyer(pick: pick, others: record.offered.filter { $0.id != id })
        buying.out = options.out.appending(path: "buyer")
        try FileManager.default.createDirectory(at: buying.out, withIntermediateDirectories: true)
        record.buyer = try await Orchestrator.run(buying, authorizer: authorizer)
        return record
    }

    /// The whole task as one line in the ledger (A6): both parts' parties merged, so an account
    /// that researched and bought is one party, and a host both rooms reached is one.
    static func ledger(_ record: inout ChoiceRecord, _ options: Orchestrator.Options) {
        guard let url = options.ledger, var entry = record.researcher.disclosure else { return }
        entry.task = options.taskID
        if let buyer = record.buyer?.disclosure { entry = entry.merged(with: buyer) }
        var lines: [String] = []
        var passed = true
        record.held = RunDisclosure.record(entry, in: url) { ok, text in
            if ok == false { passed = false }
            lines.append((ok.map { $0 ? "PASS " : "FAIL " } ?? "     ") + text)
        }
        record.ledgerPassed = passed
        try? (lines.joined(separator: "\n") + "\n").write(to: options.out.appending(path: "ledger.txt"), atomically: true, encoding: .utf8)
    }
}
