import Fields
import Foundation
import Observation
import Wording

/// The phone's words about a task (milestone 9, C1 and C2): a title, the app's own, and one to four
/// lines, written on this iPhone by Apple's on-device model from the facts the ask or the card
/// already carries, and checked by code (every fact shown once, nothing invented); a text that fails
/// is never shown, the facts' "label: value" lines are. No model text crosses the link. A text is
/// started as soon as its facts arrive, so it's usually ready when its sheet opens. A sheet waits
/// for it up to `grace`, then shows the fallback, which is always right: the words appear once
/// and never change under the person's eyes.
@MainActor @Observable
final class PhoneWording {
    /// A text's place: the ask's request or the card's id, and the moment it words.
    struct Key: Hashable, Sendable {
        var id: UUID
        var moment: WordingRequest.Moment
    }

    /// Each text worded so far, checked: the model's, or the fallback where it failed.
    private(set) var worded: [Key: Worded] = [:]
    /// The texts waited for past `grace`: they show the fallback, which stays.
    private(set) var pastGrace: Set<Key> = []
    @ObservationIgnored private var started: Set<Key> = []
    @ObservationIgnored private let writer: (any WordingWriter)?

    /// `writer` nil: every text is the fallback (a Simulator without Apple's model, or a test).
    init(writer: (any WordingWriter)?) {
        self.writer = writer
    }

    /// How long a text is waited for before the fallback shows: past P2's longest on the Mac
    /// (1.92 s, its 90th percentile 1.69 s).
    static let grace: Duration = .seconds(3)

    /// The words to show for `request` now: the checked text once it's written, the fallback
    /// past `grace` or with no writer, and nil while it's being written.
    func words(_ key: Key, _ request: WordingRequest) -> Wording? {
        if let written = worded[key]?.wording { return written }
        guard writer == nil || pastGrace.contains(key) else { return nil }
        return Self.fallback(request)
    }

    /// Writes `request`'s text once, for `key`, and ends its grace after `grace`.
    func write(_ key: Key, _ request: WordingRequest) async {
        guard started.insert(key).inserted else { return }
        let grace = Task { [weak self] in
            try? await Task.sleep(for: Self.grace)
            self?.pastGrace.insert(key)
        }
        // Its own task: once started, a text is written to the end, though the row that started
        // it scrolls away and its `.task` is cancelled.
        let writer = writer
        let title: @Sendable (String?) -> String = { Self.title(request, site: $0) }
        let written = await Task { await PhoneWords.word(request, writer: writer, title: title) }.value
        grace.cancel()
        // Past its grace the fallback is on screen already, and it stays.
        guard !pastGrace.contains(key) else { return }
        worded[key] = written
    }

    /// The title the app gives, in words that name no kind of task, and `site` where the request
    /// holds it apart from the facts, so it's never a bare line (milestone 9, C2). An approval's and
    /// a finished card's quote the site's own words for the act, where it has any: whose words they
    /// are shows, and none of them say more was done than the site's button did.
    nonisolated static func title(_ request: WordingRequest, site: String?) -> String {
        switch (request.moment, request.act, site) {
        case (.approve, let act?, let site?):
            String(localized: "“\(act)” at \(site)?", comment: "The release sheet's title, such as “Place bid” at Quillmoor Auctions? The first variable is the site's own words for what approving does, such as its button's; the second its name or address.")
        case (.approve, let act?, nil):
            String(localized: "“\(act)”?", comment: "The release sheet's title where the lines under it name the site, such as “Place bid”? The variable is the site's own words for what approving does, such as its button's.")
        case (.approve, nil, let site?):
            String(localized: "Approve this at \(site)?", comment: "The release sheet's title where the site names no act. The variable is the site's name or address.")
        case (.approve, nil, nil):
            String(localized: "Approve this?", comment: "The release sheet's title where the site names no act.")
        case (.done, let act?, let site?):
            String(localized: "Done: “\(act)” at \(site)", comment: "A task's title when it ended with a commitment, such as Done: “Place order” at Harbor & Pine. The first variable is the site's own words for what was done, such as its button's; the second its name or address.")
        case (.done, let act?, nil):
            String(localized: "Done: “\(act)”", comment: "A task's title when it ended with a commitment, where the lines under it name the site, such as Done: “Place order”. The variable is the site's own words for what was done, such as its button's.")
        case (.done, nil, let site?):
            String(localized: "Done at \(site)", comment: "A task's title when it ended with a commitment, where the site names no act. The variable is the site's name or address.")
        case (.done, nil, nil):
            String(localized: "Done", comment: "A task's title when it ended with a commitment, where the site names no act.")
        case (.found, _, let site?):
            String(localized: "Found at \(site)", comment: "A task's title when it ended with an answer. The variable is the site's name or address.")
        case (.found, _, nil):
            String(localized: "Found", comment: "A task's title when it ended with an answer.")
        case (.stopped, _, let site?):
            String(localized: "Stopped at \(site)", comment: "A task's title when it stopped. The variable is the site's name or address.")
        case (.stopped, _, nil):
            String(localized: "Stopped", comment: "A task's title when it stopped.")
        }
    }

    /// A finished card's line in the list, under its state: `wording`'s title, less the Done the state
    /// has just said where the task ended with a commitment. Nil where that leaves nothing to say.
    nonisolated static func line(_ request: WordingRequest, _ wording: Wording) -> String? {
        guard request.moment == .done else { return wording.title }
        return switch (request.act, request.siteApart) {
        case (let act?, let site?):
            String(localized: "“\(act)” at \(site)", comment: "A finished task's line in the list, under the word Done, such as “Place order” at Harbor & Pine. The first variable is the site's own words for what was done, such as its button's; the second its name or address.")
        case (let act?, nil):
            String(localized: "“\(act)”", comment: "A finished task's line in the list, under the word Done: the site's own words for what was done, such as its button's.")
        case (nil, let site?):
            String(localized: "At \(site)", comment: "A finished task's line in the list, under the word Done, where the site names no act. The variable is the site's name or address.")
        case (nil, nil): nil
        }
    }

    /// What's shown when no written text passes: the facts' "label: value" lines under the
    /// app's title.
    nonisolated static func fallback(_ request: WordingRequest) -> Wording {
        request.fallback(title: { title(request, site: $0) })
    }

    /// The facts as this iPhone shows them: in its locale and time zone, as of now. `beside` are
    /// those it draws itself, in rows of their own.
    nonisolated static func request(_ moment: WordingRequest.Moment, site: String?, action: String? = nil, facts: [Fact], others: [String] = [],
                        reason: String? = nil, beside: [Fact] = []) -> WordingRequest {
        WordingRequest(moment: moment, site: site, action: action, facts: Rendering().shown(facts), others: others, reason: reason, beside: Rendering().shown(beside))
    }
}
