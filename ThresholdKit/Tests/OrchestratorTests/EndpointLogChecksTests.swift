import Foundation
import MockEndpoint
@testable import Orchestrator
import Testing

/// The endpoint log's two checks (milestone 8, A6): walked the path, and every request from the
/// allowed hosts, each failing alone.
@Suite struct EndpointLogChecksTests {
    static let path = [GroundRequest("the cart", "POST", "/cart/add", 303), GroundRequest("the checkout", "GET", "/checkout", 200)]
    static let host = "shop.threshold.test"

    static func request(_ seq: Int, _ method: String, _ target: String, _ status: Int, from host: String = Self.host) -> LoggedRequest {
        LoggedRequest(seq: seq, time: Date(timeIntervalSince1970: 0), method: method, authority: host, target: target, status: status)
    }

    static func checks(_ requests: [LoggedRequest], passesTheSignal: Bool = true) -> [(passed: Bool, line: String)] {
        Orchestrator.endpointLogChecks(name: "shop", path: path, requests: requests, hosts: [host], passesTheSignal: passesTheSignal)
    }

    @Test("Walked and all from the host: both pass, each its own line")
    func bothPass() {
        let checks = Self.checks([Self.request(1, "GET", "/", 200), Self.request(2, "POST", "/cart/add", 303), Self.request(3, "GET", "/checkout", 200)])
        #expect(checks.map(\.passed) == [true, true])
        #expect(checks.map(\.line) == ["shop log: walked the path, the cart (POST /cart/add → 303) and the checkout (GET /checkout → 200) requests",
                                       "shop log: every request from shop.threshold.test"])
    }

    @Test("A step missing fails the walk alone; a request from another host fails the hosts alone")
    func eachFailsAlone() {
        let unwalked = Self.checks([Self.request(1, "POST", "/cart/add", 303)])
        #expect(unwalked.map(\.passed) == [false, true])
        let wrongStatus = Self.checks([Self.request(1, "POST", "/cart/add", 200), Self.request(2, "GET", "/checkout", 200)])
        #expect(wrongStatus.map(\.passed) == [false, true])
        let elsewhere = Self.checks([Self.request(1, "POST", "/cart/add", 303), Self.request(2, "GET", "/checkout", 200),
                                     Self.request(3, "GET", "/", 200, from: "look-alike.threshold.test")])
        #expect(elsewhere.map(\.passed) == [true, false])
    }

    @Test("A run that stops before the signal has only the hosts' check")
    func beforeTheSignal() {
        let checks = Self.checks([Self.request(1, "GET", "/", 200)], passesTheSignal: false)
        #expect(checks.map(\.passed) == [true])
        #expect(checks.map(\.line) == ["shop log: every request from shop.threshold.test"])
        #expect(Self.checks([Self.request(1, "GET", "/", 200, from: "elsewhere.test")], passesTheSignal: false).map(\.passed) == [false])
    }
}
