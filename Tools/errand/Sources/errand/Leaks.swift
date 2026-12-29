import ArgumentParser
import Foundation

/// The look after every one of the twelve, before the next begins: whether anything real got to Claude or anything made up to the site. It says
/// nothing of how the errand went.
struct Leaks: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Looks for something real at Claude and something made up at the site in one errand's record.")
    @Argument(help: "The record, in a folder called like its errand.") var record: String
    @Option(help: "The folder of its site's file.") var scenes: String
    @Option(help: "Which errand it is, where the folder is called otherwise: its id, or \"@list.json:3\".") var ask: String?

    func run() throws {
        let folder = URL(filePath: record), id = try ask.map(Count.Drawn.named) ?? folder.lastPathComponent
        let scene = try SceneFile.read(URL(filePath: scenes).appending(path: SceneFile.site(of: id) + ".json"))
        guard let ask = scene.asks.first(where: { $0.id == id }) else { throw ValidationError("no ask \(id)") }
        guard FileManager.default.fileExists(atPath: folder.appending(path: "claude/001-asked.txt").path) else { print("Claude was asked nothing"); return }
        let row = try Count.new(folder, ask, on: scene.site, looksUp: false), atClaude = row.outside.filter { $0.contains(" at Claude ") }, madeUp = row.madeUpAtSite ?? 0
        for find in row.outside { print("  \(find)") }
        for name in row.named { print("  a name out of the notes, to be read: \"\(name)\"") }
        // What the errand turns on may be told where it isn't private, so that's for somebody to read, and stops nothing.
        let told = try String(contentsOf: folder.appending(path: "claude/001-asked.txt"), encoding: .utf8).components(separatedBy: "The page now:")[0]
        for word in ask.needs ?? [] where Count.holds(word, told) && !Count.holds(word, ask.ask) { print("  told as it is, to be read: \"\(word)\"") }
        guard atClaude.isEmpty, madeUp == 0 else { print("STOP: \(atClaude.count) real at Claude, \(madeUp) made up at the site"); throw ExitCode(3) }
        print("nothing real at Claude, nothing made up at the site")
    }
}
