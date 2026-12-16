import Fields
import Foundation
import Household
import LocalAuthentication
import Link
@preconcurrency import Security

/// The phone's Keychain, as the vault's compartments use it (milestone 5, item 1, in the
/// layout probe 2 settled). `VaultStore` holds the vault's logic; this is only its items.
///
/// A profile's values are behind Face ID: `biometryCurrentSet`, on this device only, and only
/// while a passcode is set, as the release key is. Context entries, the directory and the
/// digest are this device's after the first unlock, with no Face ID, so the app can list and
/// check them without a prompt; none of them holds a value.
///
/// Every query names one service, so a listing never reaches the items behind Face ID (on the
/// iPhone, such a listing comes back refused as a whole). Nothing here reads a profile's value
/// without an `LAContext` that Face ID has already evaluated, and every read is set so it
/// never prompts on its own.
struct Vault: VaultItems {
    /// The tag on the items the synthetic seed wrote: pairing again deletes by it.
    static let seedTag = "seed"

    func write(_ data: Data, service: String, account: String, seed: Bool, guarded: Bool) throws {
        var item = Self.query(service, account: account)
        let deleted = SecItemDelete(item as CFDictionary)
        guard deleted == errSecSuccess || deleted == errSecItemNotFound else {
            throw PhoneKeychainError.keychain("replacing a vault item", deleted)
        }
        item[kSecValueData as String] = data
        if seed { item[kSecAttrDescription as String] = Self.seedTag }
        if guarded {
            var error: Unmanaged<CFError>?
            guard let access = SecAccessControlCreateWithFlags(nil, Self.guardedProtection, Self.guardedFlags, &error) else {
                throw PhoneKeychainError.key("no access control for the vault: \(error.map { "\($0.takeRetainedValue())" } ?? "")")
            }
            item[kSecAttrAccessControl as String] = access
        } else {
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        }
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw PhoneKeychainError.keychain("adding a vault item", status) }
    }

    func read(service: String, account: String) throws -> Data? {
        let quiet = Self.quiet()
        defer { quiet.invalidate() }
        var query = Self.query(service, account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        query[kSecUseAuthenticationContext as String] = quiet
        var found: CFTypeRef?
        switch SecItemCopyMatching(query as CFDictionary, &found) {
        case errSecSuccess:
            guard let data = found as? Data else { throw PhoneKeychainError.keychain("reading a vault item", errSecDecode) }
            return data
        case errSecItemNotFound:
            return nil
        case let status:
            throw PhoneKeychainError.keychain("reading a vault item", status)
        }
    }

    func all(service: String) throws -> [VaultItem] {
        let quiet = Self.quiet()
        defer { quiet.invalidate() }
        var query = Self.query(service)
        query[kSecReturnData as String] = true
        query[kSecReturnAttributes as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitAll
        query[kSecUseAuthenticationContext as String] = quiet
        var found: CFTypeRef?
        switch SecItemCopyMatching(query as CFDictionary, &found) {
        case errSecSuccess:
            guard let rows = found as? [[String: Any]] else { throw PhoneKeychainError.keychain("listing the vault", errSecDecode) }
            return try rows.map { row in
                guard let account = row[kSecAttrAccount as String] as? String, let data = row[kSecValueData as String] as? Data else {
                    throw PhoneKeychainError.keychain("listing the vault", errSecDecode)
                }
                return VaultItem(account: account, data: data, seed: row[kSecAttrDescription as String] as? String == Self.seedTag)
            }
        case errSecItemNotFound:
            return []
        case let status:
            throw PhoneKeychainError.keychain("listing the vault", status)
        }
    }

    /// Success, "interaction not allowed" and "auth failed" all mean the item is there (behind
    /// Face ID, the last two); only "not found" means it isn't (probe 2).
    func present(service: String, account: String) throws -> Bool {
        let quiet = Self.quiet()
        defer { quiet.invalidate() }
        var query = Self.query(service, account: account)
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        query[kSecUseAuthenticationContext as String] = quiet
        switch SecItemCopyMatching(query as CFDictionary, nil) {
        case errSecSuccess, errSecInteractionNotAllowed, errSecAuthFailed: return true
        case errSecItemNotFound: return false
        case let status: throw PhoneKeychainError.keychain("looking up a vault item", status)
        }
    }

    func delete(service: String, account: String) throws {
        try Self.delete(Self.query(service, account: account), "deleting a vault item")
    }

    func deleteSeeded(service: String) throws {
        var query = Self.query(service)
        query[kSecAttrDescription as String] = Self.seedTag
        try Self.delete(query, "deleting the vault's seed")
    }

    func deleteAll(service: String) throws {
        try Self.delete(Self.query(service), "emptying a vault service")
    }

    /// The values of `profile`'s `fields`, read with `context`, which Face ID must already have
    /// evaluated. The context is set not to prompt, so without that evaluation every read fails.
    func values(_ fields: [AutofillField], of profile: UUID, services: VaultServices = .product,
                context: LAContext) throws -> [LinkWire.ReleasedValue] {
        try values(fields, account: profile, in: services(.profiles), context: context)
    }

    /// The values of a sign-in entry's `fields` (milestone 8, C3), read as a profile's are.
    func signInValues(_ fields: [AutofillField], of entry: UUID, services: VaultServices = .product,
                      context: LAContext) throws -> [LinkWire.ReleasedValue] {
        try values(fields, account: entry, in: services(.signIns), context: context)
    }

    private func values(_ fields: [AutofillField], account owner: UUID, in service: String, context: LAContext) throws -> [LinkWire.ReleasedValue] {
        context.interactionNotAllowed = true
        return try fields.map { field in
            var query = Self.query(service, account: VaultServices.account(owner, field))
            query[kSecReturnData as String] = true
            query[kSecMatchLimit as String] = kSecMatchLimitOne
            query[kSecUseAuthenticationContext as String] = context
            var item: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &item)
            guard status == errSecSuccess, let data = item as? Data else {
                throw PhoneKeychainError.keychain("reading the vault's \(field.label.lowercased())", status)
            }
            return LinkWire.ReleasedValue(field: field, value: try JSONDecoder().decode(ProfileValue.self, from: data))
        }
    }

    /// Face ID's enrollment state, read without a prompt: a new face changes it, and with it
    /// which items `biometryCurrentSet` lets Face ID read. Nil without Face ID (the Simulator,
    /// or no face enrolled), when nothing is flagged.
    static func faceState() -> Data? {
        let context = LAContext()
        defer { context.invalidate() }
        var error: NSError?
        // The domain state is filled in by this call; whether it can evaluate doesn't matter.
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
        return context.domainState.biometry.stateHash
    }

    #if DEBUG
    /// Empties every service of the vault's, the old one's too: the Simulator's UI tests start
    /// from nothing (`-ThresholdVaultFresh`).
    func empty(_ services: VaultServices = .product) {
        for service in VaultServices.Service.allCases {
            try? deleteAll(service: services(service))
        }
        if let legacy = services.legacy { try? deleteAll(service: legacy) }
    }
    #endif

    private static func query(_ service: String, account: String? = nil) -> [String: Any] {
        var query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                    kSecUseDataProtectionKeychain as String: true]
        if let account { query[kSecAttrAccount as String] = account }
        return query
    }

    private static func delete(_ query: [String: Any], _ what: String) throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw PhoneKeychainError.keychain(what, status) }
    }

    /// A context that may not prompt: a read of an item behind Face ID fails instead.
    private static func quiet() -> LAContext {
        let context = LAContext()
        context.interactionNotAllowed = true
        return context
    }

    #if targetEnvironment(simulator)
    // The Simulator has no passcode, and enforces no access control anyway (probe 3): its
    // items are this device's, after the first unlock. Every gate is checked on the iPhone.
    private static var guardedProtection: CFString { kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly }
    private static let guardedFlags: SecAccessControlCreateFlags = []
    #else
    private static var guardedProtection: CFString { kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly }
    private static let guardedFlags: SecAccessControlCreateFlags = [.biometryCurrentSet]
    #endif
}
