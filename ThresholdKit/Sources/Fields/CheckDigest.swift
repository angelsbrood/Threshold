import CryptoKit
import Foundation
import Synchronization

/// The phone's check on the values it can't read without Face ID (milestone 5, item 1; the
/// person, 2026-12-07). When a profile's value is saved, each form `TaskCheck` looks for is kept
/// as an HMAC under a key that never leaves the phone, so a typed task, a written context entry
/// or a frame on the link is checked against every profile without a prompt, and no value is
/// kept where it can be read without Face ID.
///
/// It finds what `TaskCheck.heldField(in:values:)` finds: a form is found when a run of the
/// text's characters of the form's length is the form, compared in Unicode's composed form as
/// Swift compares characters. When several are found, the longest form wins, then the field
/// the standard lists first, then the profile that comes first in `order`.
public struct CheckDigest: Sendable, Equatable {
    /// One form of one profile's value, as its HMAC: never the value.
    public struct Entry: Sendable, Equatable, Codable {
        public let profile: UUID
        public let field: AutofillField
        /// Looked for among the text's digits alone (a card or phone number).
        public let digits: Bool
        /// The form's length in characters.
        public let length: Int
        public let mac: Data

        public init(profile: UUID, field: AutofillField, digits: Bool, length: Int, mac: Data) {
            self.profile = profile
            self.field = field
            self.digits = digits
            self.length = length
            self.mac = mac
        }
    }

    /// What a check found: whose value, by field and profile.
    public struct Held: Sendable, Equatable {
        public let field: AutofillField
        public let profile: UUID

        public init(field: AutofillField, profile: UUID) {
            self.field = field
            self.profile = profile
        }
    }

    /// What's kept on the phone beside the key: the profiles' order and the entries.
    public struct Stored: Sendable, Equatable, Codable {
        public var order: [UUID]
        public var entries: [Entry]

        public init(order: [UUID] = [], entries: [Entry] = []) {
            self.order = order
            self.entries = entries
        }
    }

    /// The HMAC key: 32 random bytes, made once on the phone.
    public let key: Data
    public private(set) var stored: Stored

    public init(key: Data, stored: Stored = Stored()) {
        self.key = key
        self.stored = stored
    }

    /// A new random key.
    public static func newKey() -> Data {
        SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
    }

    /// The profiles, first to last: a tie between two profiles' values names the first.
    public var order: [UUID] { stored.order }
    public var entries: [Entry] { stored.entries }

    /// Replaces every form of `profile`'s with those of `values`.
    public mutating func set(_ values: [AutofillField: ProfileValue], for profile: UUID) {
        stored.entries.removeAll { $0.profile == profile }
        for field in AutofillField.allCases {
            if let value = values[field] { add(value, field: field, for: profile) }
        }
        place(profile)
    }

    /// Replaces the forms of one of `profile`'s fields, or drops them when `value` is nil:
    /// an edit changes one field without reading the others.
    public mutating func set(_ value: ProfileValue?, field: AutofillField, for profile: UUID) {
        stored.entries.removeAll { $0.profile == profile && $0.field == field }
        if let value { add(value, field: field, for: profile) }
        place(profile)
    }

    /// Drops `profile`.
    public mutating func remove(_ profile: UUID) {
        stored.entries.removeAll { $0.profile == profile }
        stored.order.removeAll { $0 == profile }
    }

    /// Keeps only `profiles`' entries, and only the fields `kept` says they hold.
    public mutating func keep(_ kept: [UUID: Set<AutofillField>]) {
        stored.entries.removeAll { kept[$0.profile]?.contains($0.field) != true }
        stored.order.removeAll { kept[$0] == nil }
    }

    /// The value `text` holds, by field and profile, or nil.
    public func held(in text: String) -> Held? {
        guard !stored.entries.isEmpty else { return nil }
        let haystack = TaskCheck.Haystack(text)
        let position = Dictionary(stored.order.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        let rank = Dictionary(uniqueKeysWithValues: AutofillField.allCases.enumerated().map { ($1, $0) })
        var best: (entry: Entry, score: (Int, Int, Int))?
        for (group, members) in Dictionary(grouping: stored.entries, by: { Group(digits: $0.digits, length: $0.length) }) {
            let characters = Array(haystack[group.digits])
            guard group.length > 0, characters.count >= group.length else { continue }
            let wanted = Dictionary(grouping: members, by: \.mac)
            for start in 0...(characters.count - group.length) {
                guard let found = wanted[mac(String(characters[start..<(start + group.length)]))] else { continue }
                for entry in found {
                    // Longer first, then the field listed first, then the profile first in order.
                    let score = (-entry.length, rank[entry.field] ?? .max, position[entry.profile] ?? .max)
                    if best.map({ score < $0.score }) ?? true { best = (entry, score) }
                }
            }
        }
        return best.map { Held(field: $0.entry.field, profile: $0.entry.profile) }
    }

    private mutating func add(_ value: ProfileValue, field: AutofillField, for profile: UUID) {
        for form in TaskCheck.forms(of: value, as: field) {
            stored.entries.append(Entry(profile: profile, field: field, digits: form.digits, length: form.text.count, mac: mac(form.text)))
        }
    }

    private mutating func place(_ profile: UUID) {
        if !stored.order.contains(profile) { stored.order.append(profile) }
    }

    private struct Group: Hashable {
        let digits: Bool
        let length: Int
    }

    private func mac(_ form: String) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: Data(form.precomposedStringWithCanonicalMapping.utf8), using: SymmetricKey(data: key)))
    }
}

/// The phone's current digest, shared by everything that checks with it (the link's tripwire,
/// the task check): the app replaces it on every edit, and each check reads it as it runs.
public final class CheckDigestBox: Sendable {
    private let held: Mutex<CheckDigest?>

    public init(_ digest: CheckDigest? = nil) {
        held = Mutex(digest)
    }

    public var current: CheckDigest? {
        held.withLock { $0 }
    }

    public func set(_ digest: CheckDigest?) {
        held.withLock { $0 = digest }
    }
}
