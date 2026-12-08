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
}
