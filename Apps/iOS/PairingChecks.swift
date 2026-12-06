#if DEBUG
import Foundation
import Link
import Network
import Scanning
@preconcurrency import Security

/// Work item 4's checks, run after each pairing in Debug builds, before the old pairing's keys
/// and certificate are removed. Each line starts PASS or FAIL, and names no value.
///
/// - A session opens with the granted certificate.
/// - On a re-pair with the same Mac, the old certificate is refused.
/// - The token isn't on disk: a control is planted in the app's container, then the container
///   is scanned for the control and the token, in each encoding.
enum PairingChecks {
    static func run(paired: PairedMac, previous: PairedMac?, keychain: PhoneKeychain, token: String) async -> [String] {
        var lines: [String] = []
        let endpoints = await PhoneLink.candidates(paired)
        let ca = try? LinkIdentity.certificate(der: paired.caDER)

        func session(_ identity: SecIdentity) async throws -> LinkSession {
            try await LinkSession.race(endpoints, parameters: { LinkTLS.parameters(LinkTLS.clientOptions(identity: identity, serverAnchors: ca.map { [$0] } ?? [])) },
                                       client: "Threshold for iPhone (checks)", timeout: 5)
        }

        if let identity = try? keychain.identity(leaf: paired.leaf) {
            do {
                let opened = try await session(identity)
                try await opened.ping()
                opened.close()
                lines.append("PASS a session opens with the granted certificate (HelloAck and a Pong, \(endpoints.count) candidate(s))")
            } catch {
                lines.append("FAIL the granted certificate didn't open a session: \(error)")
            }
        } else {
            lines.append("FAIL the granted certificate's identity isn't in the Keychain")
        }

        if let previous, previous.ca == paired.ca {
            if let old = try? keychain.identity(leaf: previous.leaf) {
                do {
                    let opened = try await session(old)
                    opened.close()
                    lines.append("FAIL the old certificate still opens a session")
                } catch {
                    lines.append("PASS the old certificate is refused (\(error))")
                }
            } else {
                lines.append("FAIL the old certificate's identity isn't in the Keychain to try")
            }
        } else if previous != nil {
            lines.append("PASS no re-pair check: the Mac paired before had another CA")
        }

        lines.append(scan(token: token))
        return lines
    }

    /// Plants a control in the container, scans the container for it and for the token. Only
    /// the folders the app can write are scanned (Documents, Library, tmp): on an iPhone, the
    /// container's own top level holds the system's metadata, which the app can't read.
    private static func scan(token: String) -> String {
        let home = URL(filePath: NSHomeDirectory(), directoryHint: .isDirectory)
        let control = "pairing-scan-control-\(UUID().uuidString)"
        let controlFile = URL.applicationSupportDirectory.appending(path: "pairing-scan-control")
        do {
            try FileManager.default.createDirectory(at: controlFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(control.utf8).write(to: controlFile)
        } catch {
            return "FAIL the scan's control couldn't be planted: \(error)"
        }
        defer { try? FileManager.default.removeItem(at: controlFile) }
        let forms = [token] + [LinkWire.data(base64url: token)?.base64EncodedString()].compactMap { $0 }
        do {
            let writable: Set<Substring> = ["Documents", "Library", "tmp"]
            let result = try ByteScan.tree(home, for: NeedleSet([control] + forms)) { relative in
                !writable.contains(relative.split(separator: "/").first ?? "")
            }
            let controls = result.total(of: [control])
            let tokens = result.total(of: forms)
            let passed = controls > 0 && tokens == 0
            return "\(passed ? "PASS" : "FAIL") the container scan found the control \(controls) time(s) and the token \(tokens) time(s), in \(forms.count) form(s) (\(result.files) files, \(result.bytes) bytes)"
        } catch {
            return "FAIL the container couldn't be scanned: \(error)"
        }
    }
}
#endif
