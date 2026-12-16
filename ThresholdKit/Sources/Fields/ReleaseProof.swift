import CryptoKit
import Foundation

/// What the phone's release key signs for one release (milestone 3, work item 6; the profile
/// since milestone 5, item 2; the order since 2026-12-08, its unit prices since milestone 6; the
/// commitment, of any kind, since milestone 6 breadth; as typed parts since milestone 7, B4):
/// the ask's request id and nonce, the delivery profile it names, its endpoint and fields, the
/// fields the default profile fills (`ReleaseChoice`), the commitment the sheet showed
/// (`Commitment`), and the time the person approved. Never a value: a signature over a
/// three-digit security code could be checked against all thousand candidates, which would
/// make it as bad as a hash of the code (milestone 2's rule). The values travel beside the
/// signature, in the same frame, over the mutually authenticated link.
///
/// The bytes: the context string and a zero byte, the request id's 16 bytes, the profile id's
/// 16 bytes, then the nonce, the endpoint's UTF-8, each field's name (sorted) and each name of
/// a field from the default (sorted), each after its length as a big-endian `UInt32` (each
/// list after its count); then the commitment: its kind's id (length-prefixed, as above), its
/// parts' count, and each part in order: its role (length-prefixed), its label (optional), its
/// type's byte (`Commitment.PartType`) and its value. A text, a party and a reference are
/// length-prefixed; a time is its start and end in whole milliseconds since 1970 (two
/// big-endian `Int64`s); money is its minor units (a big-endian `Int64`) and currency code
/// (length-prefixed); a count is a big-endian `Int64`; a line is its name (length-prefixed),
/// detail, quantity and unit price (each optional), then, only when it has one, its detail's
/// label (milestone 8, B4: a 1 and the label, length-prefixed), so a release whose lines name
/// none signs as before, byte for byte. That stays unambiguous because whatever follows a line
/// part starts with a zero byte: the next part's role length, a big-endian `UInt32`, or the
/// approval time, a big-endian `Int64` (until the year 2527). An optional part is a byte, 0
/// when it's absent, or 1 and the part. Then the approval time in whole milliseconds since 1970, as a
/// big-endian `Int64`. An ask for the person's own content (milestone 8, C5) appends the kinds it
/// names (a count, then each kind's id, length-prefixed, sorted) after the time; an ask for none
/// signs as before, byte for byte, and the words are never signed, as values aren't. A new kind
/// signs as these bytes, with no new version. `/1`, which named
/// no profile, `/2`, which named no order, `/3`, which named no unit price, `/4`, which named
/// an order and no other commitment, and `/5`, which signed the first kinds' fields, are no
/// longer accepted.
public enum ReleaseProof {
    public static let context = "threshold-release/6"

    public static func message(request: UUID, profile: UUID, nonce: Data, endpoint: String, fields: [AutofillField],
                               fromDefault: [AutofillField], commitment: Commitment, approvedAt: Date, content: [ReleaseContentKind] = []) -> Data {
        var message = Data(context.utf8)
        message.append(0)
        message.append(contentsOf: withUnsafeBytes(of: request.uuid) { Array($0) })
        message.append(contentsOf: withUnsafeBytes(of: profile.uuid) { Array($0) })
        append(nonce, to: &message)
        append(Data(endpoint.utf8), to: &message)
        append(fields, to: &message)
        append(fromDefault, to: &message)
        append(commitment, to: &message)
        append(UInt64(bitPattern: milliseconds(approvedAt)), to: &message)
        if !content.isEmpty {
            let kinds = Set(content).sorted()
            append(UInt32(kinds.count), to: &message)
            for kind in kinds { append(Data(kind.rawValue.utf8), to: &message) }
        }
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
                              fields: [AutofillField], fromDefault: [AutofillField], commitment: Commitment, approvedAt: Date,
                              content: [ReleaseContentKind] = []) -> Bool {
        guard let key = try? P256.Signing.PublicKey(x963Representation: releaseKey),
              let signature = try? P256.Signing.ECDSASignature(derRepresentation: signature)
        else { return false }
        return key.isValidSignature(signature, for: message(request: request, profile: profile, nonce: nonce, endpoint: endpoint,
                                                            fields: fields, fromDefault: fromDefault, commitment: commitment, approvedAt: approvedAt,
                                                            content: content))
    }

    private static func append(_ fields: [AutofillField], to message: inout Data) {
        let sorted = fields.sorted()
        append(UInt32(sorted.count), to: &message)
        for field in sorted {
            append(Data(field.rawValue.utf8), to: &message)
        }
    }

    private static func append(_ commitment: Commitment, to message: inout Data) {
        append(Data(commitment.kind.rawValue.utf8), to: &message)
        append(UInt32(commitment.parts.count), to: &message)
        for part in commitment.parts {
            append(Data(part.role.utf8), to: &message)
            append(part.label, to: &message)
            message.append(part.value.type.rawValue)
            switch part.value {
            case .text(let words), .party(let words), .reference(let words):
                append(Data(words.utf8), to: &message)
            case .time(let interval):
                append(UInt64(bitPattern: milliseconds(interval.start)), to: &message)
                append(UInt64(bitPattern: milliseconds(interval.end)), to: &message)
            case .money(let total):
                append(UInt64(bitPattern: Int64(total.minorUnits)), to: &message)
                append(Data(total.currency.utf8), to: &message)
            case .count(let count):
                append(UInt64(bitPattern: Int64(count)), to: &message)
            case .line(let line):
                append(Data(line.what.utf8), to: &message)
                append(line.detail, to: &message)
                append(line.quantity, to: &message)
                append(line.unitMinor, to: &message)
                // The detail's label, only when the line has one (milestone 8, B4).
                if let label = line.detailLabel {
                    message.append(1)
                    append(Data(label.utf8), to: &message)
                }
            }
        }
    }

    /// An optional string: 1 and its UTF-8, length-prefixed, or 0 alone.
    private static func append(_ text: String?, to message: inout Data) {
        guard let text else { return message.append(0) }
        message.append(1)
        append(Data(text.utf8), to: &message)
    }

    /// An optional number: 1 and its big-endian `Int64`, or 0 alone.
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
