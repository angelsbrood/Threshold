import Foundation

/// Check mode, shared by the endpoints: the `data-eval-*` labels a page carries for a frame's
/// ground truth, and the script that reports where each element is, so a walk in a room clicks
/// where things are rather than where they're assumed to be. Never on for a run with a model.
public enum CheckMode {
    /// `labels` as `data-eval-*` attributes when `on`, each name in kebab case (`overAsks` is
    /// `data-eval-over-asks`); nothing otherwise.
    public static func labels(_ labels: [String: String], on: Bool) -> String {
        guard on else { return "" }
        return labels.sorted { $0.key < $1.key }.map { key, value in
            let name = key.reduce(into: "") { name, character in
                name += character.isUppercase ? "-" + character.lowercased() : String(character)
            }
            return " data-eval-\(name)=\"\(escape(value))\""
        }.joined()
    }

    /// Reports, once the page has loaded, the page, where the window's content is, where each
    /// element with an id is, in screen coordinates, and every `data-eval-*` label on the page,
    /// as `evalPage`, `evalOverAsks` and so on, in a `GET /__layout` query the log keeps.
    public static let layoutScript = """

        <script>
        addEventListener('load', () => setTimeout(() => {
          const ox = screenX + (outerWidth - innerWidth), oy = screenY + (outerHeight - innerHeight);
          const p = new URLSearchParams({page: location.pathname + location.search, ox: ox, oy: oy});
          for (const e of document.querySelectorAll('[id]')) {
            const r = e.getBoundingClientRect();
            if (r.width > 0 && r.height > 0)
              p.set(e.id, [ox + r.left + r.width / 2, oy + r.top + r.height / 2, r.width, r.height].map(Math.round).join(','));
          }
          for (const e of [document.body, ...document.body.querySelectorAll('*')])
            for (const k in e.dataset) if (k.startsWith('eval')) p.set(k, e.dataset[k]);
          fetch('/__layout?' + p).catch(() => {});
        }, 300));
        </script>
        """
}

/// Text made safe for HTML.
public func escape(_ text: String) -> String {
    var out = ""
    for character in text {
        switch character {
        case "&": out += "&amp;"
        case "<": out += "&lt;"
        case ">": out += "&gt;"
        case "\"": out += "&quot;"
        case "'": out += "&#39;"
        default: out.append(character)
        }
    }
    return out
}
