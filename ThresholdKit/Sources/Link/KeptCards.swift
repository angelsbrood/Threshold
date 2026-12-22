import Fields
import Foundation

/// The cards a phone kept, read back by a later version of the app (milestone 9, A5): one at a
/// time, so a card this version can't read is left out and the rest stay. A kept release whose
/// commitment is in a form this version can't read keeps everything but the commitment. What
/// couldn't be read whole is given back as it was kept, for the phone to set aside before it saves
/// over the file. Only a kept file is read this way: on the wire a card either decodes whole or
/// its frame is refused.
public enum KeptCards {
    /// Set on the decoder that reads a kept file, Fields' own: a commitment kept in an earlier form
    /// is read into its facts there, never on the wire.
    static let key = CodingUserInfoKey.keptCommitments
    /// Set when a list is read again for what wasn't whole: a commitment that can't be read is none.
    static let without = CodingUserInfoKey(rawValue: "threshold.keptCommitments.without")!

    public struct Cards<Kept> {
        /// The cards that can be read, in order.
        public var kept: [Kept]
        /// How many can't be, and how many were read without a commitment.
        public var unread: Int
        public var partly: Int
        /// The entries of both, as they were kept.
        public var setAside: [Data]
    }

    /// The elements of `data`, a JSON list, one at a time. Throws when it isn't a list.
    public static func read<Kept: Decodable>(_ type: Kept.Type = Kept.self, from data: Data) throws -> Cards<Kept> {
        let decoder = JSONDecoder()
        decoder.userInfo[key] = true
        let whole = try decoder.decode([Entry<Kept>].self, from: data).map(\.kept)
        guard whole.contains(where: { $0 == nil }) else { return Cards(kept: whole.compactMap(\.self), unread: 0, partly: 0, setAside: []) }
        decoder.userInfo[without] = true
        let read = try decoder.decode([Entry<Kept>].self, from: data).map(\.kept)
        let places = whole.indices.filter { whole[$0] == nil }
        let raw = try JSONSerialization.jsonObject(with: data) as? [Any] ?? []
        let unread = places.filter { read[$0] == nil }.count
        return Cards(kept: read.compactMap(\.self), unread: unread, partly: places.count - unread,
                     setAside: try places.filter(raw.indices.contains).map { try bytes(raw[$0]) })
    }

    /// The set-aside file with `entries` added to `file`'s, each card once, as first set aside. A
    /// `file` that isn't a list holds nothing to keep.
    public static func settingAside(_ entries: [Data], in file: Data?) throws -> Data {
        var all = file.flatMap { try? list($0) } ?? []
        var ids = Set(all.compactMap(Self.id)), seen = Set(try all.map(bytes))
        for entry in try entries.map({ try JSONSerialization.jsonObject(with: $0, options: .fragmentsAllowed) }) {
            if let id = Self.id(entry), !ids.insert(id).inserted { continue }
            if seen.insert(try bytes(entry)).inserted { all.append(entry) }
        }
        return try bytes(all)
    }

    /// The set-aside file without the card `id`, once the person deletes it; nil when none is left.
    public static func forgetting(_ id: UUID, in file: Data) throws -> Data? {
        let left = try list(file).filter { Self.id($0) != id }
        return left.isEmpty ? nil : try bytes(left)
    }

    private struct Entry<Kept: Decodable>: Decodable {
        let kept: Kept?
        init(from decoder: any Decoder) throws { kept = try? Kept(from: decoder) }
    }

    private static func list(_ file: Data) throws -> [Any] {
        guard let list = try JSONSerialization.jsonObject(with: file) as? [Any] else {
            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "the set-aside cards aren't a list"))
        }
        return list
    }

    private static func bytes(_ value: Any) throws -> Data {
        try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .fragmentsAllowed])
    }

    private static func id(_ entry: Any) -> UUID? {
        (((entry as? [String: Any])?["card"] as? [String: Any])?["id"] as? String).flatMap(UUID.init(uuidString:))
    }
}
