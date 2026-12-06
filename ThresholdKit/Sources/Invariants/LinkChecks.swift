import CleanRoom
import Foundation
import Link
import Scanning

// Milestone 3's checks (work item 8): the link's rows, the listener's control, and scans
// whose control is a planted file. Like the rest, each is a pure function over what a run
// recorded, and no violation names a value, a pattern, or this Mac's address or name.

/// A place scanned, and what shows the scan reads it.
public struct Scanned: Sendable {
    public enum Control: Sendable {
        /// A file Threshold wrote into the place before the scan, holding some of the
        /// patterns: `file` as the scan names it, and `holds`, its own bytes scanned with the
        /// same patterns. The scan must find the plant, and nothing beyond it.
        case planted(file: String, holds: ScanResult)
        /// A pattern the place holds anyway, as the golden image holds a policy's name.
        case holds(pattern: String)
        case none
    }

    public var name: String
    public var scan: ScanResult
    public var control: Control

    public init(_ name: String, _ scan: ScanResult, control: Control = .none) {
        self.name = name
        self.scan = scan
        self.control = control
    }
}

extension Checks {
    // MARK: Scans with planted controls

    /// Nothing that `patterns` names turned up in any place beyond its control: a plant must
    /// be found, in its file, and is subtracted; a pattern the place holds anyway must turn up.
    /// Violations count what was found and name files, never a pattern.
    public static func onlyTheControls(_ invariant: Invariant, what: String, patterns: [String], in places: [Scanned]) -> Verdict {
        var violations: [String] = []
        let sought = Set(patterns)
        for place in places {
            let scan = place.scan
            if scan.bytes == 0 { violations.append("the scan of \(place.name) read no data") }
            var expected = 0
            var plantFile: String?
            switch place.control {
            case .planted(let file, let holds):
                plantFile = file
                expected = holds.total(of: patterns)
                if scan.found[file] == nil {
                    violations.append("the plant wasn't found in \(place.name), so the scan shows nothing")
                }
            case .holds(let pattern):
                if scan.total(of: [pattern]) == 0 {
                    violations.append("the control wasn't found in \(place.name), so the scan shows nothing")
                }
            case .none:
                break
            }
            let beyond = scan.total(of: patterns) - expected
            let files = scan.found.filter { $0.key != plantFile && !sought.isDisjoint(with: $0.value) }.keys.sorted()
            if beyond > 0 || !files.isEmpty {
                violations.append("\(place.name) holds \(what): \(max(beyond, files.count)) found beyond the control" + (files.isEmpty ? "" : ", in \(files.joined(separator: ", "))"))
            } else if beyond < 0 && scan.found[plantFile ?? ""] != nil {
                violations.append("the plant in \(place.name) was found only in part, so the scan misses some forms")
            }
        }
        let bytes = places.reduce(0) { $0 + $1.scan.bytes }
        let planted = places.filter { if case .planted = $0.control { true } else { false } }.count
        let names = places.map(\.name)
        let listed = names.count < 2 ? names.joined() : names.dropLast().joined(separator: ", ") + " and " + names.last!
        let beyond = planted == places.count ? (places.count == 1 ? "its plant" : "each one's plant") : "the controls"
        return Verdict(invariant, "no \(what) in \(listed) beyond \(beyond) (\(describe(bytes: bytes)) scanned)", violations)
    }

    // MARK: 11. The way out: the link

    /// No connection the egress proxy let through went to this Mac's own addresses or names,
    /// or to one of `ports` (the link's, and oMLX's, which the proxy's loopback would reach),
    /// by what the room asked for or where it went. Asking and being refused is the policy at
    /// work; `vm door` is the active test. Nothing here names the Mac's address or name.
    public static func roomNeverReachedTheLink(_ egress: [EgressProxy.Entry], macAddresses: Set<IPAddress>, macNames: Set<String>,
                                               ports: [UInt16: String]) -> Verdict {
        let names = Set(macNames.map(EgressPolicy.normalized))
        func aimed(_ entry: EgressProxy.Entry) -> String? {
            if let address = IPAddress(literal: entry.host), macAddresses.contains(address) { return "the Mac's own address" }
            if names.contains(EgressPolicy.normalized(entry.host)) { return "the Mac's own name" }
            if let via = entry.via, macAddresses.contains(via) { return "a name that led to the Mac's own address" }
            if let name = ports[entry.port] ?? entry.target.flatMap({ ports[$0] }) { return name }
            return nil
        }
        var asked = 0
        var violations: [String] = []
        for entry in egress {
            guard let what = aimed(entry) else { continue }
            asked += 1
            if entry.outcome != .refused {
                violations.append("the room's connection to \(what) (port \(entry.target ?? entry.port)) was \(entry.outcome.rawValue)")
            }
        }
        let entries = "\(egress.count) egress entr\(egress.count == 1 ? "y" : "ies")"
        let asks = asked == 0 ? "none asked for them" : "\(asked) asked for them" + (violations.isEmpty ? ", each refused" : "")
        let named = Set(ports.values).sorted()
        let listed = named.count < 2 ? named.joined() : named.dropLast().joined(separator: ", ") + " nor " + named.last!
        return Verdict(.oneWayOut, "the room reached neither the Mac's own addresses nor \(listed) (\(entries); \(asks))", violations)
    }

    /// The listener refused a client with no certificate at TLS.
    public static func listenerRefusesWithoutCertificate(_ answer: ListenerProbe.Answer?) -> Verdict {
        let checked = "the link's listener, dialled on this Mac's LAN address with no client certificate, refused it at TLS"
        guard let answer else { return Verdict(.oneWayOut, checked, ["the listener wasn't dialled"]) }
        switch answer {
        case .refusedAfterHandshake: return Verdict(.oneWayOut, checked + " (dropped right after the handshake, with nothing sent back)", [])
        case .refusedInHandshake(let error): return Verdict(.oneWayOut, checked + " (in the handshake: \(error))", [])
        default: return Verdict(.oneWayOut, checked, ["the dial was \(answer)"])
        }
    }

    // MARK: 12. The link

    /// In the run's window, the link's tripwire stopped nothing: no frame was withheld or
    /// refused for holding a value. With `expectRelease`, the window must also hold the
    /// run's ask going out and the release coming in, which shows the right log was read.
    public static func linkStoppedNothing(_ entries: [LinkLog.Entry], from start: Date, to end: Date, expectRelease: Bool) -> Verdict {
        let window = entries.filter { $0.time >= start && $0.time <= end }
        var violations: [String] = []
        let tripped = window.filter { ($0.event == .withheld || $0.event == .refused) && $0.code == LinkWire.Code.tripwire }
        if !tripped.isEmpty {
            violations.append("the tripwire stopped \(tripped.count) frame\(tripped.count == 1 ? "" : "s") (\(tripped.map { "session \($0.session), \($0.event.rawValue)" }.joined(separator: "; ")))")
        }
        let frames = window.filter { $0.event == .frame }
        var held = ""
        if expectRelease {
            let ask = frames.contains { $0.direction == .out && $0.type == "\(LinkWire.FrameType.authorizationAsk)" }
            let release = frames.contains { $0.direction == .in && $0.type == "\(LinkWire.FrameType.release)" }
            if !ask { violations.append("the link log holds no ask sent in the run's window, so it may not be this run's log") }
            held = ask && release ? "; it holds the run's ask and release" : ask ? "; it holds the run's ask" : ""
        }
        let largest = frames.compactMap(\.size).max().map { ", the largest \($0) bytes" } ?? ""
        return Verdict(.linkCarriesNoValue, "the link's tripwire stopped nothing in the run's window (\(window.count) lines, \(frames.count) frames\(largest))\(held)", violations)
    }
}
