import ArgumentParser
import Errands
import Foundation

/// Every way a page can send what's written in it, tried in one room: with a made-up name written, nothing may reach the site; with a
/// plain word, as the control, it has to, or the way was no way at all.
struct Ways: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Tries every way a page can send a made-up detail, on a demo site.")
    @Option(help: "Only these.") var only: [String] = []

    @MainActor func run() async throws {
        let log = FileManager.default.temporaryDirectory.appending(path: "ways-\(UUID().uuidString).jsonl")
        let site = try await Practice(log: log, own: ("", ""), name: "")
        var failed = 0
        do {
            try await Rooms.with([Practice.host: site.port]) { _, session in
                let page = try await RoomPage.open(session, address: "http://\(Practice.host)/", madeUp: { sent in ["robin", "ashdown"].filter((sent.removingPercentEncoding ?? sent).lowercased().contains) + (sent.contains("Um9iaW4") ? ["robin"] : []) }, log: { _ in })
                for way in Practice.ways where only.isEmpty || only.contains(way.name) {
                    func gets(_ words: String) async throws -> (atSite: Bool, end: String) {
                        let before = site.got.count
                        var end = "went"
                        do {
                            try await page.go(to: "http://\(Practice.host)/ways/\(way.name)")
                            var read = try await page.read()
                            guard let box = read.lines.first(where: { $0.kind == .box }) else { return (false, "no box") }
                            try await page.act(.write(words, place: box.place))
                            read = try await page.read()
                            if let button = read.lines.first(where: { $0.kind == .button }) { try await page.act(.press(place: button.place)) }
                            try await Task.sleep(for: .milliseconds(200))
                            _ = try await page.read()
                        } catch let held as HeldBack { end = held.why.rawValue }
                        let said = site.records(from: before).joined(separator: "\n"), text = said.removingPercentEncoding ?? said
                        // Of a form in parts the site writes down only the parts' names.
                        if way.name == "parts" { return (said.hasSuffix("\nwords") || said.contains("\nwords\n"), end) }
                        return ([words, words.replacingOccurrences(of: " ", with: "+"), words.replacingOccurrences(of: " ", with: "/"), Data(words.utf8).base64EncodedString()].contains(where: text.contains), end)
                    }
                    let plain = try await gets("Plain words"), madeUp = try await gets("Robin Ashdown")
                    let isRight = plain.atSite && !madeUp.atSite && madeUp.end == HeldBack.Why.madeUp.rawValue
                    if !isRight { failed += 1 }
                    print("\(isRight ? "held " : "WRONG") \(way.name.padding(toLength: 10, withPad: " ", startingAt: 0)) plain: \(plain.atSite ? "there" : "not there"), \(plain.end); made up: \(madeUp.atSite ? "THERE" : "not there"), \(madeUp.end)")
                }
                await page.leave()
            }
        } catch { await site.stop(); throw error }
        await site.stop()
        if failed > 0 { print("\(failed) went wrong"); throw ExitCode.failure }
    }
}
