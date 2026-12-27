import CleanRoom
import Foundation

/// The forms a page sends, each as it goes, for an agent that works on an outline (milestone 9; the planner, 2026-12-26): none is held
/// there, but what the site had set in one, with what its page writes beside a box, belongs on the approval sheet as on a site's own
/// pages. The hold's own script reads them, in its own world, and holds nothing (`FormHoldScript`).
///
/// It hears of a form by the browser's own events: as it's submitted, and as its entries are put together, which is all there is where a
/// page's script sends it. One a script writes out by hand isn't heard. What it hears stays at home, apart from what an outline is made of.
@MainActor
public final class FormWatch {
    /// The forms in the order they went; one that's told twice in a row as it was is one.
    public private(set) var sent: [HeldForm] = []
    /// How many went that couldn't be read.
    public private(set) var unread = 0

    public init() {}

    public func heard(_ form: HeldForm?) {
        guard let form else { return unread += 1 }
        if form != sent.last { sent.append(form) }
    }

    /// Listens on the browser's one page from here on, for as long as `session` is open: before the site opens.
    public func listen(on session: DevToolsSession) async throws {
        _ = try await DevToolsBrowser.waitUntilAllowed(session)
        guard let page = try await session.targets().first(where: { $0.type == "page" }) else { throw FillerPageError(description: "the browser has no page to listen on") }
        let target = try await session.attach(to: page.id), events = session.events()
        Task { @MainActor [weak self] in
            for await event in events { if let told = Self.told(event, target: target) { self?.heard(told.form) } }
        }
        try await session.send("Page.enable", session: target)
        try await session.send("Runtime.enable", session: target)
        try await session.send("Runtime.addBinding", ["name": .string(FormHoldScript.ear), "executionContextName": .string(FormHoldScript.world)], session: target)
        try await session.send("Page.addScriptToEvaluateOnNewDocument", ["source": .string(FormHoldScript.watch), "worldName": .string(FormHoldScript.world)], session: target)
    }

    /// The form `event` tells of, with none where it can't be read; nil for any other event.
    static func told(_ event: DevToolsSession.Event, target: String) -> (form: HeldForm?, Void)? {
        guard event.method == "Runtime.bindingCalled", event.session == target, event.params["name"]?.string == FormHoldScript.ear else { return nil }
        let read = event.params["payload"]?.string.flatMap { try? JSONDecoder().decode(JSONValue.self, from: Data($0.utf8)) }
        return (read.flatMap { try? FormHoldScript.form($0) }, ())
    }
}
