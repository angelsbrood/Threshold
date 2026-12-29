import Foundation

/// What home knows of an errand before it starts. All of it is real, and none of it is told as it stands.
public struct Errand: Sendable {
    public var ask: String
    /// The notes granted for it, in the person's own words.
    public var notes: [String]
    /// The vault's details granted for it, by what each is: "name", "email", "street-address".
    public var details: [String: String]
    /// The site's own name, and what it says it's for.
    public var site: String
    public var purpose: String
    public var today: Date

    public init(ask: String, notes: [String] = [], details: [String: String] = [:], site: String, purpose: String = "", today: Date) {
        self.ask = ask
        self.notes = notes
        self.details = details
        self.site = site
        self.purpose = purpose
        self.today = today
    }
}

/// The mask between home and Claude (DESIGN-The-Loop): one key for one errand, made at home. It puts a label in the place of all that's
/// private, grows with each page, and turns whatever Claude writes back. What it isn't sure of has a label too.
///
/// Whoever calls it keeps to three rules. Claude gets nothing but `told`, `shown` and Threshold's own
/// fixed words. The site gets nothing Claude wrote but through `real`. And nothing leaves for the site
/// while `madeUp` finds anything in it.
public protocol Masking: Sendable {
    /// What needs no page, asked at home while the first one is on its way, so that `told` needn't wait for it.
    func prepare() async
    /// The errand as Claude is told it.
    func told() async throws -> String
    /// More of the person's own words, for Claude to hear while the errand is under way. Throws where a note can't be read.
    func told(_ words: String) async throws -> String
    /// `isAnswer`: the person was asked for it, so nothing is left out as not needed.
    func told(_ words: String, isAnswer: Bool) async throws -> String
    /// The real page as Claude is shown it, once the key has learned what's new on it. Its lines are
    /// numbered here, and each keeps its `place`. Lines may be put in another order.
    func shown(_ page: Page) async throws -> Page
    /// What Claude wrote for `line`, with what's real in each label's place. Nil for no line:
    /// its closing words, for the person.
    func real(_ words: String, for line: Line?) async throws -> String
    /// The labels `sent` still holds, in whatever way it's written.
    func madeUp(in sent: String) -> [String]
}

extension Masking {
    public func prepare() async {}
    public func told(_ words: String, isAnswer: Bool) async throws -> String { try await told(words) }

    /// As if a page said it.
    public func told(_ words: String) async throws -> String {
        try await shown(Page(title: "", lines: [Line(.text, words, place: 0)])).lines.map(\.words).joined(separator: "\n")
    }
}

/// What stands where a page's words are covered: what Threshold typed there itself.
public let covered = "▇▇▇"
