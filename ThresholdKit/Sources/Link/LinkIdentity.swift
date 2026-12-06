import Foundation
import Security

public enum LinkIdentityError: Error, Sendable, Equatable, CustomStringConvertible {
    case notACertificate
    case pkcs12(OSStatus)
    /// `SecPKCS12Import` succeeded and returned nothing: a private scalar that lost its
    /// leading zero on the way into the archive (Reach's `SigningKey`).
    case pkcs12Empty
    case keychain(OSStatus)
    case noIdentity

    public var description: String {
        switch self {
        case .notACertificate: "the bytes aren't a certificate"
        case .pkcs12(let status): "the PKCS#12 archive didn't import: \(LinkIdentity.name(status))"
        case .pkcs12Empty: "the PKCS#12 archive imported as nothing: its key's scalar was one byte short"
        case .keychain(let status): "the Keychain refused: \(LinkIdentity.name(status))"
        case .noIdentity: "the Keychain holds no identity for that key"
        }
    }
}

/// Identities and certificates for the link's TLS.
public enum LinkIdentity {
    /// Imports a PKCS#12 archive into memory only. Without `kSecImportToMemoryOnly`, macOS
    /// also writes the key into the login keychain, where an unsigned tool can't use it
    /// without a password prompt (Reach, `IdentityStore`). For tests and the development
    /// server; the apps keep their identities in the data-protection Keychain.
    public static func identity(pkcs12: Data, passphrase: String) throws -> SecIdentity {
        var items: CFArray?
        let options: [String: Any] = [
            kSecImportExportPassphrase as String: passphrase,
            kSecImportToMemoryOnly as String: true,
        ]
        let status = lock.withLock { SecPKCS12Import(pkcs12 as CFData, options as CFDictionary, &items) }
        guard status == errSecSuccess else { throw LinkIdentityError.pkcs12(status) }
        guard let first = (items as? [[String: Any]])?.first else { throw LinkIdentityError.pkcs12Empty }
        guard let identity = first[kSecImportItemIdentity as String] else { throw LinkIdentityError.noIdentity }
        return identity as! SecIdentity
    }

    public static func certificate(der: Data) throws -> SecCertificate {
        guard let certificate = SecCertificateCreateWithData(nil, der as CFData) else { throw LinkIdentityError.notACertificate }
        return certificate
    }

    public static func der(of certificate: SecCertificate) -> Data {
        SecCertificateCopyData(certificate) as Data
    }

    /// The identity's own certificate, as DER.
    public static func leafDER(of identity: SecIdentity) -> Data? {
        var certificate: SecCertificate?
        guard SecIdentityCopyCertificate(identity, &certificate) == errSecSuccess, let certificate else { return nil }
        return der(of: certificate)
    }

    /// The Security framework doesn't tolerate concurrent imports in one process (Reach's
    /// `KeychainLock`); two at once can return an empty list from good material.
    static let lock = NSRecursiveLock()

    static func name(_ status: OSStatus) -> String {
        (SecCopyErrorMessageString(status, nil) as String?).map { "\($0) (\(status))" } ?? "OSStatus \(status)"
    }
}
