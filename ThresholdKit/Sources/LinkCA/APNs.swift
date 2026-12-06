import CryptoKit
import Foundation
import Link

/// Sends the ask's alert through APNs (work item 6), with token authentication: an ES256
/// token signed by the team's APNs key, renewed every 40 minutes (APNs takes one between 20
/// and 60 minutes old). Development builds register with the sandbox environment.
public actor APNsClient {
    public enum Environment: String, Sendable {
        case sandbox = "api.sandbox.push.apple.com"
        case production = "api.push.apple.com"
    }

    public struct Failure: Error, Sendable, CustomStringConvertible {
        public let status: Int
        /// APNs' reason, such as `BadDeviceToken`: never a value.
        public let reason: String

        public var description: String { "APNs answered \(status)\(reason.isEmpty ? "" : " (\(reason))")" }
    }

    private let key: P256.Signing.PrivateKey
    private let keyID: String
    private let teamID: String
    private let topic: String
    private let environment: Environment
    private let session: URLSession
    private var token: (value: String, made: Date)?

    public init(key: P256.Signing.PrivateKey, keyID: String, teamID: String, topic: String, environment: Environment = .sandbox,
                session: URLSession = .shared) {
        self.key = key
        self.keyID = keyID
        self.teamID = teamID
        self.topic = topic
        self.environment = environment
        self.session = session
    }

    /// Posts `payload` to `device` as an alert. `collapse` makes a later push with the same id
    /// replace this one on the phone; `expires` is when APNs stops trying.
    public func send(_ payload: Data, to device: Data, collapse: String, expires: Date) async throws {
        let hex = device.map { String(format: "%02x", $0) }.joined()
        var request = URLRequest(url: URL(string: "https://\(environment.rawValue)/3/device/\(hex)")!)
        request.httpMethod = "POST"
        request.httpBody = payload
        request.setValue("bearer \(try bearer())", forHTTPHeaderField: "authorization")
        request.setValue(topic, forHTTPHeaderField: "apns-topic")
        request.setValue("alert", forHTTPHeaderField: "apns-push-type")
        request.setValue("10", forHTTPHeaderField: "apns-priority")
        request.setValue(String(collapse.prefix(64)), forHTTPHeaderField: "apns-collapse-id")
        request.setValue(String(Int(expires.timeIntervalSince1970)), forHTTPHeaderField: "apns-expiration")
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            let reason = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["reason"] as? String ?? ""
            throw Failure(status: status, reason: reason)
        }
    }

    /// The provider token, made again once it's 40 minutes old.
    func bearer(now: Date = Date()) throws -> String {
        if let token, now.timeIntervalSince(token.made) < 40 * 60 { return token.value }
        let value = try Self.token(key: key, keyID: keyID, teamID: teamID, issuedAt: now)
        token = (value, now)
        return value
    }

    /// `header.claims.signature`, each base64url: ES256 over the first two, as a raw r‖s.
    static func token(key: P256.Signing.PrivateKey, keyID: String, teamID: String, issuedAt: Date) throws -> String {
        let header = try JSONSerialization.data(withJSONObject: ["alg": "ES256", "kid": keyID], options: [.sortedKeys])
        let claims = try JSONSerialization.data(withJSONObject: ["iss": teamID, "iat": Int(issuedAt.timeIntervalSince1970)], options: [.sortedKeys])
        let signing = base64url(header) + "." + base64url(claims)
        let signature = try key.signature(for: Data(signing.utf8))
        return signing + "." + base64url(signature.rawRepresentation)
    }

    static func base64url(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// The key in an `AuthKey_<key ID>.p8` file, as Apple's developer site gives it (PKCS#8,
    /// PEM), and its key ID from the file's name. Nothing about the key is logged or printed.
    public static func readKeyFile(_ url: URL) throws -> (keyID: String, key: P256.Signing.PrivateKey) {
        let name = url.deletingPathExtension().lastPathComponent
        guard name.hasPrefix("AuthKey_"), name.count > "AuthKey_".count else {
            throw Failure(status: 0, reason: "the key file isn't named AuthKey_<key ID>.p8")
        }
        let pem = try String(contentsOf: url, encoding: .utf8)
        return (String(name.dropFirst("AuthKey_".count)), try P256.Signing.PrivateKey(pemRepresentation: pem))
    }
}
