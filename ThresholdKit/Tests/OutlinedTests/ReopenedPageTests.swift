import Foundation
import Outline
@testable import Outlined
import Testing

/// Milestone 9 (the planner, 2026-12-23, after thimble-and-skein-a2): a page the agent opens again
/// starts empty, so what was chosen or filled on it is put back before the outline says it's
/// chosen: the same option, known by its own words, time and address, and never by its place.
@MainActor
struct ReopenedPageTests {
    typealias Handlers = OutlineHandlers

    /// A page that shows what's chosen on it, unless `shows` is false, and takes only so many clicks.
    final class Site: OutlineSite {
        var page: PageRead
        var calls: [String] = []
        var shows = true
        var takes = Int.max

        init(_ elements: [PageElement], path: String = "/item") { page = PageRead(origin: OutlineHandlersTests.origin, path: path, elements: elements) }
        func open(_ elements: [PageElement], path: String = "/item") { page = PageRead(origin: page.origin, path: path, elements: elements) }
        func read() async throws -> PageRead { page }
        func click(_ element: Int) async throws {
            calls.append("click \(page.elements[element].text)")
            guard shows, takes > 0 else { return }
            takes -= 1
            let group = page.elements[element].structure.group
            for index in page.elements.indices where page.elements[index].kind == .option && page.elements[index].structure.group == group {
                page.elements[index].value = .selected(index == element)
            }
        }
        private var focused: Int?
        func focus(_ element: Int) async throws { focused = element }
        func insert(_ text: String) async throws {
            calls.append("insert \(text)")
            if let focused, takes > 0 { page.elements[focused].value = .text(text) }
        }
        func press(_ key: OutlineKey) async throws {}
        func settle() async throws -> Bool { false }
    }

    @MainActor final class Asked { var choices: [Handlers.Choice] = [] }

    static func options(_ words: [String], group: Int = 0, legend: String? = "Quillon", kind: OutlineKind = .option) -> [PageElement] {
        words.map { word in
            PageElement(kind: kind, text: word, value: kind == .option ? .selected(false) : .none,
                        structure: PageStructure(control: kind == .option ? "radio" : "", required: kind == .option, form: 0, group: group, target: kind == .link ? "/to/\(word)" : nil, legend: legend))
        }
    }

    static func handlers(_ asked: Asked, picking word: String, by: Handlers.Decider = .person) throws -> Handlers {
        try OutlineHandlersTests.handlers(deciders: .init(pick: { choice in
            asked.choices.append(choice)
            return choice.options.firstIndex(of: word).map { Handlers.Pick(index: $0, by: by) }
        }))
    }

    static func chosen(_ page: PageRead) -> [String] { page.elements.filter { OutlineScreen.isChosen($0.handled) }.map(\.text) }

    @Test("A choice is made again on a page opened again, whoever picked it, before it's marked: the same option, once, and no one is asked again",
          arguments: [Handlers.Decider.person, .localLayer, .code])
    func madeAgain(by: Handlers.Decider) async throws {
        let asked = Asked(), page = Self.options(["Ferrowyn", "Sabran", "Ilvane"])
        let handlers = try Self.handlers(asked, picking: "Sabran", by: by)
        let site = Site(page)
        _ = try await handlers.run(on: site.page, site: site)
        // Read again while it's still chosen: nothing is clicked.
        _ = try await handlers.run(on: site.page, site: site)
        #expect(site.calls == ["click Sabran"] && handlers.madeAgain == 0)
        site.open([PageElement(kind: .heading(level: 1), text: "Book")], path: "/")
        _ = try await handlers.run(on: site.page, site: site)
        site.open(page)
        let after = try await handlers.run(on: site.page, site: site)
        #expect(site.calls == ["click Sabran", "click Sabran"] && handlers.madeAgain == 1)
        #expect(after.elements.map(\.value) == [.selected(false), .selected(true), .selected(false)])
        #expect(after.elements.map(\.handled) == [.handledElsewhere, by == .person ? .chosenByYou : .chosenByThreshold, .handledElsewhere])
        #expect(asked.choices.count == 1 && handlers.fired.count == 1)
    }

    @Test("It's the same option by its own words, not its place: moved, it's chosen where it is; gone, or there twice, the choice is decided afresh")
    func theSameOption() async throws {
        func reopened(_ words: [String]) async throws -> (calls: [String], chosen: [String], asked: Int) {
            let asked = Asked(), handlers = try Self.handlers(asked, picking: "Sabran")
            let site = Site(Self.options(["Ferrowyn", "Sabran", "Ilvane"]))
            _ = try await handlers.run(on: site.page, site: site)
            site.open(Self.options(words))
            let after = try await handlers.run(on: site.page, site: site)
            return (site.calls, Self.chosen(after), asked.choices.count)
        }
        let moved = try await reopened(["Sabran", "Ilvane", "Ferrowyn"])
        #expect(moved.calls == ["click Sabran", "click Sabran"] && moved.chosen == ["Sabran"] && moved.asked == 1)
        let twice = try await reopened(["Sabran", "Ilvane", "Sabran"])
        #expect(twice.asked == 2)
        // Gone: whoever picks is asked again, and here they pick nothing, so the run stops with
        // nothing clicked.
        let asked = Asked(), handlers = try Self.handlers(asked, picking: "Sabran")
        let site = Site(Self.options(["Ferrowyn", "Sabran", "Ilvane"]))
        _ = try await handlers.run(on: site.page, site: site)
        site.open(Self.options(["Ferrowyn", "Corvanne", "Ilvane"]))
        await #expect(throws: Handlers.Stop(description: "nothing picked a choice the agent can't read")) { try await handlers.run(on: site.page, site: site) }
        #expect(site.calls == ["click Sabran"] && asked.choices.count == 2)
    }

    @Test("Two of the same words are told apart by where they lead, or by their time: the one picked is found, and one of the same words that isn't it is never taken")
    func sameWords() async throws {
        func reopened(_ first: [PageElement], _ then: [PageElement]) async throws -> (chosen: [Int], asked: Int) {
            let asked = Asked(), handlers = try Self.handlers(asked, picking: "Sabran")
            let site = Site(first)
            _ = try await handlers.run(on: site.page, site: site)
            site.open(then)
            let after = try await handlers.run(on: site.page, site: site)
            return (after.elements.indices.filter { OutlineScreen.isChosen(after.elements[$0].handled) }, asked.choices.count)
        }
        func link(_ word: String, to target: String) -> PageElement {
            var link = Self.options([word], kind: .link)[0]
            link.structure.target = target
            return link
        }
        func slot(_ word: String, at when: String) -> PageElement {
            var slot = Self.options([word])[0]
            slot.structure.when = when
            return slot
        }
        let links = [link("Ferrowyn", to: "/to/1"), link("Sabran", to: "/to/2")]
        #expect(try await reopened(links, [link("Sabran", to: "/to/9"), link("Ferrowyn", to: "/to/1"), link("Sabran", to: "/to/2")]) == ([2], 1))
        #expect(try await reopened(links, [link("Ferrowyn", to: "/to/1"), link("Ilvane", to: "/to/3"), link("Sabran", to: "/to/9")]).asked == 2)
        let slots = [slot("Ferrowyn", at: "2026-10-09T16:00"), slot("Sabran", at: "2026-10-09T17:00")]
        #expect(try await reopened(slots, [slot("Sabran", at: "2026-10-10T17:00"), slot("Ferrowyn", at: "2026-10-09T16:00"), slot("Sabran", at: "2026-10-09T17:00")]) == ([2], 1))
        #expect(try await reopened(slots, [slot("Ferrowyn", at: "2026-10-09T16:00"), slot("Ilvane", at: "2026-10-09T16:30"), slot("Sabran", at: "2026-10-10T17:00")]).asked == 2)
    }

    @Test("Another question at the same place is never answered with the last one's answer, though its options are the same")
    func anotherQuestion() async throws {
        let asked = Asked(), handlers = try Self.handlers(asked, picking: "Sabran")
        let site = Site(Self.options(["Ferrowyn", "Sabran"], legend: "Quillon"))
        _ = try await handlers.run(on: site.page, site: site)
        site.open(Self.options(["Ferrowyn", "Sabran"], legend: "Corvanne"))
        _ = try await handlers.run(on: site.page, site: site)
        #expect(asked.choices.map(\.heading) == ["Quillon", "Corvanne"] && handlers.madeAgain == 0)
    }

    @Test("A question left to the agent is left once, and another one at its place is checked and asked about: a form whose steps share one address")
    func leftToTheAgent() async throws {
        final class Checked { var headings: [String] = [] }
        let checked = Checked(), asked = Asked()
        let handlers = try OutlineHandlersTests.handlers(deciders: .init(pick: { choice in
            asked.choices.append(choice)
            return Handlers.Pick(index: 1, by: .localLayer)
        }, offered: { choice in
            checked.headings.append(choice.heading)
            return .unchecked
        }))
        // Two words the agent reads, then two it can't, then the first two with one more.
        let site = Site(Self.options(["Email", "Time"], legend: "Corvanne"))
        for _ in 0..<2 { #expect(try await handlers.run(on: site.page, site: site).elements.allSatisfy { $0.handled == nil }) }
        #expect(checked.headings == ["Corvanne"] && asked.choices.isEmpty)
        site.open(Self.options(["Ferrowyn", "Sabran"], legend: "Quillon"))
        #expect(Self.chosen(try await handlers.run(on: site.page, site: site)) == ["Sabran"])
        #expect(checked.headings == ["Corvanne", "Quillon"] && asked.choices.map(\.heading) == ["Quillon"])
        site.open(Self.options(["Email", "Time", "Next"], legend: "Corvanne"))
        #expect(try await handlers.run(on: site.page, site: site).elements.allSatisfy { $0.handled == nil })
        #expect(checked.headings == ["Corvanne", "Quillon", "Corvanne"])
    }

    @Test("A link chosen to go on isn't clicked again; where the list has lost it, no other link at its place is marked")
    func links() async throws {
        let asked = Asked(), handlers = try Self.handlers(asked, picking: "Sabran")
        let site = Site(Self.options(["Ferrowyn", "Sabran"], kind: .link))
        #expect(Self.chosen(try await handlers.run(on: site.page, site: site)) == ["Sabran"])
        site.open(Self.options(["Sabran", "Ferrowyn"], kind: .link))
        #expect(Self.chosen(try await handlers.run(on: site.page, site: site)) == ["Sabran"])
        #expect(site.calls.isEmpty && asked.choices.count == 1)
        site.open(Self.options(["Ferrowyn", "Ilvane"], kind: .link))
        await #expect(throws: Handlers.Stop.self) { try await handlers.run(on: site.page, site: site) }
        #expect(site.calls.isEmpty && asked.choices.count == 2)
    }

    @Test("A page that can't say what's chosen gets one click; one that says it isn't chosen, right after the click or on a page opened again, stops the run")
    func whatThePageShows() async throws {
        let page = Self.options(["Ferrowyn", "Sabran"])
        let silent = Site(page.map { option in
            var option = option
            option.value = .none
            return option
        }), once = try Self.handlers(Asked(), picking: "Sabran")
        silent.shows = false
        for _ in 0..<3 { _ = try await once.run(on: silent.page, site: silent) }
        #expect(silent.calls == ["click Sabran"])

        let deaf = Site(page), never = try Self.handlers(Asked(), picking: "Sabran")
        deaf.shows = false
        await #expect(throws: Handlers.Stop(description: "the page didn't take a choice made on it")) { try await never.run(on: deaf.page, site: deaf) }
        #expect(deaf.calls == ["click Sabran"])

        let refusing = Site(page), stopped = try Self.handlers(Asked(), picking: "Sabran")
        refusing.takes = 1
        _ = try await stopped.run(on: refusing.page, site: refusing)
        refusing.open(page)
        await #expect(throws: Handlers.Stop(description: "the page didn't take back a choice made on it earlier")) { try await stopped.run(on: refusing.page, site: refusing) }
        #expect(stopped.madeAgain == 0)
    }

    @Test("A value Threshold filled goes back as it was, over the site's own; one nothing decided is left as the site has it")
    func fields() async throws {
        func field(_ label: String, _ value: String) -> [PageElement] {
            [PageElement(kind: .field(.number), text: label, value: .text(value), structure: PageStructure(control: "number", required: true, form: 0))]
        }
        final class Told { var labels: [String] = [] }
        let told = Told()
        let handlers = try OutlineHandlersTests.handlers(deciders: .init(value: { _, _, label in
            told.labels.append(label)
            return label == "Quillon" ? .fill("3") : nil
        }))
        let site = Site(field("Quillon", ""))
        _ = try await handlers.run(on: site.page, site: site)
        _ = try await handlers.run(on: site.page, site: site)
        #expect(site.calls == ["insert 3"])
        site.open(field("Quillon", "1"))
        let after = try await handlers.run(on: site.page, site: site)
        #expect(site.calls == ["insert 3", "insert 3"] && after.elements[0].value == .text("3") && after.elements[0].handled == .filledByThreshold)
        #expect(told.labels == ["Quillon"] && handlers.madeAgain == 1)
        // Another field at its place isn't filled with it.
        site.open(field("Corvanne", "1"))
        let other = try await handlers.run(on: site.page, site: site)
        #expect(told.labels == ["Quillon", "Corvanne"] && other.elements[0].value == .text("1") && other.elements[0].handled == .handledElsewhere)
        site.open(field("Corvanne", "2"))
        #expect(try await handlers.run(on: site.page, site: site).elements[0].value == .text("2"))
        #expect(site.calls.count == 2)
    }

    @Test("An option the site set and nothing decided is never clicked, on the first visit or a later one")
    func theSitesOwn() async throws {
        let handlers = try OutlineHandlersTests.handlers(deciders: .init(pick: { _ in nil }, offered: { _ in .unchecked }))
        var page = Self.options(["Ferrowyn", "Sabran"])
        page[0].value = .selected(true)
        let site = Site(page)
        _ = try await handlers.run(on: site.page, site: site)
        page[0].value = .selected(false)
        site.open(page)
        _ = try await handlers.run(on: site.page, site: site)
        #expect(site.calls.isEmpty && handlers.fired.map(\.decidedBy) == [.site])
    }

    @Test("A page that writes its options another way once one is chosen still asks the same question")
    func rewritten() async throws {
        final class Rewriting: OutlineSite {
            var page: PageRead
            var clicks = 0
            init(_ page: PageRead) { self.page = page }
            func read() async throws -> PageRead { page }
            func click(_ element: Int) async throws {
                clicks += 1
                page.elements[element].value = .selected(true)
                page.elements[element].text += " picked"
            }
            func focus(_ element: Int) async throws {}
            func insert(_ text: String) async throws {}
            func press(_ key: OutlineKey) async throws {}
            func settle() async throws -> Bool { false }
        }
        let asked = Asked(), handlers = try Self.handlers(asked, picking: "Sabran")
        let first = PageRead(origin: OutlineHandlersTests.origin, path: "/item", elements: Self.options(["Ferrowyn", "Sabran"]))
        let site = Rewriting(first)
        for _ in 0..<3 { _ = try await handlers.run(on: site.page, site: site) }
        #expect(site.clicks == 1 && asked.choices.count == 1)
        site.page = first
        _ = try await handlers.run(on: site.page, site: site)
        #expect(site.clicks == 2 && asked.choices.count == 1 && handlers.madeAgain == 1)
    }
}
