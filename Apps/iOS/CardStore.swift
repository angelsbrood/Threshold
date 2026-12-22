import Foundation
import Link
import os

/// One task on the phone (work item 7): its card once the Mac has it, and before that the
/// text that was sent ("Sent").
struct TaskEntry: Identifiable, Equatable, Sendable {
    let id: UUID
    /// When the phone first had it: sent from here, or its first card from the Mac. The list
    /// is newest first.
    let seen: Date
    /// The text as it was sent from here, until a card says.
    var sent: String?
    var card: LinkWire.Card?
    /// When the phone granted the Mac its context for the task (milestone 5, item 2).
    var contextRead: Date?

    var text: String? {
        card?.text ?? sent
    }

    var isFinal: Bool {
        card?.state.isFinal ?? false
    }

    /// Notes task `id`'s context read at `time` on its entry, or holds it in `held` for the entry
    /// its first card makes: a task the Mac starts can ask for context before its card arrives
    /// (milestone 9, C2: auth-sim's first site lost its mark so). Whether an entry changed.
    @discardableResult
    static func noteRead(_ id: UUID, at time: Date, in tasks: inout [TaskEntry], held: inout [UUID: Date]) -> Bool {
        guard let index = tasks.firstIndex(where: { $0.id == id }) else {
            held[id] = time
            return false
        }
        tasks[index].contextRead = time
        return true
    }

    /// `card` on its entry, or a new entry first, with the read `held` for it.
    static func apply(_ card: LinkWire.Card, at time: Date, to tasks: inout [TaskEntry], held: inout [UUID: Date]) {
        if let index = tasks.firstIndex(where: { $0.id == card.id }) {
            tasks[index].card = card
        } else {
            tasks.insert(TaskEntry(id: card.id, seen: time, card: card, contextRead: held.removeValue(forKey: card.id)), at: 0)
        }
    }
}

/// The phone's cards, kept in the app's container so they outlive the app (work item 7):
/// `cards.json` in Application Support, readable once the phone has been unlocked after a
/// restart, so an intent run while it's locked can add to it. Finished cards stay as the
/// record until the person deletes one (milestone 6, item 5; until then nothing deleted them,
/// 2026-12-05).
///
/// Only cards are kept. A task the Mac hasn't accepted isn't: it's sent within seconds or
/// not at all (decided 2026-12-05), and if the Mac did accept it, the next session's
/// `CardsSubscribe` brings its card.
struct CardStore: Sendable {
    struct Kept: Codable, Sendable, Equatable {
        var card: LinkWire.Card
        var seen: Date
        /// Absent in a file from before milestone 5's item 2.
        var contextRead: Date?
    }

    let url: URL

    static var standard: CardStore {
        CardStore(url: .applicationSupportDirectory.appending(path: "cards.json"))
    }

    /// The tasks kept, newest first. A file that's missing is no cards; one that isn't
    /// a list of them is logged and treated the same, so the app still opens. A card this version
    /// can't read is left out, and the rest stay (`KeptCards`).
    func load() -> [TaskEntry] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        do {
            let read = try KeptCards.read(Kept.self, from: data)
            if !read.setAside.isEmpty {
                Logger(subsystem: "moon.Threshold", category: "cards")
                    .error("cards: \(read.unread, privacy: .public) kept cards can't be read and \(read.partly, privacy: .public) were read without a commitment; set aside as they were")
                do {
                    try setAside(read.setAside)
                } catch {
                    Logger(subsystem: "moon.Threshold", category: "cards").error("cards: not set aside: \(String(describing: error), privacy: .public)")
                }
            }
            return read.kept
                .map { TaskEntry(id: $0.card.id, seen: $0.seen, card: $0.card, contextRead: $0.contextRead) }
                .sorted { $0.seen > $1.seen }
        } catch {
            Logger(subsystem: "moon.Threshold", category: "cards").error("cards: cards.json can't be read: \(String(describing: error), privacy: .public)")
            return []
        }
    }

    /// The cards this version couldn't read whole, as they were kept (milestone 9, A5):
    /// `cards-unread.json` beside `cards.json`, written before anything is saved over them, for a
    /// later version to read. Nothing shows them; one the person deletes goes from here too.
    var setAsideURL: URL {
        url.deletingLastPathComponent().appending(path: "cards-unread.json")
    }

    private func setAside(_ entries: [Data]) throws {
        try KeptCards.settingAside(entries, in: try? Data(contentsOf: setAsideURL))
            .write(to: setAsideURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    /// The card the person deleted, gone from what was set aside.
    func forget(_ id: UUID) throws {
        guard let file = try? Data(contentsOf: setAsideURL) else { return }
        if let left = try KeptCards.forgetting(id, in: file) {
            try left.write(to: setAsideURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } else {
            try FileManager.default.removeItem(at: setAsideURL)
        }
    }

    /// The cards deleted from this iPhone (milestone 6, item 5), by the revision each had:
    /// `cards-deleted.json` beside `cards.json`, so a later session still names them as held
    /// and the Mac doesn't send them again. Ids and revisions only.
    var deletedURL: URL {
        url.deletingLastPathComponent().appending(path: "cards-deleted.json")
    }

    func loadDeleted() -> [LinkWire.Held] {
        guard let data = try? Data(contentsOf: deletedURL) else { return [] }
        return (try? JSONDecoder().decode([LinkWire.Held].self, from: data)) ?? []
    }

    func saveDeleted(_ deleted: [LinkWire.Held]) throws {
        try FileManager.default.createDirectory(at: deletedURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(deleted).write(to: deletedURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    /// Keeps every task that has a card.
    func save(_ tasks: [TaskEntry]) throws {
        let kept = tasks.compactMap { entry in entry.card.map { Kept(card: $0, seen: entry.seen, contextRead: entry.contextRead) } }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(kept).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
