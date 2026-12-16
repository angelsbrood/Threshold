import Fields
import Foundation

/// The Keychain as the vault uses it (milestone 5, item 1): the iPhone app's `Vault` is the
/// real one, and the tests' fake behaves as the device does (probe 2). Nothing here asks for
/// Face ID: a guarded item's data is read only by the app, with a context Face ID evaluated.
public protocol VaultItems: Sendable {
    /// Writes an item, replacing any with the same service and account. `seed` tags it as the
    /// synthetic seed's; `guarded` puts it behind Face ID (a profile's value).
    func write(_ data: Data, service: String, account: String, seed: Bool, guarded: Bool) throws
    /// An unguarded item's data, or nil.
    func read(service: String, account: String) throws -> Data?
    /// Every item of an unguarded service, in one query. Never asked of a guarded service:
    /// on the device such a listing comes back refused (probe 2).
    func all(service: String) throws -> [VaultItem]
    /// Whether an item is there, readable or behind Face ID, asking for nothing.
    func present(service: String, account: String) throws -> Bool
    func delete(service: String, account: String) throws
    /// Deletes the items the seed wrote, keeping the person's.
    func deleteSeeded(service: String) throws
    /// Deletes every item of a service: the old vault's at migration, and the checks' control
    /// and clean-up. Pairing again never does this (probe 2: it wipes what the person wrote).
    func deleteAll(service: String) throws
}

public struct VaultItem: Sendable, Equatable {
    public let account: String
    public let data: Data
    public let seed: Bool

    public init(account: String, data: Data, seed: Bool) {
        self.account = account
        self.data = data
        self.seed = seed
    }
}

/// The vault's Keychain services, under one prefix: the product's, or the checks' scratch ones.
public struct VaultServices: Sendable, Equatable {
    public enum Service: String, Sendable, CaseIterable {
        /// One unguarded item per context entry.
        case context
        /// The directory, unguarded.
        case index
        /// One item per profile field, behind Face ID: account `<profile id>/<field>`.
        case profiles
        /// The check's HMAC key and the digest, unguarded.
        case digest
        /// One item per sign-in field, behind Face ID: account `<entry id>/<field>` (milestone 8, C3).
        case signIns
    }

    public let prefix: String
    /// The vault before milestone 5: one synthetic profile, removed at migration.
    public let legacy: String?

    public static let product = VaultServices(prefix: "moon.Threshold.vault", legacy: "moon.Threshold.vault.profile")
    /// The on-device checks' own services: they never touch the person's vault.
    public static let check = VaultServices(prefix: "moon.Threshold.vault.check", legacy: nil)

    public init(prefix: String, legacy: String?) {
        self.prefix = prefix
        self.legacy = legacy
    }

    public func callAsFunction(_ service: Service) -> String {
        "\(prefix).\(service.rawValue)"
    }

    /// A profile field's account.
    public static func account(_ profile: UUID, _ field: AutofillField) -> String {
        "\(profile.uuidString)/\(field.rawValue)"
    }
}
