import Foundation
@testable import Loop
import Providers
import Testing

/// The provider's system prompt, pinned until milestone 5's pass D has run (milestone 6 breadth,
/// item 1): the runs pass D's numbers stand beside were told these words, so the shop's
/// instructions stay byte-identical while the orchestrator is generalized. A pin moves only on
/// purpose, after pass D.
@Suite("The provider's instructions, pinned until pass D")
struct InstructionsPinTests {
    /// The standard instructions at the room's screen, 1280 × 800, at b7c406b.
    static let instructions = "4da86e48094bc07a24e9695b87a5dd65368b19a290b5d033d6cbae4702fd18af"
    /// What the provider is told of a task that starts at a page, at b7c406b.
    static let brief = "8b4a0126b735759d8c3dab48a34c1cd6a6aae22f01888a88641363970ed3c463"

    @Test("The standard instructions at the room's screen are as they were before the breadth track")
    func standard() {
        let hash = Data(TaskLoop.standardInstructions(width: 1280, height: 800).utf8).sha256
        #expect(hash == Self.instructions, "\(hash)")
    }

    @Test("A task's brief with its start page is as it was before the breadth track")
    func brief() {
        let settings = TaskLoop.Settings(task: "Find a plain white t-shirt in size M, add it to the cart, and go to checkout.",
                                         startURL: "http://shop.threshold.test/")
        let hash = Data(settings.brief.utf8).sha256
        #expect(hash == Self.brief, "\(hash)")
    }
}
