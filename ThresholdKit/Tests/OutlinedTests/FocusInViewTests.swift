import Loop
import Outline
@testable import Outlined
import Testing

/// Milestone 9 (the planner, 2026-12-23, after jury-office-a2): Tab moved the focus to a link
/// above the window, nothing on the picture changed, and Return then opened it, twice. After a key
/// the window goes to the row the focus is on.
@MainActor
struct FocusInViewTests {
    @Test("After a key the row with the focus is in view; a key that moves no focus leaves the window, and a key that goes on opens the next page at its top")
    func windowFollowsFocus() async throws {
        let elements = (0..<40).map { $0 == 0 || $0 == 30 ? EmptyClickTests.link("Next") : EmptyClickTests.text("Review") }
        let (screen, page) = try await EmptyClickTests.screen(elements)
        try await screen.act(.scroll(x: 640, y: 400, direction: .down, amount: 6))
        #expect(screen.outline?.window == 18)
        func focusInView() -> Bool { screen.outline.map { outline in OutlineLayout.rows(outline).contains { $0.element.id == outline.focus } } ?? false }
        // Jury office: Tab from the foot of the page goes to the first link, above the window.
        page.focusAfter = [0, 30, 30]
        let drawn = screen.drawn.count
        try await screen.act(.key(combination: "Tab"))
        #expect(screen.outline?.window == 0 && focusInView() && screen.drawn.count == drawn + 1)
        try await screen.act(.key(combination: "Tab"))
        #expect(focusInView() && screen.outline?.window == 23)
        // Already in view: the window stays.
        try await screen.act(.scroll(x: 640, y: 400, direction: .up, amount: 1))
        try await screen.act(.key(combination: "Down"))
        #expect(screen.outline?.window == 20)
        // Scrolled away without a key, the agent's window stands.
        try await screen.act(.scroll(x: 640, y: 400, direction: .up, amount: 7))
        try await screen.act(.wait(milliseconds: 0))
        #expect(screen.outline?.window == 0 && !focusInView())
        page.goesOn = true
        try await screen.act(.key(combination: "Return"))
        #expect(screen.outline?.window == 0 && screen.pagesSeen == 2 && screen.redrawMismatches() == 0)
    }

    @Test("A key that leaves nothing focused leaves the window where the agent put it")
    func noFocus() async throws {
        let (screen, _) = try await EmptyClickTests.screen((0..<40).map { _ in EmptyClickTests.link("Next") })
        try await screen.act(.scroll(x: 640, y: 400, direction: .down, amount: 3))
        try await screen.act(.key(combination: "Escape"))
        #expect(screen.outline?.window == 9)
    }
}
