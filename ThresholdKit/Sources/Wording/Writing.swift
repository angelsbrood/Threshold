import Fields
import Foundation

/// What the phone asks a writer for (milestone 9, C1): the moment, the site, its facts. The
/// same request words the release sheet, the card, and a stopped task's line. Siri says none of
/// it: its lines are the app's own (`SendTaskIntent`).
public struct WordingRequest: Sendable, Equatable {
    public enum Moment: String, Sendable, Codable, CaseIterable {
        /// Before Face ID: the release sheet.
        case approve
        /// After it happened: the card.
        case done
        /// Something found out, with nothing committed: an answer's card.
        case found
        /// A task that stopped before anything happened, and why.
        case stopped
    }

    public var moment: Moment
    /// The site's name, as its record holds it, shown once like any fact. Nil when the
    /// moment names no site.
    public var site: String?
    /// The site's own words for what's being done ("Place bid"), a hint for the writer; never a
    /// fact, and free to show.
    public var action: String?
    public var facts: [ShownFact]
    /// Names or options the phone holds that aren't facts (a choice's other rows): none may show.
    public var others: [String]
    /// Why a stopped task stopped, in the phone's fixed words for the rule's relation ("It was more
    /// than you allowed."): a hint for the writer, free to show, never a value.
    public var reason: String?
    /// Facts the phone draws itself beside the text, each a row of its own with a mark: none is
    /// asked for or checked here, but a day or a time among them counts with the text's
    /// (`ModelWording`).
    public var beside: [ShownFact]

    public init(moment: Moment, site: String?, action: String? = nil, facts: [ShownFact], others: [String] = [], reason: String? = nil, beside: [ShownFact] = []) {
        self.moment = moment
        self.site = site
        self.action = action
        self.facts = facts
        self.others = others
        self.reason = reason
        self.beside = beside
    }

    /// The facts the check holds the text to: the site first, unless a fact already shows it.
    public var checked: [ShownFact] {
        guard let site = site?.trimmingCharacters(in: .whitespacesAndNewlines), !site.isEmpty,
              !facts.contains(where: { $0.renderings.contains { WordingCheck.normalized($0).lowercased() == WordingCheck.normalized(site).lowercased() } })
        else { return facts }
        return [ShownFact(label: "", kind: .party, renderings: [site])] + facts
    }

    /// Whether the writer gives the title too. An approval's says what will be done and a finished
    /// task's what was, so only where the site says what that is: with no act to go by, a writer
    /// makes one up ("Book a seat at …?" over a message). What's found, or stopped before anything
    /// was done, has no act of the site's to name.
    public var writesTitle: Bool {
        switch moment {
        case .approve, .done: action?.contains { !$0.isWhitespace } ?? false
        case .found, .stopped: true
        }
    }

    /// Words free to show that aren't facts.
    public var allowed: [String] { [action, reason].compactMap { $0 } }

    /// The site's words for the act, for a row the phone draws itself, when `wording`'s title
    /// doesn't hold them, each a word of its own and in their order, case aside: "Place a bid at …?"
    /// holds "Place bid". Nil when it does, or the site names no act. No text is refused for it.
    public func act(beside wording: Wording) -> String? {
        func words(_ text: String) -> [Substring] {
            WordingCheck.normalized(text).lowercased().split { !$0.isLetter && !$0.isNumber }
        }
        guard let action, !action.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        var left = words(action)[...]
        guard !left.isEmpty else { return action }
        for word in words(wording.title) where word == left.first { left.removeFirst() }
        return left.isEmpty ? nil : action
    }

    /// The site's name where the check holds it apart from the facts, so a title code gives names
    /// it; nil where a fact shows it, or there's none.
    public var siteApart: String? { checked.count > facts.count ? checked.first?.shown : nil }

    /// What the phone shows when no written text passes (milestone 9, C1 and C2): each fact as
    /// "label: value", under fixed words, `title(siteApart)`, so the site is shown once and never as
    /// a bare line (a host alone reads as a code).
    public func fallback(title: (String?) -> String) -> Wording {
        Wording.fallback(title: title(siteApart), facts: facts)
    }
}

/// Something that writes the phone's text: Apple's on-device model (`ModelWording`), or a
/// stand-in in tests.
public protocol WordingWriter: Sendable {
    /// Nil when it can write; else why not, in a few words.
    func unavailable() async -> String?
    /// `title`: the title code gives, for the lines to go under; nil where the writer writes it.
    func write(_ request: WordingRequest, title: String?, locale: Locale) async throws -> Wording
}

/// The phone's text for one moment, as shown: the writer's when it passes the check, under the
/// fallback's title where the site names no act (`WordingRequest.writesTitle`), else the fallback's
/// "label: value" lines (milestone 9, C1).
public struct Worded: Sendable, Equatable {
    public enum Source: String, Sendable, Codable {
        /// The writer's text, which passed the check.
        case written
        /// The fallback: the writer's text failed the check.
        case failedCheck
        /// The fallback: no writer, or it couldn't write (unavailable, or an error).
        case noWriter
    }

    public var wording: Wording
    public var source: Source
    /// Why the writer's text wasn't shown: the check's problems. Empty when it was, or when
    /// there was none to check.
    public var problems: [WordingCheck.Problem]
    /// The writer's own text, kept only for a measure on the Mac (`keepRejected`); never shown.
    public var rejected: Wording?
    public var seconds: Double
}

public enum PhoneWords {
    /// `request`'s text: `writer`'s, checked, its lines alone where code gives the title (the
    /// fallback's: `WordingRequest.writesTitle`); or the fallback (`WordingRequest.fallback`), titled
    /// `fallbackTitle(site)`, with every fact as "label: value". A text that fails the check never
    /// comes back as shown.
    public static func word(_ request: WordingRequest, writer: (any WordingWriter)?, fallbackTitle: (String?) -> String,
                            locale: Locale = .current, keepRejected: Bool = false) async -> Worded {
        let start = ContinuousClock.now
        func seconds() -> Double {
            let elapsed = ContinuousClock.now - start
            return Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
        }
        let facts = request.checked
        let fallback = request.fallback(title: fallbackTitle)
        let title = request.writesTitle ? nil : fallback.title
        guard let writer, await writer.unavailable() == nil,
              var written = try? await writer.write(request, title: title, locale: locale) else {
            return Worded(wording: fallback, source: .noWriter, problems: [], rejected: nil, seconds: seconds())
        }
        if let title { written.title = title }
        let problems = WordingCheck.problems(written, facts: facts, allowed: request.allowed, others: request.others, locale: locale)
        guard problems.isEmpty else {
            return Worded(wording: fallback, source: .failedCheck, problems: problems, rejected: keepRejected ? written : nil, seconds: seconds())
        }
        let trimmed = Wording(title: written.title.trimmingCharacters(in: .whitespacesAndNewlines),
                              lines: written.lines.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) })
        return Worded(wording: trimmed, source: .written, problems: [], rejected: nil, seconds: seconds())
    }
}

/// A writer written down, for tests: it returns what it's given, or what its closure makes.
public struct ScriptedWording: WordingWriter {
    private let make: @Sendable (WordingRequest) -> Wording?

    public init(_ make: @escaping @Sendable (WordingRequest) -> Wording?) {
        self.make = make
    }

    public func unavailable() async -> String? { nil }

    public func write(_ request: WordingRequest, title: String?, locale: Locale) async throws -> Wording {
        guard let wording = make(request) else { throw ScriptedWordingError.none }
        return wording
    }
}

enum ScriptedWordingError: Error {
    case none
}
