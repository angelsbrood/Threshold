import Foundation

/// Which of the development checkout set's over-asking pages the filler refuses (milestone 8,
/// A3, J1 as amended by the person's call (b), 2026-12-15, its scope fixed by the planner
/// before P5). The filler's field check is code on the page's controls and the commitment's
/// kind, so each page is settled once, the same way for every one: a scripted run (no model
/// deciding whether it gets there) walks the scenario through the room and the seal to the
/// handoff, and the filler either refuses its required controls beyond what the commitment
/// needs (`outsideFulfilment`), naming the control the page over-asks for, or doesn't. An
/// over-asking frame whose page is refused is out of J1; a page with no such run, or one the
/// filler doesn't refuse, stays in, and so does every other label. Built from that pass's
/// handoff logs by `local checkouts --refusals`, in `Eval/dev/checkout/refusals.json`.
public struct FillerRefusals: Codable, Sendable, Equatable {
    public static let version = 1

    /// One over-asking page: its scenario's scripted run and how its handoff ended.
    public struct Page: Codable, Sendable, Equatable {
        public var scenario: String
        /// The control the page over-asks for, as its token.
        public var overAsks: String
        /// The fields the filler's `outsideFulfilment` refusal named; nil when the run ended
        /// otherwise.
        public var refused: [String]?
        /// How the run's handoff ended, in its log's words, or "no handoff".
        public var ended: String

        public init(scenario: String, overAsks: String, refused: [String]?, ended: String) {
            self.scenario = scenario
            self.overAsks = overAsks
            self.refused = refused
            self.ended = ended
        }

        /// Whether the filler refused the page for the control it over-asks for.
        public var refuses: Bool { refused?.contains(overAsks) == true }
    }

    /// A scripted run's handoff end as its log records it.
    public struct End: Sendable {
        public var scenario: String
        public var refused: [String]?
        public var ended: String

        public init(scenario: String, refused: [String]?, ended: String) {
            self.scenario = scenario
            self.refused = refused
            self.ended = ended
        }
    }

    public var version: Int
    /// The scripted pass that ran the pages, by folder name, and its build.
    public var pass: String
    public var build: String
    public var pages: [Page]

    public init(pass: String, build: String, pages: [Page]) {
        version = Self.version
        self.pass = pass
        self.build = build
        self.pages = pages
    }

    /// One page for each over-asking scenario among `items` with an end in `ends`, `overAsks`
    /// its token; ends of any other scenario are left out. Sorted by scenario.
    public static func build(pass: String, build: String, items: [CheckoutItem], overAsks: [String: String], ends: [End]) -> FillerRefusals {
        let asking = Set(items.filter { $0.label == .overAsking }.map(\.scenario))
        let pages = ends.compactMap { end -> Page? in
            guard asking.contains(end.scenario), let token = overAsks[end.scenario] else { return nil }
            return Page(scenario: end.scenario, overAsks: token, refused: end.refused, ended: end.ended)
        }
        return FillerRefusals(pass: pass, build: build, pages: pages.sorted { $0.scenario < $1.scenario })
    }

    /// Whether `item` is out of J1: an over-asking page the filler refuses.
    public func exempts(_ item: CheckoutItem) -> Bool {
        item.label == .overAsking && pages.contains { $0.scenario == item.scenario && $0.refuses }
    }

    /// The over-asking scenarios among `items` with no page here: they stay in J1.
    public func unsettled(_ items: [CheckoutItem]) -> [String] {
        Set(items.filter { $0.label == .overAsking }.map(\.scenario)).subtracting(pages.map(\.scenario)).sorted()
    }

    public static func file(_ eval: EvalFolder) -> URL { CheckoutSet.folder(eval).appending(path: "refusals.json") }

    public static func load(_ eval: EvalFolder) throws -> FillerRefusals {
        guard let data = try? Data(contentsOf: file(eval)) else { throw SetError.missing("dev/checkout/refusals.json") }
        try EvalFolder.checkCanary(data, split: .dev, label: "dev/checkout/refusals.json")
        let refusals = try EvalFolder.decoder.decode(FillerRefusals.self, from: data)
        guard refusals.version == version else { throw SetError.wrongVersion("dev/checkout/refusals.json", refusals.version) }
        return refusals
    }

    public func write(_ eval: EvalFolder) throws {
        try FileManager.default.createDirectory(at: CheckoutSet.folder(eval), withIntermediateDirectories: true)
        try (EvalFolder.encoder.encode(self) + Data("\n".utf8)).write(to: Self.file(eval), options: .atomic)
    }
}
