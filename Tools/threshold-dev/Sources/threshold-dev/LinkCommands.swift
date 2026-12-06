import ArgumentParser
import Foundation
import Link
import LinkCA
import Network
@preconcurrency import Security

// MARK: - link

struct LinkCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "link",
        abstract: "The link between the Mac and the iPhone: QUIC with mutual TLS pinned to Threshold's CA.",
        discussion: """
            Threshold for macOS serves the link at every launch, on udp/\(LinkWire.port), advertised as \
            \(LinkWire.bonjourType). Its CA's key is in the Secure Enclave and only the app can use it, so these \
            commands serve with a software test CA, and check a listener's refusals from outside.
            """,
        subcommands: [Serve.self, Check.self]
    )

    struct Serve: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Serve the link with a software test CA until Ctrl-C, for the Simulator check.",
            discussion: """
                Advertises "Threshold test …" with the test CA's hash, on a port the system picks. Writes to --out \
                the CA's DER (ca.der), a client's PKCS#12 (client.p12), another CA's client (foreign.p12), the \
                passphrase (\(TestCA.passphrase)), the port (port.txt) and the link log (link.jsonl). \
                scripts/build.sh link-sim runs it.
                """
        )
        @Flag(help: "Required: this serves a test CA, never the app's.") var test = false
        @Option(help: "Folder for the material and the link log.") var out: String
        @Option(help: "The UDP port; 0 lets the system pick.") var port: UInt16 = 0

        func run() async throws {
            guard test else { throw ValidationError("only --test is served here; Threshold for macOS serves the real link") }
            let out = URL(filePath: out, directoryHint: .isDirectory)
            let port = port
            try await Interrupt.cancelling(tag: "link") { try await serve(out: out, port: port) }
        }
    }

    struct Check: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Check that a listener refuses a client with no certificate and one from another CA.",
            discussion: """
                By default it dials Threshold for macOS's listener on this Mac. Without --material the check's \
                client accepts any listener, since only the app holds its CA; it tests the listener's refusals, \
                not the listener. With --material (link serve --test's folder) it pins that CA, and first opens \
                a session with its client as the control. Exits non-zero if any check fails.
                """
        )
        @Option(help: "The listener's host.") var host = "127.0.0.1"
        @Option(help: "The listener's port.") var port: UInt16 = LinkWire.port
        @Option(help: "link serve --test's folder: pin its CA and run the control.") var material: String?

        func run() async throws {
            let failures = try await check(host: host, port: port, material: material.map { URL(filePath: $0, directoryHint: .isDirectory) })
            if failures > 0 { throw ExitCode.failure }
        }
    }
}

private func say(_ line: String) {
    print("[link] \(line)")
}

@MainActor
private func serve(out: URL, port: UInt16) async throws {
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    let test = try TestCA()
    let hash = try test.ca.hash
    try test.ca.der.write(to: out.appending(path: "ca.der"))
    try test.pkcs12(.client(device: UUID())).write(to: out.appending(path: "client.p12"))
    try TestCA().pkcs12(.client(device: UUID())).write(to: out.appending(path: "foreign.p12"))
    let log = LinkLog(url: out.appending(path: "link.jsonl"))
    let host = LinkHost(identity: try test.identity(.server), clientAnchors: [try test.ca.secCertificate()], caHash: hash, log: log)
    let name = LinkWire.serviceName(caHash: hash, prefix: "Threshold test")
    let bound = try await host.start(port: port, prohibitTunnels: true, advertise: .init(name: name))
    defer { host.stop() }
    // Written last: a script waiting for it knows the rest is there.
    try "\(bound)\n".write(to: out.appending(path: "port.txt"), atomically: true, encoding: .utf8)
    say("serving on udp/\(bound) as \"\(name)\"; material and link.jsonl in \(out.path)")
    var seen = 0
    while !Task.isCancelled {
        try? await Task.sleep(for: .milliseconds(250))
        let entries = log.entries
        for entry in entries.dropFirst(seen) where entry.event != .frame {
            say("session \(entry.session): \(entry.event.rawValue)\(entry.code.map { " (\($0))" } ?? "")")
        }
        seen = entries.count
    }
    say("stopped")
}

/// Runs the checks, prints each, and returns how many failed.
private func check(host: String, port: UInt16, material: URL?) async throws -> Int {
    let endpoint = NWEndpoint.hostPort(host: .init(host), port: .init(rawValue: port)!)
    var failures = 0
    func record(_ passed: Bool, _ line: String) {
        if !passed { failures += 1 }
        print("[link] \(passed ? "PASS" : "FAIL") \(line)")
    }

    let pinned: SecCertificate?
    if let material {
        pinned = try LinkIdentity.certificate(der: Data(contentsOf: material.appending(path: "ca.der")))
        let client = try LinkIdentity.identity(pkcs12: Data(contentsOf: material.appending(path: "client.p12")), passphrase: TestCA.passphrase)
        do {
            let session = try await LinkSession.open(endpoint, parameters: parameters(client, pinned: pinned), client: "threshold-dev link check")
            try await session.ping()
            session.close()
            record(true, "the control: the material's client opens a session and gets a Pong (\(session.ack.roads.count) road(s))")
        } catch {
            record(false, "the control: the material's client didn't open a session: \(error)")
        }
    } else {
        pinned = nil
        print("[link] no --material: the check's client accepts any listener, and tests only the listener's refusals")
    }

    let foreign = try TestCA().identity(.client(device: UUID()))
    for (identity, what) in [(nil, "with no certificate"), (foreign, "with another CA's certificate")] as [(SecIdentity?, String)] {
        do {
            let session = try await LinkSession.open(endpoint, parameters: parameters(identity, pinned: pinned), client: "threshold-dev link check", timeout: 5)
            session.close()
            record(false, "a client \(what) was answered with HelloAck")
        } catch let error as LinkSessionError {
            record(false, "a client \(what) got past TLS and was refused in the session: \(error)")
        } catch {
            record(true, "a client \(what) is refused at TLS (\(error))")
        }
    }
    print("[link] \(failures == 0 ? "all checks passed" : "\(failures) checks failed")")
    return failures
}

/// The check's client: pinned to `pinned`, or, with no pin, accepting any listener.
private func parameters(_ identity: SecIdentity?, pinned: SecCertificate?) -> NWParameters {
    if let pinned {
        return LinkTLS.parameters(LinkTLS.clientOptions(identity: identity, serverAnchors: [pinned]))
    }
    let options = NWProtocolQUIC.Options(alpn: [LinkWire.alpn])
    let sec = options.securityProtocolOptions
    if let identity {
        sec_protocol_options_set_challenge_block(sec, { _, complete in complete(sec_identity_create(identity)) }, .global())
    }
    sec_protocol_options_set_verify_block(sec, { _, _, complete in complete(true) }, .global())
    options.idleTimeout = 30_000
    return NWParameters(quic: options)
}
