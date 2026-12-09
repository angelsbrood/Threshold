import CryptoKit
import Fields
import Foundation
import Household
@testable import Link
@testable import LinkCA
import Testing

/// The ask's push (work item 6): what it says, which Apple sees, and the APNs token.
struct PushTests {
    static func ask(_ fields: [AutofillField] = DemoFields.asked, label: String = SyntheticProfile.label) -> LinkWire.AuthorizationAsk {
        LinkWire.AuthorizationAsk(request: UUID(), task: UUID(), endpoint: "http://shop.threshold.test", fields: fields, profile: SyntheticProfile.id,
                                  label: label, fromDefault: [], commitment: .shirt, nonce: Data(repeating: 1, count: 32),
                                  expires: Date(timeIntervalSince1970: 1_800_000_300))
    }

    static func question(profiles: Int = 2, sensitive: Int = 1, missing: Bool = false) -> LinkWire.DrawQuestion {
        LinkWire.DrawQuestion(request: UUID(), task: UUID(),
                              question: DrawQuestion(profiles: (0..<profiles).map { _ in UUID() }, sensitive: (0..<sensitive).map { _ in UUID() },
                                                     missing: missing),
                              expires: Date(timeIntervalSince1970: 1_800_000_300))
    }

    enum DemoFields {
        /// The mock shop's checkout asks for these ten.
        static let asked: [AutofillField] = [.ccCSC, .ccExp, .ccName, .ccNumber, .country, .email, .name, .postalCode, .streetAddress, .tel]
    }

    static func decode(_ payload: Data?, key: String = "request") throws -> (title: String, body: String, request: String, alert: [String: String]) {
        let data = try #require(payload)
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let aps = try #require(object["aps"] as? [String: Any])
        let alert = try #require(aps["alert"] as? [String: String])
        #expect(Set(object.keys) == ["aps", key])
        // Time Sensitive (milestone 6, item 7): each waits five minutes at most.
        #expect(Set(aps.keys) == ["alert", "sound", "interruption-level"])
        #expect(aps["interruption-level"] as? String == "time-sensitive")
        return (try #require(alert["title"]), try #require(alert["body"]), try #require(object[key] as? String), alert)
    }

    /// The person decided (2026-12-09) that the push says only what kind of thing waits: Apple
    /// sees it. No task's words, no shop, no field, no label.
    @Test func theAsksPushSaysAnOrderIsReadyAndNothingOfIt() throws {
        let ask = Self.ask([.name, .ccNumber], label: "Studio")
        let payload = try #require(PushSummary.payload(for: ask))
        let (title, body, request, alert) = try Self.decode(payload)
        #expect(title == "Ready to send your order")
        #expect(body == "Open Threshold to check it and send with Face ID.")
        #expect(request == ask.request.uuidString)
        // The phone words it: the English is the key its String Catalog looks up.
        #expect(alert["title-loc-key"] == title && alert["loc-key"] == body)
        let text = try #require(String(data: payload, encoding: .utf8))
        for word in ["shop.threshold.test", "Studio", "Home", "card number", "name"] {
            #expect(!text.contains(word), "the push names \(word)")
        }
        // The positive control: the same search finds a word the payload does hold.
        #expect(text.contains("Face ID"))
    }

    @Test func theQuestionsPushSaysThereIsAQuestionAndNothingOfIt() throws {
        let question = Self.question(profiles: 2, sensitive: 1, missing: true)
        let (title, body, request, alert) = try Self.decode(PushSummary.payload(for: question), key: "question")
        #expect(title == "Threshold has a question")
        #expect(body == "Open Threshold to answer. The task waits up to 5 minutes.")
        #expect(request == question.request.uuidString)
        #expect(alert["title-loc-key"] == title && alert["loc-key"] == body)
    }

    /// The phone reads each push's request back from the payload as it gets it: the tap opens
    /// that request, and its notification goes once the request ends (the Siri sitting,
    /// 2026-12-09).
    @Test func thePhoneReadsEachPushsRequest() throws {
        let ask = Self.ask(), question = Self.question()
        for (payload, request) in [(PushSummary.payload(for: ask), ask.request), (PushSummary.payload(for: question), question.request)] {
            let data = try #require(payload)
            let info = try #require(JSONSerialization.jsonObject(with: data) as? [AnyHashable: Any])
            #expect(PushSummary.request(in: info) == request)
        }
        #expect(PushSummary.request(in: ["aps": ["alert": "x"]]) == nil)
        #expect(PushSummary.request(in: ["question": "not an id"]) == nil)
    }

    /// Every ask's push is the same but for its request id, whatever the ask names.
    @Test func everyAsksPushIsTheSameButItsRequest() throws {
        let one = try Self.decode(PushSummary.payload(for: Self.ask()))
        let other = try Self.decode(PushSummary.payload(for: Self.ask([.email], label: "at \(SyntheticProfile.canaries[0])")))
        #expect(one.title == other.title && one.body == other.body && one.request != other.request)
    }

    /// The unit test the plan asks for: no push payload holds a value the vault could release,
    /// with each canary in the ask's label in turn.
    @Test func noPayloadHoldsAValue() throws {
        let needles = SyntheticProfile.canaries.flatMap { canary in
            [Data(canary.utf8), (try? JSONEncoder().encode(canary)).map { Data($0.dropFirst().dropLast()) }].compactMap { $0 }
        }
        for canary in SyntheticProfile.canaries {
            let ask = try #require(PushSummary.payload(for: Self.ask(label: "at \(canary)")))
            let question = try #require(PushSummary.payload(for: Self.question()))
            #expect(!needles.contains { ask.range(of: $0) != nil || question.range(of: $0) != nil })
        }
        // The positive control: the same check finds a canary in a payload that holds one.
        let planted = try JSONSerialization.data(withJSONObject: ["aps": ["alert": ["body": SyntheticProfile.canaries[0]]]])
        #expect(needles.contains { planted.range(of: $0) != nil })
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
