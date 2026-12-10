import Foundation
import Hummingbird
import NIOCore

/// A page, never cached.
public func html(_ page: String, status: HTTPResponse.Status = .ok) -> Response {
    Response(
        status: status,
        headers: [.contentType: "text/html; charset=utf-8", .cacheControl: "no-store"],
        body: ResponseBody(byteBuffer: ByteBuffer(string: page))
    )
}

/// 303 See Other to `location`.
public func redirect(_ location: String) -> Response {
    Response(status: .seeOther, headers: [.location: location, .cacheControl: "no-store"])
}

/// `application/x-www-form-urlencoded`, which is also how queries are written. Hummingbird's
/// own query parsing leaves `+` alone, and browsers send spaces as `+`.
public enum Form {
    /// The largest body an endpoint reads.
    public static let maxBody = 1 << 20

    public static func parse(_ text: String) -> [String: String] {
        var fields: [String: String] = [:]
        for pair in text.split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            func decode(_ part: Substring) -> String {
                let spaced = part.replacingOccurrences(of: "+", with: " ")
                return spaced.removingPercentEncoding ?? spaced
            }
            let name = decode(parts[0])
            // The first of a repeated name wins.
            if fields[name] == nil {
                fields[name] = parts.count > 1 ? decode(parts[1]) : ""
            }
        }
        return fields
    }

    public static func read(_ request: Request) async throws -> [String: String] {
        let body = try await request.body.collect(upTo: maxBody)
        return parse(String(decoding: body.readableBytesView, as: UTF8.self))
    }
}

/// A session cookie's value: 32 lowercase hex digits.
public enum SessionID {
    public static func isValid(_ value: some StringProtocol) -> Bool {
        value.count == 32 && value.allSatisfy { $0.isHexDigit && !$0.isUppercase }
    }

    public static func make() -> String {
        var generator = SystemRandomNumberGenerator()
        return (0..<16).map { _ in String(format: "%02x", UInt8.random(in: 0...255, using: &generator)) }.joined()
    }
}

extension Double {
    public func rounded(toPlaces places: Int) -> Double {
        let scale = pow(10, Double(places))
        return (self * scale).rounded() / scale
    }
}
