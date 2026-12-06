import CleanRoom
import Fields
import Foundation
@testable import Invariants
import Link
import Scanning
import Testing

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
private func at(_ milliseconds: Int) -> Date { t0.addingTimeInterval(Double(milliseconds) / 1000) }

/// Milestone 3's checks (work item 8). Each passes on a clean record and fails on a planted
/// violation, without naming a value or this Mac's address.
struct LinkChecksTests {
    // MARK: Planted controls

    private func folder(_ files: [String: String]) throws -> URL {
        let root = FileManager.default.temporaryDirectory.appending(path: "link-checks-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for (name, text) in files {
            try Data(text.utf8).write(to: root.appending(path: name))
        }
        return root
    }

    private let value = SyntheticProfile.canaries[0]
    private let needles = NeedleSet(SyntheticProfile.canaries)

    @Test("A scan that finds its plant and nothing else passes")
    func thePlantAlonePasses() throws {
        let plant = "planted: \(value)\n"
        let root = try folder(["planted-control.txt": plant, "report.txt": "nothing here\n"])
        defer { try? FileManager.default.removeItem(at: root) }
        let scan = try ByteScan.tree(root, for: needles)
        let verdict = Checks.onlyTheControls(.releasedValuesOffDisk, what: "released values", patterns: SyntheticProfile.canaries,
                                             in: [Scanned("the folder", scan, control: .planted(file: "planted-control.txt", holds: ByteScan.data(Data(plant.utf8), for: needles)))])
        #expect(verdict.passed, "\(verdict.violations)")
    }

    @Test("A value beside the plant fails, naming the file and not the value")
    func aValueBesideThePlantFails() throws {
        let plant = "planted: \(value)\n"
        let root = try folder(["planted-control.txt": plant, "cards.json": "{\"x\":\"\(value)\"}"])
        defer { try? FileManager.default.removeItem(at: root) }
        let scan = try ByteScan.tree(root, for: needles)
        let verdict = Checks.onlyTheControls(.releasedValuesOffDisk, what: "released values", patterns: SyntheticProfile.canaries,
                                             in: [Scanned("the folder", scan, control: .planted(file: "planted-control.txt", holds: ByteScan.data(Data(plant.utf8), for: needles)))])
        #expect(!verdict.passed)
        #expect(verdict.violations.joined().contains("cards.json"))
        #expect(!verdict.violations.joined().contains(value))
    }

    @Test("A second copy of the value inside the plant's own file fails too")
    func moreThanThePlantInItsFileFails() throws {
        let plant = "planted: \(value)\n"
        let root = try folder(["planted-control.txt": plant + value])
        defer { try? FileManager.default.removeItem(at: root) }
        let scan = try ByteScan.tree(root, for: needles)
        let verdict = Checks.onlyTheControls(.releasedValuesOffDisk, what: "released values", patterns: SyntheticProfile.canaries,
                                             in: [Scanned("the folder", scan, control: .planted(file: "planted-control.txt", holds: ByteScan.data(Data(plant.utf8), for: needles)))])
        #expect(!verdict.passed)
    }

    @Test("A plant the scan didn't find voids the check, and so do an empty scan and a missing control pattern")
    func aMissingControlFails() throws {
        let plant = "planted: \(value)\n"
        let root = try folder(["other.txt": "nothing\n"])
        defer { try? FileManager.default.removeItem(at: root) }
        let scan = try ByteScan.tree(root, for: needles)
        let missing = Checks.onlyTheControls(.releasedValuesOffDisk, what: "released values", patterns: SyntheticProfile.canaries,
                                             in: [Scanned("the folder", scan, control: .planted(file: "planted-control.txt", holds: ByteScan.data(Data(plant.utf8), for: needles)))])
        #expect(missing.violations.contains { $0.contains("plant wasn't found") })
        let empty = Checks.onlyTheControls(.releasedValuesOffDisk, what: "released values", patterns: SyntheticProfile.canaries,
                                           in: [Scanned("nothing", ByteScan.data(Data(), for: needles))])
        #expect(empty.violations.contains { $0.contains("read no data") })
        let noPattern = Checks.onlyTheControls(.releasedValuesOffDisk, what: "released values", patterns: SyntheticProfile.canaries,
                                               in: [Scanned("the folder", scan, control: .holds(pattern: "absent-control"))])
        #expect(noPattern.violations.contains { $0.contains("control wasn't found") })
    }

    // MARK: The room and the link

    private let mac: Set<IPAddress> = [IPAddress(literal: "192.168.1.20")!, IPAddress(literal: "fd00::20")!]
    private let names: Set<String> = ["Some-Mac.local"]
    private let ports: [UInt16: String] = [LinkWire.port: "the link's port", LinkWire.enrollPort: "the link's port", 8000: "oMLX's port"]

    private func entry(_ host: String, _ port: UInt16, _ outcome: EgressProxy.Entry.Outcome, via: String? = nil, target: UInt16? = nil) -> EgressProxy.Entry {
        EgressProxy.Entry(time: t0, outcome: outcome, host: host, port: port, text: "\(outcome.rawValue) \(host):\(port)",
                          via: via.flatMap(IPAddress.init(literal:)), target: target)
    }

    @Test("The shop's connection passes, and refused asks for the Mac or the link pass and are counted")
    func refusedAsksPass() {
        let egress = [
            entry("shop.threshold.test", 80, .connected, via: "127.0.0.1", target: 61234),
            entry("192.168.1.20", LinkWire.port, .refused),
            entry("some-mac.local.", LinkWire.port, .refused),
            entry("192.168.1.20", 443, .refused),
            entry("127.0.0.1", 8000, .refused),
        ]
        let verdict = Checks.roomNeverReachedTheLink(egress, macAddresses: mac, macNames: names, ports: ports)
        #expect(verdict.passed, "\(verdict.violations)")
        #expect(verdict.checked.contains("4 asked"))
        #expect(verdict.checked.contains("nor oMLX's port nor the link's port"))
    }

    @Test("A connection to the Mac's address, its name, a name leading to it, or the link's port fails, naming neither")
    func reachingTheMacFails() {
        let cases = [
            entry("192.168.1.20", 80, .connected, via: "192.168.1.20", target: 80),
            entry("fd00:0::20", 443, .unreachable, via: "fd00::20", target: 443),
            entry("Some-Mac.local", 80, .connected, via: "10.9.9.9", target: 80),
            entry("innocent.example", 443, .connected, via: "192.168.1.20", target: 443),
            entry("public.example", LinkWire.port, .connected, via: "203.0.113.5", target: LinkWire.port),
            entry("shop.threshold.test", 80, .connected, via: "127.0.0.1", target: LinkWire.enrollPort),
            entry("127.0.0.1", 8000, .connected, via: "127.0.0.1", target: 8000),
            entry("shop.threshold.test", 80, .connected, via: "127.0.0.1", target: 8000),
        ]
        for planted in cases {
            let verdict = Checks.roomNeverReachedTheLink([planted], macAddresses: mac, macNames: names, ports: ports)
            #expect(!verdict.passed, "\(planted.text)")
            #expect(!verdict.violations.joined().contains("192.168") && !verdict.violations.joined().lowercased().contains("some-mac"))
        }
        let omlx = Checks.roomNeverReachedTheLink([entry("shop.threshold.test", 80, .connected, via: "127.0.0.1", target: 8000)],
                                                  macAddresses: mac, macNames: names, ports: ports)
        #expect(omlx.violations == ["the room's connection to oMLX's port (port 8000) was connected"])
    }

    @Test("Only a refusal at TLS passes the listener's check")
    func listenerAnswers() {
        #expect(Checks.listenerRefusesWithoutCertificate(.refusedAfterHandshake).passed)
        #expect(Checks.listenerRefusesWithoutCertificate(.refusedInHandshake("tls")).passed)
        for answer in [ListenerProbe.Answer.answered(bytes: 40), .notListening, .silent, .failed("x")] {
            #expect(!Checks.listenerRefusesWithoutCertificate(answer).passed, "\(answer)")
        }
        #expect(!Checks.listenerRefusesWithoutCertificate(nil).passed)
    }

    // MARK: 12. The link log

    private func log(_ event: LinkLog.Event, _ milliseconds: Int, type: LinkWire.FrameType? = nil, direction: LinkLog.Direction? = nil, code: String? = nil) -> LinkLog.Entry {
        LinkLog.Entry(time: at(milliseconds), session: 1, event: event, direction: direction, type: type.map { "\($0)" }, size: type == nil ? nil : 120, code: code)
    }

    @Test("A run's ask and release with nothing stopped passes; a tripwire refusal in the window fails")
    func theTripwireInTheWindow() {
        let clean = [log(.opened, 0), log(.frame, 100, type: .authorizationAsk, direction: .out), log(.frame, 900, type: .release, direction: .in)]
        #expect(Checks.linkStoppedNothing(clean, from: at(0), to: at(1000), expectRelease: true).passed)
        let withheld = clean + [log(.withheld, 500, code: LinkWire.Code.tripwire)]
        #expect(!Checks.linkStoppedNothing(withheld, from: at(0), to: at(1000), expectRelease: true).passed)
        let refused = clean + [log(.refused, 500, code: LinkWire.Code.tripwire)]
        #expect(!Checks.linkStoppedNothing(refused, from: at(0), to: at(1000), expectRelease: true).passed)
        let before = clean + [log(.withheld, -5000, code: LinkWire.Code.tripwire)]
        #expect(Checks.linkStoppedNothing(before, from: at(0), to: at(1000), expectRelease: true).passed, "outside the run's window")
        let otherCode = clean + [log(.refused, 500, code: LinkWire.Code.unauthenticated)]
        #expect(Checks.linkStoppedNothing(otherCode, from: at(0), to: at(1000), expectRelease: true).passed)
    }

    @Test("A phone run whose window holds no ask fails: the log may not be the run's")
    func aPhoneRunNeedsItsAsk() {
        let none = [log(.opened, 0)]
        #expect(!Checks.linkStoppedNothing(none, from: at(0), to: at(1000), expectRelease: true).passed)
        #expect(Checks.linkStoppedNothing(none, from: at(0), to: at(1000), expectRelease: false).passed)
    }
}
