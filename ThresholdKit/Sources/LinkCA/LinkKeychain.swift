import Foundation
import Link
@preconcurrency import Security
import X509

/// Threshold for macOS's CA and listener identity, in the data-protection Keychain under the
/// app's own access group. Both keys are made in the Secure Enclave and never leave it. The
/// CA's certificate is kept beside its key; the listener's leaf is a certificate item, so the
/// Keychain pairs it with its key as an identity.
///
/// Every query names the data-protection Keychain and the group, so nothing here can reach
/// the login keychain, whose label matching isn't a filter (Reach deleted a signing key that
/// way). Deletes are by reference, after the label is checked here.
public struct LinkKeychain: Sendable {
    public let accessGroup: String

    static let caKeyTag = Data("moon.Threshold.link.ca-key".utf8)
    static let serverKeyTag = Data("moon.Threshold.link.server-key".utf8)
    static let service = "moon.Threshold.link"
    static let caAccount = "ca-certificate"
    static let serverLabel = "Threshold link server"

    public init(accessGroup: String) {
        self.accessGroup = accessGroup
    }

    public struct Loaded: Sendable {
        public let ca: LinkCA
        public let server: SecIdentity
        /// What happened at this load: "created", "loaded", "leaf renewed".
        public let notes: [String]
    }

    /// The CA (made at the first launch) and a listener leaf with more than a day left.
    public func loadOrCreate(now: Date = Date()) throws -> Loaded {
        var notes: [String] = []
        let caKey: SecKey
        if let existing = try findKey(tag: Self.caKeyTag) {
            caKey = existing
        } else {
            caKey = try makeEnclaveKey(tag: Self.caKeyTag, label: "Threshold link CA")
            notes.append("CA key created in the Secure Enclave")
        }
        let signer = try Certificate.PrivateKey(caKey)

        let ca: LinkCA
        if let der = try readCACertificate(), let certificate = try? Certificate(derEncoded: Array(der)), certificate.publicKey == signer.publicKey {
            ca = LinkCA(certificate: certificate, key: signer)
        } else {
            ca = try LinkCA.create(key: signer, now: now)
            try writeCACertificate(try ca.der)
            notes.append("CA certificate created")
        }

        let serverKey: SecKey
        if let existing = try findKey(tag: Self.serverKeyTag) {
            serverKey = existing
        } else {
            serverKey = try makeEnclaveKey(tag: Self.serverKeyTag, label: Self.serverLabel)
            notes.append("listener key created in the Secure Enclave")
        }
        let serverPublicKey = try LinkCA.publicKey(of: serverKey)

        if let (identity, leaf) = try findServerIdentity(), leaf.publicKey == serverPublicKey, ca.stillGood(leaf, now: now) {
            return Loaded(ca: ca, server: identity, notes: notes + ["loaded"])
        }
        let leaf = try ca.issue(.server, publicKey: serverPublicKey, now: now)
        try replaceServerCertificate(LinkCA.der(leaf))
        guard let (identity, _) = try findServerIdentity() else {
            throw LinkCAError.keychain("the listener's identity (its leaf didn't pair with its key)", errSecItemNotFound)
        }
        return Loaded(ca: ca, server: identity, notes: notes + ["listener leaf issued, valid until \(leaf.notValidAfter.formatted(.iso8601))"])
    }

    // MARK: - Keys

    private var scope: [String: Any] {
        [kSecUseDataProtectionKeychain as String: true, kSecAttrAccessGroup as String: accessGroup]
    }

    private func findKey(tag: Data) throws -> SecKey? {
        var query = scope
        query[kSecClass as String] = kSecClassKey
        query[kSecAttrKeyClass as String] = kSecAttrKeyClassPrivate
        query[kSecAttrApplicationTag as String] = tag
        query[kSecReturnRef as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let item, CFGetTypeID(item) == SecKeyGetTypeID() else { throw LinkCAError.keychain("a key lookup", status) }
        return (item as! SecKey)
    }

    private func makeEnclaveKey(tag: Data, label: String) throws -> SecKey {
        var error: Unmanaged<CFError>?
        guard let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly, .privateKeyUsage, &error) else {
            throw LinkCAError.key("no access control: \(error.map { "\($0.takeRetainedValue())" } ?? "")")
        }
        var attributes = scope
        attributes[kSecAttrKeyType as String] = kSecAttrKeyTypeECSECPrimeRandom
        attributes[kSecAttrKeySizeInBits as String] = 256
        attributes[kSecAttrTokenID as String] = kSecAttrTokenIDSecureEnclave
        attributes[kSecPrivateKeyAttrs as String] = [
            kSecAttrIsPermanent as String: true,
            kSecAttrApplicationTag as String: tag,
            kSecAttrLabel as String: label,
            kSecAttrAccessControl as String: access,
        ] as [String: Any]
        guard let key = SecKeyCreateRandomKey(attributes as CFDictionary, &error) else {
            throw LinkCAError.key("the Secure Enclave didn't make it: \(error.map { "\($0.takeRetainedValue())" } ?? "")")
        }
        return key
    }

    // MARK: - The CA's certificate

    private var caItem: [String: Any] {
        var item = scope
        item[kSecClass as String] = kSecClassGenericPassword
        item[kSecAttrService as String] = Self.service
        item[kSecAttrAccount as String] = Self.caAccount
        return item
    }

    private func readCACertificate() throws -> Data? {
        var query = caItem
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw LinkCAError.keychain("the CA certificate's lookup", status) }
        return item as? Data
    }

    private func writeCACertificate(_ der: Data) throws {
        let update = SecItemUpdate(caItem as CFDictionary, [kSecValueData as String: der] as CFDictionary)
        if update == errSecSuccess { return }
        guard update == errSecItemNotFound else { throw LinkCAError.keychain("the CA certificate's update", update) }
        var add = caItem
        add[kSecValueData as String] = der
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(add as CFDictionary, nil)
        guard status == errSecSuccess else { throw LinkCAError.keychain("the CA certificate", status) }
    }

    // MARK: - The listener's leaf

    /// Every item of `itemClass` labelled exactly `serverLabel`, with its attributes.
    private func labelled(_ itemClass: CFString) throws -> [[String: Any]] {
        var query = scope
        query[kSecClass as String] = itemClass
        query[kSecAttrLabel as String] = Self.serverLabel
        query[kSecReturnRef as String] = true
        query[kSecReturnAttributes as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitAll
        var items: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &items)
        if status == errSecItemNotFound { return [] }
        guard status == errSecSuccess, let found = items as? [[String: Any]] else { throw LinkCAError.keychain("a lookup by label", status) }
        return found.filter { $0[kSecAttrLabel as String] as? String == Self.serverLabel }
    }

    private func findServerIdentity() throws -> (SecIdentity, Certificate)? {
        for entry in try labelled(kSecClassIdentity) {
            guard let reference = entry[kSecValueRef as String], CFGetTypeID(reference as CFTypeRef) == SecIdentityGetTypeID() else { continue }
            let identity = reference as! SecIdentity
            if let der = LinkIdentity.leafDER(of: identity), let leaf = try? Certificate(derEncoded: Array(der)) {
                return (identity, leaf)
            }
        }
        return nil
    }

    private func replaceServerCertificate(_ der: Data) throws {
        for entry in try labelled(kSecClassCertificate) {
            guard let reference = entry[kSecValueRef as String] else { continue }
            var delete = scope
            delete[kSecClass as String] = kSecClassCertificate
            delete[kSecValueRef as String] = reference
            SecItemDelete(delete as CFDictionary)
        }
        var add = scope
        add[kSecClass as String] = kSecClassCertificate
        add[kSecValueRef as String] = try LinkIdentity.certificate(der: der)
        add[kSecAttrLabel as String] = Self.serverLabel
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(add as CFDictionary, nil)
        guard status == errSecSuccess else { throw LinkCAError.keychain("the listener's leaf", status) }
    }
}
