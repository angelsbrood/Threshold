import Foundation
@preconcurrency import Security

/// Threshold's own oMLX key (its sub-key "Threshold"; decided 2026-12-06, item 1):
/// - Threshold for macOS keeps it in the data-protection Keychain under its access group, and
///   copies it there from the login keychain on first use;
/// - threshold-dev reads the login keychain's development copy. It can't reach the app's
///   group, and it's signed with the Apple Development identity so the person's one
///   "Always Allow" survives its rebuilds.
/// The key is never printed, logged, or put in an error.
public enum LocalKey {
    static let service = "moon.Threshold.omlx"
    static let account = "threshold"

    public enum Failure: Error, CustomStringConvertible {
        case missing(String)
        case keychain(String, OSStatus)

        public var description: String {
            switch self {
            case .missing(let where_): "Threshold's oMLX key isn't in \(where_)"
            case .keychain(let what, let status): "the Keychain refused \(what) (\(status))"
            }
        }
    }

    /// The login keychain's development copy (threshold-dev's).
    public static func login() throws -> String {
        guard let key = try read(base) else { throw Failure.missing("the login keychain (\(service))") }
        return key
    }

    /// The app's copy, in `group` (Threshold for macOS's). The first time, it's copied there
    /// from the login keychain's.
    public static func appGroup(_ group: String) throws -> String {
        let scoped = base.merging([kSecUseDataProtectionKeychain as String: true, kSecAttrAccessGroup as String: group]) { $1 }
        if let key = try read(scoped) { return key }
        let key = try login()
        var add = scoped
        add[kSecValueData as String] = Data(key.utf8)
        add[kSecAttrLabel as String] = "Threshold's oMLX key"
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(add as CFDictionary, nil)
        guard status == errSecSuccess else { throw Failure.keychain("adding the key to the app's group", status) }
        return key
    }

    private static var base: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    private static func read(_ query: [String: Any]) throws -> String? {
        var query = query
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data, let key = String(data: data, encoding: .utf8), !key.isEmpty else {
            throw Failure.keychain("reading the key", status)
        }
        return key
    }
}
