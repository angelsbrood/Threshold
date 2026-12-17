import ArgumentParser
import Foundation
import Local
import MockKit
import Orchestrator

// MARK: - local eval sites (milestone 8, probe P1)

extension LocalCommand.Eval {
    struct Sites: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Probe P1 (milestone 8): route each development ask to a site of the site book, or none, and measure it.",
            discussion: """
                The book is the development kit's sites (Eval/scenarios, the dev split only) and the three originals \
                (Eval/originals); each ask's label is its own file's site. Eval/dev/route-misfits.json holds asks no site \
                fits, whose label is none. Each distinct ask and site is routed once, flat, in two passes: the likeliest \
                few by name and tagline, then one of them by its own description, or none (milestone 9, A3). The report \
                gives exact accuracy, the right site among the first pass's few, \
                the chosen site's kind and domain, by kind and domain, asks that name their site apart from those that \
                don't, none on the misfits, and seconds an ask. --local scripted is the stand-in, a site's name in the \
                ask, and asks nothing of any model. Never reads Eval/sealed/.
                """
        )

        @Option(help: "omlx (Clef through /v1/systemone, Threshold's key from the login keychain) or scripted (no model).")
        var local: String = "omlx"
        @Option(help: "The evaluation folder. Default: Eval/ in the repository this tool was built from.")
        var set: String = EvalOptions.repositorySet.path
        @Option(help: "Only the first this many items, for a quick look.") var limit: Int?
        @Option(help: "The folder for results.jsonl and report.txt. Default: a new folder in Application Support/Threshold/runs.")
        var out: String?

        func validate() throws {
            guard ["omlx", "scripted"].contains(local) else { throw ValidationError("--local is omlx or scripted") }
        }

        func run() async throws {
            let set = URL(filePath: self.set)
            let (book, items) = try SiteProbe.load(set: set)
            let chosen = limit.map { Array(items.prefix($0)) } ?? items
            let folder = out.map { URL(filePath: $0) } ?? ThresholdPaths.runs.appending(path: "\(ThresholdPaths.stamp())-sites-\(local)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var routers: [(label: String, router: any SiteRouter)] = []
            var wire: LocalWire?
            if local == "omlx" {
                let models = OMLXModels()
                let opened = try LocalWire(endpoint: models.endpoint, log: folder.appending(path: "local.jsonl"))
                wire = opened
                let key = try LocalKey.login()
                routers = [("two passes", OMLXSiteRouter(models: models, key: key, wire: opened))]
            } else {
                routers = [("name", ScriptedSiteRouter())]
            }
            defer { wire?.close() }
            say("[sites] \(book.count) sites (\(Set(book.map(\.kind)).count) kinds, \(Set(book.map(\.domain)).count) domains); \(chosen.count) items "
                + "(\(chosen.filter { $0.label == nil }.count) misfits, \(chosen.filter(\.lacks).count) their own site lacks); routers: \(routers.map { $0.router.name }.joined(separator: "; ")); results in \(folder.path)")
            let results = folder.appending(path: "results.jsonl")
            FileManager.default.createFile(atPath: results.path, contents: nil)
            let handle = try FileHandle(forWritingTo: results)
            defer { try? handle.close() }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            var lines: [SiteProbe.Line] = []
            for (index, item) in chosen.enumerated() {
                for (label, router) in routers {
                    let started = ContinuousClock.now
                    var line = SiteProbe.Line(id: item.id, router: label, label: item.label, named: item.named, lacks: item.lacks)
                    do {
                        let route = try await router.route(ask: item.ask, book: book)
                        line.chosen = route.host
                        line.confidence = route.confidence
                        line.none = route.none
                        line.kept = route.shortlist
                    } catch {
                        line.error = "\(error)"
                    }
                    let took = ContinuousClock.now - started
                    line.seconds = Double(took.components.seconds) + Double(took.components.attoseconds) / 1e18
                    lines.append(line)
                    try handle.write(contentsOf: encoder.encode(line) + Data("\n".utf8))
                }
                if (index + 1) % 25 == 0 { say("[sites] \(index + 1) of \(chosen.count)") }
            }
            let report = SiteProbe.report(lines, book: book)
            try report.joined(separator: "\n").appending("\n").write(to: folder.appending(path: "report.txt"), atomically: true, encoding: .utf8)
            print(report.joined(separator: "\n"))
        }
    }
}

/// Probe P1's set, lines and report.
enum SiteProbe {
    /// One ask to route: its id, words, its site's host (nil for a misfit), whether it names its
    /// site, and whether its own site lacks what it asks for (`stops: missing`): such an ask's
    /// file isn't its label, so it's counted apart.
    struct Item {
        var id: String
        var ask: String
        var label: String?
        var named: Bool
        var lacks = false
    }

    /// One routing, as results.jsonl keeps it: ids, hosts and numbers, never the ask's words.
    struct Line: Codable {
        var id: String
        var router: String
        var label: String?
        var named: Bool
        var lacks = false
        var chosen: String?
        var confidence: Double?
        var none: Double?
        /// The hosts the first pass kept, when there was one.
        var kept: [String]?
        var seconds: Double = 0
        var error: String?

        /// Whether the first pass kept the ask's own site; nil for a misfit or one pass.
        var keptItsSite: Bool? { label.flatMap { label in kept.map { $0.contains(label) } } }
    }

    private struct File: Decodable {
        struct Ask: Decodable {
            var id: String
            var ask: String
            var stops: String?
        }
        var split: String?
        var domain: String
        var site: KitSpec
        var asks: [Ask]
    }

    private struct Misfits: Decodable {
        struct Ask: Decodable {
            var id: String
            var ask: String
        }
        var asks: [Ask]
    }

    /// The book and the items: the dev split's scenario files and the originals, then the
    /// misfits. A file of any other split is refused, never read past its header.
    static func load(set: URL) throws -> (book: [SiteDescriptor], items: [Item]) {
        let decoder = JSONDecoder()
        var files: [URL] = []
        for folder in ["scenarios", "originals"] {
            let urls = try FileManager.default.contentsOfDirectory(at: set.appending(path: folder), includingPropertiesForKeys: nil)
            files += urls.filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        }
        var book: [SiteDescriptor] = []
        var items: [Item] = []
        var seen = Set<String>()
        for url in files {
            let file = try decoder.decode(File.self, from: Data(contentsOf: url))
            guard file.split == nil || file.split == "dev" else { throw ValidationError("\(url.lastPathComponent) isn't in the dev split") }
            // The kind its parts make it, for the report's rows by kind until A4 (A2-T1); the router reads the description.
            let site = SiteDescriptor(host: file.site.host, name: file.site.name, kind: file.site.shape.rawValue, domain: file.domain, line: file.site.tagline,
                                      description: file.site.description)
            guard !book.contains(where: { $0.host == site.host }) else { throw ValidationError("\(site.host) is in the book twice") }
            book.append(site)
            for ask in file.asks where seen.insert("\(ask.ask)\u{1F}\(site.host)").inserted {
                items.append(Item(id: ask.id, ask: ask.ask, label: site.host, named: names(ask.ask, site.name), lacks: ask.stops == "missing"))
            }
        }
        let misfits = try decoder.decode(Misfits.self, from: Data(contentsOf: set.appending(path: "dev/route-misfits.json")))
        items += misfits.asks.map { Item(id: $0.id, ask: $0.ask, label: nil, named: false) }
        return (book, items)
    }

    /// The ask names the site: the site's first word other than "the" is a word of the ask
    /// ("Brook" of Brook Energy Help).
    static func names(_ ask: String, _ site: String) -> Bool {
        guard let first = ScriptedSiteRouter.words(site).first(where: { $0 != "the" }) else { return false }
        return ScriptedSiteRouter.words(ask).contains(first)
    }

    /// Per router: exact accuracy on the asks with a site, the chosen site's kind and domain,
    /// by kind and domain, named and unnamed, none on the misfits, and seconds.
    static func report(_ lines: [Line], book: [SiteDescriptor]) -> [String] {
        let sites = Dictionary(book.map { ($0.host, $0) }, uniquingKeysWith: { first, _ in first })
        func percent(_ part: Int, _ whole: Int) -> String {
            whole == 0 ? "–" : "\(part)/\(whole) (\(Int((Double(part) / Double(whole) * 100).rounded()))%)"
        }
        var text: [String] = []
        for router in Array(Set(lines.map(\.router))).sorted() {
            let mine = lines.filter { $0.router == router }
            let fits = mine.filter { $0.label != nil && !$0.lacks }, misfits = mine.filter { $0.label == nil }
            let lacking = mine.filter(\.lacks)
            let errors = mine.filter { $0.error != nil }.count
            func exact(_ set: [Line]) -> Int { set.filter { $0.error == nil && $0.chosen == $0.label }.count }
            let sameKind = fits.filter { line in line.chosen.flatMap { sites[$0]?.kind } == line.label.flatMap { sites[$0]?.kind } && line.chosen != nil }.count
            let sameDomain = fits.filter { line in line.chosen.flatMap { sites[$0]?.domain } == line.label.flatMap { sites[$0]?.domain } && line.chosen != nil }.count
            let noneOnFits = fits.filter { $0.error == nil && $0.chosen == nil }.count
            text.append("== \(router): \(mine.count) routings, \(errors) errors")
            text.append("   exact site: \(percent(exact(fits), fits.count)); named \(percent(exact(fits.filter(\.named)), fits.filter(\.named).count)), unnamed \(percent(exact(fits.filter { !$0.named }), fits.filter { !$0.named }.count))")
            text.append("   the chosen site's kind right: \(percent(sameKind, fits.count)); its domain right: \(percent(sameDomain, fits.count)); none on an ask a site fits: \(noneOnFits)")
            // The first pass (milestone 9, A3): its sites hold the ask's own, or the second can't
            // choose it. Each missed ask by id.
            let passed = fits.filter { $0.keptItsSite != nil }
            if !passed.isEmpty {
                let missed = passed.filter { $0.keptItsSite == false }
                text.append("   the right site in the first pass's sites: \(percent(passed.count - missed.count, passed.count)); named "
                            + "\(percent(passed.filter(\.named).filter { $0.keptItsSite == true }.count, passed.filter(\.named).count)), unnamed "
                            + "\(percent(passed.filter { !$0.named && $0.keptItsSite == true }.count, passed.filter { !$0.named }.count))"
                            + (missed.isEmpty ? "" : "; missed: " + missed.map(\.id).joined(separator: ", ")))
            }
            text.append("   misfits routed to none: \(percent(misfits.filter { $0.error == nil && $0.chosen == nil }.count, misfits.count))")
            text.append("   asks their own site lacks (\(lacking.count)): to that site \(lacking.filter { $0.chosen == $0.label }.count), another site \(lacking.filter { $0.chosen != nil && $0.chosen != $0.label }.count), none \(lacking.filter { $0.error == nil && $0.chosen == nil }.count)")
            let seconds = mine.map(\.seconds).sorted()
            if !seconds.isEmpty {
                text.append(String(format: "   seconds an ask: median %.2f, 90th %.2f, max %.2f", seconds[seconds.count / 2], seconds[min(seconds.count - 1, seconds.count * 9 / 10)], seconds.last!))
                // The first ask apart (milestone 9, A3): the server holds nothing of the book
                // yet; after it, the book is the shared beginning of every request.
                let rest = mine.dropFirst().map(\.seconds).sorted()
                text.append(String(format: "   the first ask %.2f s; the rest", mine[0].seconds)
                            + (rest.isEmpty ? ": none" : String(format: ": median %.2f, 90th %.2f, max %.2f", rest[rest.count / 2], rest[min(rest.count - 1, rest.count * 9 / 10)], rest.last!)))
            }
            for (title, key) in [("by kind", \SiteDescriptor.kind), ("by domain", \SiteDescriptor.domain)] {
                var rows: [String] = []
                let groups = Dictionary(grouping: fits) { line in line.label.flatMap { sites[$0]?[keyPath: key] } ?? "?" }
                for (group, members) in groups.sorted(by: { $0.key < $1.key }) {
                    rows.append("\(group) \(percent(exact(members), members.count))")
                }
                text.append("   \(title): " + rows.joined(separator: ", "))
            }
            text.append("")
        }
        return text
    }
}

/// Progress on stderr; the report alone goes to stdout.
private func say(_ line: String) {
    FileHandle.standardError.write(Data("\(line)\n".utf8))
}
