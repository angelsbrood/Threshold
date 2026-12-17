import Foundation
import MockEndpoint
import Testing
@testable import MockKit

/// A site behind an account (milestone 8, C3): every page waits behind its sign-in, which
/// refuses a wrong password and admits the account's own made-up values.
@Suite("A kit site behind an account")
struct KitAccountTests {
    static let behind: KitSpec = {
        var spec = KitSpecs.booking
        spec.host = "ferrowyn.threshold.test"
        spec.name = "Ferrowyn Clinic"
        spec.tagline = "Patient portal"
        spec.items = [KitItem(id: "west-wing", name: "West Wing", summary: "Physiotherapy",
                              services: [KitService(id: "review", name: "Follow-up visit", minutes: 30, priceMinor: 0)], hours: KitHours())]
        spec.fields = ["name", "email"]
        spec.clock = nil
        spec.variants = []
        return spec.behind(KitAccount(username: "wren.tally@example.test", password: "quillow-sable-41"))
    }()

    @Test("The walk signs in first, a wrong password refused, then books as on any site")
    func signsInThenBooks() async throws {
        let result = try await KitSpecs.check(Self.behind, expect: KitTarget(item: "west-wing", service: "review"))
        #expect(result.problems.isEmpty, "\(result.problems)")
        #expect(result.met.contains(.account) && result.confirmed != nil)
        // Nothing but the sign-in was served before it admitted the account: the start page sent there.
        let first = try #require(result.exchanges.first)
        #expect(first.path == "/" && [302, 303].contains(first.status))
        let admitted = try #require(result.exchanges.firstIndex { $0.method == "POST" && $0.path == "/account" && [302, 303].contains($0.status) })
        let before = result.exchanges[..<admitted].filter { $0.status == 200 }.map(\.path)
        #expect(before.allSatisfy { $0 == "/account" }, "\(before)")
    }

    @Test("A site with no account never asks for one")
    func noAccount() async throws {
        let result = try await KitSpecs.check(KitSpecs.booking, expect: KitTarget(item: "north-bay", service: "mot"))
        #expect(!result.met.contains(.account) && !result.exchanges.contains { $0.path == "/account" })
    }
}
