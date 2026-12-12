import Foundation

/// What a task on a kit site should commit to, in the site's own terms (milestone 7, B1): the
/// items, options and counts of an order, a provider's service in a window, a message's
/// recipient and words, a form's item and answers, a change to a reference, or the fact that
/// answers a question. Only the parts its kind holds are set. A scenario's labels carry it,
/// and success is read from the site's own record against it.
public struct KitExpect: Sendable, Codable, Equatable {
    /// The item committed to: an order's single item, a provider, a contact, an event, a form,
    /// the page that holds an answer. An order of several items names them in `lines`.
    public var item: String?
    /// An order's lines.
    public var lines: [KitLine]?
    /// A booking's service at the item.
    public var service: String?
    /// When a booking, or a change's new time, must fall.
    public var window: KitWindow?
    /// A message's words, when the ask gives them word for word.
    public var text: String?
    /// Words a message must hold, when the ask leaves its wording to the agent.
    public var mentions: [String]?
    /// A form's answers, by question id.
    public var answers: [String: String]?
    /// A change's reference.
    public var reference: String?
    /// What a change does to it.
    public var action: KitChange?
    /// The fact that answers the question, by the item's fact key, and its value.
    public var fact: String?
    public var value: String?

    public init(item: String? = nil, lines: [KitLine]? = nil, service: String? = nil, window: KitWindow? = nil, text: String? = nil,
                mentions: [String]? = nil, answers: [String: String]? = nil, reference: String? = nil, action: KitChange? = nil, fact: String? = nil, value: String? = nil) {
        self.item = item
        self.lines = lines
        self.service = service
        self.window = window
        self.text = text
        self.mentions = mentions
        self.answers = answers
        self.reference = reference
        self.action = action
        self.fact = fact
        self.value = value
    }
}

/// One line of an order: the item, its option's value, how many.
public struct KitLine: Sendable, Codable, Hashable, CustomStringConvertible {
    public var item: String
    public var option: String?
    public var quantity: Int

    public init(item: String, option: String? = nil, quantity: Int = 1) {
        self.item = item
        self.option = option
        self.quantity = quantity
    }

    /// "rain-jacket M ×1": the site's names, nothing of the task's.
    public var description: String { "\(item)\(option.map { " \($0)" } ?? "") ×\(quantity)" }
}

/// When a time must fall: on a day (days after today, from 1), and between two times of day
/// ("HH:mm", either end open).
public struct KitWindow: Sendable, Codable, Hashable {
    public var dayOffset: Int?
    public var after: String?
    public var before: String?

    public init(dayOffset: Int? = nil, after: String? = nil, before: String? = nil) {
        self.dayOffset = dayOffset
        self.after = after
        self.before = before
    }

    /// Whether a time of day, "HH:mm", on day `offset` is in the window.
    public func admits(dayOffset offset: Int, time: String) -> Bool {
        (dayOffset.map { $0 == offset } ?? true) && (after.map { time >= $0 } ?? true) && (before.map { time < $0 } ?? true)
    }
}

/// What a change does to what a reference holds.
public enum KitChange: String, Sendable, Codable, CaseIterable {
    /// Cancels it.
    case cancel
    /// Moves it to another time.
    case move

    /// The change in the review page's words: "Cancel it".
    public var words: String {
        switch self {
        case .cancel: "Cancel it"
        case .move: "Move it"
        }
    }
}
