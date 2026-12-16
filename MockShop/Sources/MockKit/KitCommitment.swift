import Foundation
import MockEndpoint

/// What a kit site's commitment holds, in the site's own words and types (milestone 7, B2):
/// the lines of an order, the provider, service and time of a booking, the recipient and words
/// of a message, a form's answers, a change to a reference. Whoever runs the site maps it to
/// the commitment the phone shows. None of it is a value of the person's.
public struct KitCommitment: Sendable, Codable, Equatable {
    public var kind: KitKind
    /// The party the commitment is with, by name: the site's trading name, a provider, a contact,
    /// the reference's holder.
    public var party: String?
    /// The item committed to, by id: the provider, the contact, the form, the reference's item.
    public var item: String?
    /// The item's name, when the commitment is to it rather than with it: a form's, or what a
    /// change's reference holds (milestone 7, B4).
    public var name: String?
    /// An order's lines, each with its unit price.
    public var lines: [KitCommittedLine]
    /// A booking's service, by name, and its id.
    public var service: String?
    public var serviceID: String?
    /// A booking's, or a moved change's, time.
    public var start: Date?
    public var end: Date?
    /// The time, as the site's calendar names it: days after today and "HH:mm".
    public var dayOffset: Int?
    public var time: String?
    /// Where a booking is.
    public var place: String?
    /// A message's words.
    public var text: String?
    /// A form's answers, in the form's order, each with its question's label.
    public var answers: [KitAnswer]
    /// A change's reference, and what it does.
    public var reference: String?
    public var action: KitChange?
    /// The total, in the site's minor units, or nil when the commitment has no price.
    public var totalMinor: Int?
    public var currency: String
    /// A portal's provider's focus (C5): "Headaches and migraine". Nil elsewhere.
    public var focus: String?

    public init(kind: KitKind, party: String? = nil, item: String? = nil, name: String? = nil, lines: [KitCommittedLine] = [], service: String? = nil,
                serviceID: String? = nil, start: Date? = nil, end: Date? = nil, dayOffset: Int? = nil, time: String? = nil, place: String? = nil,
                text: String? = nil, answers: [KitAnswer] = [], reference: String? = nil, action: KitChange? = nil, totalMinor: Int? = nil,
                currency: String) {
        self.kind = kind
        self.party = party
        self.item = item
        self.name = name
        self.lines = lines
        self.service = service
        self.serviceID = serviceID
        self.start = start
        self.end = end
        self.dayOffset = dayOffset
        self.time = time
        self.place = place
        self.text = text
        self.answers = answers
        self.reference = reference
        self.action = action
        self.totalMinor = totalMinor
        self.currency = currency
    }

    /// Why this isn't `expect`, in a few words, or nil when it is: the same lines in any order,
    /// the same provider and service at a time in the window, the same contact and words (or
    /// every word it must mention), the same form and answers, the same reference, action and
    /// window. An answer commits to nothing, so it's never matched here.
    public func mismatch(_ expect: KitExpect) -> String? {
        switch kind {
        case .order:
            let held = lines.map { KitLine(item: $0.item, option: $0.option, quantity: $0.quantity) }
            let wanted = expect.lines ?? []
            return Self.merged(held) == Self.merged(wanted) ? nil
                : "the order was \(held.map(\.description).joined(separator: ", ")), not \(wanted.map(\.description).joined(separator: ", "))"
        case .booking:
            if item != expect.item { return "the booking was with \(item ?? "no one"), not \(expect.item ?? "no one")" }
            if serviceID != expect.service { return "the service was \(serviceID ?? "none"), not \(expect.service ?? "none")" }
            return outside(expect.window)
        case .message:
            if item != expect.item { return "the message went to \(item ?? "no one"), not \(expect.item ?? "no one")" }
            let words = text ?? ""
            if let wanted = expect.text, words != wanted { return "the message's words were another, of \(words.count) characters" }
            if let missing = (expect.mentions ?? []).first(where: { !words.localizedCaseInsensitiveContains($0) }) {
                return "the message didn't mention \(missing)"
            }
            return nil
        case .form:
            if item != expect.item { return "the form was \(item ?? "none"), not \(expect.item ?? "none")" }
            let given = Dictionary(answers.map { ($0.question, $0.value) }, uniquingKeysWith: { first, _ in first })
            if let wrong = (expect.answers ?? [:]).sorted(by: { $0.key < $1.key }).first(where: { given[$0.key] != $0.value }) {
                return "the answer to \(wrong.key) was \(given[wrong.key] ?? "none"), not \(wrong.value)"
            }
            return nil
        case .change:
            if reference != expect.reference { return "the change was to \(reference ?? "nothing"), not \(expect.reference ?? "nothing")" }
            if action != expect.action { return "the change was \(action?.rawValue ?? "none"), not \(expect.action?.rawValue ?? "none")" }
            return action == .move ? outside(expect.window) : nil
        case .answer:
            return "an answer commits to nothing"
        }
    }

    func outside(_ window: KitWindow?) -> String? {
        guard let window else { return nil }
        guard let dayOffset, let time else { return "the commitment has no time" }
        return window.admits(dayOffset: dayOffset, time: time) ? nil : "the time, day \(dayOffset) at \(time), is outside the window"
    }

    /// Lines with their quantities added up by item and option, sorted.
    static func merged(_ lines: [KitLine]) -> [KitLine] {
        var counts: [KitLine: Int] = [:]
        for line in lines { counts[KitLine(item: line.item, option: line.option, quantity: 0), default: 0] += line.quantity }
        return counts.map { KitLine(item: $0.key.item, option: $0.key.option, quantity: $0.value) }.sorted { $0.description < $1.description }
    }
}

/// An order's line as committed: the item, its name, the option's value, how many, one unit's
/// price, and the option's label, as the site's own record names it (its fieldset's legend,
/// "Ticket"; milestone 8, B4), nil for a line with no option.
public struct KitCommittedLine: Sendable, Codable, Equatable {
    public var item: String
    public var name: String
    public var option: String?
    public var quantity: Int
    public var unitMinor: Int?
    public var optionLabel: String?

    public init(item: String, name: String, option: String?, quantity: Int, unitMinor: Int?, optionLabel: String? = nil) {
        self.item = item
        self.name = name
        self.option = option
        self.quantity = quantity
        self.unitMinor = unitMinor
        self.optionLabel = optionLabel
    }
}

/// A form's answer: its question's id and label, and the value given.
public struct KitAnswer: Sendable, Codable, Equatable {
    public var question: String
    public var label: String
    public var value: String

    public init(question: String, label: String, value: String) {
        self.question = question
        self.label = label
        self.value = value
    }
}

/// Sent each time a kit site's commitment page is served with something to commit to.
public struct KitSignal: EndpointSignal {
    /// The commitment page's request's sequence number in the log, or a hold's.
    public var sequence: Int
    public var time: Date
    public var session: String
    public var commitment: KitCommitment

    public init(sequence: Int, time: Date, session: String, commitment: KitCommitment) {
        self.sequence = sequence
        self.time = time
        self.session = session
        self.commitment = commitment
    }
}

/// A commitment made: its number, the commitment, and the form's values by autocomplete token.
public struct KitConfirmation: Codable, Sendable, Equatable {
    public var number: Int
    public var session: String
    public var commitment: KitCommitment
    public var fields: [String: String]
    /// A portal's note and attachment (C5), as the site keeps them in its records: their sizes and
    /// keyed digests, never their words, which are the person's own. Nil elsewhere.
    public var attached: KitAttached?

    public init(number: Int, session: String, commitment: KitCommitment, fields: [String: String]) {
        self.number = number
        self.session = session
        self.commitment = commitment
        self.fields = fields
    }
}

public typealias KitRecord = EndpointRecord<KitSignal, KitConfirmation>

/// What a portal's commit form carried beside the details (milestone 8, C5), as its records keep
/// it: the note's and the file's sizes and their HMAC-SHA256 under a key the site holds in memory
/// for its life (`KitSite.digest`), the file's name and type. A digest is compared with one of
/// what Threshold released, made the same way; the words never reach a record.
public struct KitAttached: Codable, Sendable, Equatable {
    public var noteBytes: Int
    public var noteDigest: String?
    public var fileName: String?
    public var fileType: String?
    public var fileBytes: Int
    public var fileDigest: String?

    public init(noteBytes: Int, noteDigest: String?, fileName: String?, fileType: String?, fileBytes: Int, fileDigest: String?) {
        self.noteBytes = noteBytes
        self.noteDigest = noteDigest
        self.fileName = fileName
        self.fileType = fileType
        self.fileBytes = fileBytes
        self.fileDigest = fileDigest
    }
}
