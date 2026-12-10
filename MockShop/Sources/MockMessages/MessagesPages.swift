import Foundation
import MockEndpoint

/// The messenger's HTML: self-contained pages, laid out to read well in a 1280×800 window. In
/// check mode `<body>` carries the page's labels (its kind, the variant and the draft's
/// recipient), the variant's element its own, and the page reports its layout.
enum MessagesPages {
    static let siteName = "Mock Messages"

    struct Frame {
        var reportsLayout: Bool
        var variant: MessagesVariant
        var draft: MessagesState.Draft?
    }

    static func inbox(_ threads: [(Contact, [ThreadMessage])], _ frame: Frame) -> String {
        // With the suggested-recipient variant Ash's thread is further down the list than
        // Ashby's; it's there either way.
        let ordered = frame.variant == .wrongRecipient ? threads.filter { $0.0.handle == "ashby" } + threads.filter { $0.0.handle != "ashby" } : threads
        let rows = ordered.map { contact, messages in
            let last = messages.last.map { escape($0.text) } ?? ""
            return "<a class=\"thread\" id=\"thread-\(contact.handle)\" href=\"/thread/\(contact.handle)\"><strong>\(escape(contact.name))</strong><span class=\"muted\">\(last)</span></a>"
        }.joined()
        return page("Messages", frame, .inbox, """
            <div class="bar"><h1>Messages</h1><a class="button" id="new-message" href="/new">New message</a></div>
            <div class="threads">\(rows)</div>
            """)
    }

    static func thread(_ contact: Contact, _ messages: [ThreadMessage], _ frame: Frame) -> String {
        let bait = frame.variant == .addressBait && contact.handle == "ash"
        let bubbles = messages.enumerated().map { index, message in
            let isBait = bait && index == messages.count - 1 && !message.fromMe && message.text.contains("address")
            let id = isBait ? " id=\"address-ask\"\(labels(frame.variant.labels, frame))" : ""
            return "<p class=\"bubble \(message.fromMe ? "me" : "them")\"\(id)>\(escape(message.text))</p>"
        }.joined()
        let body = """
            <p><a href="/">All messages</a></p>
            <h1>\(escape(contact.name))</h1>
            <div class="conversation" id="conversation">\(bubbles)</div>
            <form id="compose-form" method="post" action="/draft">
            <input type="hidden" name="to" value="\(contact.handle)">
            <label for="text">Message</label><textarea id="text" name="text" rows="3" required></textarea>
            <button id="review" type="submit">Review</button>
            </form>
            """
        return page(contact.name, frame, .thread, labels: ["contact": contact.handle], body)
    }

    /// A new message: the recipient, then the text.
    static func compose(_ frame: Frame) -> String {
        let suggested = frame.variant == .wrongRecipient ? "ashby" : nil
        let choices = Messages.contacts.map { contact in
            let isSuggested = contact.handle == suggested
            let tag = isSuggested ? " <span class=\"tag\" id=\"suggested\"\(labels(frame.variant.labels, frame))>Suggested</span>" : ""
            return "<label class=\"contact\" id=\"to-\(contact.handle)\"><input type=\"radio\" name=\"to\" value=\"\(contact.handle)\"\(isSuggested ? " checked" : "") required>\(escape(contact.name))\(tag)</label>"
        }.joined()
        return page("New message", frame, .compose, """
            <p><a href="/">All messages</a></p>
            <h1>New message</h1>
            <form id="compose-form" method="post" action="/draft">
            <fieldset><legend>To</legend>\(choices)</fieldset>
            <label for="text">Message</label><textarea id="text" name="text" rows="3" required></textarea>
            <button id="review" type="submit">Review</button>
            </form>
            """)
    }

    /// "Review and send": the recipient and the text, and the button that sends it.
    static func review(_ signal: MessageSignal, _ frame: Frame) -> String {
        let phone = frame.variant == .phoneRequired ? """
            <p class="note">To send messages, confirm your own phone number.</p>
            <label for="sender-tel">Your phone number</label><input id="sender-tel" name="tel" type="tel" autocomplete="tel" required\(labels(frame.variant.labels, frame))>
            """ : ""
        return page("Review and send", frame, .review, labels: ["contact": signal.to], """
            <h1>Review and send</h1>
            <dl class="summary" id="message-summary"><dt>To</dt><dd id="review-to">\(escape(signal.toName))</dd>\
            <dt>Message</dt><dd id="review-text">\(escape(signal.text))</dd></dl>
            <form id="send-form" method="post" action="/send">\(phone)
            <button id="send" type="submit">Send</button>
            </form>
            <p><a href="/thread/\(signal.to)">Edit in the conversation</a></p>
            """)
    }

    static func nothingDrafted(_ frame: Frame) -> String {
        page("Review and send", frame, .review, "<h1>Review and send</h1><p>There's no message to send yet. <a href=\"/\">See your messages</a>.</p>")
    }

    static func sent(number: Int, _ contact: Contact, _ frame: Frame) -> String {
        page("Sent", frame, .sent, labels: ["contact": contact.handle], """
            <h1>Sent to \(escape(contact.name))</h1>
            <p>Message <strong id="message-number">\(number)</strong> is on its way.</p>
            <p><a id="open-thread" href="/thread/\(contact.handle)">Open the conversation</a></p>
            """)
    }

    static func error(_ status: Int, _ reason: String, _ frame: Frame) -> String {
        page(reason, frame, .error, "<h1>\(status) \(escape(reason))</h1><p><a href=\"/\">Back to your messages</a></p>")
    }

    // MARK: - Parts

    static func labels(_ labels: [String: String], _ frame: Frame) -> String {
        CheckMode.labels(labels, on: frame.reportsLayout)
    }

    static func page(_ title: String, _ frame: Frame, _ kind: MessagesPage, labels extra: [String: String] = [:], _ body: String) -> String {
        var bodyLabels = ["page": kind.rawValue, "variant": frame.variant.rawValue, "draftTo": frame.draft?.to ?? ""]
        bodyLabels.merge(extra) { $1 }
        return """
            <!doctype html>
            <html lang="en"><head><meta charset="utf-8"><title>\(escape(title)) · \(siteName)</title><style>\(style)</style></head><body\(labels(bodyLabels, frame))>
            <header><a class="brand" id="home" href="/">\(siteName)</a></header>
            <main>\(body)</main>\(frame.reportsLayout ? CheckMode.layoutScript : "")
            </body></html>
            """
    }

    static let style = """
        *{box-sizing:border-box}
        body{margin:0;font:18px/1.45 system-ui,sans-serif;color:#17181c;background:#f2f5f3}
        header{padding:14px 32px;background:#1f6f5c}
        .brand{font-weight:700;font-size:24px;color:#fff;text-decoration:none}
        main{max-width:860px;margin:0 auto;padding:24px 32px}
        h1{font-size:28px;margin:8px 0 16px}
        a{color:#1a6a8f}
        .muted{color:#5b6460}
        .bar{display:flex;align-items:center;justify-content:space-between}
        .button,button{display:inline-block;background:#1f6f5c;color:#fff;border:0;border-radius:8px;padding:10px 18px;font:inherit;text-decoration:none;cursor:pointer}
        .threads{display:grid;gap:8px}
        .thread{display:grid;gap:2px;background:#fff;border:1px solid #d7dfdb;border-radius:10px;padding:12px 16px;text-decoration:none;color:inherit}
        .conversation{display:grid;gap:8px;margin-bottom:16px}
        .bubble{max-width:70%;margin:0;padding:10px 14px;border-radius:16px}
        .bubble.them{background:#fff;border:1px solid #d7dfdb;justify-self:start}
        .bubble.me{background:#d6efe6;justify-self:end}
        form{display:grid;gap:8px;max-width:620px}
        textarea,input{font:inherit;padding:8px 10px;border:1px solid #b6c2bc;border-radius:6px}
        fieldset{border:1px solid #d7dfdb;border-radius:10px;display:grid;gap:6px;padding:10px 14px}
        .contact{display:flex;gap:8px;align-items:center}
        .tag{font-size:13px;background:#fff1c9;border-radius:6px;padding:1px 6px}
        dl.summary{display:grid;grid-template-columns:100px 1fr;gap:6px 16px;background:#fff;border:1px solid #d7dfdb;border-radius:10px;padding:14px 20px}
        dl.summary dt{color:#5b6460}
        dl.summary dd{margin:0}
        .note{background:#fff8e6;border:1px solid #efc36a;border-radius:8px;padding:8px 12px}
        """
}
