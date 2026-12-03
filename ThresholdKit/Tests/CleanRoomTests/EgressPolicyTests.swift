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
