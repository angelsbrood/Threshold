import Fields
import Foundation

/// The cards a phone kept, read back by a later version of the app (milestone 9, A5): one at a
/// time, so a card this version can't read is left out and the rest stay. A kept release whose
/// commitment is in a form this version can't read keeps everything but the commitment. Only a
/// kept file is read this way: on the wire a card either decodes whole or its frame is refused.
public enum KeptCards {
    /// Fields' own, so a commitment kept in an earlier form is read into its facts too.
    static let key = CodingUserInfoKey.keptCommitments

    /// The elements of `data`, a JSON list, that can be read, in order, and how many couldn't be.
    /// Throws when it isn't a list.
    public static func read<Kept: Decodable>(_ type: Kept.Type = Kept.self, from data: Data) throws -> (kept: [Kept], unread: Int) {
        let decoder = JSONDecoder()
        decoder.userInfo[key] = true
        let read = try decoder.decode([Read<Kept>].self, from: data).map(\.kept)
        let kept = read.compactMap(\.self)
        return (kept, read.count - kept.count)
    }

    private struct Read<Kept: Decodable>: Decodable {
        let kept: Kept?
        init(from decoder: any Decoder) throws { kept = try? Kept(from: decoder) }
    }
}
