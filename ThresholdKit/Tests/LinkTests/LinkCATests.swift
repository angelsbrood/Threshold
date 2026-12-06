import Foundation
import Link
import LinkCA
import Security
import Testing
import X509

/// The CA's certificates, as the TLS on both ends will judge them.
struct LinkCATests {
    @Test func theCAIsACAWithPathLengthZero() throws {
        let ca = try TestCA().ca
        let certificate = ca.certificate
        #expect(certificate.issuer == certificate.subject)
        #expect(certificate.publicKey.isValidSignature(certificate.signature, for: certificate))
        let constraints = try #require(try certificate.extensions.basicConstraints)
        #expect(constraints == .isCertificateAuthority(maxPathLength: 0))
        #expect(certificate.extensions[oid: .X509ExtensionID.basicConstraints]?.critical == true)
        let usage = try #require(try certificate.extensions.keyUsage)
        #expect(usage.keyCertSign && !usage.digitalSignature)
        #expect(certificate.extensions[oid: .X509ExtensionID.keyUsage]?.critical == true)
        #expect(certificate.notValidAfter.timeIntervalSinceNow > 9 * 365 * 86400)
    }

    @Test func theListenersLeafIsForServersAndLastsThirtyDays() throws {
        let ca = try TestCA().ca
        let key = SoftwareKey.mint()
        let now = Date()
        let leaf = try ca.issue(.server, publicKey: .init(key.publicKey), now: now)
        #expect(try leaf.extensions.extendedKeyUsage == ExtendedKeyUsage([.serverAuth]))
        #expect(try leaf.extensions.subjectAlternativeNames.map(Array.init) == [.uniformResourceIdentifier("threshold://mac")])
        #expect(try leaf.extensions.basicConstraints == nil)
        #expect(abs(leaf.notValidAfter.timeIntervalSince(now) - 30 * 86400) < 2)
        #expect(leaf.issuer == ca.certificate.subject)
    }

    @Test func aPhonesLeafIsForClientsAndNamesOnlyARandomID() throws {
        let ca = try TestCA().ca
        let device = UUID()
        let leaf = try ca.issue(.client(device: device), publicKey: .init(SoftwareKey.mint().publicKey))
        #expect(try leaf.extensions.extendedKeyUsage == ExtendedKeyUsage([.clientAuth]))
        #expect(try leaf.extensions.subjectAlternativeNames.map(Array.init) == [.uniformResourceIdentifier("threshold://device/\(device.uuidString.lowercased())")])
        #expect(leaf.subject.description == "CN=Threshold for iPhone")
    }

    @Test func leavesChainToTheirCAAndNoOther() async throws {
        let ca = try TestCA().ca
        let other = try TestCA(commonName: "Threshold test").ca
        let leaf = try ca.issue(.client(device: UUID()), publicKey: .init(SoftwareKey.mint().publicKey))
        var verifier = Verifier(rootCertificates: CertificateStore([ca.certificate])) { RFC5280Policy() }
        guard case .validCertificate = await verifier.validate(leaf: leaf, intermediates: CertificateStore()) else {
            Issue.record("the leaf didn't chain to its CA")
            return
        }
        var wrong = Verifier(rootCertificates: CertificateStore([other.certificate])) { RFC5280Policy() }
        guard case .couldNotValidate = await wrong.validate(leaf: leaf, intermediates: CertificateStore()) else {
            Issue.record("the leaf chained to another CA with the same name")
            return
        }
    }

    @Test func theListenersLeafIsRenewedWithinADayOfItsEnd() throws {
        let ca = try TestCA().ca
        let other = try TestCA().ca
        let key = Certificate.PublicKey(SoftwareKey.mint().publicKey)
        let now = Date()
        #expect(ca.stillGood(try ca.issue(.server, publicKey: key, validFor: 25 * 3600, now: now), now: now))
        #expect(!ca.stillGood(try ca.issue(.server, publicKey: key, validFor: 23 * 3600, now: now), now: now))
        #expect(!ca.stillGood(try other.issue(.server, publicKey: key, now: now), now: now), "another CA's")
        #expect(!ca.stillGood(try ca.issue(.server, publicKey: key, now: now), now: now.addingTimeInterval(30 * 86400)))
    }

    /// One key in 256 has a leading zero, so 2048 keys meet one all but surely.
    @Test func softwareKeysNeverStartWithZero() {
        for _ in 0..<2048 {
            #expect(SoftwareKey.mint().rawRepresentation.first != 0)
        }
    }

    @Test func aPKCS12ArchiveImportsInMemoryAsTheLeaf() throws {
        let test = try TestCA()
        let archive = try test.pkcs12(.client(device: UUID()))
        let identity = try LinkIdentity.identity(pkcs12: archive, passphrase: TestCA.passphrase)
        let leaf = try Certificate(derEncoded: Array(try #require(LinkIdentity.leafDER(of: identity))))
        #expect(leaf.issuer == test.ca.certificate.subject)
        #expect(throws: LinkIdentityError.self) { try LinkIdentity.identity(pkcs12: archive, passphrase: "wrong") }
    }
}
