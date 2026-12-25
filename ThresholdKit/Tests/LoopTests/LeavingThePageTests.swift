import CoreGraphics
import Envelope
import Foundation
import ImageIO
@testable import Loop
import Testing
import UniformTypeIdentifiers

/// Leaving a page for good (milestone 9, going back to put a last page right): it's left only when the
/// screen shows it go.
@Suite("Leaving a page for good (milestone 9)")
@MainActor
struct LeavingThePageTests {
    /// A browser of tabs, each a colour and whether something is on its page: `busy` never closes one.
    final class Tabs: Screen {
        let width = 400, height = 300
        var pages: [Bool], front: Int, busy = false
        private(set) var keys: [String] = []
        init(_ pages: [Bool], front: Int) { (self.pages, self.front) = (pages, front) }
        func screenshot() async throws -> Door.Image { Door.Image(width: width, height: height, png: LeavingThePageTests.picture(page: pages[front])) }
        func act(_ action: Door.Action) async throws -> Door.ActResult {
            guard case .key(let combination) = action else { return Door.ActResult(milliseconds: 0) }
            keys.append(combination)
            switch combination {
            case "ctrl+t": (pages, front) = (pages + [false], pages.count)
            case "ctrl+1": front = 0
            case "ctrl+w" where !busy:
                pages.remove(at: front)
                front = min(front, pages.count - 1)
            default: break
            }
            return Door.ActResult(milliseconds: 0)
        }
    }

    /// A picture with bars at its top and a window's thin edge round it, and a small mark far down on a page that has something.
    nonisolated static func picture(page: Bool, width: Int = 400, height: Int = 300) -> Data {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(CGColor(red: 0, green: 0, blue: 0.5, alpha: 1))
        for side in [CGRect(x: 0, y: height - 60, width: width, height: 60), CGRect(x: 0, y: 0, width: 4, height: height),
                     CGRect(x: width - 4, y: 0, width: 4, height: height), CGRect(x: 0, y: 0, width: width, height: 4)] { context.fill(side) }
        if page { context.fill(CGRect(x: 30, y: 15, width: 4, height: 4)) }
        let data = NSMutableData(), destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        CGImageDestinationFinalize(destination)
        return data as Data
    }

    static func leaves(_ tabs: Tabs) async throws -> Bool { try await LeavingThePage.leave(tabs, settle: .zero, patience: .milliseconds(200)) }

    @Test("The page's tab is closed and an empty one is left in front")
    func leaves() async throws {
        let tabs = Tabs([true], front: 0)
        #expect(try await Self.leaves(tabs))
        #expect(tabs.pages == [false] && tabs.keys == ["ctrl+t", "ctrl+1", "ctrl+w"], "nothing is typed")
    }

    @Test("One that won't close, one that looks empty itself, and one with another page's tab beside it aren't left")
    func stays() async throws {
        let busy = Tabs([true], front: 0)
        busy.busy = true
        #expect(try await !Self.leaves(busy))
        let empty = Tabs([false], front: 0)
        #expect(try await !Self.leaves(empty) && empty.keys.isEmpty)
        for front in [0, 1] { #expect(try await !Self.leaves(Tabs([true, true], front: front))) }
        for empty in [1, 2] { #expect(try await !Self.leaves(Tabs(Array(repeating: false, count: empty) + [true], front: empty)), "the tab that would close is an empty one") }
    }

    @Test("Once left, the agent reaches the page alone: no tab, menu or key of the browser's that could open the closed one again")
    func pageOnly() async throws {
        let tabs = Tabs([true], front: 0), screen = PageOnly(tabs)
        for keys in ["ctrl+shift+t", "ctrl+shift+a", "ctrl+h", "ctrl+t", "ctrl+w", "ctrl+1", "ctrl+Tab", "alt+f", "F10", "F6", "super"] {
            await #expect(throws: Door.ActionError.self, "\(keys)") { try await screen.act(.key(combination: keys)) }
        }
        for y in [10, 63, 86] { await #expect(throws: Door.ActionError.self) { try await screen.act(.click(x: 20, y: y, button: .left, count: 1)) } }
        await #expect(throws: Door.ActionError.self) { try await screen.act(.drag(fromX: 20, fromY: 200, toX: 20, toY: 20)) }
        #expect(tabs.keys.isEmpty, "none reached the browser")
        let used = ["ctrl+l", "ctrl+a", "alt+Left", "Return", "Tab", "shift+Tab", "f", "Page_Down", "F5"]
        for keys in used { try await screen.act(.key(combination: keys)) }
        try await screen.act(.click(x: 20, y: 87, button: .left, count: 1))
        #expect(tabs.keys == used)
        for button in [Door.MouseButton.right, .middle] { await #expect(throws: Door.ActionError.self, "the browser's own menu, or a tab of the link's own") { try await screen.act(.click(x: 20, y: 87, button: button, count: 1)) } }
    }

    @Test("A page is empty by what's below the browser's bars; a picture that can't be read isn't")
    func empty() {
        #expect(LeavingThePage.isEmpty(Self.picture(page: false)) && !LeavingThePage.isEmpty(Self.picture(page: true)))
        #expect(!LeavingThePage.isEmpty(Data("no".utf8)) && !LeavingThePage.isEmpty(Self.picture(page: false, height: 90)))
    }
}
