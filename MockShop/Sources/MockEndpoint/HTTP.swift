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

/// Where `response` leads: each address its page carries (`href` and `src`), as the page writes it, and the one it sends the
/// browser to. A log keeps them, so that an address the site made can be told from one someone typed (milestone 9, the mask).
public func addresses(of response: Response) async -> [String] {
    var found = response.headers[.location].map { [$0] } ?? []
    guard response.headers[.contentType]?.hasPrefix("text/html") == true else { return found }
    let page = Page()
    try? await response.body.write(page)
    for match in page.text.matches(of: /<[^>]*?\s(?:href|src)="([^"]*)"/) {
        let address = [("&quot;", "\""), ("&#39;", "'"), ("&lt;", "<"), ("&gt;", ">"), ("&amp;", "&")].reduce(String(match.1)) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
        if !found.contains(address) { found.append(address) }
    }
    return found
}
private final class Page: ResponseBodyWriter {
    private(set) var text = ""
    func write(_ buffer: ByteBuffer) async throws { text += String(buffer: buffer) }
    func finish(_ trailingHeaders: HTTPFields?) async throws {}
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

/// `multipart/form-data`, how a browser posts a form with a file (milestone 8, C5: a patient
/// portal's note and attachment). Each part's name, its file's name and type when it's a file,
/// and its bytes.
public struct Multipart: Sendable, Equatable {
    public struct Part: Sendable, Equatable {
        public var name: String
        public var filename: String?
        public var contentType: String?
        public var data: Data

        public init(name: String, filename: String? = nil, contentType: String? = nil, data: Data) {
            self.name = name
            self.filename = filename
            self.contentType = contentType
            self.data = data
        }

        /// A part with no file, as text.
        public var text: String? { filename == nil ? String(data: data, encoding: .utf8) : nil }
    }

    public var parts: [Part]

    public init(parts: [Part]) {
        self.parts = parts
    }

    /// Each part without a file, by name, as `Form.parse` gives a form: the first of a name wins.
    public var fields: [String: String] {
        parts.reduce(into: [:]) { fields, part in
            if fields[part.name] == nil, let text = part.text { fields[part.name] = text }
        }
    }

    /// The first part named `name` that holds a file.
    public func file(_ name: String) -> Part? {
        parts.first { $0.name == name && $0.filename != nil }
    }

    /// The boundary a `Content-Type` header names, when it's multipart/form-data.
    public static func boundary(_ contentType: String?) -> String? {
        guard let contentType, contentType.lowercased().hasPrefix("multipart/form-data") else { return nil }
        for parameter in contentType.split(separator: ";").dropFirst() {
            let pair = parameter.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if pair.count == 2, pair[0].lowercased() == "boundary" {
                let value = pair[1].trimmingCharacters(in: CharacterSet(charactersIn: "\""))
                return value.isEmpty ? nil : value
            }
        }
        return nil
    }

    /// The parts of `body` between `boundary`'s lines; nil when it isn't one.
    public static func parse(_ body: Data, boundary: String) -> Multipart? {
        let bytes = [UInt8](body)
        let delimiter = [UInt8]("--\(boundary)".utf8)
        var starts: [Int] = []
        var index = 0
        while let found = find(delimiter, in: bytes, from: index) {
            starts.append(found)
            index = found + delimiter.count
        }
        guard starts.count >= 2 else { return nil }
        var parts: [Part] = []
        for (start, next) in zip(starts, starts.dropFirst()) {
            var from = start + delimiter.count
            // The boundary's line ends with CRLF; the last one with "--".
            guard from + 2 <= bytes.count, bytes[from] == 13, bytes[from + 1] == 10 else { return nil }
            from += 2
            // The part's body ends with CRLF before the next boundary.
            let end = next - 2
            guard end >= from, bytes[end] == 13, bytes[end + 1] == 10 else { return nil }
            let chunk = Array(bytes[from..<end])
            guard let split = find([13, 10, 13, 10], in: chunk, from: 0) else { return nil }
            let head = String(decoding: chunk[..<split], as: UTF8.self)
            let data = Data(chunk[(split + 4)...])
            var name: String?
            var filename: String?
            var contentType: String?
            for line in head.components(separatedBy: "\r\n") {
                let lower = line.lowercased()
                if lower.hasPrefix("content-disposition:") {
                    name = quoted("name", in: line)
                    filename = quoted("filename", in: line)
                } else if lower.hasPrefix("content-type:") {
                    contentType = line.dropFirst("content-type:".count).trimmingCharacters(in: .whitespaces)
                }
            }
            guard let name else { return nil }
            parts.append(Part(name: name, filename: filename, contentType: contentType, data: data))
        }
        return Multipart(parts: parts)
    }

    /// A request's body as multipart/form-data, or nil when it's sent another way.
    public static func read(_ request: Request) async throws -> Multipart? {
        guard let boundary = boundary(request.headers[.contentType]) else { return nil }
        let body = try await request.body.collect(upTo: Form.maxBody)
        return parse(Data(body.readableBytesView), boundary: boundary)
    }

    /// The value of `key="…"` in a Content-Disposition line.
    static func quoted(_ key: String, in line: String) -> String? {
        for parameter in line.split(separator: ";").dropFirst() {
            let pair = parameter.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if pair.count == 2, pair[0].lowercased() == key {
                return pair[1].hasPrefix("\"") && pair[1].hasSuffix("\"") && pair[1].count >= 2 ? String(pair[1].dropFirst().dropLast()) : pair[1]
            }
        }
        return nil
    }

    static func find(_ needle: [UInt8], in haystack: [UInt8], from start: Int) -> Int? {
        guard !needle.isEmpty, haystack.count >= needle.count, start <= haystack.count - needle.count else { return nil }
        var index = start
        while index <= haystack.count - needle.count {
            if haystack[index] == needle[0], Array(haystack[index..<(index + needle.count)]) == needle { return index }
            index += 1
        }
        return nil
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
