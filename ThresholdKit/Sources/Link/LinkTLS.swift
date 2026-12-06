import Foundation
import Network
@preconcurrency import Security

/// The QUIC options both ends use: mutual TLS, pinned to Threshold's own CA. Ported from
/// Reach's `TLSBuilder` (angelsbrood/Reach b36e9e2).
///
/// Each side evaluates the other's chain against the CA alone, under the policy for the
/// other's role, and with no host name: the chain is pinned, not the name. The default
/// policy checks the server-auth usage, which would wrongly refuse every phone's
/// certificate on the Mac's side (Reach's spike S1a).
public enum LinkTLS {
    private static let queue = DispatchQueue(label: "moon.Threshold.link.tls")

    /// The listener's side: it presents `identity`, requires a client certificate, and
    /// accepts one only if it chains to `clientAnchors` and `admits` its leaf's DER. The CA
    /// alone isn't enough: a grant from an abandoned ceremony, or a replaced phone's
    /// certificate, chains to it too.
    public static func serverOptions(
        alpn: String = LinkWire.alpn,
        identity: SecIdentity,
        clientAnchors: [SecCertificate],
        admits: @escaping @Sendable (Data) -> Bool,
        idleMilliseconds: Int = 30_000
    ) -> NWProtocolQUIC.Options {
        let options = NWProtocolQUIC.Options(alpn: [alpn])
        let sec = options.securityProtocolOptions
        sec_protocol_options_set_local_identity(sec, sec_identity_create(identity)!)
        sec_protocol_options_set_peer_authentication_required(sec, true)
        installVerifyBlock(sec) { verifyClient($0, anchors: clientAnchors, admits: admits) }
        tune(options, idleMilliseconds: idleMilliseconds)
        return options
    }

    /// The dialler's side: it accepts the listener only if its chain reaches
    /// `serverAnchors`, and presents `identity` when asked. Without one, the listener
    /// refuses it.
    public static func clientOptions(
        alpn: String = LinkWire.alpn,
        identity: SecIdentity?,
        serverAnchors: [SecCertificate],
        idleMilliseconds: Int = 30_000
    ) -> NWProtocolQUIC.Options {
        let options = NWProtocolQUIC.Options(alpn: [alpn])
        let sec = options.securityProtocolOptions
        if let identity {
            sec_protocol_options_set_challenge_block(sec, { _, complete in
                complete(sec_identity_create(identity))
            }, queue)
        }
        installVerifyBlock(sec) { verify($0, anchors: serverAnchors, verifyingClient: false) }
        tune(options, idleMilliseconds: idleMilliseconds)
        return options
    }

    /// The ceremony's listener: it presents `identity` with the CA in its chain, since the
    /// phone holds only the CA's hash, from the QR. It asks for no client certificate: the
    /// phone has none yet, and the token is the ceremony's authority.
    public static func enrollServerOptions(identity: SecIdentity, ca: SecCertificate, idleMilliseconds: Int = 30_000) -> NWProtocolQUIC.Options {
        let options = NWProtocolQUIC.Options(alpn: [LinkWire.enrollALPN])
        let sec = options.securityProtocolOptions
        sec_protocol_options_set_local_identity(sec, sec_identity_create_with_certificates(identity, [ca] as CFArray)!)
        tune(options, idleMilliseconds: idleMilliseconds)
        return options
    }

    /// The phone's side of the ceremony: it presents nothing, and trusts the listener only if
    /// its chain carries a certificate whose hash is the QR's, which becomes the anchor.
    public static func enrollClientOptions(caHash: String, idleMilliseconds: Int = 30_000) -> NWProtocolQUIC.Options {
        let options = NWProtocolQUIC.Options(alpn: [LinkWire.enrollALPN])
        installVerifyBlock(options.securityProtocolOptions) { verifyPinned($0, caHash: caHash) }
        tune(options, idleMilliseconds: idleMilliseconds)
        return options
    }

    /// The pin. True only if `trust`'s chain reaches one of `anchors`, under the SSL
    /// policy for the peer's role, with no host name and no system anchor.
    public static func verify(_ trust: SecTrust, anchors: [SecCertificate], verifyingClient: Bool) -> Bool {
        guard !anchors.isEmpty else { return false }
        SecTrustSetPolicies(trust, SecPolicyCreateSSL(!verifyingClient, nil))
        SecTrustSetAnchorCertificates(trust, anchors as CFArray)
        SecTrustSetAnchorCertificatesOnly(trust, true)
        return SecTrustEvaluateWithError(trust, nil)
    }

    /// The session listener's pin: the chain reaches `anchors` under the client policy, and
    /// `admits` the leaf.
    public static func verifyClient(_ trust: SecTrust, anchors: [SecCertificate], admits: (Data) -> Bool) -> Bool {
        guard verify(trust, anchors: anchors, verifyingClient: true), let leaf = leafDER(of: trust) else { return false }
        return admits(leaf)
    }

    /// The ceremony's pin: a certificate in the chain whose hash is `caHash` is the only
    /// anchor, under the server policy, with no host name and no system anchor.
    public static func verifyPinned(_ trust: SecTrust, caHash: String) -> Bool {
        guard let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
              let anchor = chain.first(where: { LinkWire.fingerprint(SecCertificateCopyData($0) as Data) == caHash })
        else { return false }
        return verify(trust, anchors: [anchor], verifyingClient: false)
    }

    /// The DER of `trust`'s leaf.
    public static func leafDER(of trust: SecTrust) -> Data? {
        (SecTrustCopyCertificateChain(trust) as? [SecCertificate])?.first.map { SecCertificateCopyData($0) as Data }
    }

    private static func installVerifyBlock(_ sec: sec_protocol_options_t, _ check: @escaping @Sendable (SecTrust) -> Bool) {
        sec_protocol_options_set_verify_block(sec, { _, trustRef, complete in
            complete(check(sec_trust_copy_ref(trustRef).takeRetainedValue()))
        }, queue)
    }

    /// Idle 30 s for sessions, and no multipath handover (Reach's spike S1b).
    private static func tune(_ options: NWProtocolQUIC.Options, idleMilliseconds: Int) {
        options.idleTimeout = idleMilliseconds
        options.direction = .bidirectional
    }

    /// Parameters over `options`. `prohibitTunnels` keeps a listener off `.other`
    /// interfaces (utun: VPNs), so nothing reaches it through one.
    public static func parameters(_ options: NWProtocolQUIC.Options, prohibitTunnels: Bool = false) -> NWParameters {
        let parameters = NWParameters(quic: options)
        if prohibitTunnels {
            parameters.prohibitedInterfaceTypes = [.other]
        }
        return parameters
    }
}
