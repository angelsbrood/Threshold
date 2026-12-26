import AppKit
import Fields
import Foundation
import Link
import LinkCA
import Orchestrator
import os
import Phases
import Scanning
import Security

/// The link's listener, started at every launch (the person, 2026-12-05), and pairing. The CA
/// and the listener's leaf live in the data-protection Keychain, their keys in the Secure
/// Enclave, and the paired phone's record beside them. The listener admits only that phone's
/// leaf, so with none paired, TLS refuses every client.
///
/// Pairing opens a window with the QR. Its token lives only in this process: the ceremony's
/// listener is up only while the window is.
@MainActor
final class LinkService {
    private let log = Logger(subsystem: "moon.Threshold.mac", category: "link")
    private var keychain: LinkKeychain?
    private var loaded: LinkKeychain.Loaded?
    private var host: LinkHost?
    private var leaf: Data?
    private var renewal: Task<Void, Never>?
    private var pairing: Pairing?
    /// A `showPairing` is starting the ceremony; it opens the window when it's up.
    private var openingPairing = false
    /// The paired phone, or nil.
    private(set) var paired: PairedDevice?
    /// The session protocol's Mac side (work items 5 and 6): it outlives the listener, which
    /// a renewed leaf replaces.
    private(set) var desk: LinkDesk?
    /// APNs, once the team's key is in the Keychain (item 6).
    private var push: APNsClient?
    /// Each Live Activity's last push's timestamp: APNs counts in seconds, and the phone keeps
    /// the update with the latest, so a phase that changes twice in a second still lands.
    private var stamps: [Data: Int] = [:]

    /// `~/Library/Application Support/Threshold/link/link.jsonl`.
    static var logURL: URL { LinkLog.standardURL }

    func start() async {
        setUpPush()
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

    /// Loads the CA, the leaf (making or renewing them as needed) and the paired phone, and
    /// starts the listener unless it's already serving that leaf.
    private func open() async {
        do {
            guard let group = Self.accessGroup else {
                log.error("link: no keychain access group in the entitlements; not listening")
                return
            }
            let keychain = LinkKeychain(accessGroup: group)
            let loaded = try keychain.loadOrCreate()
            let paired: PairedDevice?
            do {
                paired = try keychain.pairedDevice()
            } catch {
                log.error("link: the paired phone's record can't be read, so no phone is admitted: \(String(describing: error), privacy: .public)")
                paired = nil
            }
            self.keychain = keychain
            self.loaded = loaded
            self.paired = paired
            let desk = desk ?? makeDesk(fields: paired?.fields ?? [])
            self.desk = desk
            let leaf = LinkIdentity.leafDER(of: loaded.server)
            guard host == nil || leaf != self.leaf else { return }
            host?.stop()
            let hash = try loaded.ca.hash
            let host = LinkHost(identity: loaded.server, clientAnchors: [try loaded.ca.secCertificate()], caHash: hash,
                                admitted: paired.map { [$0.leaf] } ?? [], log: LinkLog(url: Self.logURL), desk: desk)
            let name = LinkWire.serviceName(caHash: hash)
            let port = try await host.start(port: LinkWire.port, prohibitTunnels: true, advertise: .init(name: name))
            self.host = host
            self.leaf = leaf
            log.notice("link: listening on udp/\(port) as \"\(name, privacy: .public)\" (\(loaded.notes.joined(separator: "; "), privacy: .public)); \(paired == nil ? "no iPhone is paired" : "an iPhone is paired", privacy: .public)")
        } catch {
            log.error("link: not listening: \(String(describing: error), privacy: .public)")
        }
    }

    // MARK: - The session protocol

    /// The desk. The phone's tasks run through `TaskRuns`, one at a time, with the Mac's
    /// switches (the seats, L·–·I unless they say otherwise) and the paired phone's Face ID
    /// (work item 7); the Mac's own (its development switch) run through `LinkDesk.perform`, in
    /// the same line.
    private func makeDesk(fields: [AutofillField]) -> LinkDesk {
        LinkDesk(fields: fields, notify: { [weak self] notice in
            Task { @MainActor in self?.notice(notice) }
        }, runner: { [weak self] run in
            await self?.runPhoneTask(run)
        })
    }

    /// A task from the iPhone, in `runs/<stamp>-phone-<seats>`.
    private func runPhoneTask(_ run: LinkDesk.Run) async {
        let log = Logger(subsystem: "moon.Threshold.mac", category: "run")
        RoomCheck.echo = { line in log.notice("\(line, privacy: .public)") }
        log.notice("task from the iPhone (\(run.task.source.rawValue, privacy: .public)): it runs when its turn comes")
        let notes = [
            "started by: the paired iPhone (\(run.task.source == .intent ? "the App Intent" : "typed"))",
            "authorizer: the paired iPhone (Face ID)",
        ]
        _ = await TaskRuns.onPhone(run, turn: { try TaskRuns.phoneTurn() }, notes: notes, releaseKey: { [weak self] in self?.paired?.releasePub }, log: log)
    }

    private func notice(_ notice: LinkDesk.Notice) {
        switch notice {
        case .greeted(let fields, let token):
            guard var device = paired, let keychain, device.fields != fields || (token != nil && device.push != token) else { return }
            device.fields = fields
            if let token { device.push = token }
            do {
                try keychain.keepPairedDevice(device)
                paired = device
                log.notice("link: the iPhone's vault answers \(fields.count) field(s)\(token == nil ? "" : "; its push token is kept", privacy: .public)")
            } catch {
                log.error("link: the iPhone's record couldn't be updated: \(String(describing: error), privacy: .public)")
            }
        case .asked(let ask):
            send(PushSummary.payload(for: ask), for: "an ask", request: ask.request, expires: ask.expires, task: ask.task, kind: .authorization)
        case .questioned(let question):
            send(PushSummary.payload(for: question), for: "a question", request: question.request, expires: question.expires,
                 task: question.task, kind: .question)
        case .granting(let grant):
            // A grant asks the person something: its alert is a question's (milestone 6).
            send(PushSummary.payload(for: grant), for: "a grant", request: grant.request, expires: grant.expires, task: grant.task, kind: .question)
        case .choosing(let choice):
            // A choice asks the person something too: a question's alert, no option's words (milestone 7, A5).
            send(PushSummary.payload(for: choice), for: "a choice", request: choice.request, expires: choice.expires, task: choice.task, kind: .question)
        case .boxes(let ask):
            // So does what a site's form needs: a question's alert, none of the site's words (milestone 9).
            send(PushSummary.payload(for: ask), for: "a site's question", request: ask.request, expires: ask.expires, task: ask.task, kind: .question)
        case .phase(let task, let token, let state):
            show(state, on: token, task: task)
        }
    }

    /// Task `task`'s phase, on its Live Activity (milestone 6, item 7): the phase alone
    /// (`ActivityPush`), at once when the person is needed or the task ended, else when the
    /// phone's power allows. When the person is needed, it carries the alert, and the footprint
    /// records Apple's notice of it beside the progress.
    private func show(_ state: TaskActivityState, on token: Data, task: UUID) {
        guard let push else { return }
        let stamp = max(Int(Date().timeIntervalSince1970), (stamps[token] ?? 0) + 1)
        stamps[token] = stamp
        guard let payload = ActivityPush.payload(state, now: Date(timeIntervalSince1970: TimeInterval(stamp))) else {
            log.error("push: no Live Activity update: the tripwire refused it")
            return
        }
        let urgent = state.phase.needsYou || state.phase.isFinal
        let alert: Footprint.Push? = switch state.phase {
        case .faceID: .authorization
        case .question: .question
        default: nil
        }
        let log = log
        Task {
            do {
                try await push.send(payload, to: token, as: .liveActivity(urgent: urgent), expires: Date().addingTimeInterval(3600))
                log.notice("push: the Live Activity shows \(state.phase.rawValue, privacy: .public)\(alert == nil ? "" : ", with its alert", privacy: .public)")
                await MainActor.run {
                    TaskRuns.pushed(.progress, for: task)
                    if let alert { TaskRuns.pushed(alert, for: task) }
                }
            } catch {
                log.error("push: no Live Activity update: \(String(describing: error), privacy: .public)")
            }
        }
    }

    /// An ask's or a draw question's alert, through APNs, so the phone hears of it with the app
    /// closed. It says what kind of request waits and nothing of it (`PushSummary`); nil is a
    /// payload the tripwire refused. `what` names the kind, for the log.
    private func send(_ payload: Data?, for what: String, request: UUID, expires: Date, task: UUID, kind: Footprint.Push) {
        guard let push else {
            log.notice("push: none sent for \(what, privacy: .public): no APNs key")
            return
        }
        guard let token = paired?.push else {
            log.notice("push: none sent for \(what, privacy: .public): the iPhone hasn't sent a push token")
            return
        }
        guard let payload else {
            log.error("push: none sent for \(what, privacy: .public): the tripwire refused it")
            return
        }
        let log = log
        let started = ContinuousClock.now
        Task {
            do {
                try await push.send(payload, to: token, collapse: request.uuidString, expires: expires)
                log.notice("push: sent for \(what, privacy: .public); APNs took it in \(ContinuousClock.now - started, privacy: .public)")
                await MainActor.run { TaskRuns.pushed(kind, for: task) }
            } catch {
                log.error("push: not sent: \(String(describing: error), privacy: .public)")
            }
        }
    }

    /// The team's APNs key: from the Keychain, or, the first time, from the `AuthKey_<key ID>.p8`
    /// file in Application Support/Threshold/apns, copied into the Keychain (the person,
    /// 2026-12-05). The file stays, for the person to move to safe storage, since Apple lets a
    /// key be downloaded only once. Nothing about the key is logged.
    private func setUpPush() {
        guard let group = Self.accessGroup else { return }
        let keychain = LinkKeychain(accessGroup: group)
        do {
            var stored = try keychain.apnsKey()
            if stored == nil, let file = Self.apnsKeyFile() {
                let read = try APNsClient.readKeyFile(file)
                try keychain.keepAPNsKey(read.key, keyID: read.keyID)
                stored = read
                log.notice("push: the APNs key was copied into the Keychain; its file can be moved to safe storage now")
            }
            guard let stored else {
                log.notice("push: no APNs key, so an ask reaches the iPhone only while Threshold is open there")
                return
            }
            guard let team = Self.teamID else {
                log.error("push: the team's id isn't in the entitlements; no push")
                return
            }
            push = APNsClient(key: stored.key, keyID: stored.keyID, teamID: team, topic: "moon.Threshold", environment: .sandbox)
            log.notice("push: ready (APNs sandbox)")
        } catch {
            log.error("push: no push: \(String(describing: error), privacy: .public)")
        }
    }

    static func apnsKeyFile() -> URL? {
        let folder = URL.applicationSupportDirectory.appending(path: "Threshold/apns", directoryHint: .isDirectory)
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.lastPathComponent.hasPrefix("AuthKey_") && $0.pathExtension == "p8" }.sorted { $0.path < $1.path }.first
    }

    /// The team, from the entitlements, or the access group's prefix.
    static var teamID: String? {
        if let task = SecTaskCreateFromSelf(nil),
           let team = SecTaskCopyValueForEntitlement(task, "com.apple.developer.team-identifier" as CFString, nil) as? String {
            return team
        }
        return accessGroup.flatMap { $0.split(separator: ".").first.map(String.init) }
    }

    /// The development switch's "away" (work item 8): the listener and its advertisement stop
    /// for `duration`, and every session ends, so the phone can't reach the Mac, as if it had
    /// left the home network. The desk and its open asks stay, as they do while the phone is
    /// away; then the listener starts again.
    func away(for duration: Duration) async {
        guard let host else {
            log.notice("link: away asked for, but the listener isn't up")
            return
        }
        log.notice("link: away for \(duration, privacy: .public) (development switch): the listener stops")
        host.stop()
        self.host = nil
        try? await Task.sleep(for: duration)
        await open()
        log.notice("link: back from away")
    }

    func stop() {
        renewal?.cancel()
        renewal = nil
        endPairing("the app is stopping")
        host?.stop()
        host = nil
        log.notice("link: stopped")
    }

    // MARK: - Pairing

    /// One open pairing window: its ceremony, its tokens, and its expiry.
    private struct Pairing {
        let ceremony: LinkPairingHost
        let tokens: PairingTokens
        let window: PairingWindow
        let model: PairingModel
        let payload: (String) -> PairingPayload
        /// Every token this window showed, kept only for the scan, if it's on.
        var shown: [String]
        var expiry: Task<Void, Never>?
    }

    /// Opens the pairing window, or brings the open one forward.
    func showPairing() async {
        if let pairing {
            pairing.window.show()
            return
        }
        guard !openingPairing else { return }
        guard let keychain, let loaded, host != nil else {
            log.error("link: can't pair: the link isn't listening")
            return
        }
        openingPairing = true
        defer { openingPairing = false }
        do {
            let hash = try loaded.ca.hash
            let name = LinkWire.serviceName(caHash: hash)
            let ca = loaded.ca
            let tokens = PairingTokens()
            let ceremony = LinkPairingHost(
                identity: loaded.server, ca: try ca.secCertificate(), tokens: tokens, log: LinkLog(url: Self.logURL),
                issue: { try ca.grant(device: $0.id, publicKeyX963: $0.devicePub) },
                commit: { [weak self] device in
                    try keychain.keepPairedDevice(device)
                    await self?.admit(device)
                },
                events: { [weak self] event in
                    Task { @MainActor in self?.pairingEvent(event) }
                })
            let port = try await ceremony.start(port: LinkWire.enrollPort, prohibitTunnels: true, advertise: name)
            let addresses = Roads.current(port: port).map(\.host)
            let payload = { (token: String) in PairingPayload(name: name, addrs: addresses, port: port, sport: LinkWire.port, ca: hash, token: token) }
            let (token, deadline) = tokens.mint()
            let model = PairingModel(qr: PairingModel.qr(payload(token).encoded()), deadline: deadline, name: name, replacing: paired != nil)
            let window = PairingWindow(model: model) { [weak self] in self?.endPairing("the window was closed") }
            model.newCode = { [weak self] in self?.newCode() }
            model.cancel = { [weak self] in self?.endPairing("pairing was cancelled") }
            pairing = Pairing(ceremony: ceremony, tokens: tokens, window: window, model: model, payload: payload, shown: PairingScan.isOn ? [token] : [])
            expire(at: deadline)
            window.show()
            log.notice("link: pairing window open, the ceremony on udp/\(port), \(addresses.count) address(es) in the code\(addresses.isEmpty ? ": the Mac has no address on the home network" : "", privacy: .public)")
        } catch {
            log.error("link: can't pair: \(String(describing: error), privacy: .public)")
        }
    }

    /// A fresh QR in the open window: the old token is no longer live.
    private func newCode() {
        guard var pairing else { return }
        let (token, deadline) = pairing.tokens.mint()
        pairing.model.qr = PairingModel.qr(pairing.payload(token).encoded())
        pairing.model.deadline = deadline
        pairing.model.status = .waiting
        if PairingScan.isOn { pairing.shown.append(token) }
        self.pairing = pairing
        expire(at: deadline)
    }

    private func expire(at deadline: Date) {
        pairing?.expiry?.cancel()
        pairing?.expiry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, deadline.timeIntervalSinceNow)))
            guard !Task.isCancelled else { return }
            self?.endPairing("the code expired")
        }
    }

    private func pairingEvent(_ event: LinkPairingHost.Event) {
        guard let pairing else { return }
        switch event {
        case .presented:
            pairing.model.status = .pairing
        case .refused(let code) where code == LinkWire.Code.enrollToken:
            // Someone presented a token that isn't live: the live one stays as it was.
            log.notice("link: a pairing was refused: the code it presented isn't live")
        case .refused(let code):
            pairing.model.status = .failed("The pairing was refused (\(code)). Make a new code to try again.")
            log.notice("link: a pairing was refused (\(code, privacy: .public))")
        case .abandoned:
            pairing.model.status = .failed("The iPhone stopped before the end, and nothing was paired. Make a new code to try again.")
            log.notice("link: a pairing ended before EnrollComplete; nothing was admitted")
        case .paired:
            pairing.model.status = .paired
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(2))
                self?.endPairing("an iPhone is paired")
            }
        }
    }

    /// The ceremony's commit: from now on the listener admits only `device`'s leaf, and the
    /// phone paired before is refused.
    private func admit(_ device: PairedDevice) {
        let replaced = paired != nil
        paired = device
        host?.admit(only: [device.leaf])
        log.notice("link: an iPhone is paired\(replaced ? "; the one paired before is refused from now on" : "", privacy: .public)")
    }

    /// Closes the window, stops the ceremony and revokes its token. With the development
    /// switch on, it then scans for every token the window showed.
    private func endPairing(_ why: String) {
        guard let pairing else { return }
        self.pairing = nil
        pairing.expiry?.cancel()
        pairing.tokens.revoke()
        pairing.ceremony.stop()
        pairing.window.close()
        log.notice("link: pairing window closed: \(why, privacy: .public)")
        if !pairing.shown.isEmpty {
            let shown = pairing.shown
            let log = log
            Task.detached { PairingScan.run(tokens: shown, log: log) }
        }
    }

    /// The app's keychain access group, as its entitlements name it.
    static var accessGroup: String? {
        guard let task = SecTaskCreateFromSelf(nil),
              let groups = SecTaskCopyValueForEntitlement(task, "keychain-access-groups" as CFString, nil) as? [String]
        else { return nil }
        return groups.first { $0.hasSuffix(".moon.Threshold.mac") }
    }
}

/// A development check that the pairing token never reaches the disk (work item 4):
/// `defaults write moon.Threshold.mac PairingScan -bool YES`. When a pairing window closes, a
/// control is planted in Threshold's Application Support folder, then that folder and the
/// app's preferences, caches and saved state are scanned for the control and for each token
/// the window showed, in each encoding. The log gives counts only.
enum PairingScan {
    static let key = "PairingScan"

    static var isOn: Bool {
        UserDefaults.standard.bool(forKey: key)
    }

    static func run(tokens: [String], log: Logger) {
        let library = URL.libraryDirectory
        let support = URL.applicationSupportDirectory.appending(path: "Threshold", directoryHint: .isDirectory)
        let control = "pairing-scan-control-\(UUID().uuidString)"
        let controlFile = support.appending(path: "link/pairing-scan-control")
        do {
            try FileManager.default.createDirectory(at: controlFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(control.utf8).write(to: controlFile)
        } catch {
            log.error("pairing scan: couldn't plant the control: \(String(describing: error), privacy: .public)")
            return
        }
        defer { try? FileManager.default.removeItem(at: controlFile) }

        // Each token as the QR carries it, and its bytes in standard base64.
        let forms = tokens.flatMap { token in [token] + [LinkWire.data(base64url: token)?.base64EncodedString()].compactMap { $0 } }
        let needles = NeedleSet([control] + forms)
        let roots = [
            support,
            library.appending(path: "Preferences/moon.Threshold.mac.plist"),
            library.appending(path: "Caches/moon.Threshold.mac"),
            library.appending(path: "Saved Application State/moon.Threshold.mac.savedState"),
            library.appending(path: "HTTPStorages/moon.Threshold.mac"),
            library.appending(path: "Containers/moon.Threshold.mac"),
        ]
        var controlFound = 0
        var tokenFound = 0
        var files = 0
        var bytes = 0
        let started = ContinuousClock.now
        for root in roots {
            var isFolder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isFolder) else { continue }
            do {
                let result = isFolder.boolValue ? try ByteScan.tree(root, for: needles) : try ByteScan.file(root, for: needles)
                controlFound += result.total(of: [control])
                tokenFound += result.total(of: forms)
                files += result.files
                bytes += result.bytes
            } catch {
                log.error("pairing scan: couldn't scan a root: \(String(describing: error), privacy: .public)")
            }
        }
        log.notice("pairing scan: \(tokens.count) token(s) in \(forms.count) form(s); the control found \(controlFound) time(s), the tokens \(tokenFound) time(s); \(files) files, \(bytes) bytes, \(ContinuousClock.now - started, privacy: .public)")
    }
}
