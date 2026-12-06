import Fields
import Foundation
import LocalAuthentication
import Link
import Network
import Observation
import os
@preconcurrency import Security
import UIKit

/// The phone's link to its Mac: pairing (work item 4) and, while the app is open, the
/// standing connection (item 3's `LinkConnection`), with the identity the Mac granted. Each
/// session is served by the phone's desk (item 5), and the Mac's asks are answered here with
/// the vault's values and the release key's signature (item 6).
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
    /// The Mac's open asks, soonest to expire first. The release sheet shows the first.
    private(set) var asks: [LinkWire.AuthorizationAsk] = [] {
        didSet {
            guard review?.id != asks.first?.request else { return }
            review?.finish()
            review = asks.first.map { ReleaseReview(ask: $0, link: self) }
        }
    }
    /// The first ask's review, which the release sheet shows.
    private(set) var review: ReleaseReview?
    /// The cards the Mac sent, by task: an ask's sheet takes its task's text from them. The
    /// card list is work item 7's.
    private(set) var cards: [UUID: LinkWire.Card] = [:]
    /// Each ask the Mac closed before it was answered here, and why.
    private(set) var withdrawn: [UUID: LinkWire.WithdrawnBecause] = [:]
    /// The last release the Mac cleared, with how long it held the values.
    private(set) var cleared: LinkWire.ReleaseCleared?
    /// The fields the vault holds, which `Hello` names. No value is read to list them.
    private(set) var vaultFields: [AutofillField] = []
    /// The APNs device token, which `Hello` carries so the Mac can push an ask. A new one
    /// starts the connection again, so the Mac has it.
    var pushToken: Data? {
        didSet {
            guard pushToken != oldValue, connection != nil else { return }
            connect()
        }
    }

    @ObservationIgnored private let keychain = PhoneKeychain()
    @ObservationIgnored private let vault = Vault()
    @ObservationIgnored private let desk = PhoneDesk()
    @ObservationIgnored private var connection: LinkConnection?
    @ObservationIgnored private var watching: Task<Void, Never>?
    @ObservationIgnored private var reading: Task<Void, Never>?
    @ObservationIgnored private let log = Logger(subsystem: "moon.Threshold", category: "link")

    var isPaired: Bool { mac != nil }

    /// Loads the paired Mac, if there is one, and seeds the vault if it's empty.
    init() {
        do {
            mac = try keychain.pairedMac()
        } catch {
            log.error("link: the paired Mac's record can't be read: \(String(describing: error), privacy: .public)")
            mac = nil
        }
        status = mac == nil ? .unpaired : .connecting
        do {
            vaultFields = try vault.seedIfEmpty()
        } catch {
            log.error("vault: \(String(describing: error), privacy: .public)")
        }
        let events = desk.events
        reading = Task { [weak self] in
            for await event in events {
                self?.take(event)
            }
        }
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
            // A new face makes the vault's items unreadable as it does the old release key,
            // and pairing again is the remedy for both: the synthetic profile is seeded anew.
            vault.empty()
            vaultFields = (try? vault.seedIfEmpty()) ?? []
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
            client: "Threshold for iPhone",
            fields: vaultFields,
            push: pushToken)
        self.connection = connection
        let desk = desk
        watching = Task { [weak self] in
            for await event in connection.events {
                guard let self else { return }
                switch event {
                case .connected(let session):
                    // The desk serves the session until it ends; the Mac sends its open asks again.
                    Task { await desk.serve(session) }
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

    // MARK: - Asks

    private func take(_ event: PhoneDesk.Event) {
        switch event {
        case .ask(let ask):
            asks.removeAll { $0.request == ask.request }
            asks.append(ask)
            asks.sort { $0.expires < $1.expires }
            log.notice("ask: the Mac asks for \(ask.fields.count) field(s)")
        case .withdrawn(let request, let because):
            asks.removeAll { $0.request == request }
            withdrawn[request] = because
            log.notice("ask: withdrawn (\(because.rawValue, privacy: .public))")
        case .cleared(let release):
            cleared = release
            log.notice("ask: the Mac cleared the release after \(release.heldMilliseconds) ms")
        case .card(let card):
            cards[card.id] = card
        case .accepted:
            break
        }
    }

    /// The task an ask is for, as its card says, if the card holds its text.
    func task(of ask: LinkWire.AuthorizationAsk) -> String? {
        cards[ask.task]?.text
    }

    /// The values `ask` asks for, read from the vault with `context`, which Face ID has
    /// evaluated.
    func values(for ask: LinkWire.AuthorizationAsk, context: LAContext) throws -> [LinkWire.ReleasedValue] {
        try vault.values(for: ask.fields, context: context)
    }

    /// Signs the release of `values` for `ask` with the release key, through `context`
    /// (evaluated by Face ID), and sends it. The signature covers the ask and the approval's
    /// time, never a value (`ReleaseProof`).
    func release(_ ask: LinkWire.AuthorizationAsk, values: [LinkWire.ReleasedValue], context: LAContext) async throws {
        guard let mac, status == .linked else { throw PhoneDesk.DeskError.notConnected }
        let approvedAt = ReleaseProof.truncated(Date())
        let message = ReleaseProof.message(request: ask.request, nonce: ask.nonce, endpoint: ask.endpoint, fields: ask.fields, approvedAt: approvedAt)
        let signature = try keychain.signRelease(message, pairing: mac.pairing, context: context)
        try await desk.release(ask.request, approvedAt: approvedAt, signature: signature, values: values)
        asks.removeAll { $0.request == ask.request }
        log.notice("ask: released \(values.count) value(s)")
    }

    /// Answers `ask` with no. Nothing is read or signed.
    func decline(_ ask: LinkWire.AuthorizationAsk, reason: String) async throws {
        try await desk.decline(ask.request, reason: reason)
        asks.removeAll { $0.request == ask.request }
        log.notice("ask: declined")
    }

    /// Closes `ask`'s sheet: it's past its expiry, and the Mac closes it too.
    func drop(_ ask: LinkWire.AuthorizationAsk) {
        asks.removeAll { $0.request == ask.request }
        withdrawn[ask.request] = .expired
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
