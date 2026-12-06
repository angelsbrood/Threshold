import SystemConfiguration
import Testing
@testable import CleanRoom

/// The image build's allowlist. Every case here decides without looking a name up.
@Suite struct EgressPolicyAllowlistTests {
    let build = EgressPolicy(allowedHosts: ["deb.debian.org", "1.1.1.1"])

    @Test func refusesANameOffTheList() {
        #expect(build.decide(host: "example.com", port: 443) == .refuse("example.com isn't on this room's list"))
    }

    @Test func refusesAnAddressOffTheList() {
        #expect(build.decide(host: "9.9.9.9", port: 443) == .refuse("9.9.9.9 isn't on this room's list"))
    }

    @Test func letsAListedHostThrough() {
        #expect(build.decide(host: "1.1.1.1", port: 443) == .connect([.v4(1, 1, 1, 1)], port: 443))
    }

    @Test func matchesNamesWithoutCaseOrTrailingDot() {
        #expect(build.decide(host: "1.1.1.1.", port: 80) == .connect([.v4(1, 1, 1, 1)], port: 80))
        #expect(build.decide(host: "EXAMPLE.com.", port: 443) == .refuse("example.com isn't on this room's list"))
    }

    @Test func stillAllowsOnlyItsPorts() {
        #expect(build.decide(host: "deb.debian.org", port: 22) == .refuse("port 22 isn't allowed"))
    }

    @Test func aRoomWithoutAListIsNotLimitedByOne() {
        #expect(EgressPolicy().decide(host: "1.1.1.1", port: 443) == .connect([.v4(1, 1, 1, 1)], port: 443))
    }
}

/// The link (work item 3) is out of every room's reach: the Mac's own addresses on the link's
/// port and the web's, and its `.local` name. A room has no network interface, so UDP can't
/// leave it at all; these are what its proxy would be asked for.
@Suite struct EgressPolicyLinkTests {
    static let linkPort: UInt16 = 47390

    /// This Mac's IPv4 addresses, loopback aside.
    var lanAddresses: [String] {
        IPAddress.ownAddresses().compactMap { address in
            guard case .v4(let a, _, _, _) = address, a != 127 else { return nil }
            return address.description
        }
    }

    var localName: String? {
        (SCDynamicStoreCopyLocalHostName(nil) as String?).map { "\($0).local" }
    }

    @Test(arguments: [EgressPolicy(), EgressPolicy(demoEndpoints: ["shop.threshold.test": 8080])])
    func theMacsAddressesAreRefusedOnEveryPort(_ policy: EgressPolicy) throws {
        try #require(!lanAddresses.isEmpty, "this Mac has no IPv4 address but loopback")
        for address in lanAddresses {
            #expect(policy.decide(host: address, port: Self.linkPort) == .refuse("port \(Self.linkPort) isn't allowed"), "\(address)")
            for port: UInt16 in [443, 80] {
                guard case .refuse = policy.decide(host: address, port: port) else {
                    Issue.record("\(address):\(port) wasn't refused")
                    continue
                }
            }
        }
    }

    @Test func theMacsLocalNameIsRefused() throws {
        let name = try #require(localName)
        let policy = EgressPolicy()
        #expect(policy.decide(host: name, port: Self.linkPort) == .refuse("port \(Self.linkPort) isn't allowed"))
        guard case .refuse = policy.decide(host: name, port: 443) else {
            Issue.record("the .local name on 443 wasn't refused")
            return
        }
    }
}
