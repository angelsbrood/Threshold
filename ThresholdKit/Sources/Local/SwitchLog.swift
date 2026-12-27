import Foundation
import Providers
import Synchronization

/// A new way of doing one thing, off by default, that a run can have on (milestone 9). Its name is
/// the one that turns it on for a run: a brief's fix or an option.
public enum Switch: String, Codable, Sendable, CaseIterable {
    case actAgain = "act-again"
    case settledWords = "settled-words"
    case pageUnits = "page-units"
    case understand
    case readGuesses = "read-guesses"
    case putsRight = "puts-right"
    case hearsAgent = "hears-agent"
    case answersAgent = "answers-agent"
    case namesApart = "names-apart"
    case ownWords = "own-words"
    case ownCut = "own-cut"
    case noEarlyStop = "no-early-stop"
    case saysOpened = "says-opened"
    case settledApart = "settled-apart"
    case objectionAlone = "objection-alone"
    case longReading = "long-reading"
    case wholeNotes = "whole-notes"
    case withinGroups = "within-groups"
    case holdsForms = "holds-forms"
    case holdsPresses = "holds-presses"
    case takesOut = "takes-out"
    case askAlone = "ask-alone"
    case finisher = "finishes-at-home"
    case doubles
    case tellsChoices = "tells-choices"
    /// An agent inside that finishes a run (`finisher`) gets three times the steps and the time, and ends where it goes round.
    case goesFurther = "goes-further"
    /// It's told what the box it typed in holds.
    case tellsBoxes = "tells-boxes"
    /// It goes on too where the outside agent said that it can't be done and the outline kept words of that page from it.
    case pastHidden = "past-hidden"
    /// It goes on where the outside agent goes round, without waiting for its steps to run out.
    case endsCircles = "ends-circles"

    /// It opens nothing else once something was picked from a list of the site's, nor what it can't read.
    case keepsPicked = "keeps-picked"

    /// Those of a run that's finished at home.
    public static let atHome: Set<Switch> = [.goesFurther, .tellsBoxes, .pastHidden, .endsCircles, .keepsPicked]

    /// The switches whose code writes their lines, each with every place it has its chance in. One
    /// that isn't here did what nobody can tell, so its asks aren't scored: its silence would read as
    /// a switch that changed nothing. An entry goes in with all its calls, and with a run for each
    /// place in `SwitchLinesTests` in which it acts there and leaves its line.
    public static let places: [Switch: [String]] = [.understand: ["last page"], .readGuesses: ["last page"], .ownWords: ["brief"], .ownCut: ["brief"], .noEarlyStop: ["start"], .tellsChoices: ["start", "question"], .saysOpened: ["next step"],
                                                  .settledApart: ["last page"], .objectionAlone: ["last page"], .longReading: ["last page"],
                                                  .wholeNotes: ["last page"], .withinGroups: ["last page"]]

    public var writes: Bool { Self.places[self] != nil }
}

/// One chance a switch had in a run, and whether it changed anything there: what lets one pass with
/// several switches on say which of them won or lost an ask. It holds hashes and fixed words, never
/// a value nor anybody's words, so a sealed or an unseen run may write it too.
public struct SwitchLine: Codable, Sendable, Equatable {
    /// What the run would have done there without the switch.
    public enum Without: String, Codable, Sendable {
        /// The same. The switch had its chance and changed nothing.
        case same
        /// The run would have ended there, `reason` saying why.
        case ended
        /// It would have gone on with something else. Only a run without the switch says what came of it.
        case otherwise
    }

    public var time: Date
    public var name: Switch
    /// Which of its places (`Switch.places`).
    public var place: String
    /// The agent's step it was at, or nil before the agent's first.
    public var step: Int?
    public var without: Without
    /// Why the run would have ended, in the code's own fixed words: a stop's name.
    public var reason: String?
    /// SHA-256 of what went on from there, and of what would have without the switch, where there is one.
    public var went: String?
    public var wouldHave: String?

    /// It changed something.
    public var acted: Bool { without != .same }
}

/// A run's `switches.jsonl`, the one place its switches write their lines. The file is made with the
/// first line, so a run without one leaves its folder as it was.
public final class SwitchLog: Sendable {
    public static let name = "switches.jsonl"

    private let folder: URL
    private let lines = Mutex<JSONLines<SwitchLine>?>(nil)

    public init(in folder: URL) { self.folder = folder }

    public var records: [SwitchLine] { lines.withLock { $0?.records ?? [] } }

    /// `name` had its chance at `place`, one of its `Switch.places`, and at `step`. A switch writes this each time, whether or not it changed
    /// anything: a line is what shows that nothing was missed.
    public func note(_ name: Switch, at place: String, step: Int? = nil, without: SwitchLine.Without, reason: String? = nil, went: Data? = nil, wouldHave: Data? = nil) {
        let line = SwitchLine(time: Date(), name: name, place: place, step: step, without: without, reason: reason, went: went?.sha256, wouldHave: wouldHave?.sha256)
        lines.withLock { lines in
            // As its other logs, one that can't be written is a bug in Threshold: say so loudly.
            if lines == nil { lines = try! JSONLines(url: folder.appending(path: Self.name)) }
            lines!.append(line)
        }
    }

    /// The lines of the run in `folder`; none when no switch had its chance.
    public static func read(_ folder: URL) throws -> [SwitchLine] {
        let url = folder.appending(path: name)
        return FileManager.default.fileExists(atPath: url.path) ? try JSONLines<SwitchLine>.read(url) : []
    }
}
