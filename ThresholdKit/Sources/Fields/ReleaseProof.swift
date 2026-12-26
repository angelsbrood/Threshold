import CryptoKit
import Foundation

/// What the phone's release key signs for one release (milestone 3, work item 6; the profile
/// since milestone 5, item 2; the commitment since 2026-12-08; as typed parts since milestone 7,
/// B4; as the site's facts since milestone 9, A1): the ask's request id and nonce, the profile
/// it names, its endpoint and fields, the fields the default profile fills (`ReleaseChoice`), the
/// commitment the sheet showed (`Commitment`), and the time the person approved. Never a value:
/// a signature over a three-digit security code could be checked against all thousand
/// candidates, which would make it as bad as a hash of the code (milestone 2's rule). The values,
/// and the words the phone makes, travel beside the signature, in the same frame, over the
/// mutually authenticated link.
///
/// The bytes (`threshold-release/7`, as m9-dialect5.md section 5 agreed with the phone's track):
/// the context string and a zero byte; the request id's 16 bytes and the profile id's 16; then
/// the nonce and the endpoint's UTF-8, each after its length as a big-endian `UInt32`; each field's
/// name (sorted), then each name of a field from the default (sorted), each list after its count
/// and each name length-prefixed. Then the commitment: its site and its action, each a 0 when it
/// names none or a 1 and the words, length-prefixed; its facts' count (a `UInt32`) and each fact
/// in the site's order, as its canonical form (`Fact.appendCanonical`: label, group, origin's
/// byte, type's byte, value); and what the phone makes, its count and each one's label and id,
/// length-prefixed. Then, only when the sheet showed any, what the person decided that the site's
/// page has no place for (the person's review, 2026-12-18): a 1, their count (a `UInt32`) and each
/// in the brief's order, as its label (length-prefixed), its relation's name (length-prefixed),
/// its values' count and each value (a 1, its type's byte and `Fact.Value.appendCanonical`; or a 2
/// and a time of day's minutes as a `UInt32`). With none, nothing is added, so an ask without any
/// signs the bytes it always did; a phone that can't show them signs without them, and the Mac's
/// check of its release fails. Then, in the same way and only when there are any, the commitment's
/// chosen facts nobody decided, which the sheet marks (milestone 9, C3): a 2, their count and each
/// one's place among the commitment's facts, ascending, all `UInt32`s. Then, in the same way and
/// only when there are any, those a note of the person's decided, which the sheet marks as theirs
/// (B2): a 3, their count and each one's place. Then, in the same way and only when the person chose
/// whose details go (they changed the draw's suggestion, or it had none), what the ask had suggested:
/// a 4, then a 1 and that profile's 16 bytes, or a 0 for nobody. The profile, the fields and the
/// default's fields above are then the chosen one's. Left as suggested, nothing is added, so an
/// untouched ask signs the bytes it always did; a phone that can't show the choice signs without the
/// mark, and the Mac's check fails. Then, in the same way and only when the sheet showed any, the lines beside
/// the commitment (`SheetLines`): a 5 and their digest, length-prefixed, never their words. Then the approval time in
/// whole milliseconds since 1970, a big-endian `Int64`, whose first byte is a 0 for any time a
/// phone can hold, so no list's mark is read as one.
/// The facts carry everything a sheet shows. `/6`, which signed a kind's typed parts and the content's kinds after the time, and
/// every earlier version, are no longer accepted.
public enum ReleaseProof {
    public static let context = "threshold-release/7"

    public static func message(request: UUID, profile: UUID, nonce: Data, endpoint: String, fields: [AutofillField],
                               fromDefault: [AutofillField], commitment: Commitment, notHeld: [DecidedFact] = [], undecided: [Int] = [],
                               noted: [Int] = [], pick: Authorization.Pick? = nil, beside: Data? = nil, approvedAt: Date) -> Data {
        var message = Data(context.utf8)
        message.append(0)
        message.append(contentsOf: withUnsafeBytes(of: request.uuid) { Array($0) })
        message.append(contentsOf: withUnsafeBytes(of: profile.uuid) { Array($0) })
        append(nonce, to: &message)
        append(Data(endpoint.utf8), to: &message)
        append(fields, to: &message)
        append(fromDefault, to: &message)
        append(commitment, to: &message)
        if !notHeld.isEmpty {
            message.append(1)
            append(UInt32(notHeld.count), to: &message)
            for fact in notHeld {
                append(fact, to: &message)
            }
        }
        for (mark, places) in [(UInt8(2), undecided), (3, noted)] where !places.isEmpty {
            message.append(mark)
            append(UInt32(places.count), to: &message)
            for place in places {
                append(UInt32(clamping: place), to: &message)
            }
        }
        if let pick {
            message.append(4)
            message.append(pick.suggested == nil ? 0 : 1)
            if let suggested = pick.suggested { message.append(contentsOf: withUnsafeBytes(of: suggested.uuid) { Array($0) }) }
        }
        if let beside {
            message.append(5)
            append(beside, to: &message)
        }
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
                              fields: [AutofillField], fromDefault: [AutofillField], commitment: Commitment, notHeld: [DecidedFact] = [],
                              undecided: [Int] = [], noted: [Int] = [], pick: Authorization.Pick? = nil, beside: Data? = nil, approvedAt: Date) -> Bool {
        guard let key = try? P256.Signing.PublicKey(x963Representation: releaseKey),
              let signature = try? P256.Signing.ECDSASignature(derRepresentation: signature)
        else { return false }
        return key.isValidSignature(signature, for: message(request: request, profile: profile, nonce: nonce, endpoint: endpoint,
                                                            fields: fields, fromDefault: fromDefault, commitment: commitment, notHeld: notHeld,
                                                            undecided: undecided, noted: noted, pick: pick, beside: beside, approvedAt: approvedAt))
    }

    private static func append(_ fields: [AutofillField], to message: inout Data) {
        let sorted = fields.sorted()
        append(UInt32(sorted.count), to: &message)
        for field in sorted {
            append(Data(field.rawValue.utf8), to: &message)
        }
    }

    /// The commitment: its site and action (each optional), its facts in order, and what's made.
    private static func append(_ commitment: Commitment, to message: inout Data) {
        append(commitment.site, to: &message)
        append(commitment.action, to: &message)
        append(UInt32(commitment.facts.count), to: &message)
        for fact in commitment.facts {
            fact.appendCanonical(to: &message)
        }
        append(UInt32(commitment.made.count), to: &message)
        for made in commitment.made {
            append(Data(made.label.utf8), to: &message)
            append(Data(made.made.rawValue.utf8), to: &message)
        }
    }

    /// A decided fact: its label, its relation's name, and its values, each after its kind's byte.
    private static func append(_ fact: DecidedFact, to message: inout Data) {
        append(Data(fact.label.utf8), to: &message)
        append(Data(fact.relation.rawValue.utf8), to: &message)
        append(UInt32(fact.values.count), to: &message)
        for value in fact.values {
            switch value {
            case .held(let held):
                message.append(1)
                message.append(held.type.rawValue)
                held.appendCanonical(to: &message)
            case .clock(let clock):
                message.append(2)
                append(UInt32(clamping: clock.minutes), to: &message)
            }
        }
    }

    /// An optional string: 1 and its UTF-8, length-prefixed, or 0 alone.
    private static func append(_ text: String?, to message: inout Data) {
        guard let text else { return message.append(0) }
        message.append(1)
        append(Data(text.utf8), to: &message)
    }

    private static func append(_ bytes: Data, to message: inout Data) {
        append(UInt32(bytes.count), to: &message)
        message.append(bytes)
    }

    private static func append<T: FixedWidthInteger>(_ value: T, to message: inout Data) {
        withUnsafeBytes(of: value.bigEndian) { message.append(contentsOf: $0) }
    }
}
