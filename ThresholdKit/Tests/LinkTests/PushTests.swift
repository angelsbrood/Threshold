import CryptoKit
import Fields
import Foundation
@testable import Link
@testable import LinkCA
import Testing

/// The ask's push (work item 6): its summary, which Apple sees, and the APNs token.
struct PushTests {
    static func ask(_ fields: [AutofillField] = DemoFields.asked) -> LinkWire.AuthorizationAsk {
        LinkWire.AuthorizationAsk(request: UUID(), task: UUID(), endpoint: "http://shop.threshold.test", fields: fields,
                                  nonce: Data(repeating: 1, count: 32), expires: Date(timeIntervalSince1970: 1_800_000_300))
    }

    enum DemoFields {
        /// The mock shop's checkout asks for these ten.
        static let asked: [AutofillField] = [.ccCSC, .ccExp, .ccName, .ccNumber, .country, .email, .name, .postalCode, .streetAddress, .tel]
    }

    static func decode(_ payload: Data?) throws -> (title: String, body: String, request: String) {
        let data = try #require(payload)
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let aps = try #require(object["aps"] as? [String: Any])
        let alert = try #require(aps["alert"] as? [String: String])
        return (try #require(alert["title"]), try #require(alert["body"]), try #require(object["request"] as? String))
    }

    @Test func theSummaryNamesTheTaskTheEndpointAndTheFields() throws {
        let ask = Self.ask([.name, .ccNumber])
        let (title, body, request) = try Self.decode(PushSummary.payload(for: ask, text: "Buy a plain white t-shirt"))
        #expect(title == "Face ID needed")
        #expect(body.hasPrefix("“Buy a plain white t-shirt”: shop.threshold.test asks for your "))
        #expect(body.contains("card number") && body.contains("name"))
        #expect(request == ask.request.uuidString)
    }

    /// The unit test the plan asks for: no push payload holds a value the vault could release.
    /// The shop's ten fields, with each canary planted in the task's text in turn.
    @Test func noPayloadHoldsAValue() throws {
        let needles = SyntheticProfile.canaries.flatMap { canary in
            [Data(canary.utf8), (try? JSONEncoder().encode(canary)).map { Data($0.dropFirst().dropLast()) }].compactMap { $0 }
        }
        let texts = ["Buy a plain white t-shirt"] + SyntheticProfile.canaries.map { "ship it to \($0) please" }
        for text in texts {
            let payload = try #require(PushSummary.payload(for: Self.ask(), text: text))
            #expect(!needles.contains { payload.range(of: $0) != nil })
        }
        // The positive control: the same check finds a canary in a payload that holds one.
        let planted = try JSONSerialization.data(withJSONObject: ["aps": ["alert": ["body": SyntheticProfile.canaries[0]]]])
        #expect(needles.contains { planted.range(of: $0) != nil })
    }

    @Test func aTaskThatWouldTripTheTripwireIsLeftOutOfTheSummary() throws {
        let (_, body, _) = try Self.decode(PushSummary.payload(for: Self.ask([.name]), text: "ship it to \(SyntheticProfile.canaries[0])"))
        #expect(body == "shop.threshold.test asks for your name.")
    }

    @Test func aLongTaskIsShortened() throws {
        let (_, body, _) = try Self.decode(PushSummary.payload(for: Self.ask([.name]), text: String(repeating: "a", count: 500)))
        #expect(body.hasPrefix("“" + String(repeating: "a", count: PushSummary.maxText - 1) + "…”: "))
    }

    @Test func theTokenIsES256OverItsHeaderAndClaims() throws {
        let key = P256.Signing.PrivateKey()
        let token = try APNsClient.token(key: key, keyID: "ABC123DEFG", teamID: "TEAM123456", issuedAt: Date(timeIntervalSince1970: 1_800_000_000))
        let parts = token.split(separator: ".").map(String.init)
        #expect(parts.count == 3)
        func json(_ part: String) throws -> [String: Any] {
            var base64 = part.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
            let data = try #require(Data(base64Encoded: base64))
            return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        }
        #expect(try json(parts[0]) as? [String: String] == ["alg": "ES256", "kid": "ABC123DEFG"])
        let claims = try json(parts[1])
        #expect(claims["iss"] as? String == "TEAM123456" && claims["iat"] as? Int == 1_800_000_000)
        #expect(!token.contains("=") && !token.contains("+") && !token.contains("/"))
        var base64 = parts[2].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
        let raw = try #require(Data(base64Encoded: base64))
        let signature = try P256.Signing.ECDSASignature(rawRepresentation: raw)
        #expect(key.publicKey.isValidSignature(signature, for: Data((parts[0] + "." + parts[1]).utf8)))
    }

    @Test func theTokenIsKeptForFortyMinutes() async throws {
        let client = APNsClient(key: P256.Signing.PrivateKey(), keyID: "ABC123DEFG", teamID: "TEAM123456", topic: "moon.Threshold")
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let first = try await client.bearer(now: start)
        #expect(try await client.bearer(now: start.addingTimeInterval(39 * 60)) == first)
        #expect(try await client.bearer(now: start.addingTimeInterval(41 * 60)) != first)
    }

    @Test func theKeyFileGivesItsKeyIDByItsName() throws {
        let folder = URL.temporaryDirectory.appending(path: "apns-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let key = P256.Signing.PrivateKey()
        let file = folder.appending(path: "AuthKey_ABC123DEFG.p8")
        try key.pemRepresentation.write(to: file, atomically: true, encoding: .utf8)
        let read = try APNsClient.readKeyFile(file)
        #expect(read.keyID == "ABC123DEFG" && read.key.rawRepresentation == key.rawRepresentation)
        let misnamed = folder.appending(path: "key.p8")
        try key.pemRepresentation.write(to: misnamed, atomically: true, encoding: .utf8)
        #expect(throws: APNsClient.Failure.self) { try APNsClient.readKeyFile(misnamed) }
    }
}
