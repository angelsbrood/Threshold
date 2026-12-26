import Fields
import Foundation

/// The alert the Mac sends through APNs when an ask or a draw question opens, so the phone
/// hears of it with the app closed (work item 6). Apple sees it, so it says only what kind of
/// thing waits: no task's words, no shop, no field, no profile's label (the person, 2026-12-09,
/// reversing 2026-12-04's summary). The sheet shows the rest a moment later, behind the app.
///
/// The phone words it: each line goes as its loc-key too, the English as the key, so the
/// iPhone's String Catalog says it in the person's language, and an iPhone without the key shows
/// the English. Both are Time Sensitive (milestone 6, item 7): each waits five minutes at most,
/// which is what the level is for. The payload still passes the tripwire, as every frame and
/// push does.
public enum PushSummary {
    public static let title = "Ready for your approval"
    public static let body = "Open Threshold to check it and send with Face ID."
    /// A draw question's (milestone 5, item 2).
    public static let questionTitle = "Threshold has a question"
    public static let questionBody = "Open Threshold to answer. The task waits up to 5 minutes."

    /// The APNs payload for `ask`: the alert, and the request id the tap opens the app on.
    /// Nil only if it would trip the tripwire, which holds no words of the task's.
    public static func payload(for ask: LinkWire.AuthorizationAsk, tripwire: LinkTripwire = .profile) -> Data? {
        payload(title: title, body: body, key: "request", request: ask.request, tripwire: tripwire)
    }

    /// The APNs payload for a draw question; the tap opens the app on `"question"`.
    public static func payload(for question: LinkWire.DrawQuestion, tripwire: LinkTripwire = .profile) -> Data? {
        payload(title: questionTitle, body: questionBody, key: "question", request: question.request, tripwire: tripwire)
    }

    /// The APNs payload for a grant (milestone 6): a question's words, since a grant asks the
    /// person something, and no word of the grant's; the tap opens the app on `"grant"`.
    public static func payload(for grant: LinkWire.GrantAsk, tripwire: LinkTripwire = .profile) -> Data? {
        payload(title: questionTitle, body: questionBody, key: "grant", request: grant.request, tripwire: tripwire)
    }

    /// The APNs payload for a choice (milestone 7, A5): a question's words, since a choice asks
    /// the person something, and no word of the options'; the tap opens the app on `"choice"`.
    public static func payload(for choice: LinkWire.ChoiceAsk, tripwire: LinkTripwire = .profile) -> Data? {
        payload(title: questionTitle, body: questionBody, key: "choice", request: choice.request, tripwire: tripwire)
    }

    /// The APNs payload for a site's open boxes (milestone 9): a question's words, and none of the site's; the tap opens the
    /// app on `"boxes"`.
    public static func payload(for boxes: LinkWire.BoxAsk, tripwire: LinkTripwire = .profile) -> Data? {
        payload(title: questionTitle, body: questionBody, key: "boxes", request: boxes.request, tripwire: tripwire)
    }

    /// The request a push was for, read from its payload as the phone gets it (a
    /// notification's `userInfo`): the ask's or the question's. The tap opens the app on it, and
    /// the phone takes the notification down once the request has ended.
    public static func request(in info: [AnyHashable: Any]) -> UUID? {
        guard let id = (info["request"] ?? info["question"] ?? info["grant"] ?? info["choice"] ?? info["boxes"]) as? String else { return nil }
        return UUID(uuidString: id)
    }

    private static func payload(title: String, body: String, key: String, request: UUID, tripwire: LinkTripwire) -> Data? {
        let payload: [String: Any] = [
            "aps": ["alert": ["title": title, "body": body, "title-loc-key": title, "loc-key": body], "sound": "default",
                    "interruption-level": "time-sensitive"],
            key: request.uuidString,
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]), tripwire.admits(data) else { return nil }
        return data
    }
}
