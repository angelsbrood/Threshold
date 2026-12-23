import Fields
import Local

/// What a task of milestone 5's and 6's frozen sets commits to, as those sets label it: an order
/// (nil in milestone 5's), a booking, a message, or an answer, which commits to nothing. The sets'
/// tasks name no site, so this says which fields the general register reads for one. Closed, as the
/// sets are: nothing outside the bench reads it, and a new domain's tasks are a scenario file's.
public enum FrozenFamily: String, Sendable, Codable, CaseIterable {
    case order, booking, message, answer

    /// Whether it commits to something.
    public var commits: Bool { self != .answer }

    /// The fields its page asks for.
    public var asked: [AutofillField] {
        switch self {
        case .order: AutofillField.fulfilment.sorted()
        case .booking: AutofillField.contact.sorted()
        case .message, .answer: []
        }
    }

    /// The one general register, in those fields' words (milestone 9, A5 part 3): a message's fills
    /// nothing and has no last mile.
    public var register: Register { .general(asked: asked, commits: commits) }
}
