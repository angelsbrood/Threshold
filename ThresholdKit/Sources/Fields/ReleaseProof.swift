import CryptoKit
import Foundation

/// What the phone's release key signs for one release (milestone 3, work item 6; the profile
/// since milestone 5, item 2; the order since 2026-12-08; its unit prices since milestone 6): the ask's request id and nonce, the
/// delivery profile it names, its endpoint and fields, the fields the default profile fills
/// (`ReleaseChoice`), the order the sheet showed (`CheckoutOrder`), and the time the person
/// approved. Never a value: a signature over a three-digit security code could be checked
/// against all thousand candidates, which would make it as bad as a hash of the code
/// (milestone 2's rule). The values travel beside the signature, in the same frame, over the
/// mutually authenticated link.
///
/// The bytes: the context string and a zero byte, the request id's 16 bytes, the profile id's
/// 16 bytes, then the nonce, the endpoint's UTF-8, each field's name (sorted) and each name of
/// a field from the default (sorted), each after its length as a big-endian `UInt32` (each
/// list after its count); then the order: its lines' count, and each line's name and size
/// (length-prefixed, as above), quantity (a big-endian `Int64`), and a byte, 1 if the line has
/// a unit price and 0 if not, then the price's minor units (a big-endian `Int64`), in the ask's
/// order; then a byte, 1 if the order has a total and 0 if not, and the total's minor units (a
/// big-endian `Int64`) and currency code (length-prefixed); then the approval time in whole
/// milliseconds since 1970, as a big-endian `Int64`. `/1`, which named no profile, `/2`, which
/// named no order, and `/3`, which named no unit price, are no longer accepted.
public enum ReleaseProof {
    public static let context = "threshold-release/4"

    public static func message(request: UUID, profile: UUID, nonce: Data, endpoint: String, fields: [AutofillField],
                               fromDefault: [AutofillField], order: CheckoutOrder, approvedAt: Date) -> Data {
        var message = Data(context.utf8)
        message.append(0)
        message.append(contentsOf: withUnsafeBytes(of: request.uuid) { Array($0) })
        message.append(contentsOf: withUnsafeBytes(of: profile.uuid) { Array($0) })
        append(nonce, to: &message)
        append(Data(endpoint.utf8), to: &message)
        append(fields, to: &message)
        append(fromDefault, to: &message)
        append(order, to: &message)
        append(UInt64(bitPattern: milliseconds(approvedAt)), to: &message)
        return message
    }

    /// The approval time as the proof holds it: whole milliseconds since 1970.
    public static func milliseconds(_ date: Date) -> Int64 {
        Int64((date.timeIntervalSince1970 * 1000).rounded())
    }

    /// `date` cut to the proof's precision, so the time that's sent is the time that's signed.
    public static func truncated(_ date: Date) -> Date {
        Date(timeIntervalSince1970: Double(milliseconds(date)) / 1000)
    }

    /// True if `signature` (ECDSA P-256 over SHA-256, DER, as the Secure Enclave makes it) is
    /// `releaseKey`'s over this release. `releaseKey` is the X9.63 public key pairing kept.
    public static func verify(signature: Data, releaseKey: Data, request: UUID, profile: UUID, nonce: Data, endpoint: String,
                              fields: [AutofillField], fromDefault: [AutofillField], order: CheckoutOrder, approvedAt: Date) -> Bool {
        guard let key = try? P256.Signing.PublicKey(x963Representation: releaseKey),
              let signature = try? P256.Signing.ECDSASignature(derRepresentation: signature)
        else { return false }
        return key.isValidSignature(signature, for: message(request: request, profile: profile, nonce: nonce, endpoint: endpoint,
                                                            fields: fields, fromDefault: fromDefault, order: order, approvedAt: approvedAt))
    }

    private static func append(_ fields: [AutofillField], to message: inout Data) {
        let sorted = fields.sorted()
        append(UInt32(sorted.count), to: &message)
        for field in sorted {
            append(Data(field.rawValue.utf8), to: &message)
        }
    }

    private static func append(_ order: CheckoutOrder, to message: inout Data) {
        append(UInt32(order.lines.count), to: &message)
        for line in order.lines {
            append(Data(line.name.utf8), to: &message)
            append(Data(line.size.utf8), to: &message)
            append(UInt64(bitPattern: Int64(line.quantity)), to: &message)
            append(line.unitMinor, to: &message)
        }
        if let total = order.total {
            message.append(1)
            append(UInt64(bitPattern: Int64(total.minorUnits)), to: &message)
            append(Data(total.currency.utf8), to: &message)
        } else {
            message.append(0)
        }
    }

    /// An optional amount: 1 and its big-endian `Int64`, or 0 alone.
    private static func append(_ amount: Int?, to message: inout Data) {
        guard let amount else { return message.append(0) }
        message.append(1)
        append(UInt64(bitPattern: Int64(amount)), to: &message)
    }

    private static func append(_ bytes: Data, to message: inout Data) {
        append(UInt32(bytes.count), to: &message)
        message.append(bytes)
    }

    private static func append<T: FixedWidthInteger>(_ value: T, to message: inout Data) {
        withUnsafeBytes(of: value.bigEndian) { message.append(contentsOf: $0) }
    }
}
