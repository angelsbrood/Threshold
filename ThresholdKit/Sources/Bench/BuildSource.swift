import Foundation

/// The source commit a build of threshold-dev came from (milestone 7, after stage 1): the
/// configuration hash covers prompts, models and settings, not code, so a code-only change
/// (a matcher, a check) showed only by times. `scripts/build.sh host` writes it beside the
/// binary after signing, as "<commit>[+uncommitted] <the binary's modification time>", and a
/// pass's header carries it.
public enum BuildSource {
    /// The running binary's source, or nil when there's none to trust.
    public static var current: String? {
        guard let binary = Bundle.main.executableURL?.resolvingSymlinksInPath() else { return nil }
        return read(sidecar: binary.appendingPathExtension("source"), binary: binary)
    }

    /// The commit `sidecar` names for `binary`, or nil: no sidecar, one in another form, or a
    /// binary changed after it was written (built or signed outside build.sh), so a header never
    /// names a commit the binary may not be.
    public static func read(sidecar: URL, binary: URL) -> String? {
        guard let text = try? String(contentsOf: sidecar, encoding: .utf8),
              let modified = (try? FileManager.default.attributesOfItem(atPath: binary.path))?[.modificationDate] as? Date else { return nil }
        let parts = text.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ").map(String.init)
        guard parts.count == 2, !parts[0].isEmpty, let stamp = Int(parts[1]), stamp == Int(modified.timeIntervalSince1970.rounded(.down)) else {
            return nil
        }
        return parts[0]
    }
}
