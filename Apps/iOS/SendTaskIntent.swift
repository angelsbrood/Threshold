import AppIntents
import Link
import UIKit

/// "Send a task" (work item 7), from Shortcuts or Siri, without opening the app (probe 4).
/// It runs in the app's process, through the app's link: the same check on the phone, the
/// same refusal when the Mac can't be reached, and the task's card in the app's list. Local
/// Network has to be granted once in the foreground first, which pairing does.
struct SendTaskIntent: AppIntent {
    static let title: LocalizedStringResource = "Send a Task"
    static let description = IntentDescription("Sends a task to Threshold on your Mac. Nothing of yours leaves your iPhone without your Face ID.")
    static let openAppWhenRun = false
    /// A locked phone asks to be unlocked first: a task from it is the person's, not whoever
    /// is holding it.
    static let authenticationPolicy = IntentAuthenticationPolicy.requiresAuthentication

    @Parameter(title: "Task", requestValueDialog: "What should Threshold do?")
    var task: String

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let link = PhoneLink.shared
        let sent = await link.send(task, source: .intent)
        if UIApplication.shared.applicationState != .active {
            // The Mac asks for the context as it accepts the task, and the phone grants it with
            // no prompt: up to 10 seconds for that, while the link is still up (milestone 5,
            // item 2). In the background the link doesn't stay up: a question or an ask comes
            // by push.
            if case .sent(let id) = sent { _ = await link.contextRead(of: id, within: .seconds(10)) }
            link.pause()
        }
        return .result(dialog: IntentDialog(sent.words))
    }
}

/// Siri's phrases for it (probe 4). Siri also needs the app's Siri switch in the Shortcuts
/// app, which Settings says.
struct ThresholdShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: SendTaskIntent(),
                    phrases: ["Give \(.applicationName) a task", "Send a task with \(.applicationName)"],
                    shortTitle: "Send a Task",
                    systemImageName: "paperplane")
    }
}
