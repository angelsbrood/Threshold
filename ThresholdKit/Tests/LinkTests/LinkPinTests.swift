import Foundation
import Link
import LinkCA
import Network
import Security
import Testing
import X509

/// The pin on its own: `LinkTLS.verify`, which both ends' verify blocks call, judging chains
/// without a network.
struct LinkPinTests {
    let test: TestCA
    let anchor: SecCertificate

    init() throws {
        test = try TestCA()
        anchor = try test.ca.secCertificate()
    }

    func trust(_ certificates: [SecCertificate]) throws -> SecTrust {
        var trust: SecTrust?
        let status = SecTrustCreateWithCertificates(certificates as CFArray, SecPolicyCreateBasicX509(), &trust)
        try #require(status == errSecSuccess)
        return try #require(trust)
    }

    func leaf(_ role: LinkCA.Role, from ca: LinkCA? = nil, validFor: TimeInterval? = nil) throws -> SecCertificate {
        let leaf = try (ca ?? test.ca).issue(role, publicKey: .init(SoftwareKey.mint().publicKey), validFor: validFor)
        return try LinkIdentity.certificate(der: LinkCA.der(leaf))
    }

    @Test func eachSideAcceptsTheOthersLeafFromTheCA() throws {
        #expect(LinkTLS.verify(try trust([leaf(.server)]), anchors: [anchor], verifyingClient: false))
        #expect(LinkTLS.verify(try trust([leaf(.client(device: UUID()))]), anchors: [anchor], verifyingClient: true))
    }

    @Test func aLeafIsJudgedByItsRole() throws {
        #expect(!LinkTLS.verify(try trust([leaf(.client(device: UUID()))]), anchors: [anchor], verifyingClient: false), "a phone's leaf as the listener")
        #expect(!LinkTLS.verify(try trust([leaf(.server)]), anchors: [anchor], verifyingClient: true), "the listener's leaf as a phone")
    }

    @Test func anotherCAsLeafIsRefused() throws {
        let other = try TestCA().ca
        #expect(!LinkTLS.verify(try trust([leaf(.server, from: other)]), anchors: [anchor], verifyingClient: false))
        #expect(!LinkTLS.verify(try trust([leaf(.client(device: UUID()), from: other)]), anchors: [anchor], verifyingClient: true))
    }

    @Test func noAnchorsRefuseEverything() throws {
        #expect(!LinkTLS.verify(try trust([leaf(.server)]), anchors: [], verifyingClient: false))
    }

    @Test func anExpiredLeafIsRefused() throws {
        #expect(!LinkTLS.verify(try trust([leaf(.server, validFor: -60)]), anchors: [anchor], verifyingClient: false))
    }

    @Test func aListenerCanBeKeptOffTunnels() throws {
        let identity = try test.identity(.server)
        let options = LinkTLS.serverOptions(identity: identity, clientAnchors: [anchor])
        #expect(LinkTLS.parameters(options, prohibitTunnels: true).prohibitedInterfaceTypes == [.other])
        #expect(LinkTLS.parameters(options).prohibitedInterfaceTypes == nil || LinkTLS.parameters(options).prohibitedInterfaceTypes == [])
    }

    /// The system's own roots are no anchor here: a chain that reaches one is refused.
    @Test func theSystemsRootsAreNotAnchors() throws {
        var roots: CFArray?
        try #require(SecTrustCopyAnchorCertificates(&roots) == errSecSuccess)
        let systemRoots = try #require(roots as? [SecCertificate])
        try #require(!systemRoots.isEmpty)
        // Under the basic X.509 policy a system root on its own is trusted, as the control.
        let control = try trust([systemRoots[0]])
        SecTrustSetPolicies(control, SecPolicyCreateBasicX509())
        #expect(SecTrustEvaluateWithError(control, nil), "the control: a system root is trusted by default")
        let accepted = systemRoots.prefix(8).filter { root in
            (try? trust([root])).map { LinkTLS.verify($0, anchors: [anchor], verifyingClient: false) || LinkTLS.verify($0, anchors: [anchor], verifyingClient: true) } ?? false
        }
        #expect(accepted.isEmpty, "\(accepted.count) system roots were accepted")
    }
}
