import Fields
import Foundation
import LocalAuthentication
import Link
@preconcurrency import Security

/// Where the vault's profile comes from: a seam, so real data (the Contacts "Me" card) can
/// come later without touching the link or the handoff (decided 2026-12-04).
protocol VaultSource: Sendable {
    var values: [AutofillField: ProfileValue] { get }
}

/// The synthetic profile, the same one ThresholdKit's checks know (decided 2026-12-04).
struct SyntheticSource: VaultSource {
    var values: [AutofillField: ProfileValue] { SyntheticProfile.values }
}

/// The phone's vault (work item 6): one Keychain item per profile field, readable only after
/// Face ID (`biometryCurrentSet`), on this device only, and only while a passcode is set.
///
/// The profile is the vault's first compartment, named in its items' service. The person's
/// context (scoped 2026-12-05, not built) would be a compartment beside it, with rules of its
/// own: it goes into briefs, not to endpoints.
///
/// Nothing here reads a value without an `LAContext` that Face ID has already evaluated, and
/// that context is set so a read never prompts on its own.
struct Vault: Sendable {
    enum Compartment: String {
        case profile
    }

    static let compartment = Compartment.profile
    static var service: String { "moon.Threshold.vault.\(compartment.rawValue)" }

    let source: any VaultSource

    init(source: any VaultSource = SyntheticSource()) {
        self.source = source
    }

    /// Seeds the vault from its source when it holds no items: at first launch, or after a
    /// new face made the old items unreadable and they were removed. Adding an item asks for
    /// nothing. Returns the fields it holds.
    @discardableResult
    func seedIfEmpty() throws -> [AutofillField] {
        let held = try fields()
        guard held.isEmpty else { return held }
        for (field, value) in source.values {
            try add(field, value)
        }
        return try fields()
    }

    /// The fields the vault holds: no value is read, and nothing asks for Face ID. This is
    /// `Hello`'s field list.
    ///
    /// Each field is looked up on its own, with a context that may not prompt: success,
    /// "interaction not allowed" and "auth failed" all mean the item is there, and only "not
    /// found" means it isn't. A listing of every item with such a context came back empty on
    /// the iPhone, since it skips the items behind Face ID (2026-12-05). The Simulator
    /// enforces no access control, so it lists them all.
    func fields() throws -> [AutofillField] {
        let quiet = LAContext()
        quiet.interactionNotAllowed = true
        defer { quiet.invalidate() }
        return try AutofillField.allCases.filter { field in
            var query = base
            query[kSecAttrAccount as String] = field.rawValue
            query[kSecMatchLimit as String] = kSecMatchLimitOne
            query[kSecUseAuthenticationContext as String] = quiet
            switch SecItemCopyMatching(query as CFDictionary, nil) {
            case errSecSuccess, errSecInteractionNotAllowed, errSecAuthFailed: return true
            case errSecItemNotFound: return false
            case let status: throw PhoneKeychainError.keychain("looking up the vault's \(field.label.lowercased())", status)
            }
        }.sorted()
    }

    /// The values of `fields`, read with `context`, which Face ID must already have evaluated.
    /// The context is set not to prompt, so without that evaluation every read fails.
    func values(for fields: [AutofillField], context: LAContext) throws -> [LinkWire.ReleasedValue] {
        context.interactionNotAllowed = true
        return try fields.map { field in
            var query = base
            query[kSecAttrAccount as String] = field.rawValue
            query[kSecReturnData as String] = true
            query[kSecMatchLimit as String] = kSecMatchLimitOne
            query[kSecUseAuthenticationContext as String] = context
            var item: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &item)
            guard status == errSecSuccess, let data = item as? Data else { throw PhoneKeychainError.keychain("reading the vault's \(field.label.lowercased())", status) }
            return LinkWire.ReleasedValue(field: field, value: try JSONDecoder().decode(ProfileValue.self, from: data))
        }
    }

    /// Removes every item in the vault's compartment.
    func empty() {
        SecItemDelete(base as CFDictionary)
    }

    private func add(_ field: AutofillField, _ value: ProfileValue) throws {
        var error: Unmanaged<CFError>?
        guard let access = SecAccessControlCreateWithFlags(nil, Self.protection, Self.flags, &error) else {
            throw PhoneKeychainError.key("no access control for the vault: \(error.map { "\($0.takeRetainedValue())" } ?? "")")
        }
        var add = base
        add[kSecAttrAccount as String] = field.rawValue
        add[kSecValueData as String] = try JSONEncoder().encode(value)
        add[kSecAttrAccessControl as String] = access
        let status = SecItemAdd(add as CFDictionary, nil)
        guard status == errSecSuccess || status == errSecDuplicateItem else { throw PhoneKeychainError.keychain("adding to the vault", status) }
    }

    #if targetEnvironment(simulator)
    // The Simulator has no passcode, and enforces no access control anyway (probe 3): its
    // items are this device's, after the first unlock. Every gate is checked on the iPhone.
    private static var protection: CFString { kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly }
    private static let flags: SecAccessControlCreateFlags = []
    #else
    private static var protection: CFString { kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly }
    private static let flags: SecAccessControlCreateFlags = [.biometryCurrentSet]
    #endif

    private var base: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: Self.service,
         kSecUseDataProtectionKeychain as String: true]
    }
}
