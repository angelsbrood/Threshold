import Foundation

/// The standing grants the person gave on this iPhone (milestone 8, C4; DESIGN-Outline,
/// section 7): Health's, given once with its scope, until the person stops it in Settings, under
/// Sources. Each use is its own grant, answered by the broker and logged in the `GrantLedger`.
/// Kept on the phone only, in a file when given one.
public actor StandingGrants {
    /// One source's standing grant: when it was given, and when stopped, if it was.
    public struct Entry: Sendable, Equatable, Codable {
        public var source: GrantSource
        public var given: Date
        public var stopped: Date?

        public init(source: GrantSource, given: Date, stopped: Date? = nil) {
            self.source = source
            self.given = given
            self.stopped = stopped
        }

        public var isOn: Bool { stopped == nil }
    }

    /// The sources a standing grant can be for: Health alone. A calendar grant is one task's, once.
    public static let standingSources: Set<GrantSource> = [.health]

    /// What the person agrees to, word for word, on the sheet that gives it.
    public static let healthScope = "your headache journal, to arrange care and flag what might set off a migraine"

    private let url: URL?
    private var entries: [GrantSource: Entry]

    public init(url: URL? = nil) {
        self.url = url
        if let url, let data = try? Data(contentsOf: url), let entries = try? JSONDecoder().decode([Entry].self, from: data) {
            self.entries = Dictionary(entries.map { ($0.source, $0) }, uniquingKeysWith: { _, last in last })
        } else {
            entries = [:]
        }
    }

    public func entry(_ source: GrantSource) -> Entry? { entries[source] }

    /// Whether `source`'s standing grant is on.
    public func isOn(_ source: GrantSource) -> Bool { entries[source]?.isOn == true }

    /// Gives `source`'s standing grant; false for a source that can't stand.
    @discardableResult
    public func give(_ source: GrantSource, at date: Date = Date()) -> Bool {
        guard Self.standingSources.contains(source) else { return false }
        entries[source] = Entry(source: source, given: date)
        save()
        return true
    }

    /// Stops `source`'s standing grant: no use runs after.
    public func stop(_ source: GrantSource, at date: Date = Date()) {
        guard var entry = entries[source], entry.isOn else { return }
        entry.stopped = date
        entries[source] = entry
        save()
    }

    private func save() {
        guard let url else { return }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            try encoder.encode(entries.values.sorted { $0.source.rawValue < $1.source.rawValue }).write(to: url, options: [.atomic, .completeFileProtection])
        } catch {
            // A grant not saved is off at the next launch: the person gives it again.
        }
    }
}
