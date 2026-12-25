import Facts
import Foundation
import MockEndpoint

/// Sent each time a kit site's commitment page is served with something to commit to: what
/// committing does, in the page's own words (its button's), and the facts the site's record
/// would hold of it (milestone 9, A2: the spec's `commitment`, filled in from the session).
/// None of it is a value of the person's: what they gave the site comes only after the commit.
public struct KitSignal: EndpointSignal {
    /// The commitment page's request's sequence number in the log, or a hold's.
    public var sequence: Int
    public var time: Date
    public var session: String
    public var action: String
    public var facts: [Fact]

    public init(sequence: Int, time: Date, session: String, action: String, facts: [Fact]) {
        self.sequence = sequence
        self.time = time
        self.session = session
        self.action = action
        self.facts = facts
    }
}

/// A commitment made: its number, what was done and the facts the site's record holds of it,
/// and the form's values by field name.
public struct KitConfirmation: Codable, Sendable, Equatable {
    public var number: Int
    public var session: String
    public var action: String
    public var facts: [Fact]
    public var fields: [String: String]
    /// A portal's note and attachment (C5), as the site keeps them in its records: their sizes and
    /// keyed digests, never their words, which are the person's own. Nil elsewhere.
    public var attached: KitAttached?
    /// What the form sent beside its fields, of what the page had already set (`KitVariant.set`).
    public var set: [Fact]?

    public init(number: Int, session: String, action: String, facts: [Fact], fields: [String: String]) {
        self.number = number
        self.session = session
        self.action = action
        self.facts = facts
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
