import Foundation
import Network
import Security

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
    /// accepts one only if it chains to `clientAnchors`.
    public static func serverOptions(
        alpn: String = LinkWire.alpn,
        identity: SecIdentity,
        clientAnchors: [SecCertificate],
        idleMilliseconds: Int = 30_000
    ) -> NWProtocolQUIC.Options {
        let options = NWProtocolQUIC.Options(alpn: [alpn])
        let sec = options.securityProtocolOptions
        sec_protocol_options_set_local_identity(sec, sec_identity_create(identity)!)
        sec_protocol_options_set_peer_authentication_required(sec, true)
        installVerifyBlock(sec, anchors: clientAnchors, verifyingClient: true)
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
        installVerifyBlock(sec, anchors: serverAnchors, verifyingClient: false)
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

    private static func installVerifyBlock(_ sec: sec_protocol_options_t, anchors: [SecCertificate], verifyingClient: Bool) {
        sec_protocol_options_set_verify_block(sec, { _, trustRef, complete in
            let trust = sec_trust_copy_ref(trustRef).takeRetainedValue()
            complete(verify(trust, anchors: anchors, verifyingClient: verifyingClient))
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
