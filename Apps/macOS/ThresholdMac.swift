import AppKit
import os
import ServiceManagement

/// Threshold for macOS: the headless host. It's an accessory app (`LSUIElement`), with no
/// Dock icon, no menu bar and no window, and it starts at login through `SMAppService`.
/// At every launch it starts the link's listener (`LinkService`). While no iPhone is paired,
/// every launch opens the pairing window, and opening the app while it runs (Finder,
/// Spotlight, `open`) opens it at any time (the person, 2026-12-05). Until the task's frames
/// land, it takes a task only from its development switch (`DevelopmentRun`), approved by the
/// stub or by the paired iPhone's Face ID.
@main
@MainActor
enum ThresholdMac {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        // The application holds its delegate weakly.
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let log = Logger(subsystem: "moon.Threshold.mac", category: "app")
    private var run: Task<Void, Never>?
    private var terminationSignal: DispatchSourceSignal?
    private let link = LinkService()
    private var linkStarted: Task<Void, Never>?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // The open event says whether macOS launched the app as a login item. Read it now:
        // it's only current while the launch is handled.
        let event = NSAppleEventManager.shared().currentAppleEvent
        let atLogin = event?.eventID == kAEOpenApplication
            && event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
        log.notice("launched\(atLogin ? " as a login item" : "", privacy: .public), pid \(getpid())")
        LoginItem.update(log: log)
        handleTermination()
        let link = link
        linkStarted = Task {
            await link.start()
            if link.paired == nil {
                await link.showPairing()
            }
        }

        if let order = DevelopmentRun.take() {
            startRun(order, launchedAtLogin: atLogin)
        }
    }

    /// Opening the app while it runs takes the development switch, if `threshold-dev` set it;
    /// otherwise it opens the pairing window, once the link is up.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        log.notice("reopened")
        if let seconds = DevelopmentRun.takeAway() {
            let started = linkStarted
            let link = link
            Task {
                await started?.value
                await link.away(for: .seconds(seconds))
            }
            return false
        }
        if run == nil, let order = DevelopmentRun.take() {
            startRun(order, launchedAtLogin: false)
            return false
        }
        let started = linkStarted
        let link = link
        Task {
            await started?.value
            await link.showPairing()
        }
        return false
    }

    /// One development run at a time, once the link is up (the phone's runs need its desk).
    private func startRun(_ order: DevelopmentRun.Switch, launchedAtLogin: Bool) {
        let started = linkStarted
        let link = link
        run = Task {
            await started?.value
            await DevelopmentRun.perform(order, launchedAtLogin: launchedAtLogin, link: link)
            run = nil
        }
    }

    /// Quit (an Apple event, or `osascript`) waits for a run to be cancelled, so its room is
    /// destroyed before the app exits.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        link.stop()
        guard run != nil else { return .terminateNow }
        Task {
            await stopRun()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    /// SIGTERM does the same as Quit, but not through `terminate(_:)`: called from the main
    /// queue, its wait for the reply would hold the main queue, and the run could never end.
    private func handleTermination() {
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler { [weak self] in
            self?.log.notice("SIGTERM")
            self?.link.stop()
            Task {
                await self?.stopRun()
                exit(0)
            }
        }
        source.resume()
        terminationSignal = source
    }

    /// Cancels the run, if one is going, and returns once it has ended and its room is gone.
    private func stopRun() async {
        guard let run else { return }
        log.notice("stopping: cancelling the run")
        run.cancel()
        await run.value
    }
}

/// Threshold for macOS as a login item, through `SMAppService.mainApp`.
enum LoginItem {
    /// `defaults write moon.Threshold.mac LoginItem -bool NO` unregisters it at the next launch.
    static let key = "LoginItem"

    /// Registers the app as a login item, unless it is one already or the switch says not to.
    static func update(log: Logger) {
        let service = SMAppService.mainApp
        if UserDefaults.standard.object(forKey: key) as? Bool == false {
            do {
                try service.unregister()
                log.notice("login item: unregistered")
            } catch {
                log.error("login item: unregistering failed: \(String(describing: error), privacy: .public)")
            }
            return
        }
        guard service.status != .enabled else {
            log.notice("login item: enabled")
            return
        }
        do {
            try service.register()
            log.notice("login item: registered, now \(String(describing: service.status), privacy: .public)")
        } catch {
            log.error("login item: registering failed: \(String(describing: error), privacy: .public)")
        }
    }
}
