import AppIntents
import Household
import Link
import os
import UIKit

/// "Send a task" (work item 7), from Shortcuts or Siri, without opening the app (probe 4).
/// It runs in the app's process, through the app's link: the same check on the phone, the
/// same refusal when the Mac can't be reached, and the task's card in the app's list. Local
/// Network has to be granted once in the foreground first, which pairing does.
///
/// In the background it waits for the task's draw (milestone 6, item 10; the person,
/// 2026-12-09): a question Siri may ask (`SiriQuestion`: which profile, or whether to go on
/// without a size) is asked in Siri, which shows and says the profiles' labels. Any other
/// question, a Cancel, or none in time stays for the app: the link pauses, and the
/// notification comes. With Threshold in front, its sheet asks. A choice of options (milestone
/// 7, A5) is never asked in Siri: it comes after the researcher's run, long after the intent
/// ends, as the Live Activity's alert or the Time Sensitive notification, and the sheet asks.
struct SendTaskIntent: AppIntent, ProgressReportingIntent {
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
        // The link stays up while this runs, though the app's scene goes to the background.
        link.intentBegins()
        defer { link.intentEnds() }
        // Sent, the context read, the draw: progress at each keeps Siri from giving up while
        // the Mac draws (about 30 seconds without it).
        progress.totalUnitCount = 3
        let sent = await link.send(task, source: .intent)
        progress.completedUnitCount = 1
        guard UIApplication.shared.applicationState != .active else {
            return .result(dialog: IntentDialog(sent.words))
        }
        // In the background, the link ends with the intent (`intentEnds`): once Siri is done, a
        // question or an ask comes by push.
        guard case .sent(let id) = sent else { return .result(dialog: IntentDialog(sent.words)) }
        // The Mac asks for the context as it accepts the task, and the phone grants it with no
        // prompt: up to 10 seconds for that, while the link is still up (milestone 5, item 2).
        _ = await link.contextRead(of: id, within: .seconds(10))
        progress.completedUnitCount = 2
        // Then the draw, Clef's median about 5 seconds: up to 12 for its question.
        let question = await link.question(of: id, within: .seconds(12))
        progress.completedUnitCount = 3
        guard let question, let asked = SiriQuestion(question.question, labels: link.vault.labels) else {
            return .result(dialog: IntentDialog(sent.words))
        }
        return .result(dialog: IntentDialog(await ask(asked, question, link: link)))
    }

    /// Asks `asked` in Siri and answers `question` with the person's pick, as the sheet's tap
    /// does. Returns Siri's reply.
    @MainActor
    private func ask(_ asked: SiriQuestion, _ question: LinkWire.DrawQuestion, link: PhoneLink) async -> LocalizedStringResource {
        let chosen: IntentChoiceOption
        do {
            chosen = try await requestChoice(between: Self.options(asked), dialog: Self.dialog(asked))
        } catch {
            // Cancel, or Siri gave up: the question waits, and the notification brings it.
            return Self.waits
        }
        // The options again, to find the pick: those Siri was given are its now.
        let options = Self.options(asked)
        guard let index = options.firstIndex(of: chosen) else { return Self.waits }
        Self.log.notice("siri: picked option \(index + 1) of \(options.count)")
        // The app was suspended while Siri waited, so the session the question came on may be
        // gone, or only look up: the answer goes on a new one.
        guard await link.relink(within: .seconds(10)) else { return Self.notTold }
        let answer: DrawAnswer
        if asked.choices.isEmpty {
            guard index == 0 else {
                do {
                    try await link.stop(question)
                } catch {
                    return Self.notTold
                }
                return LocalizedStringResource("Okay. The task stops, and nothing is sent.", comment: "Siri's reply after the person stops the task.")
            }
            answer = asked.answer()
        } else {
            guard asked.choices.indices.contains(index) else { return Self.waits }
            answer = asked.answer(asked.choices[index])
        }
        do {
            try await link.answer(question, answer)
        } catch {
            return Self.notTold
        }
        return LocalizedStringResource("Got it. Threshold may still ask you something before anything is sent.", comment: "Siri's reply after the person answers the question in Siri.")
    }

    /// Each profile's label, or for a missing detail alone, Go On Without It and Stop This Task;
    /// then Cancel, which the system places.
    nonisolated private static func options(_ asked: SiriQuestion) -> [IntentChoiceOption] {
        guard !asked.choices.isEmpty else {
            return [IntentChoiceOption(title: LocalizedStringResource("Go On Without It", comment: "Siri's choice when the vault lacks a detail the task needs, such as a size: the task goes on without it.")), IntentChoiceOption(title: "Stop This Task", style: .destructive), .cancel]
        }
        // Each label is its own key, not an argument to one: the system hands the pick back by
        // the title's key, and with one key for all ("%@") every pick came back as the first
        // profile (2026-12-09). The table has no strings, so a label reads as the person wrote
        // it, even one that's also a word the app translates.
        return asked.choices.map {
            IntentChoiceOption(title: LocalizedStringResource(String.LocalizationValue($0.label), table: "ProfileLabels"))
        } + [.cancel]
    }

    nonisolated private static func dialog(_ asked: SiriQuestion) -> IntentDialog {
        if asked.choices.isEmpty, asked.missingDate {
            IntentDialog(LocalizedStringResource("Your calendar didn't give a date for this. Go on without one?",
                                                 comment: "Siri's question when the calendar gave no date for the task, such as an event's."))
        } else if asked.choices.isEmpty {
            IntentDialog(LocalizedStringResource("Your notes don't have a detail this task needs. Go on without it?",
                                                 comment: "Siri's question when the vault lacks a detail the task needs, such as a size or a usual appointment."))
        } else if asked.missing {
            IntentDialog(LocalizedStringResource("Where should this go? Your notes don't have a detail this task needs, so it goes on without it.",
                                                 comment: "Siri's question for the delivery profile, when the vault also lacks a detail the task needs, such as a size."))
        } else {
            IntentDialog(LocalizedStringResource("Where should this go?", comment: "Siri's question for the delivery profile."))
        }
    }

    private static let log = Logger(subsystem: "moon.Threshold", category: "intent")

    private static let waits = LocalizedStringResource("Okay. The question waits in Threshold.",
                                                       comment: "Siri's reply when the person doesn't answer the question in Siri.")
    private static let notTold = LocalizedStringResource("Your Mac didn't get that. Open Threshold to answer.",
                                                         comment: "Siri's reply when the answer to the question didn't reach the Mac.")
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
