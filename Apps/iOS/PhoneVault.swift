import Fields
import Foundation
import Household
import LocalAuthentication
import Link
import Observation
import os

/// The vault as the app sees it (milestone 5, item 1): what it holds, without a value, for the
/// editor; the keyed digest, which the task check and the link's tripwire run on; and the
/// default profile's fields, which `Hello` names. Each change goes through `VaultStore`, and
/// the digest the checks read is replaced as it returns.
@MainActor
@Observable
final class PhoneVault {
    /// What the vault holds, or nil if it couldn't be opened (`problem` says why).
    private(set) var state: VaultStore.State?
    private(set) var problem: String?

    /// The digest the checks read: the task check here, and the link's tripwire on its own
    /// tasks. Empty until the vault opens, when a check that needs it refuses.
    @ObservationIgnored let digest = CheckDigestBox()
    /// Called when the default profile's fields change, so `Hello` names them.
    @ObservationIgnored var onDefaultFields: (([AutofillField]) -> Void)?
    @ObservationIgnored private let items = Vault()
    @ObservationIgnored private let store: VaultStore
    @ObservationIgnored private let log = Logger(subsystem: "moon.Threshold", category: "vault")

    #if DEBUG && targetEnvironment(simulator)
    /// Empties the vault before it opens, for the UI tests.
    static let fresh = "-ThresholdVaultFresh"
    #endif
    #if DEBUG
    /// Seeds the synthetic household after the vault opens.
    static let seedHousehold = "-ThresholdSeedHousehold"
    /// Adds two entries that disagree about the time of day (`SyntheticHousehold.times`).
    static let seedTimes = "-ThresholdSeedTimes"
    /// Adds a profile that holds a name and a street alone, so a site that needs a postal code
    /// needs what it doesn't have (milestone 9).
    static let seedPartial = "-ThresholdSeedPartial"
    #endif

    /// Opens the vault: at first launch, or from the vault before milestone 5, it's seeded with
    /// the synthetic profile.
    init() {
        store = VaultStore(items: items)
        let arguments = ProcessInfo.processInfo.arguments
        #if DEBUG && targetEnvironment(simulator)
        if arguments.contains(Self.fresh) { items.empty() }
        #endif
        open()
        #if DEBUG
        if arguments.contains(Self.seedHousehold) { seedHousehold() }
        if arguments.contains(Self.seedTimes) {
            for entry in SyntheticHousehold.times where state?.context.contains(where: { $0.id == entry.id }) == false { try? save(entry) }
        }
        if arguments.contains(Self.seedPartial), !labels.values.contains("Allotment") {
            _ = try? saveProfile(nil, label: "Allotment", changes: [.name: .text("Ottoline Quaxby"), .streetAddress: .text("Plot 9 Cinderbeck Rise")])
        }
        #endif
    }

    var defaultFields: [AutofillField] { state?.defaultFields ?? [] }
    var labels: [UUID: String] { state?.directory.labels ?? [:] }

    // MARK: - Checks

    /// The written-entry check's refusal of `text`, or nil.
    func refusal(ofEntry text: String) -> WrittenCheck.Refusal? {
        guard let state else { return nil }
        return WrittenCheck.entry(text, digest: state.digest)
    }

    /// The check's refusal of `label` for profile `id` (nil: a new one), or nil.
    func refusal(ofLabel label: String, for id: UUID?) -> WrittenCheck.Refusal? {
        guard let state else { return nil }
        return WrittenCheck.label(label, digest: state.digest, others: state.directory.profiles.filter { $0.id != id }.map(\.label))
    }

    func says(_ refusal: WrittenCheck.Refusal) -> String {
        WrittenCheck.says(refusal, labels: labels)
    }

    // MARK: - Changes

    /// Saves a context entry, new or edited. Throws the store's refusal; nothing was written.
    func save(_ entry: ContextEntry) throws {
        try change("saving an entry") { state, _ in try store.save(entry, in: state) }
    }

    func removeEntry(_ id: UUID) throws {
        try change("removing an entry") { state, _ in try store.removeEntry(id, in: state) }
    }

    /// Saves a profile's label and changed fields (nil clears one), new when `id` is nil.
    /// Returns its id.
    @discardableResult
    func saveProfile(_ id: UUID?, label: String, changes: [AutofillField: ProfileValue?]) throws -> UUID {
        var saved: UUID?
        try change("saving a profile") { state, face in
            let (new, profile) = try store.saveProfile(id, label: label, changes: changes, faceState: face, in: state)
            saved = profile
            return new
        }
        guard let saved else { throw VaultStore.Failure.noSuchProfile }
        return saved
    }

    func removeProfile(_ id: UUID) throws {
        try change("removing a profile") { state, _ in try store.removeProfile(id, in: state) }
    }

    /// `profile`'s values for `fields`, read with `context`, which Face ID evaluated. A read
    /// that works means the profile's values are readable under the current face: its flag goes.
    /// A sign-in entry's values (milestone 8, C3), read with `context`, which Face ID evaluated.
    func signInValues(_ fields: [AutofillField], of entry: UUID, context: LAContext) throws -> [LinkWire.ReleasedValue] {
        try items.signInValues(fields, of: entry, context: context)
    }

    func values(_ fields: [AutofillField], of profile: UUID, context: LAContext) throws -> [LinkWire.ReleasedValue] {
        let values = try items.values(fields, of: profile, context: context)
        if state?.faceChanged.contains(profile) == true {
            try? change("confirming Face ID") { state, face in try store.confirmFace(profile, faceState: face, in: state) }
        }
        return values
    }

    /// What the phone grants for a task (milestone 5, item 2), from the vault read again, so
    /// it's what the Keychain holds now: every entry but those that hold a particular now, and
    /// the profiles by label and fields. It reads no value.
    func grant() -> Result<Compartment, Unavailability> {
        open()
        return state?.grant() ?? .failure(.vaultUnreadable)
    }

    /// Pairing again: the seed is written anew, and what the person wrote is kept.
    func pairAgain() {
        try? change("pairing again") { state, face in try store.pairAgain(faceState: face, in: state) }
    }

    #if DEBUG
    /// Debug builds: the synthetic household's entries and two more profiles. Nothing the
    /// person wrote is replaced.
    func seedHousehold() {
        try? change("seeding the household") { state, face in try store.seed(.household, faceState: face, in: state) }
    }
    #endif

    // MARK: -

    /// Opens the vault, so what's shown is what the Keychain holds.
    private func open(after failure: String? = nil) {
        do {
            apply(try store.open(faceState: Vault.faceState()))
        } catch {
            state = nil
            digest.set(nil)
            problem = "\(failure.map { "\($0); then " } ?? "")the vault couldn't be opened: \(error)"
            log.error("vault: can't be opened: \(String(describing: error), privacy: .public)")
        }
    }

    /// Runs one change from the current state. A refusal is thrown as it is, and nothing was
    /// written; after any other failure the vault is opened again, then it's thrown.
    private func change(_ what: String, _ step: (VaultStore.State, Data?) throws -> VaultStore.State) throws {
        guard let state else { throw VaultStore.Failure.unreadable("state") }
        do {
            apply(try step(state, Vault.faceState()))
        } catch VaultStore.Failure.refused(let refusal) {
            throw VaultStore.Failure.refused(refusal)
        } catch {
            log.error("vault: \(what, privacy: .public) failed: \(String(describing: error), privacy: .public)")
            open(after: "\(what) failed")
            throw error
        }
    }

    private func apply(_ new: VaultStore.State) {
        let fields = state?.defaultFields
        state = new
        problem = nil
        digest.set(new.digest)
        if new.defaultFields != fields { onDefaultFields?(new.defaultFields) }
    }
}
