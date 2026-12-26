import Foundation
import Outline
@testable import Outlined
import Testing

/// The mask's third review (2026-12-25), number 14, and the planner's decision on it.
@MainActor @Suite("Third review: a sign-in and an outside agent's part")
struct ThirdReviewTests {
    typealias Kit = OutlineHandlersTests

    @Test("14: a sign-in, which only home can answer, is no question that ends the outside agent's part: with an account it goes on inside, whoever's it is, and with none, or none approved, the run stops there")
    func aSignIn() async throws {
        final class Asked { var questions: [OutlineHandlers.Unsettled] = [] }
        func after(_ credential: OutlineHandlers.Credential?) async throws -> (path: String, elements: [PageElement], asked: Int) {
            let its = Asked()
            var deciders = OutlineHandlers.Deciders(credential: { _, _ in credential })
            deciders.beyond = { question in
                its.questions.append(question)
                return OutlineHandlers.Deciders()
            }
            let site = Kit.Site(Kit.page(Kit.signInPage))
            site.next = Kit.page([PageElement(kind: .link, text: "Next", structure: PageStructure(target: "/visits"))], path: "/home")
            do {
                let page = try await Kit.handlers(deciders: deciders).run(on: site.page, site: site)
                return (page.path, page.elements, its.questions.count)
            } catch is OutlineHandlers.Stop { return ("stopped", [], its.questions.count) }
        }
        let one = try await after(OutlineHandlers.Credential(username: "u", password: "p")), other = try await after(OutlineHandlers.Credential(username: "somebody.else@example.test", password: "a-longer-one")), none = try await after(nil)
        #expect(one.path == "/home" && one.path == other.path && one.elements == other.elements)
        #expect(none.path == "stopped")
        #expect(one.asked == 0 && other.asked == 0 && none.asked == 0)
    }
}
