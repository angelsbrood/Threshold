import Foundation
import Local
import Loop

extension RunPageCheck {
    /// The words on every screen the agent saw, oldest first, by text recognition on this Mac: what a site showed on the way
    /// to its last page, whatever the site, with no page of it read any other way (milestone 9, `no-early-stop`). A
    /// screen that can't be read gives none.
    @MainActor
    static func shown(_ frames: FrameLog) async -> [String] {
        var screens: [[String]] = []
        for record in frames.records {
            guard let png = try? Data(contentsOf: frames.folder.appending(path: record.file)) else { continue }
            screens.append((try? await recognizeText(png)) ?? [])
        }
        return PageQuestion.shown(screens)
    }
}
