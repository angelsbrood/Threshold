import Foundation

/// What a release may carry beside a profile's values (milestone 8, C5; DESIGN-Outline 6.1):
/// the person's own content, which the phone makes when the ask arrives and never a vault value.
/// The note is written by code from their headache journal's summary, and the summary goes as a
/// file. The ask names the kinds, and the release key signs that list (`ReleaseProof`). The
/// words travel beside the signature, as values do, and are cleared with them.
public enum ReleaseContentKind: String, Sendable, Codable, CaseIterable, Comparable {
    /// Words for the site's note box.
    case note
    /// The journal's summary, as a file for the site's attachment.
    case summary

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// One piece of released content: its kind, its words, and a file's name and type. Printing or
/// dumping it shows its kind and size, never its words.
public struct ReleasedContent: Sendable, Equatable, Codable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public var kind: ReleaseContentKind
    public var text: String
    public var fileName: String?
    public var fileType: String?

    public init(kind: ReleaseContentKind, text: String, fileName: String? = nil, fileType: String? = nil) {
        self.kind = kind
        self.text = text
        self.fileName = fileName
        self.fileType = fileType
    }

    public var description: String { "‹released \(kind.rawValue), \(text.utf8.count) bytes›" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: EmptyCollection<Mirror.Child>()) }
}
