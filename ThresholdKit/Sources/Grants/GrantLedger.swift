import Foundation

/// The broker's log, on the iPhone only (milestone 6 grants, item 3): one `GrantRecord` for each
/// grant answered, by counts. The card's detail words its line in What happened from it, by grant id. It keeps
/// the latest `kept` records, in a file when given one; a grant's first record is never
/// replaced, so a spent grant's second use leaves it as it was.
public actor GrantLedger {
    /// How many records it keeps.
    public static let kept = 200

    private let url: URL?
    private var records: [GrantRecord]

    /// `url`, if given, is where the records are kept between launches.
    public init(url: URL? = nil) {
        self.url = url
        if let url, let data = try? Data(contentsOf: url), let records = try? Self.decoder.decode([GrantRecord].self, from: data) {
            self.records = records
        } else {
            records = []
        }
    }

    /// Logs `record`, unless its grant has one already.
    public func record(_ record: GrantRecord) {
        guard !records.contains(where: { $0.id == record.id }) else { return }
        records.append(record)
        if records.count > Self.kept { records.removeFirst(records.count - Self.kept) }
        guard let url else { return }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Self.encoder.encode(records).write(to: url, options: [.atomic, .completeFileProtection])
        } catch {
            // The log is for the card: a write that fails loses the block, not the answer.
        }
    }

    public func record(for grant: UUID) -> GrantRecord? {
        records.first { $0.id == grant }
    }

    /// Task `task`'s records, in the order they were answered.
    public func records(for task: UUID) -> [GrantRecord] {
        records.filter { $0.grant.task == task }
    }

    public var all: [GrantRecord] { records }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }()

    private static let decoder = JSONDecoder()
}
