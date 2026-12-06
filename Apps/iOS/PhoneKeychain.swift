import Foundation
import LocalAuthentication
import Link
@preconcurrency import Security

/// The phone's two keys for one pairing (work item 4). Both are made fresh at each pairing, in
/// the Secure Enclave: the device key, the session certificate's key, usable after the first
/// unlock; and the release key, which needs a fresh Face ID for every use (item 6). In the
/// Simulator, which has no Secure Enclave, software keys stand in (`SimulatorSoftwareKey`);
/// the device build has no such path, and `nm` confirms it.
struct PhoneKeys: PairingKeys {
    let pairing: UUID
    let device: SecKey
    let release: SecKey
    let devicePublicKey: Data
    let releasePublicKey: Data

    static func make(for pairing: UUID) throws -> PhoneKeys {
        let device = try makeKey(tag: PhoneKeychain.tag(.device, pairing), label: PhoneKeychain.keyLabel, biometry: false)
        let release = try makeKey(tag: PhoneKeychain.tag(.release, pairing), label: PhoneKeychain.keyLabel, biometry: true)
        return PhoneKeys(pairing: pairing, device: device, release: release,
                         devicePublicKey: try publicKey(of: device), releasePublicKey: try publicKey(of: release))
    }

    func signWithDeviceKey(_ message: Data) throws -> Data {
        var error: Unmanaged<CFError>?
        guard let signature = SecKeyCreateSignature(device, .ecdsaSignatureMessageX962SHA256, message as CFData, &error) as Data? else {
            throw PhoneKeychainError.key("the device key didn't sign: \(error.map { "\($0.takeRetainedValue())" } ?? "")")
        }
        return signature
    }

    private static func makeKey(tag: Data, label: String, biometry: Bool) throws -> SecKey {
        #if targetEnvironment(simulator)
        return try SimulatorSoftwareKey.make(tag: tag, label: label)
        #else
        var error: Unmanaged<CFError>?
        // The release key: Face ID only, a fresh match for each use, and only while a passcode
        // is set. A face enrolled later invalidates it, and the phone must pair again.
        let flags: SecAccessControlCreateFlags = biometry ? [.privateKeyUsage, .biometryCurrentSet] : [.privateKeyUsage]
        let protection = biometry ? kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly : kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        guard let access = SecAccessControlCreateWithFlags(nil, protection, flags, &error) else {
            throw PhoneKeychainError.key("no access control: \(error.map { "\($0.takeRetainedValue())" } ?? "")")
        }
        let attributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrKeySizeInBits as String: 256,
            kSecAttrTokenID as String: kSecAttrTokenIDSecureEnclave,
            kSecPrivateKeyAttrs as String: [
                kSecAttrIsPermanent as String: true,
                kSecAttrApplicationTag as String: tag,
                kSecAttrLabel as String: label,
                kSecAttrAccessControl as String: access,
            ] as [String: Any],
        ]
        guard let key = SecKeyCreateRandomKey(attributes as CFDictionary, &error) else {
            throw PhoneKeychainError.key("the Secure Enclave didn't make it: \(error.map { "\($0.takeRetainedValue())" } ?? "")")
        }
        return key
        #endif
    }

    private static func publicKey(of key: SecKey) throws -> Data {
        guard let pub = SecKeyCopyPublicKey(key), let data = SecKeyCopyExternalRepresentation(pub, nil) as Data? else {
            throw PhoneKeychainError.key("its public key can't be read")
        }
        return data
    }
}

#if targetEnvironment(simulator)
/// The Simulator's stand-in for the Secure Enclave: a software P-256 key, kept in the
/// Keychain. Only Simulator builds have it.
enum SimulatorSoftwareKey {
    static func make(tag: Data, label: String) throws -> SecKey {
        let attributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrKeySizeInBits as String: 256,
            kSecPrivateKeyAttrs as String: [
                kSecAttrIsPermanent as String: true,
                kSecAttrApplicationTag as String: tag,
                kSecAttrLabel as String: label,
                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            ] as [String: Any],
        ]
        var error: Unmanaged<CFError>?
        guard let key = SecKeyCreateRandomKey(attributes as CFDictionary, &error) else {
            throw PhoneKeychainError.key("the stand-in key wasn't made: \(error.map { "\($0.takeRetainedValue())" } ?? "")")
        }
        return key
    }
}
#endif

enum PhoneKeychainError: Error, CustomStringConvertible {
    case key(String)
    case keychain(String, OSStatus)
    /// The release key needs a fresh Face ID: the context it was given no longer opens it.
    case needsFaceID

    var description: String {
        switch self {
        case .key(let why): why
        case .keychain(let what, let status): "the Keychain refused \(what) (\(status))"
        case .needsFaceID: "the release key needs Face ID again"
        }
    }
}

/// The paired Mac, as the phone keeps it.
struct PairedMac: Codable, Sendable, Equatable {
    /// Names this pairing's keys in the Keychain.
    var pairing: UUID
    /// The Mac's Bonjour name.
    var name: String
    /// The CA's hash, and the CA's certificate, the only anchor for the Mac's listener.
    var ca: String
    var caDER: Data
    /// The session listener's port, and the addresses the QR named.
    var sport: UInt16
    var addrs: [String]
    /// The granted leaf's DER, which picks this pairing's identity out of the Keychain.
    var leaf: Data
    var pairedAt: Date
}

/// The phone's side of pairing in its Keychain: the paired Mac's record, each pairing's keys
/// (tagged with the pairing's id) and certificate, and the identity they make. Nothing here
/// is in the app's container. Deletes are by reference, after the item is checked here.
struct PhoneKeychain: Sendable {
    static let service = "moon.Threshold.link"
    static let macAccount = "paired-mac"
    static let keyLabel = "Threshold link device"
    static let certificateLabel = "Threshold link device"

    enum KeyRole: String { case device, release }

    static func tag(_ role: KeyRole, _ pairing: UUID) -> Data {
        Data("moon.Threshold.link.\(role.rawValue).\(pairing.uuidString)".utf8)
    }

    // MARK: - The record

    func pairedMac() throws -> PairedMac? {
        var query = record
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else { throw PhoneKeychainError.keychain("reading the paired Mac", status) }
        return try JSONDecoder().decode(PairedMac.self, from: data)
    }

    func keep(_ mac: PairedMac) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(mac)
        SecItemDelete(record as CFDictionary)
        var add = record
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(add as CFDictionary, nil)
        guard status == errSecSuccess else { throw PhoneKeychainError.keychain("keeping the paired Mac", status) }
    }

    private var record: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: Self.service, kSecAttrAccount as String: Self.macAccount,
         kSecUseDataProtectionKeychain as String: true]
    }

    // MARK: - The release key

    /// Signs `message` with `pairing`'s release key, through `context`, which Face ID must
    /// already have evaluated: the context is set not to prompt, so without that evaluation
    /// the Secure Enclave refuses. In the Simulator the stand-in key signs regardless (probe 3).
    func signRelease(_ message: Data, pairing: UUID, context: LAContext) throws -> Data {
        context.interactionNotAllowed = true
        let query: [String: Any] = [
            kSecClass as String: kSecClassKey,
            kSecAttrApplicationTag as String: Self.tag(.release, pairing),
            kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
            kSecReturnRef as String: true,
            kSecUseAuthenticationContext as String: context,
            kSecUseDataProtectionKeychain as String: true,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let item, CFGetTypeID(item) == SecKeyGetTypeID() else {
            throw PhoneKeychainError.keychain("the release key", status)
        }
        let key = item as! SecKey
        var error: Unmanaged<CFError>?
        guard let signature = SecKeyCreateSignature(key, .ecdsaSignatureMessageX962SHA256, message as CFData, &error) as Data? else {
            let error = error?.takeRetainedValue()
            // The context no longer opens the key: the sheet asks for Face ID again.
            if let error, CFErrorGetCode(error) == Int(errSecInteractionNotAllowed) || CFErrorGetCode(error) == Int(errSecAuthFailed)
                || CFErrorGetDomain(error) as String == LAErrorDomain {
                throw PhoneKeychainError.needsFaceID
            }
            throw PhoneKeychainError.key("the release key didn't sign: \(error.map { "\($0)" } ?? "")")
        }
        return signature
    }

    // MARK: - Certificates and identities

    /// Adds the granted leaf, and returns the identity it makes with its key.
    func install(leaf der: Data) throws -> SecIdentity {
        var add: [String: Any] = [
            kSecClass as String: kSecClassCertificate,
            kSecValueRef as String: try LinkIdentity.certificate(der: der),
            kSecAttrLabel as String: Self.certificateLabel,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        add[kSecUseDataProtectionKeychain as String] = true
        let status = SecItemAdd(add as CFDictionary, nil)
        guard status == errSecSuccess || status == errSecDuplicateItem else { throw PhoneKeychainError.keychain("the granted certificate", status) }
        guard let identity = try identity(leaf: der) else {
            throw PhoneKeychainError.keychain("the identity (the certificate didn't pair with its key)", errSecItemNotFound)
        }
        return identity
    }

    /// The identity whose leaf is `der`.
    func identity(leaf der: Data) throws -> SecIdentity? {
        try identities().first { LinkIdentity.leafDER(of: $0) == der }
    }

    private func identities() throws -> [SecIdentity] {
        let query: [String: Any] = [
            kSecClass as String: kSecClassIdentity,
            kSecReturnRef as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll,
            kSecUseDataProtectionKeychain as String: true,
        ]
        var items: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &items)
        if status == errSecItemNotFound { return [] }
        guard status == errSecSuccess, let found = items as? [Any] else { throw PhoneKeychainError.keychain("listing identities", status) }
        return found.compactMap { item in
            CFGetTypeID(item as CFTypeRef) == SecIdentityGetTypeID() ? (item as! SecIdentity) : nil
        }
    }

    /// Removes every pairing's keys and certificate but `keep`'s: after a re-pair, the old
    /// ones; after a failed pairing, that attempt's.
    func removePairings(except keep: (pairing: UUID, leaf: Data)?) {
        let certificates: [String: Any] = [
            kSecClass as String: kSecClassCertificate,
            kSecAttrLabel as String: Self.certificateLabel,
            kSecReturnRef as String: true,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll,
            kSecUseDataProtectionKeychain as String: true,
        ]
        var items: CFTypeRef?
        if SecItemCopyMatching(certificates as CFDictionary, &items) == errSecSuccess, let found = items as? [[String: Any]] {
            for entry in found where entry[kSecAttrLabel as String] as? String == Self.certificateLabel {
                guard let reference = entry[kSecValueRef as String] else { continue }
                let certificate = reference as! SecCertificate
                if let keep, LinkIdentity.der(of: certificate) == keep.leaf { continue }
                SecItemDelete([kSecClass as String: kSecClassCertificate, kSecValueRef as String: certificate,
                               kSecUseDataProtectionKeychain as String: true] as CFDictionary)
            }
        }
        let keys: [String: Any] = [
            kSecClass as String: kSecClassKey,
            kSecAttrLabel as String: Self.keyLabel,
            kSecReturnRef as String: true,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll,
            kSecUseDataProtectionKeychain as String: true,
        ]
        items = nil
        if SecItemCopyMatching(keys as CFDictionary, &items) == errSecSuccess, let found = items as? [[String: Any]] {
            let kept = keep.map { [Self.tag(.device, $0.pairing), Self.tag(.release, $0.pairing)] } ?? []
            for entry in found where entry[kSecAttrLabel as String] as? String == Self.keyLabel {
                guard let reference = entry[kSecValueRef as String], let tag = entry[kSecAttrApplicationTag as String] as? Data,
                      tag.starts(with: Data("moon.Threshold.link.".utf8)), !kept.contains(tag)
                else { continue }
                SecItemDelete([kSecClass as String: kSecClassKey, kSecValueRef as String: reference,
                               kSecUseDataProtectionKeychain as String: true] as CFDictionary)
            }
        }
    }
}
