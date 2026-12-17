import Foundation
@testable import Loop
import Providers
import Testing

/// The provider's system prompt, pinned: a change to what every executor reads is an executor
/// prompt change, made on purpose and logged, so the figures after it are read as after it.
/// Milestone 5's pass D kept the shop's words here until milestone 9 retired its pins from main
/// (decision 5); pass D still runs from its own commit, 86b7d71.
@Suite("The provider's instructions, pinned")
struct InstructionsPinTests {
    /// The standard instructions at the room's screen, 1280 × 800: from milestone 9 (audit line
    /// O18) the details filled in from the phone are the site's, not a checkout's; from C3's
    /// check of offered options (the planner, 2026-12-17) an option chosen by Threshold was
    /// checked against what the person decided, so the agent selects it without reading it.
    static let instructions = "7c820fec594bd90e14a7c1b5b3b61326af8d60c282d2e145b953c8c1ab73657a"
    /// What the provider is told of a task that starts at a page, as at b7c406b.
    static let brief = "8b4a0126b735759d8c3dab48a34c1cd6a6aae22f01888a88641363970ed3c463"

    @Test("The standard instructions at the room's screen are as pinned")
    func standard() {
        let hash = Data(TaskLoop.standardInstructions(width: 1280, height: 800).utf8).sha256
        #expect(hash == Self.instructions, "\(hash)")
    }

    @Test("A task's brief with its start page is as pinned")
    func brief() {
        let settings = TaskLoop.Settings(task: "Find a plain white t-shirt in size M, add it to the cart, and go to checkout.",
                                         startURL: "http://shop.threshold.test/")
        let hash = Data(settings.brief.utf8).sha256
        #expect(hash == Self.brief, "\(hash)")
    }
}
