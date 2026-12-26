import Envelope
import Foundation
import Grants
import Link
import Testing

/// The link's vocabulary, its frames' bytes, negotiation, and the roads.
struct LinkWireTests {
    @Test func theVocabularyIsReachsNumbers() {
        #expect(LinkWire.FrameType.allCases.map(\.rawValue) == [1, 2, 10, 11, 12, 30, 31, 32, 33, 34, 35, 50, 51, 52, 55, 56, 60, 61, 62, 63, 64, 65, 66, 67, 68, 69, 70, 71, 72, 73, 74, 75])
        #expect(LinkWire.FrameType.channel == "the link")
        #expect(LinkWire.alpn == "threshold/0")
        #expect(LinkWire.port == 47390)
        #expect(LinkWire.bonjourType == "_threshold._udp")
    }

    @Test func helloOnTheWire() throws {
        let wire = try FrameCodec.encode(LinkWire.Hello(client: "tests"))
        let body = #"{"client":"tests","fields":[],"versions":[5]}"#
        #expect(wire == Data([0, 0, 0, UInt8(body.utf8.count + 1), 1]) + Data(body.utf8))
        let named = try FrameCodec.encode(LinkWire.Hello(client: "tests", fields: [.email, .name]))
        #expect(String(decoding: named.dropFirst(5), as: UTF8.self) == #"{"client":"tests","fields":["email","name"],"versions":[5]}"#)
        let pushing = try FrameCodec.encode(LinkWire.Hello(client: "tests", push: Data([0xAB, 0xCD])))
        #expect(String(decoding: pushing.dropFirst(5), as: UTF8.self) == #"{"client":"tests","fields":[],"push":"q80=","versions":[5]}"#)
    }

    /// Milestone 6: the sources a phone runs grants on, written only when there are some; a
    /// source this build doesn't know is left out, and a hello without the key reads as none. A phone
    /// that can check a site's times says so (milestone 9): one that doesn't, an older build with a
    /// calendar, is never asked.
    @Test func helloNamesItsGrantSources() throws {
        let offering = try FrameCodec.encode(LinkWire.Hello(client: "tests", sources: [.calendar]))
        #expect(String(decoding: offering.dropFirst(5), as: UTF8.self) == #"{"client":"tests","fields":[],"siteTimes":true,"sources":["calendar"],"versions":[5]}"#)
        let newer = Data(#"{"client":"tests","fields":[],"sources":["calendar","mail"],"versions":[5]}"#.utf8)
        let read = try JSONDecoder().decode(LinkWire.Hello.self, from: newer)
        #expect(read.sources == [.calendar] && !read.siteTimes)
        #expect(!LinkWire.Hello(client: "tests", sources: [.health]).siteTimes)
        // One that shows what a site's form needs says so too (milestone 9, stepping in).
        let asking = try FrameCodec.encode(LinkWire.Hello(client: "tests", boxes: true))
        #expect(String(decoding: asking.dropFirst(5), as: UTF8.self) == #"{"boxes":true,"client":"tests","fields":[],"versions":[5]}"#)
        #expect(!read.boxes)
        let older = Data(#"{"client":"tests","fields":[],"versions":[5]}"#.utf8)
        #expect(try JSONDecoder().decode(LinkWire.Hello.self, from: older) == LinkWire.Hello(client: "tests"))
    }

    @Test func helloAckOnTheWire() throws {
        let ack = LinkWire.HelloAck(version: 1, cluster: "abc", roads: [.init(host: "192.0.2.7", port: 47390)])
        let wire = try FrameCodec.encode(ack)
        #expect(String(decoding: wire.dropFirst(5), as: UTF8.self) == #"{"cluster":"abc","roads":[{"host":"192.0.2.7","port":47390}],"version":1}"#)
        #expect(wire[4] == 2)
        var reader = FrameReassembler<LinkWire.FrameType>()
        #expect(try reader.feed(wire).first?.decode(LinkWire.HelloAck.self) == ack)
    }

    @Test func negotiation() {
        // Dialect 5 only (milestone 9, A1): a build that offers only 4 (commitments by kind,
        // `threshold-release/6`), 3 (no Health grant), 2 (`/5`) or 1 is refused.
        #expect(LinkWire.dialects == [5])
        #expect(LinkWire.negotiate(offered: [5]) == 5)
        #expect(LinkWire.negotiate(offered: [4]) == nil)
        #expect(LinkWire.negotiate(offered: [3]) == nil)
        #expect(LinkWire.negotiate(offered: [2]) == nil)
        #expect(LinkWire.negotiate(offered: [1]) == nil)
        #expect(LinkWire.negotiate(offered: [6, 5, 4, 3, 2, 1, 0]) == 5)
        #expect(LinkWire.negotiate(offered: [0]) == nil)
        #expect(LinkWire.negotiate(offered: []) == nil)
        #expect(LinkWire.negotiate(offered: [1, 2], supported: [2, 1]) == 2)
    }

    @Test func theCAHashIsUnpaddedBase64URLOfSHA256() {
        #expect(LinkWire.caHash(der: Data()) == "47DEQpj8HBSa-_TImW-5JCeuQeRkm5NMpJWZG3hSuFU")
        #expect(LinkWire.serviceName(caHash: "47DEQpj8HBSa") == "Threshold 47DEQp")
        #expect(LinkWire.txt(caHash: "h") == ["ca": "h", "v": "5"])
    }

    @Test func aTypeOutsideTheVocabularyEndsTheReadAtItsHeader() throws {
        var reader = FrameReassembler<LinkWire.FrameType>()
        // Type 99, outside every band. Header only.
        #expect(throws: EnvelopeError.unknownFrameType(99, channel: "the link")) { try reader.feed(Data([0, 0, 0, 3, 99])) }
    }

    @Test func aLengthOverTheCapEndsTheReadAtItsHeader() throws {
        var reader = FrameReassembler<LinkWire.FrameType>()
        let length = FrameCodec.maxFrameLength + 1
        let header = withUnsafeBytes(of: length.bigEndian) { Data($0) } + Data([10])
        #expect(throws: EnvelopeError.frameTooLarge(length)) { try reader.feed(header) }
    }

    @Test func roadsAreTheUpWiFiAndEthernetAddresses() {
        let interfaces: [Roads.Interface] = [
            .init(name: "lo0", address: "127.0.0.1", up: true),
            .init(name: "en0", address: "192.168.1.20", up: true),
            .init(name: "en1", address: "192.168.7.4", up: false),
            .init(name: "en5", address: "169.254.10.2", up: true),
            .init(name: "utun3", address: "10.8.0.2", up: true),
            .init(name: "awdl0", address: "10.9.0.1", up: true),
            .init(name: "llw0", address: "10.9.0.2", up: true),
            .init(name: "anpi0", address: "10.9.0.3", up: true),
            .init(name: "bridge100", address: "192.168.2.1", up: true),
            .init(name: "en7", address: "10.0.0.5", up: true),
            .init(name: "en8", address: "10.0.0.5", up: true),
        ]
        #expect(Roads.select(interfaces, port: 47390) == [.init(host: "192.168.1.20", port: 47390), .init(host: "10.0.0.5", port: 47390)])
    }

    @Test func aDiallerDropsLoopbackRoads() {
        let roads: [LinkWire.Road] = [.init(host: "127.0.0.1", port: 1), .init(host: "::1", port: 1), .init(host: "192.168.1.20", port: 1)]
        #expect(Roads.dialable(roads) == [.init(host: "192.168.1.20", port: 1)])
    }

    @Test func thisMacsRoadsAreAllSelectable() {
        let roads = Roads.current(port: 47390)
        #expect(roads.allSatisfy { !$0.host.hasPrefix("127.") && $0.port == 47390 })
    }
}
