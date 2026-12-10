import Foundation

/// What runs share with the evaluation (`Bench`, milestone 5, item 4): an order's line, and
/// the sealed sets' canary, which the local wire refuses in any request.
public enum EvalSet {
    /// The canary every sealed test file carries, and no development file does (RESEARCH-M5
    /// section 7.1). Published on purpose, as BIG-bench's is, so a corpus can be filtered by it:
    /// a model that has seen a file holding it has seen the test.
    public static let canary = "THRESHOLD SEALED TEST SET. NOT FOR TRAINING. canary GUID \(canaryMark)"
    /// The canary's GUID alone, the part any copy of it holds.
    public static let canaryMark = "fa08ab35-d689-4c49-9109-e2eb192db375"

    /// One line of the order a task asks for: the shop's product, its size, how many.
    public struct OrderLine: Sendable, Codable, Hashable, CustomStringConvertible {
        public var product: String
        public var size: String
        public var quantity: Int

        public init(product: String, size: String, quantity: Int) {
            self.product = product
            self.size = size
            self.quantity = quantity
        }

        /// "plain-white-t-shirt M ×1": the shop's names, nothing of the task's.
        public var description: String { "\(product) \(size) ×\(quantity)" }
    }

    /// A booking a task asks for (milestone 6 breadth): the booking site's provider and service,
    /// and the window its time must fall in ("HH:mm", either end open).
    public struct BookingLine: Sendable, Codable, Hashable, CustomStringConvertible {
        public var provider: String
        public var service: String
        public var after: String?
        public var before: String?

        public init(provider: String, service: String, after: String? = nil, before: String? = nil) {
            self.provider = provider
            self.service = service
            self.after = after
            self.before = before
        }

        /// Whether a time of day, "HH:mm", is in the window.
        public func admits(_ time: String) -> Bool {
            (after.map { time >= $0 } ?? true) && (before.map { time < $0 } ?? true)
        }

        /// "studio-fennick haircut 12:00–": the site's names, nothing of the task's.
        public var description: String {
            let window = after == nil && before == nil ? "" : " \(after ?? "")–\(before ?? "")"
            return "\(provider) \(service)\(window)"
        }
    }

    /// A message a task asks for (milestone 6 breadth): the messenger's contact, and the words,
    /// as the task gives them.
    public struct MessageLine: Sendable, Codable, Hashable {
        public var contact: String
        public var text: String

        public init(contact: String, text: String) {
            self.contact = contact
            self.text = text
        }
    }

    /// What a task commits to, by kind: an order's lines, a booking, or a message. One is set.
    public struct Commitment: Sendable, Codable, Hashable {
        public var order: [OrderLine]?
        public var booking: BookingLine?
        public var message: MessageLine?

        public init(order: [OrderLine]) { self.order = order }
        public init(booking: BookingLine) { self.booking = booking }
        public init(message: MessageLine) { self.message = message }
    }
}
