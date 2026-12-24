import Foundation
import Outline
@testable import Outlined
import Testing

/// Milestone 9 (review 3, finding 3): an option the site has closed, a time already taken or a size
/// sold out, is never offered and never chosen, by code, by the chooser or on the phone. The click
/// did nothing, and the outline called it chosen.
@MainActor
struct ClosedOptionTests {
    typealias Reopened = ReopenedPageTests

    /// `words` as one group, those in `closed` closed.
    static func group(_ words: [String], closed: Set<String>, kind: OutlineKind = .option, required: Bool = true, whens: [String]? = nil) -> [PageElement] {
        Reopened.options(words, kind: kind).enumerated().map { place, option in
            var option = option
            option.structure.disabled = closed.contains(option.text)
            option.structure.required = required && kind == .option
            option.structure.when = whens?[place]
            return option
        }
    }

    @Test("Every pick is made among the open options alone, whatever the group is made of, and lands on the one picked")
    func neverOffered() async throws {
        for kind in [OutlineKind.option, .link, .button] {
            let asked = Reopened.Asked(), handlers = try Reopened.handlers(asked, picking: "Ilvane")
            let site = Reopened.Site(Self.group(["Ferrowyn", "Sabran", "Ilvane"], closed: ["Ferrowyn"], kind: kind))
            let after = try await handlers.run(on: site.page, site: site)
            #expect(asked.choices.map(\.options) == [["Sabran", "Ilvane"]] && Reopened.chosen(after) == ["Ilvane"], "\(kind)")
            #expect(site.calls == (kind == .option ? ["click Ilvane"] : []))
            // The closed one is part of what Threshold handles, so the agent isn't sent to it.
            #expect(after.elements[0].handled == .handledElsewhere)
        }
    }

    @Test("The earliest time is the earliest still open")
    func earliestOpen() async throws {
        let times = ["2026-12-28T09:00", "2026-12-28T09:30", "2026-12-28T10:00"]
        let asked = Reopened.Asked()
        let handlers = try OutlineHandlersTests.handlers(deciders: .init(pick: { choice in
            asked.choices.append(choice)
            return choice.whens.indices.min { choice.whens[$0]! < choice.whens[$1]! }.map { Handlers.Pick(index: $0, by: .code, rule: .earliest) }
        }))
        let site = Reopened.Site(Self.group(["9:00", "9:30", "10:00"], closed: ["9:00"], whens: times))
        #expect(Reopened.chosen(try await handlers.run(on: site.page, site: site)) == ["9:30"])
        #expect(asked.choices.map(\.whens) == [Array(times.dropFirst())])
    }

    typealias Handlers = OutlineHandlers

    @Test("With none open, a choice the page requires stops the run, and one it doesn't is left alone")
    func noneOpen() async throws {
        let handlers = try Reopened.handlers(Reopened.Asked(), picking: "Sabran")
        let needed = Reopened.Site(Self.group(["Ferrowyn", "Sabran"], closed: ["Ferrowyn", "Sabran"]))
        await #expect(throws: Handlers.Stop(description: "every option of a choice the page requires is closed")) { try await handlers.run(on: needed.page, site: needed) }
        let optional = Reopened.Site(Self.group(["Ferrowyn", "Sabran"], closed: ["Ferrowyn", "Sabran"], required: false))
        #expect(try await handlers.run(on: optional.page, site: optional).elements.allSatisfy { $0.handled == nil } && optional.calls.isEmpty)
    }

    @Test("One chosen earlier that the site has closed since is decided afresh, among those still open")
    func closedSince() async throws {
        let asked = Reopened.Asked()
        let handlers = try OutlineHandlersTests.handlers(deciders: .init(pick: { choice in
            asked.choices.append(choice)
            return Handlers.Pick(index: choice.options.firstIndex(of: "Sabran") ?? 0, by: .person)
        }))
        let site = Reopened.Site(Self.group(["Ferrowyn", "Sabran", "Ilvane"], closed: []))
        _ = try await handlers.run(on: site.page, site: site)
        site.open(Self.group(["Ferrowyn", "Sabran", "Ilvane"], closed: ["Sabran"]))
        #expect(Reopened.chosen(try await handlers.run(on: site.page, site: site)) == ["Ferrowyn"])
        #expect(asked.choices.map(\.options) == [["Ferrowyn", "Sabran", "Ilvane"], ["Ferrowyn", "Ilvane"]] && handlers.madeAgain == 0)
    }
}
