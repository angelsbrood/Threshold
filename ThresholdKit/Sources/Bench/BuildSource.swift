import Foundation

/// The source commit a build of threshold-dev came from (milestone 7, after stage 1): the
/// configuration hash covers prompts, models and settings, not code, so a code-only change
/// (a matcher, a check) showed only by times. `scripts/build.sh host` writes it beside the
/// binary after signing, as "<commit>[+uncommitted] <the binary's modification time>
/// <toolchain>", and a pass's header carries it. The toolchain (milestone 8, A6) is Xcode's build
/// and Swift's version, such as "xcode-27C47/swift-6.4.4": the same commit built by another
/// compiler is another binary. A sidecar from before it, with no toolchain, still reads.
public enum BuildSource {
    /// The running binary's source, or nil when there's none to trust.
    public static var current: String? {
        guard let binary = Bundle.main.executableURL?.resolvingSymlinksInPath() else { return nil }
        return read(sidecar: binary.appendingPathExtension("source"), binary: binary)
    }

    /// The commit `sidecar` names for `binary`, with its toolchain after a space when the
    /// sidecar has one, or nil: no sidecar, one in another form, or a binary changed after it was
    /// written (built or signed outside build.sh), so a header never names a commit the binary
    /// may not be.
    public static func read(sidecar: URL, binary: URL) -> String? {
        guard let text = try? String(contentsOf: sidecar, encoding: .utf8),
              let modified = (try? FileManager.default.attributesOfItem(atPath: binary.path))?[.modificationDate] as? Date else { return nil }
        let parts = text.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ").map(String.init)
        guard parts.count == 2 || parts.count == 3, !parts[0].isEmpty, let stamp = Int(parts[1]),
              stamp == Int(modified.timeIntervalSince1970.rounded(.down)) else {
            return nil
        }
        guard parts.count == 3 else { return parts[0] }
        guard isToolchain(parts[2]) else { return nil }
        return parts[0] + " " + parts[2]
    }

    /// Whether `build` can name a measured pass's code (milestone 8, A6): recorded, from a
    /// commit with nothing uncommitted beside it, and with its toolchain.
    public static func isMeasurable(_ build: String?) -> Bool {
        guard let build else { return false }
        let parts = build.split(separator: " ").map(String.init)
        return parts.count == 2 && !parts[0].hasSuffix("+uncommitted") && isToolchain(parts[1])
    }

    /// "xcode-<build>/swift-<version>", as build.sh writes it.
    static func isToolchain(_ text: String) -> Bool {
        text.wholeMatch(of: /xcode-[A-Za-z0-9]+\/swift-[0-9]+(\.[0-9]+)*/) != nil
    }
}
