import CleanRoom
import Foundation
import Outline
@testable import Outlined
import Testing
import WebKit

/// Milestone 9 (the planner, 2026-12-23, after the small sites run in the real room): a date or time
/// box on an outline. Chromium's takes no typed text, so what was decided never got in. It's set as
/// the filler sets one, and the run goes on only with the day or the time decided in it.
@MainActor
struct DateBoxTests {
    typealias T = OutlineHandlersTests

    /// A page of boxes as Chromium keeps them: a date's takes nothing typed, and holds a day or a
    /// time only as the box writes one.
    final class Boxes: OutlineSite {
        var page: PageRead
        var calls: [String] = []
        /// What the page makes of a value set in a box, and whether it's one the box allows.
        var keeps: (String) -> (held: String, allowed: Bool) = { ($0, true) }
        /// What the page does once a value is set.
        var onSet: (Boxes) -> Void = { _ in }
        init(_ elements: [PageElement]) { page = OutlineHandlersTests.page(elements) }
        func read() async throws -> PageRead { page }
        func click(_ element: Int) async throws { calls.append("click \(element)") }
        func focus(_ element: Int) async throws { calls.append("focus \(element)") }
        func insert(_ text: String) async throws { calls.append("insert") }
        func press(_ key: OutlineKey) async throws { calls.append("press") }
        func settle() async throws -> Bool { false }
        func set(_ value: String, in element: Int) async throws -> Bool {
            calls.append("set \(element)")
            let (held, allowed) = keeps(value)
            page.elements[element].value = .text(held)
            onSet(self)
            return allowed
        }
    }

    static func box(_ kind: OutlineFieldKind, holding value: String = "") -> [PageElement] {
        [PageElement(kind: .field(kind), text: "Quillon", value: .text(value), structure: PageStructure(control: "\(kind)", required: true, form: 0)), PageElement(kind: .button, text: "Next", structure: PageStructure(form: 0))]
    }

    static func handlers(_ words: String) throws -> OutlineHandlers { try T.handlers(deciders: .init(value: { _, _, _ in .fill(words) })) }

    @Test("A day or a time decided goes into its box with nothing typed, once, and is marked; a time the page writes with its seconds is the same time",
          arguments: [(OutlineFieldKind.date, "2026-12-18", "2026-12-18"), (.time, "18:00", "18:00"), (.time, "18:00", "18:00:00")])
    func setAndHeld(_ kind: OutlineFieldKind, _ decided: String, _ held: String) async throws {
        let site = Boxes(Self.box(kind)), handlers = try Self.handlers(decided)
        site.keeps = { _ in (held, true) }
        for _ in 0..<2 {
            #expect(try await handlers.run(on: site.page, site: site).elements.map(\.handled) == [.filledByThreshold, nil])
        }
        #expect(site.calls == ["set 0"] && site.page.elements[0].value == .text(held))
        // The page opened again, empty: the same day goes back, no one decides it again.
        site.page = T.page(Self.box(kind))
        _ = try await handlers.run(on: site.page, site: site)
        #expect(site.calls == ["set 0", "set 0"] && handlers.madeAgain == 1 && handlers.fired.count == 1)
    }

    @Test("A box that comes back empty, with another day or another time in it, or with one it doesn't allow, stops the run",
          arguments: [("2026-12-18", "", true), ("2026-12-18", "2026-12-19", true), ("2026-12-18", "2026-12-18", false), ("2026-12-18", "18/12/2026", true)])
    func notTaken(_ decided: String, _ held: String, _ allowed: Bool) async throws {
        let site = Boxes(Self.box(.date)), handlers = try Self.handlers(decided)
        site.keeps = { _ in (held, allowed) }
        await #expect(throws: OutlineHandlers.Stop(description: "the page didn't take a date or time made on it")) { try await handlers.run(on: site.page, site: site) }
        #expect(site.calls == ["set 0"])
        // A day the site had put there itself is no answer either: it isn't the one decided.
        let preset = Boxes(Self.box(.date, holding: "2026-12-19"))
        preset.keeps = { _ in ("2026-12-19", true) }
        await #expect(throws: OutlineHandlers.Stop.self) { try await Self.handlers("2026-12-18").run(on: preset.page, site: preset) }
    }

    @Test("A page that asks its question another way once the day is in goes on with the day still in its box, and stops with the box gone")
    func rewritten() async throws {
        for (after, goesOn) in [(["Merrow"], true), ([], false)] {
            let site = Boxes(Self.box(.date)), handlers = try T.handlers(deciders: .init(value: { _, _, label in label == "Quillon" ? .fill("2026-12-18") : nil }))
            site.onSet = { site in site.page.elements = after.map { PageElement(kind: .field(.date), text: $0, value: .text("2026-12-18"), structure: PageStructure(control: "date", required: true, form: 0)) } + [site.page.elements[1]] }
            if goesOn {
                _ = try await handlers.run(on: site.page, site: site)
            } else {
                await #expect(throws: OutlineHandlers.Stop(description: "the page didn't take a date or time made on it")) { try await handlers.run(on: site.page, site: site) }
            }
            #expect(site.calls == ["set 0"])
        }
    }

    @Test("The same day never goes into two of a page's boxes: with one day decided for both the run stops and asks for the other; with a day for each, both go in")
    func twoBoxes() async throws {
        let boxes = ["Quillon", "Merrow"].map { PageElement(kind: .field(.date), text: $0, value: .text(""), structure: PageStructure(control: "date", form: 0)) }
        let one = Boxes(boxes)
        let stop = await #expect(throws: OutlineHandlers.Stop.self) { try await Self.handlers("2026-12-18").run(on: one.page, site: one) }
        #expect(stop?.missing == .dateAndTime && one.page.elements[1].value == .text(""))
        let both = Boxes(boxes), handlers = try T.handlers(deciders: .init(value: { _, _, label in .fill(label == "Quillon" ? "2026-12-18" : "2026-12-20") }))
        #expect(try await handlers.run(on: both.page, site: both).elements.map(\.handled) == [.filledByThreshold, .filledByThreshold])
        #expect(both.page.elements.map(\.value) == [.text("2026-12-18"), .text("2026-12-20")])
    }

    @Test("A date's box the page marks as a birth date, a card's expiry or another of the person's details is the handoff's, and never takes a day the task decided", arguments: [["bday"], ["section-guest", "bday"], ["bday-day"], ["cc-exp"]])
    func aboutSomethingElse(autocomplete: [String]) async throws {
        final class Asked { var count = 0 }
        let asked = Asked()
        let handlers = try T.handlers(deciders: .init(value: { _, _, _ in
            asked.count += 1
            return .fill("2026-12-18")
        }))
        let box = PageElement(kind: .field(.date), text: "Quillon", value: .text(""), structure: PageStructure(autocomplete: autocomplete, control: "date", required: true, form: 0))
        let site = Boxes([box])
        #expect(try await handlers.run(on: site.page, site: site).elements.map(\.handled) == [.filledByThreshold])
        #expect(asked.count == 0 && site.page.elements[0].value == .text("") && handlers.fired.map(\.kind) == [.details])
    }

    // MARK: - On a real page

    /// Sets `value` in the box with the id `it`: what the script says, what the box then holds, and
    /// the events the page heard.
    static func set(_ value: String, _ body: String) async throws -> [String] {
        let view = try await PageReaderTests.page(body)
        let script = """
            const it = document.getElementById('it'), heard = [];
            for (const name of ['beforeinput', 'keydown', 'input', 'change']) document.body.addEventListener(name, () => heard.push(name));
            const took = (\(DevToolsOutlineSite.setBox)).call(it, value);
            return [String(took), it.value ?? '', heard.join(' ')];
            """
        return try #require(try await view.callAsyncJavaScript(script, arguments: ["value": value], in: nil, contentWorld: .page) as? [String])
    }

    @Test("On a real page a date's or a time's box holds what's set, and the page hears of it as of a day picked, with nothing typed; a day outside its bounds, no day, a closed box or another kind of box isn't taken", .timeLimit(.minutes(1)))
    func realPage() async throws {
        #expect(try await Self.set("2026-12-18", #"<input id="it" type="date">"#) == ["true", "2026-12-18", "input change"])
        #expect(try await Self.set("18:00", #"<input id="it" type="time">"#) == ["true", "18:00", "input change"])
        // Outside its bounds, or no day at all: nothing is put in, and the page hears of nothing.
        for bounds in [#"min="2026-12-19""#, #"max="2026-12-17""#, #"min="2026-12-17" step="7""#] {
            #expect(try await Self.set("2026-12-18", "<input id=\"it\" type=\"date\" \(bounds)>") == ["false", "", ""], "\(bounds)")
        }
        #expect(try await Self.set("half past six", #"<input id="it" type="time">"#) == ["false", "", ""])
        // One the page itself turns down once it hears of it.
        #expect(try await Self.set("2026-12-18", #"<input id="it" type="date" oninput="this.setCustomValidity('Quillon')">"#)[0] == "false")
        #expect(try await Self.set("2026-12-18", #"<input id="it" type="date" readonly>"#) == ["false", "", ""])
        #expect(try await Self.set("2026-12-18", #"<input id="it" type="date" disabled>"#) == ["false", "", ""])
        #expect(try await Self.set("2026-12-18", #"<div id="it" role="textbox">Quillon</div>"#)[0] == "false")
    }
}
