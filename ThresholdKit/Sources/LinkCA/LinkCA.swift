// The Mac's certificate authority for the link. Ported from reachd's `ClusterCA`
// (angelsbrood/Reach b36e9e2), with its key in the Secure Enclave rather than a file.

import CryptoKit
import Foundation
import Link
import Security
import X509

public enum LinkCAError: Error, Sendable, CustomStringConvertible {
    case key(String)
    case keychain(String, OSStatus)
    case openssl(Int32)

    public var description: String {
        switch self {
        case .key(let detail): "the key didn't work: \(detail)"
        case .keychain(let what, let status):
            "the Keychain refused \(what): \((SecCopyErrorMessageString(status, nil) as String?) ?? "") (\(status))"
        case .openssl(let status): "/usr/bin/openssl pkcs12 exited \(status)"
        }
    }
}

/// Threshold's own CA: P-256, path length 0, signing only the Mac's listener leaf and the
/// phones' leaves. Only the Mac holds it.
public struct LinkCA: Sendable {
    public let certificate: Certificate
    private let key: Certificate.PrivateKey

    public init(certificate: Certificate, key: Certificate.PrivateKey) {
        self.certificate = certificate
        self.key = key
    }

    /// A new self-signed CA over `key`.
    public static func create(key: Certificate.PrivateKey, commonName: String = "Threshold", years: Int = 10, now: Date = Date()) throws -> LinkCA {
        let subject = try DistinguishedName { CommonName(commonName) }
        let certificate = try Certificate(
            version: .v3,
            serialNumber: Certificate.SerialNumber(),
            publicKey: key.publicKey,
            notValidBefore: now.addingTimeInterval(-3600),
            notValidAfter: now.addingTimeInterval(TimeInterval(years) * 365 * 86400),
            issuer: subject,
            subject: subject,
            signatureAlgorithm: .ecdsaWithSHA256,
            extensions: try Certificate.Extensions {
                Critical(BasicConstraints.isCertificateAuthority(maxPathLength: 0))
                Critical(KeyUsage(keyCertSign: true))
            },
            issuerPrivateKey: key
        )
        return LinkCA(certificate: certificate, key: key)
    }

    public var der: Data {
        get throws { try Self.der(certificate) }
    }

    /// The hash the TXT record and `HelloAck` carry.
    public var hash: String {
        get throws { LinkWire.caHash(der: try der) }
    }

    public func secCertificate() throws -> SecCertificate {
        try LinkIdentity.certificate(der: der)
    }

    /// Whether `key` is this CA's key.
    public func isKey(_ publicKey: Certificate.PublicKey) -> Bool {
        certificate.publicKey == publicKey
    }

    // MARK: - Leaves

    public enum Role: Sendable, Equatable {
        /// The Mac's listener.
        case server
        /// A phone, named by a random identifier: `threshold://device/<uuid>`.
        case client(device: UUID)
    }

    /// Issues a leaf for `publicKey`. The listener's lasts 30 days and is reissued within a
    /// day of its end; a phone's lasts a year.
    public func issue(_ role: Role, publicKey: Certificate.PublicKey, validFor: TimeInterval? = nil, now: Date = Date()) throws -> Certificate {
        let (commonName, usage, uri, defaultDays): (String, ExtendedKeyUsage.Usage, String, Double) = switch role {
        case .server: ("Threshold for macOS", .serverAuth, "threshold://mac", 30)
        case .client(let device): ("Threshold for iPhone", .clientAuth, "threshold://device/\(device.uuidString.lowercased())", 365)
        }
        return try Certificate(
            version: .v3,
            serialNumber: Certificate.SerialNumber(),
            publicKey: publicKey,
            notValidBefore: now.addingTimeInterval(-3600),
            notValidAfter: now.addingTimeInterval(validFor ?? defaultDays * 86400),
            issuer: certificate.subject,
            subject: try DistinguishedName { CommonName(commonName) },
            signatureAlgorithm: .ecdsaWithSHA256,
            extensions: try Certificate.Extensions {
                Critical(KeyUsage(digitalSignature: true))
                try ExtendedKeyUsage([usage])
                SubjectAlternativeNames([.uniformResourceIdentifier(uri)])
            },
            issuerPrivateKey: key
        )
    }

    /// Whether `leaf` is this CA's and has more than `renewWithin` left.
    public func stillGood(_ leaf: Certificate, renewWithin: TimeInterval = 86400, now: Date = Date()) -> Bool {
        leaf.issuer == certificate.subject
            && certificate.publicKey.isValidSignature(leaf.signature, for: leaf)
            && leaf.notValidAfter.timeIntervalSince(now) > renewWithin
            && leaf.notValidBefore <= now
    }

    /// A phone's leaf for its device key (X9.63), as the pairing ceremony grants it: DER.
    public func grant(device id: UUID, publicKeyX963 x963: Data, now: Date = Date()) throws -> Data {
        try Self.der(issue(.client(device: id), publicKey: Certificate.PublicKey(P256.Signing.PublicKey(x963Representation: x963)), now: now))
    }

    public static func der(_ certificate: Certificate) throws -> Data {
        Data(try certificate.serializeAsPEM().derBytes)
    }

    /// The X9.63 public key of a `SecKey`, as a certificate's public key.
    public static func publicKey(of key: SecKey) throws -> Certificate.PublicKey {
        guard let publicKey = SecKeyCopyPublicKey(key) else { throw LinkCAError.key("it has no public key") }
        var error: Unmanaged<CFError>?
        guard let x963 = SecKeyCopyExternalRepresentation(publicKey, &error) as Data? else {
            throw LinkCAError.key("its public key won't export: \(error.map { "\($0.takeRetainedValue())" } ?? "")")
        }
        return Certificate.PublicKey(try P256.Signing.PublicKey(x963Representation: x963))
    }
}

// MARK: - Software keys, for tests and the development server

/// P-256 keys that survive the PKCS#12 round trip through `/usr/bin/openssl` (LibreSSL),
/// which drops a private scalar's leading zero byte: one key in 256, which then imports as
/// nothing (Reach's `SigningKey`).
public enum SoftwareKey {
    public static func mint() -> P256.Signing.PrivateKey {
        while true {
            let key = P256.Signing.PrivateKey()
            if key.rawRepresentation.first != 0 { return key }
        }
    }
}

public enum PKCS12 {
    /// An archive of `certificate` and `key`, written by `/usr/bin/openssl` with its
    /// defaults (LibreSSL's other ciphers make archives macOS refuses). The key passes
    /// through a private temporary folder, removed after.
    public static func export(certificate: Certificate, key: P256.Signing.PrivateKey, passphrase: String) throws -> Data {
        let folder = FileManager.default.temporaryDirectory.appending(path: "threshold-p12-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: folder) }
        let keyURL = folder.appending(path: "key.pem")
        let certificateURL = folder.appending(path: "certificate.pem")
        let archiveURL = folder.appending(path: "identity.p12")
        try key.pemRepresentation.write(to: keyURL, atomically: true, encoding: .utf8)
        try certificate.serializeAsPEM().pemString.write(to: certificateURL, atomically: true, encoding: .utf8)
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/openssl")
        process.arguments = ["pkcs12", "-export", "-inkey", keyURL.path, "-in", certificateURL.path,
                             "-out", archiveURL.path, "-passout", "pass:\(passphrase)"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw LinkCAError.openssl(process.terminationStatus) }
        return try Data(contentsOf: archiveURL)
    }
}

/// A CA whose key is software, for tests and `threshold-dev link serve --test`. Never the
/// apps'.
public struct TestCA: Sendable {
    public static let passphrase = "threshold-test"
    public let ca: LinkCA

    public init(commonName: String = "Threshold test", now: Date = Date()) throws {
        ca = try LinkCA.create(key: Certificate.PrivateKey(SoftwareKey.mint()), commonName: commonName, now: now)
    }

    /// A leaf for `role` with a fresh software key, as PKCS#12.
    public func pkcs12(_ role: LinkCA.Role, validFor: TimeInterval? = nil, now: Date = Date()) throws -> Data {
        let key = SoftwareKey.mint()
        let leaf = try ca.issue(role, publicKey: Certificate.PublicKey(key.publicKey), validFor: validFor, now: now)
        return try PKCS12.export(certificate: leaf, key: key, passphrase: Self.passphrase)
    }

    public func identity(_ role: LinkCA.Role, validFor: TimeInterval? = nil, now: Date = Date()) throws -> SecIdentity {
        try LinkIdentity.identity(pkcs12: pkcs12(role, validFor: validFor, now: now), passphrase: Self.passphrase)
    }
}
