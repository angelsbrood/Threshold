import Foundation
import Synchronization

/// One line of the shop's log: a request the storefront received, an order it took, a
/// checkout signal, a cart held for a handoff, a reset, or the variant the storefront serves
/// from then on. Requests are logged exactly as received, headers and body included. An order
/// follows the request that placed it.
public struct ShopRecord: Sendable, Codable, Equatable {
    public enum Kind: String, Sendable, Codable {
        case request
        case order
        case checkoutSignal = "checkout-signal"
        /// A session's cart, held for a handoff (2026-12-08): `Shop.holdCart(session:)`.
        case hold
        case reset
        case variant
    }

    public var kind: Kind
    /// The request's sequence number. An order or a signal carries its request's; a hold, a
    /// reset or a variant takes the next one.
    public var seq: Int
    public var time: Date

    // A request.
    public var method: String?
    /// The Host header, which HTTP types keep apart from the other fields.
    public var authority: String?
    /// The path and query, as sent.
    public var target: String?
    /// Every other header, in the order received, as name and value.
    public var headers: [[String]]?
    public var body: String?
    /// "base64" when the body isn't UTF-8 text.
    public var bodyEncoding: String?
    public var status: Int?
    public var responseBytes: Int?
    public var milliseconds: Double?

    // An order.
    public var order: OrderRecord?

    // A checkout signal.
    public var signal: CheckoutSignal?

    // A held cart.
    public var hold: CartHold?

    // A variant, and its site layout when that isn't A.
    public var variant: ShopVariant?
    public var layout: SiteLayout?

    init(kind: Kind, seq: Int, time: Date) {
        self.kind = kind
        self.seq = seq
        self.time = time
    }

    /// Decodes one line of the log file.
    public static func decode(line: some StringProtocol) throws -> ShopRecord {
        try ShopLog.decoder.decode(ShopRecord.self, from: Data(line.utf8))
    }
}

/// The log file: JSON lines with sorted keys, appended and flushed one record at a time.
/// The records are kept in memory too, for whoever runs the shop.
final class ShopLog: Sendable {
    let url: URL
    private let state: Mutex<(handle: FileHandle, records: [ShopRecord])>

    /// Appends to `url`, creating it if needed. The folder must exist: the shop's owner names it.
    init(url: URL) throws {
        self.url = url
        if !FileManager.default.fileExists(atPath: url.path) {
            guard FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
                throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: url.path])
            }
        }
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        state = Mutex((handle, []))
    }

    deinit {
        state.withLock { try? $0.handle.close() }
    }

    func append(_ record: ShopRecord) {
        // A record that can't be encoded or written is a bug in the shop; say so loudly.
        let line = try! Self.encoder.encode(record) + Data("\n".utf8)
        state.withLock { state in
            try! state.handle.write(contentsOf: line)
            state.records.append(record)
        }
    }

    var records: [ShopRecord] {
        state.withLock { $0.records }
    }

    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(timeFormat.format(date))
        }
        return encoder
    }()

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            return try timeFormat.parse(text)
        }
        return decoder
    }()

    private static let timeFormat = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
}
