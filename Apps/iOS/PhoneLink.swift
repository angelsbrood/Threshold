import Foundation
import Link
import Network
import Observation
import os
@preconcurrency import Security
import UIKit

/// The phone's link to its Mac: pairing (work item 4) and, while the app is open, the
/// standing connection (item 3's `LinkConnection`), with the identity the Mac granted.
@MainActor
@Observable
final class PhoneLink {
    enum Status: Equatable {
        case unpaired
        case connecting
        case linked
        /// Paired, but the connection keeps failing; `reason` is the last failure.
        case unreachable(String)
    }

    enum Pairing: Equatable {
        case idle
        case pairing
        case paired
        case failed(String)
    }

    private(set) var status: Status = .unpaired
    private(set) var pairing: Pairing = .idle
    private(set) var mac: PairedMac?
    /// Debug builds' checks after the last pairing, one line each (`PairingChecks`).
    private(set) var checks: [String] = []

    @ObservationIgnored private let keychain = PhoneKeychain()
    @ObservationIgnored private var connection: LinkConnection?
    @ObservationIgnored private var watching: Task<Void, Never>?
    @ObservationIgnored private let log = Logger(subsystem: "moon.Threshold", category: "link")

    var isPaired: Bool { mac != nil }

    /// Loads the paired Mac, if there is one.
    init() {
        do {
            mac = try keychain.pairedMac()
        } catch {
            log.error("link: the paired Mac's record can't be read: \(String(describing: error), privacy: .public)")
            mac = nil
        }
        status = mac == nil ? .unpaired : .connecting
    }

    /// The app is open: connect to the paired Mac, unless the connection is up already.
    func resume() {
        guard connection == nil else { return }
        connect()
    }

    /// The app is in the background: end the connection until it's open again.
    func pause() {
        watching?.cancel()
        watching = nil
        connection?.stop()
        connection = nil
        if mac != nil { status = .connecting }
    }

    /// Pairs with the Mac whose QR gave `payload`, replacing the Mac paired before. The old
    /// keys and certificate go only once the Mac has confirmed the new pairing.
    func pair(_ payload: PairingPayload) async {
        guard pairing != .pairing else { return }
        pairing = .pairing
        checks = []
        let id = UUID()
        let keychain = keychain
        do {
            let keys = try PhoneKeys.make(for: id)
            let grant = try await LinkPairing.pair(payload, keys: keys, deviceName: UIDevice.current.name) { @Sendable grant in
                // The Mac admits the leaf only once this returns: the identity has to work.
                _ = try keychain.install(leaf: grant.leafDER)
            }
            let previous = mac
            let paired = PairedMac(pairing: id, name: payload.name, ca: payload.ca, caDER: grant.caDER, sport: payload.sport,
                                   addrs: payload.addrs, leaf: grant.leafDER, pairedAt: Date())
            try keychain.keep(paired)
            #if DEBUG
            checks = await PairingChecks.run(paired: paired, previous: previous, keychain: keychain, token: payload.token)
            for line in checks {
                log.notice("pairing check: \(line, privacy: .public)")
            }
            #endif
            keychain.removePairings(except: (id, grant.leafDER))
            mac = paired
            pairing = .paired
            log.notice("link: paired\(previous == nil ? "" : "; the Mac paired before is forgotten", privacy: .public)")
            connect()
        } catch {
            keychain.removePairings(except: mac.map { ($0.pairing, $0.leaf) })
            pairing = .failed("\(error)")
            log.error("link: pairing failed: \(String(describing: error), privacy: .public)")
        }
    }

    func dismissPairing() {
        if pairing != .pairing { pairing = .idle }
    }

    /// Starts the standing connection to the paired Mac, replacing any before.
    private func connect() {
        pause()
        guard let mac else {
            status = .unpaired
            return
        }
        guard let identity = try? keychain.identity(leaf: mac.leaf), let ca = try? LinkIdentity.certificate(der: mac.caDER) else {
            status = .unreachable("this phone's certificate is missing; pair again")
            return
        }
        status = .connecting
        let connection = LinkConnection(
            candidates: { await Self.candidates(mac) },
            parameters: { LinkTLS.parameters(LinkTLS.clientOptions(identity: identity, serverAnchors: [ca])) },
            client: "Threshold for iPhone")
        self.connection = connection
        watching = Task { [weak self] in
            for await event in connection.events {
                guard let self else { return }
                switch event {
                case .connected:
                    status = .linked
                case .lost:
                    status = .connecting
                case .failed(let why):
                    status = .unreachable(why)
                }
            }
        }
        connection.start()
    }

    /// The Mac's Bonjour service, found by its CA's hash, and the addresses the QR named.
    nonisolated static func candidates(_ mac: PairedMac) async -> [NWEndpoint] {
        var endpoints: [NWEndpoint] = []
        if let service = await LinkBrowser.find(caHash: mac.ca, timeout: 3) {
            endpoints.append(service.endpoint)
        }
        if let port = NWEndpoint.Port(rawValue: mac.sport) {
            endpoints += mac.addrs.map { .hostPort(host: .init($0), port: port) }
        }
        return endpoints
    }
}
