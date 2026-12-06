import Foundation
import Link
import LinkCA
import os
import Security

/// The link's listener, started at every launch (the person, 2026-12-05). The CA and the
/// listener's leaf live in the data-protection Keychain, their keys in the Secure Enclave.
/// With no phone paired, no client holds a certificate from the CA, so TLS refuses every one.
@MainActor
final class LinkService {
    private let log = Logger(subsystem: "moon.Threshold.mac", category: "link")
    private var host: LinkHost?
    private var leaf: Data?
    private var renewal: Task<Void, Never>?

    /// `~/Library/Application Support/Threshold/link/link.jsonl`.
    static var logURL: URL {
        URL.applicationSupportDirectory.appending(path: "Threshold/link/link.jsonl")
    }

    func start() async {
        await open()
        // The leaf lasts 30 days and is reissued within a day of its end; the app may run
        // longer than that, so it looks twice a day.
        renewal = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(12 * 3600))
                await self?.open()
            }
        }
    }

    /// Loads the CA and the leaf (making or renewing them as needed), and starts the
    /// listener unless it's already serving that leaf.
    private func open() async {
        do {
            guard let group = Self.accessGroup else {
                log.error("link: no keychain access group in the entitlements; not listening")
                return
            }
            let loaded = try LinkKeychain(accessGroup: group).loadOrCreate()
            let leaf = LinkIdentity.leafDER(of: loaded.server)
            guard host == nil || leaf != self.leaf else { return }
            host?.stop()
            let hash = try loaded.ca.hash
            let host = LinkHost(identity: loaded.server, clientAnchors: [try loaded.ca.secCertificate()], caHash: hash, log: LinkLog(url: Self.logURL))
            let name = LinkWire.serviceName(caHash: hash)
            let port = try await host.start(port: LinkWire.port, prohibitTunnels: true, advertise: .init(name: name))
            self.host = host
            self.leaf = leaf
            log.notice("link: listening on udp/\(port) as \"\(name, privacy: .public)\" (\(loaded.notes.joined(separator: "; "), privacy: .public))")
        } catch {
            log.error("link: not listening: \(String(describing: error), privacy: .public)")
        }
    }

    func stop() {
        renewal?.cancel()
        renewal = nil
        host?.stop()
        host = nil
        log.notice("link: stopped")
    }

    /// The app's keychain access group, as its entitlements name it.
    static var accessGroup: String? {
        guard let task = SecTaskCreateFromSelf(nil),
              let groups = SecTaskCopyValueForEntitlement(task, "keychain-access-groups" as CFString, nil) as? [String]
        else { return nil }
        return groups.first { $0.hasSuffix(".moon.Threshold.mac") }
    }
}
