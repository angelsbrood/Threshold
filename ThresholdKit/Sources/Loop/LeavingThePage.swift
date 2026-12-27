import CoreGraphics
import Envelope
import Foundation
import ImageIO

/// Leaves the page the browser shows, with no way back to it (milestone 9, going back to put a last
/// page right; the planner, 2026-12-24): a page that commits in one press mustn't be in front of an
/// agent, nor a key away. A browser keeps the pages behind and ahead of the one it shows, and brings one
/// back as it was without asking its site, so opening another address in its tab isn't leaving it. A tab of
/// its own has nothing behind it, and closing the old one takes the page and its history away.
///
/// It's by the browser's own keys and what the screen then shows, so it needs no site's help and works
/// while the browser's tools are shut. Nothing is typed before the empty tab is seen in front: a page can
/// take a key the browser would have.
public enum LeavingThePage {
    /// Where the browser's own bars surely end, from the screen's top, and its window's edge from the other sides.
    static let bars = 100, edge = 10

    /// Whether the page is gone, seen on the screen: an empty tab in front, after the old one was seen to
    /// close. A page that opened a second tab, that asks before it's left, or that looks empty itself, isn't.
    @MainActor
    public static func leave(_ screen: some Screen, settle: Duration, patience: Duration = .seconds(5)) async throws -> Bool {
        func turns(empty: Bool) async throws -> Bool {
            let until = ContinuousClock.now + patience
            while try await isEmpty(screen) != empty {
                guard .now < until else { return false }
                try await Task.sleep(for: .milliseconds(100))
            }
            // Still so once it has settled, not only on the way to something else.
            try await Task.sleep(for: settle)
            return try await isEmpty(screen) == empty
        }
        guard try await !isEmpty(screen) else { return false }
        try await screen.act(.key(combination: "ctrl+t"))
        guard try await turns(empty: true) else { return false }
        try await screen.act(.key(combination: "ctrl+1"))
        guard try await turns(empty: false) else { return false }
        try await screen.act(.key(combination: "ctrl+w"))
        return try await turns(empty: true)
    }

    @MainActor
    private static func isEmpty(_ screen: some Screen) async throws -> Bool { isEmpty(try await screen.screenshot().png) }

    /// Whether everything inside the browser's bars and its window's edge is one colour, as an empty tab is. A picture that can't
    /// be read isn't.
    static func isEmpty(_ png: Data) -> Bool {
        guard let source = CGImageSourceCreateWithData(png as CFData, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let page = image.cropping(to: CGRect(x: edge, y: bars, width: image.width - 2 * edge, height: image.height - bars - edge)) else { return false }
        var pixels = [UInt32](repeating: 0, count: page.width * page.height)
        let drawn = pixels.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(data: bytes.baseAddress, width: page.width, height: page.height, bitsPerComponent: 8, bytesPerRow: page.width * 4,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            context.draw(page, in: CGRect(x: 0, y: 0, width: page.width, height: page.height))
            return true
        }
        return drawn && pixels.allSatisfy { $0 == pixels[0] }
    }
}

/// A screen whose agent reaches the page and nothing of the browser's own, once a page was left for good. A
/// closed tab can be opened again from the browser's bars, its menus and its keys, and a page its site lets
/// be kept then comes back with nothing asked of the site and takes a click (seen in the room's browser,
/// 2026-12-24). What's refused says what to use instead. It keeps out a wrong turn, not every way in: the
/// tab key still goes from the address into the browser's buttons.
@MainActor
public final class PageOnly: Screen {
    private let screen: any Screen
    public init(_ screen: any Screen) { self.screen = screen }

    public var width: Int { screen.width }
    public var height: Int { screen.height }
    public func screenshot() async throws -> Door.Image { try await screen.screenshot() }
    public var told: String? { screen.told }
    public func state() async throws -> String? { try await screen.state() }

    @discardableResult
    public func act(_ action: Door.Action) async throws -> Door.ActResult {
        guard Self.staysOnThePage(action) else {
            throw Door.ActionError("that's the browser's own, not the page: use ctrl+l to type an address and alt+Left to go back")
        }
        return try await screen.act(action)
    }

    /// The page starts below here.
    static let bars = 86
    /// The keys with ctrl or alt that stay with the page, its address and its own history.
    private static let taken: Set<String> = ["ctrl+l", "ctrl+a", "ctrl+c", "ctrl+x", "ctrl+v", "ctrl+z", "ctrl+r", "alt+left", "alt+right"]

    static func staysOnThePage(_ action: Door.Action) -> Bool {
        switch action {
        // The other buttons bring up the browser's own menu, or open a link in a tab of its own.
        case .click(_, let y, let button, _): return y > bars && button == .left
        case .drag(_, let from, _, let to): return from > bars && to > bars
        case .key(let combination):
            let keys = combination.lowercased(), parts = keys.split(separator: "+")
            if taken.contains(keys) || keys == "f5" { return true }
            let opens = parts.last.map { $0.count > 1 && $0.first == "f" && $0.dropFirst().allSatisfy(\.isNumber) } ?? false
            return !opens && !parts.contains { ["ctrl", "alt", "super"].contains($0) }
        case .move, .scroll, .type, .wait: return true
        }
    }
}
