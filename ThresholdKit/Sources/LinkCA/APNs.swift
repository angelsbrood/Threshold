import CryptoKit
import Foundation
import Link

/// Sends the ask's alert through APNs (work item 6), and a task's Live Activity's updates
/// (milestone 6, item 7), with token authentication: an ES256 token signed by the team's APNs
/// key, renewed every 40 minutes (APNs takes one between 20 and 60 minutes old). Development
/// builds register with the sandbox environment. Each push starts in turn with the process's
/// other URL requests (`TaskStarts`), so an activity's update and an ask's alert sent at once
/// can't lose one to the system's URL filter check (milestone 8, 3f68d81's race).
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

    /// What a push is: an alert, to the app's topic at once; or a Live Activity's update, to the
    /// app's activity topic, at once only when it's `urgent` (the person is needed, or the task
    /// ended), else when the phone's power allows, which APNs doesn't count against the
    /// activity's budget.
    public enum Kind: Sendable, Equatable {
        case alert
        case liveActivity(urgent: Bool)

        var pushType: String {
            switch self {
            case .alert: "alert"
            case .liveActivity: "liveactivity"
            }
        }

        func topic(_ app: String) -> String {
            switch self {
            case .alert: app
            case .liveActivity: app + ".push-type.liveactivity"
            }
        }

        var priority: String {
            switch self {
            case .alert, .liveActivity(urgent: true): "10"
            case .liveActivity(urgent: false): "5"
            }
        }
    }

    private let key: P256.Signing.PrivateKey
    private let keyID: String
    private let teamID: String
    private let topic: String
    /// Where pushes go: `https://` and the environment's host.
    private let origin: String
    private let session: URLSession
    private var token: (value: String, made: Date)?

    public init(key: P256.Signing.PrivateKey, keyID: String, teamID: String, topic: String, environment: Environment = .sandbox,
                session: URLSession = .shared) {
        self.init(key: key, keyID: keyID, teamID: teamID, topic: topic, origin: "https://\(environment.rawValue)", session: session)
    }

    /// Pushes to `origin` in place of APNs: a test's loopback server.
    init(key: P256.Signing.PrivateKey, keyID: String, teamID: String, topic: String, origin: String, session: URLSession) {
        self.key = key
        self.keyID = keyID
        self.teamID = teamID
        self.topic = topic
        self.origin = origin
        self.session = session
    }

    /// Posts `payload` to `device` (a device token, or a Live Activity's) as `kind`.
    /// `collapse` makes a later push with the same id replace this one on the phone; `expires`
    /// is when APNs stops trying. It starts in turn (`TaskStarts`); the request is the same.
    public func send(_ payload: Data, to device: Data, as kind: Kind = .alert, collapse: String? = nil, expires: Date) async throws {
        let (data, response) = try await TaskStarts.data(session, for: try request(payload, to: device, as: kind, collapse: collapse, expires: expires))
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            let reason = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["reason"] as? String ?? ""
            throw Failure(status: status, reason: reason)
        }
    }

    /// The request `send` posts.
    func request(_ payload: Data, to device: Data, as kind: Kind, collapse: String?, expires: Date) throws -> URLRequest {
        let hex = device.map { String(format: "%02x", $0) }.joined()
        var request = URLRequest(url: URL(string: "\(origin)/3/device/\(hex)")!)
        request.httpMethod = "POST"
        request.httpBody = payload
        request.setValue("bearer \(try bearer())", forHTTPHeaderField: "authorization")
        request.setValue(kind.topic(topic), forHTTPHeaderField: "apns-topic")
        request.setValue(kind.pushType, forHTTPHeaderField: "apns-push-type")
        request.setValue(kind.priority, forHTTPHeaderField: "apns-priority")
        if let collapse { request.setValue(String(collapse.prefix(64)), forHTTPHeaderField: "apns-collapse-id") }
        request.setValue(String(Int(expires.timeIntervalSince1970)), forHTTPHeaderField: "apns-expiration")
        return request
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
