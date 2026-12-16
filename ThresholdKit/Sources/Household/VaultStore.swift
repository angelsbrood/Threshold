import Fields
import Foundation

/// The phone's vault, as compartments (milestone 5, item 1, in the layout probe 2 settled):
/// context entries, unguarded, read in one query; delivery profiles, one Face ID item per
/// field; the directory, the profiles' only index on the device; and the keyed digest that
/// every quiet check runs on. It reads no profile value: that takes Face ID, in the app.
///
/// A value is added digest first, then the directory, then its item; a value is removed item
/// first, then the directory, then the digest. So a step cut short leaves the digest holding
/// more than the vault (a check refuses a little more) or the directory naming an item that
/// isn't there (the next `open` drops it), never a value the checks don't know.
public struct VaultStore: Sendable {
    public let items: any VaultItems
    public let services: VaultServices

    public init(items: any VaultItems, services: VaultServices = .product) {
        self.items = items
        self.services = services
    }

    /// What the vault holds, without a value.
    public struct State: Sendable, Equatable {
        public var directory: Directory
        /// Oldest first.
        public var context: [ContextEntry]
        public var digest: CheckDigest
        /// Profiles whose values were written under a different Face ID state: maybe
        /// unreadable now (a new face), maybe not (the hash can change with a major OS update).
        public var faceChanged: Set<UUID>

        /// The default profile's fields: `Hello`'s list until releases name a profile (item 2).
        public var defaultFields: [AutofillField] {
            directory.profile(directory.defaultProfile)?.fields ?? []
        }

        /// The entries that hold a value now, as a profile changed after they were written.
        public var flagged: [UUID: WrittenCheck.Refusal] {
            Dictionary(uniqueKeysWithValues: context.compactMap { entry in
                WrittenCheck.entry(entry.text, digest: digest).map { (entry.id, $0) }
            })
        }
    }

    public enum Failure: Error, Equatable, CustomStringConvertible {
        /// The written-entry check refused it: nothing was written.
        case refused(WrittenCheck.Refusal)
        case noSuchProfile
        case defaultProfile
        case unreadable(String)

        public var description: String {
            switch self {
            case .refused(let refusal): "refused as written: \(refusal)"
            case .noSuchProfile: "there's no such profile"
            case .defaultProfile: "the default profile can't be removed"
            case .unreadable(let what): "the vault's \(what) can't be read"
            }
        }
    }

    // MARK: - Opening

    /// Opens the vault: at first launch (or from the vault before milestone 5, whose items are
    /// the synthetic seed) it seeds the synthetic profile; then it drops whatever the directory
    /// names that isn't there, and whatever the digest holds that the directory doesn't.
    public func open(faceState: Data?) throws -> State {
        var directory: Directory
        if let found = try loadDirectory() {
            directory = found
        } else {
            if let legacy = services.legacy { try items.deleteAll(service: legacy) }
            var fresh = Directory(defaultProfile: SyntheticHousehold.home)
            var digest = try loadDigest()
            try seed(.profile, into: &fresh, digest: &digest, faceState: faceState)
            directory = fresh
        }
        var digest = try loadDigest()
        // What's there, asking for nothing: the directory is reconciled to it.
        var changed = false
        for index in directory.profiles.indices {
            let profile = directory.profiles[index]
            let present = try profile.fields.filter { try items.present(service: services(.profiles), account: VaultServices.account(profile.id, $0)) }
            if present != profile.fields {
                directory.profiles[index].fields = present
                changed = true
            }
        }
        if changed { try saveDirectory(directory) }
        let kept = Dictionary(uniqueKeysWithValues: directory.profiles.map { ($0.id, Set($0.fields)) })
        let pruned = { var copy = digest; copy.keep(kept); return copy }()
        if pruned != digest {
            digest = pruned
            try saveDigest(digest)
        }
        return State(directory: directory, context: try loadContext(), digest: digest,
                     faceChanged: Self.faceChanged(directory, faceState: faceState))
    }

    // MARK: - Context

    /// Saves an entry, new or edited, after the written-entry check. A refused entry isn't
    /// written. A seeded entry the person edits becomes theirs.
    public func save(_ entry: ContextEntry, in state: State) throws -> State {
        let (directory, digest) = try current()
        if let refusal = WrittenCheck.entry(entry.text, digest: digest) { throw Failure.refused(refusal) }
        if let profile = entry.profile, directory.profile(profile) == nil { throw Failure.noSuchProfile }
        var entry = entry
        entry.text = entry.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if entry.origin == .seed {
            let stored = try items.read(service: services(.context), account: entry.id.uuidString)
                .flatMap { try? JSONDecoder().decode(ContextEntry.self, from: $0) }
            if stored != entry { entry.origin = .written }
        }
        try items.write(try JSONEncoder().encode(entry), service: services(.context), account: entry.id.uuidString,
                        seed: entry.origin == .seed, guarded: false)
        return try self.state(directory, digest, faceChanged: state.faceChanged)
    }

    public func removeEntry(_ id: UUID, in state: State) throws -> State {
        let (directory, digest) = try current()
        try items.delete(service: services(.context), account: id.uuidString)
        return try self.state(directory, digest, faceChanged: state.faceChanged)
    }

    // MARK: - Profiles

    /// Saves a profile's label and changed values (nil clears a field), new when `id` is nil.
    /// No other value is read: an edit replaces what it names.
    public func saveProfile(_ id: UUID?, label: String, changes: [AutofillField: ProfileValue?], faceState: Data?,
                            in state: State) throws -> (state: State, id: UUID) {
        var (directory, digest) = try current()
        var faceChanged = state.faceChanged
        let others = directory.profiles.filter { $0.id != id }.map(\.label)
        if let refusal = WrittenCheck.label(label, digest: digest, others: others) { throw Failure.refused(refusal) }
        var profile: DeliveryProfile
        if let id {
            guard let found = directory.profile(id) else { throw Failure.noSuchProfile }
            profile = found
        } else {
            profile = DeliveryProfile(label: label)
        }
        profile.label = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleared = changes.filter { $0.value == nil }.map(\.key).sorted()
        let added = changes.compactMap { field, value in value.map { (field, $0) } }.sorted { $0.0 < $1.0 }
        // Cleared values go first: their items, then the digest and the directory. Added
        // values go last: the digest and the directory, then their items.
        for field in cleared {
            try items.delete(service: services(.profiles), account: VaultServices.account(profile.id, field))
        }
        for (field, value) in changes {
            digest.set(value, field: field, for: profile.id)
        }
        try saveDigest(digest)
        profile.fields = Set(profile.fields).subtracting(cleared).union(added.map(\.0)).sorted()
        // A profile written under another Face ID state keeps its flag until every field is
        // written again, or it's read with Face ID (`confirmFace`).
        if !added.isEmpty, !faceChanged.contains(profile.id) || Set(added.map(\.0)).isSuperset(of: profile.fields) {
            profile.faceState = faceState
            faceChanged.remove(profile.id)
        }
        if let index = directory.profiles.firstIndex(where: { $0.id == profile.id }) {
            directory.profiles[index] = profile
        } else {
            directory.profiles.append(profile)
        }
        try saveDirectory(directory)
        for (field, value) in added {
            try items.write(try JSONEncoder().encode(value), service: services(.profiles), account: VaultServices.account(profile.id, field),
                            seed: false, guarded: true)
        }
        return (try self.state(directory, digest, faceChanged: faceChanged), profile.id)
    }

    /// Removes a profile and its values: items, then the directory, then the digest. The
    /// default profile stays. Entries about it are kept, unlinked.
    public func removeProfile(_ id: UUID, in state: State) throws -> State {
        var (directory, digest) = try current()
        guard id != directory.defaultProfile else { throw Failure.defaultProfile }
        guard let profile = directory.profile(id) else { throw Failure.noSuchProfile }
        for field in profile.fields {
            try items.delete(service: services(.profiles), account: VaultServices.account(id, field))
        }
        directory.profiles.removeAll { $0.id == id }
        try saveDirectory(directory)
        digest.remove(id)
        try saveDigest(digest)
        for var entry in try loadContext() where entry.profile == id {
            entry.profile = nil
            try items.write(try JSONEncoder().encode(entry), service: services(.context), account: entry.id.uuidString,
                            seed: entry.origin == .seed, guarded: false)
        }
        return try self.state(directory, digest, faceChanged: state.faceChanged.subtracting([id]))
    }

    /// A profile's values were read with Face ID: its state is the current one.
    public func confirmFace(_ id: UUID, faceState: Data?, in state: State) throws -> State {
        var (directory, digest) = try current()
        guard let index = directory.profiles.firstIndex(where: { $0.id == id }) else { throw Failure.noSuchProfile }
        directory.profiles[index].faceState = faceState
        try saveDirectory(directory)
        return try self.state(directory, digest, faceChanged: state.faceChanged.subtracting([id]))
    }

    // MARK: - Seeds and pairing

    /// Adds a seed set (Debug builds: the household). Nothing the person wrote is replaced.
    public func seed(_ set: SeedSet, faceState: Data?, in state: State) throws -> State {
        var (directory, digest) = try current()
        try seed(set, into: &directory, digest: &digest, faceState: faceState)
        return try open(faceState: faceState)
    }

    /// Pairing again (decided 2026-12-04, kept in milestone 5): the seed is replaced, since a
    /// new face makes its items unreadable, and what the person wrote is kept. Only items tagged
    /// as the seed's are deleted; then each seed set the vault had is written again, around
    /// the fields the person wrote.
    public func pairAgain(faceState: Data?, in state: State) throws -> State {
        try items.deleteSeeded(service: services(.context))
        try items.deleteSeeded(service: services(.profiles))
        try items.deleteSeeded(service: services(.signIns))
        var (directory, digest) = try current()
        for set in SeedSet.allCases where directory.seeds.contains(set) {
            try seed(set, into: &directory, digest: &digest, faceState: faceState)
        }
        return try open(faceState: faceState)
    }

    /// The directory and the digest as the Keychain holds them now. Every change starts from
    /// these, never from a caller's snapshot, which a step that failed may have left stale.
    private func current() throws -> (directory: Directory, digest: CheckDigest) {
        guard let directory = try loadDirectory() else { throw Failure.unreadable("directory") }
        return (directory, try loadDigest())
    }

    private func state(_ directory: Directory, _ digest: CheckDigest, faceChanged: Set<UUID>) throws -> State {
        State(directory: directory, context: try loadContext(), digest: digest, faceChanged: faceChanged)
    }

    /// Writes a seed set's profiles and entries, digest first. A field the person wrote in a
    /// seeded profile is kept: the seed writes only the fields that aren't there.
    private func seed(_ set: SeedSet, into directory: inout Directory, digest: inout CheckDigest, faceState: Data?) throws {
        var writes: [(account: String, value: ProfileValue)] = []
        for (seeded, values) in SyntheticHousehold.profiles(set) {
            let missing = try values.filter { field, _ in
                !(try items.present(service: services(.profiles), account: VaultServices.account(seeded.id, field)))
            }
            for (field, value) in missing {
                digest.set(value, field: field, for: seeded.id)
                writes.append((VaultServices.account(seeded.id, field), value))
            }
            var profile = directory.profile(seeded.id) ?? seeded
            profile.fields = Array(Set(profile.fields).union(values.keys)).sorted()
            if !missing.isEmpty { profile.faceState = faceState }
            if let index = directory.profiles.firstIndex(where: { $0.id == seeded.id }) {
                directory.profiles[index] = profile
            } else if seeded.id == directory.defaultProfile {
                directory.profiles.insert(profile, at: 0)
            } else {
                directory.profiles.append(profile)
            }
        }
        // The sign-ins: each field the person hasn't written, behind Face ID; the directory
        // names the entry and its fields, never a value.
        var signInWrites: [(account: String, value: ProfileValue)] = []
        for (seeded, values) in SyntheticHousehold.signIns(set) {
            let missing = try values.filter { field, _ in
                !(try items.present(service: services(.signIns), account: VaultServices.account(seeded.id, field)))
            }
            signInWrites += missing.map { (VaultServices.account(seeded.id, $0.key), $0.value) }
            var entries = directory.signIns ?? []
            var entry = entries.first { $0.id == seeded.id } ?? seeded
            entry.fields = Array(Set(entry.fields).union(values.keys)).sorted()
            entries.removeAll { $0.id == seeded.id }
            entries.append(entry)
            directory.signIns = entries
        }
        directory.seeds.insert(set)
        try saveDigest(digest)
        try saveDirectory(directory)
        for (account, value) in signInWrites.sorted(by: { $0.account < $1.account }) {
            try items.write(try JSONEncoder().encode(value), service: services(.signIns), account: account, seed: true, guarded: true)
        }
        for (account, value) in writes.sorted(by: { $0.account < $1.account }) {
            try items.write(try JSONEncoder().encode(value), service: services(.profiles), account: account, seed: true, guarded: true)
        }
        for entry in SyntheticHousehold.entries(set) where try items.read(service: services(.context), account: entry.id.uuidString) == nil {
            try items.write(try JSONEncoder().encode(entry), service: services(.context), account: entry.id.uuidString, seed: true, guarded: false)
        }
    }

    // MARK: - Items

    private static let directoryAccount = "directory"
    private static let keyAccount = "key"
    private static let digestAccount = "digest"

    private func loadDirectory() throws -> Directory? {
        guard let data = try items.read(service: services(.index), account: Self.directoryAccount) else { return nil }
        do {
            return try JSONDecoder().decode(Directory.self, from: data)
        } catch {
            throw Failure.unreadable("directory")
        }
    }

    private func saveDirectory(_ directory: Directory) throws {
        try items.write(try JSONEncoder().encode(directory), service: services(.index), account: Self.directoryAccount, seed: false, guarded: false)
    }

    /// The digest, with its key: made once, and kept across pairings.
    private func loadDigest() throws -> CheckDigest {
        let key: Data
        if let found = try items.read(service: services(.digest), account: Self.keyAccount) {
            key = found
        } else {
            key = CheckDigest.newKey()
            try items.write(key, service: services(.digest), account: Self.keyAccount, seed: false, guarded: false)
        }
        guard let data = try items.read(service: services(.digest), account: Self.digestAccount) else { return CheckDigest(key: key) }
        do {
            return CheckDigest(key: key, stored: try JSONDecoder().decode(CheckDigest.Stored.self, from: data))
        } catch {
            throw Failure.unreadable("digest")
        }
    }

    private func saveDigest(_ digest: CheckDigest) throws {
        try items.write(try JSONEncoder().encode(digest.stored), service: services(.digest), account: Self.digestAccount, seed: false, guarded: false)
    }

    private func loadContext() throws -> [ContextEntry] {
        try items.all(service: services(.context)).map { item in
            do {
                return try JSONDecoder().decode(ContextEntry.self, from: item.data)
            } catch {
                throw Failure.unreadable("context entry")
            }
        }.sorted(by: Self.oldestFirst)
    }

    private static func oldestFirst(_ a: ContextEntry, _ b: ContextEntry) -> Bool {
        (a.written, a.id.uuidString) < (b.written, b.id.uuidString)
    }

    private static func faceChanged(_ directory: Directory, faceState: Data?) -> Set<UUID> {
        guard let faceState else { return [] }
        return Set(directory.profiles.filter { $0.faceState.map { $0 != faceState } ?? false }.map(\.id))
    }
}
