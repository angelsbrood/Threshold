import Foundation
import Link
import Network
@preconcurrency import Security
import Testing

/// The phone's side of the link, run in the iOS Simulator by `scripts/build.sh link-sim`
/// against `threshold-dev link serve --test` on the Mac. Its material comes base64 in
/// `TEST_RUNNER_LINK_*` (xcodebuild strips the prefix). Without it, every test here skips, so
/// `ios-tests` doesn't depend on the Mac.
struct Material: Sendable {
    let ca: SecCertificate
    let hash: String
    let client: SecIdentity
    let foreign: SecIdentity

    static let passphrase = "threshold-test"

    static let present = ProcessInfo.processInfo.environment["LINK_CA"] != nil

    static func load() throws -> Material {
        let environment = ProcessInfo.processInfo.environment
        func blob(_ key: String) throws -> Data {
            try #require(environment[key].flatMap { Data(base64Encoded: $0) }, "\(key) is missing")
        }
        let der = try blob("LINK_CA")
        return Material(
            ca: try LinkIdentity.certificate(der: der),
            hash: LinkWire.caHash(der: der),
            client: try LinkIdentity.identity(pkcs12: blob("LINK_CLIENT"), passphrase: passphrase),
            foreign: try LinkIdentity.identity(pkcs12: blob("LINK_FOREIGN"), passphrase: passphrase))
    }

    func parameters(_ identity: SecIdentity?) -> NWParameters {
        LinkTLS.parameters(LinkTLS.clientOptions(identity: identity, serverAnchors: [ca]))
    }
}

@Suite(.serialized, .enabled(if: Material.present, "needs threshold-dev link serve --test: scripts/build.sh link-sim"))
struct LinkSimulatorTests {
    /// R1: the phone finds the Mac by Bonjour, picking the service whose TXT names its CA, and
    /// opens a session to its listener.
    @Test func thePhoneFindsTheMacByBonjourAndOpensASession() async throws {
        let material = try Material.load()
        let service = try #require(await LinkBrowser.find(caHash: material.hash, timeout: 10), "no service advertises the test CA")
        print("LINKSIM found \"\(service.name)\" with v=\(service.txt["v"] ?? "-")")
        let session = try await LinkSession.open(service.endpoint, parameters: material.parameters(material.client), client: "Threshold link-sim")
        defer { session.close() }
        #expect(session.ack.cluster == material.hash)
        // The dialect both sides speak: this build's first (`LinkWire.dialects`).
        #expect(session.ack.version == LinkWire.dialects[0])
        for _ in 0..<3 {
            try await session.ping()
        }
        print("LINKSIM session over Bonjour: HelloAck with \(session.ack.roads.count) road(s), 3 pongs")
    }

    /// The roads `HelloAck` gave, raced as the phone will when Bonjour isn't there.
    @Test func theRoadsReachTheSameListener() async throws {
        let material = try Material.load()
        let service = try #require(await LinkBrowser.find(caHash: material.hash, timeout: 10))
        let first = try await LinkSession.open(service.endpoint, parameters: material.parameters(material.client), client: "Threshold link-sim")
        let roads = Roads.dialable(first.ack.roads)
        first.close()
        try #require(!roads.isEmpty, "HelloAck had no roads")
        let endpoints = roads.map { NWEndpoint.hostPort(host: .init($0.host), port: .init(rawValue: $0.port)!) }
        let session = try await LinkSession.race(endpoints, parameters: { material.parameters(material.client) }, client: "Threshold link-sim")
        defer { session.close() }
        try await session.ping()
        print("LINKSIM raced \(roads.count) road(s): a session")
    }

    @Test func withNoCertificateThePhoneIsRefused() async throws {
        let material = try Material.load()
        let service = try #require(await LinkBrowser.find(caHash: material.hash, timeout: 10))
        await #expect(throws: (any Error).self) {
            try await LinkSession.open(service.endpoint, parameters: material.parameters(nil), client: "Threshold link-sim", timeout: 5)
        }
    }

    @Test func withAnotherCAsCertificateThePhoneIsRefused() async throws {
        let material = try Material.load()
        let service = try #require(await LinkBrowser.find(caHash: material.hash, timeout: 10))
        await #expect(throws: (any Error).self) {
            try await LinkSession.open(service.endpoint, parameters: material.parameters(material.foreign), client: "Threshold link-sim", timeout: 5)
        }
    }
}
