import Bench
import CleanRoom
import Fields
import Foundation
import Household
import Local
import MockKit
@testable import Orchestrator
import Synchronization
import Testing

/// Milestone 8, A3's draw candidate, `form-asks` (the person's call "Add it, with guards",
/// 2026-12-15): the draw reads the task's site only from Threshold's own site book, as B2's
/// descriptor gives it, and only under the fix.
@Suite("The draw's site")
@MainActor
struct DrawSiteTests {
    /// oMLX, keeping every request's strings and answering nothing a drawer can read.
    final class Bodies: Sendable {
        let bodies = Mutex<[String]>([])

        var transport: LocalWire.Transport {
            { request in
                let json = try? JSONSerialization.jsonObject(with: request.httpBody ?? Data())
                self.bodies.withLock { $0.append(Self.strings(json).joined(separator: "\n")) }
                return (Data(), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!)
            }
        }

        /// Every string in a decoded JSON value, keys included, so an escaped character can't hide one.
        static func strings(_ value: Any?) -> [String] {
            switch value {
            case let text as String: [text]
            case let object as [String: Any]: object.sorted { $0.key < $1.key }.flatMap { [$0.key] + strings($0.value) }
            case let array as [Any]: array.flatMap(strings)
            default: []
            }
        }
    }

    static let day = Date(timeIntervalSince1970: 1_796_904_000)
    static let compartment = HouseholdFile.synthetic.compartment

    /// What a draw's requests carry, with `fixes`, in `register`'s words, knowing `site`.
    static func request(fixes: LocalFixes, register: Register = .general, site: SiteDescriptor?) async throws -> String {
        var models = OMLXModels()
        models.fixes = fixes
        let fake = Bodies()
        let log = FileManager.default.temporaryDirectory.appending(path: "threshold-draw-site-\(UUID().uuidString).jsonl")
        let wire = try LocalWire(endpoint: models.endpoint, log: log, transport: fake.transport)
        defer { wire.close() }
        let drawer = OMLXDrawer(models: models, key: "k", wire: wire, register: register, site: site)
        _ = try? await drawer.draw(ask: "Book me in for the session on Thursday.", compartment: compartment, today: day)
        let bodies = fake.bodies.withLock { $0 }
        #expect(!bodies.isEmpty)
        return bodies.joined(separator: "\n")
    }

    /// `json` with `token` after every string the book doesn't read: everything but the site's
    /// host, name, kind, line, the file's domain and split, and the words a decoder reads as one
    /// of a set (a kind, a question's style, a failure, a currency, a time's spelling and zone, a held day).
    static func planted(_ json: Any, _ token: String, key: String? = nil, path: [String] = []) -> Any {
        let read: Set<[String]> = [["site", "host"], ["site", "name"], ["site", "kind"], ["site", "tagline"], ["site", "description"], ["domain"], ["split"]]
        let enumerated: Set<String> = ["kind", "style", "failure", "failures", "currency", "timeIDs", "version", "part", "of", "from", "group", "origin", "as", "action", "date", "at", "zone"]
        switch json {
        case let text as String:
            return read.contains(path) || key.map(enumerated.contains) == true ? text : text + " " + token
        case let object as [String: Any]:
            return object.reduce(into: [String: Any]()) { $0[$1.key] = planted($1.value, token, key: $1.key, path: path + [$1.key]) }
        case let array as [Any]:
            return array.map { planted($0, token, key: key, path: path + ["[]"]) }
        default:
            return json
        }
    }

    /// The development scenario files, each copied with `token` planted, and the book B2's code
    /// builds of them; with `line`, the token goes in each site's line too.
    static func plantedBook(_ token: String, line: Bool = false) throws -> (book: SiteBook, files: Int) {
        let source = ScenarioRoomTests.eval.appending(path: "scenarios")
        let folder = FileManager.default.temporaryDirectory.appending(path: "threshold-planted-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let files = try FileManager.default.contentsOfDirectory(at: source, includingPropertiesForKeys: nil).filter { $0.pathExtension == "json" }
        for url in files {
            var json = try #require(planted(try JSONSerialization.jsonObject(with: Data(contentsOf: url)), token) as? [String: Any])
            if line, var site = json["site"] as? [String: Any], let tagline = site["tagline"] as? String {
                site["tagline"] = tagline + " " + token
                json["site"] = site
            }
            try JSONSerialization.data(withJSONObject: json).write(to: folder.appending(path: url.lastPathComponent))
        }
        return (try SiteBook.load([folder]).complete(), files.count)
    }

    @Test("The oracle: under form-asks the draw reads the site's descriptor from Threshold's own book and nothing else of the site's file; its line in the request is the book's entry byte for byte, and the entry is the file's own name, kind, domain and line; a token planted in its items, its form's questions, its variants, its fields, its expectation, its needs, its labels or its context never reaches the request, and one in its line does (milestone 8, A3)")
    func oracle() async throws {
        let token = "oracle-\(UUID().uuidString.prefix(8))"
        let (book, files) = try Self.plantedBook(token)
        #expect(book.descriptors.count == files && files > 0)
        // Each site's entry as its file has it, read from the raw JSON: what the planted book's must equal.
        let source = ScenarioRoomTests.eval.appending(path: "scenarios")
        let entries = Dictionary(uniqueKeysWithValues: try FileManager.default.contentsOfDirectory(at: source, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }.map { url in
                let json = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
                let site = try #require(json["site"] as? [String: Any])
                let entry = SiteDescriptor(host: try #require(site["host"] as? String), name: try #require(site["name"] as? String),
                                           domain: try #require(json["domain"] as? String), line: try #require(site["tagline"] as? String),
                                           description: try #require(site["description"] as? String))
                return (entry.host, entry)
            })
        // The checkout set's labels by name, which no request may hold either.
        let labels = CheckoutLabel.allCases.map(\.rawValue).filter { $0.contains { $0.isUppercase } }
        for descriptor in book.descriptors {
            #expect(descriptor == entries[descriptor.host], "\(descriptor.host)")
            let request = try await Self.request(fixes: LocalFixes(draw: [.formAsks]), register: .general, site: book.descriptor(host: descriptor.host))
            let lines = request.components(separatedBy: "\n").filter { $0.hasPrefix("Site: ") }
            #expect(lines == ["Site: \(descriptor.name), \(descriptor.domain). \(descriptor.line)"], "\(descriptor.host)")
            #expect(request.contains(Spec.DrawFixWords.formAsks), "\(descriptor.host)")
            #expect(!request.contains(token), "\(descriptor.host)")
            #expect(labels.allSatisfy { !request.contains($0) }, "\(descriptor.host)")
        }
        // The control: a token in the site's line, which the book reads, reaches every request.
        let lined = try Self.plantedBook(token, line: true).book
        for descriptor in lined.descriptors.prefix(5) {
            #expect(try await Self.request(fixes: LocalFixes(draw: [.formAsks]), register: .general, site: lined.descriptor(host: descriptor.host)).contains(token))
        }
    }

    @Test("A run's draw knows its site from the routing's book or its own, by the family's host, and from nothing else: a planted kit expectation changes nothing, and with no book there's no site (milestone 8, A3)")
    func aRunsSite() throws {
        let book = RoutedRunTests.book, host = "linden-clinic.threshold.test"
        let nowhere = URL(filePath: "/nowhere")
        var options = Orchestrator.Options(task: "Book me in.", provider: .scripted, out: nowhere, room: RoomManager.Settings(golden: nowhere, rooms: nowhere))
        #expect(Orchestrator.drawSite(options, host: host) == nil)
        options.siteBook = book
        #expect(Orchestrator.drawSite(options, host: host) == book.descriptor(host: host))
        #expect(Orchestrator.drawSite(options, host: "nowhere.threshold.test") == nil)
        // A kit expectation in the run, as a scenario's run carries one, never reaches the site.
        options.kitExpect = [KitExpected("Item", .text("oracle-\(UUID().uuidString.prefix(8))"))]
        #expect(Orchestrator.drawSite(options, host: host) == book.descriptor(host: host))
        // A routed run reads the routing's book, whatever the run's own holds.
        options.siteBook = nil
        options.routing = RunRoute.Setup(book: book)
        #expect(Orchestrator.drawSite(options, host: host) == book.descriptor(host: host))
        options.siteBook = SiteBook([])
        #expect(Orchestrator.drawSite(options, host: host) == book.descriptor(host: host))
    }

    @Test("What a scripted run is held to leaves out the words a message mentions and the answers its ask doesn't decide, and counts only the words as left out (milestone 9)")
    func whatAScriptedRunIsHeldTo() throws {
        let nowhere = URL(filePath: "/nowhere")
        var options = Orchestrator.Options(task: "Bid on the desk.", execution: .scripted, out: nowhere, room: RoomManager.Settings(golden: nowhere, rooms: nowhere))
        options.local = .scripted
        options.kitExpect = [KitExpected("Lot", .text("Walnut writing desk")), KitExpected("Maximum bid", .any, [.held(.count(4))]),
                             KitExpected("Text", .mentions, [.held(.text("desk"))])]
        let family = try GroundFamily.kit(try RunShowtimesTests.scenario().site)
        let held = options.standInDecided(family)
        #expect(held.facts.map(\.label) == ["Lot"] && held.leftOut == 1)
    }

    @Test("Off, or with no site the book holds, the request is the draw's as it was: the fix adds the site's line and its sentence only together (milestone 8, A3)")
    func offIsStock() async throws {
        let book = RoutedRunTests.book
        let site = try #require(book.descriptor(host: "linden-clinic.threshold.test"))
        #expect(book.descriptor(host: "nowhere.threshold.test") == nil)
        for register in [Register.general, .general(asked: [], commits: true)] {
            let stock = try await Self.request(fixes: .stock, register: register, site: nil)
            // A site without the fix, and the fix without a site: byte for byte the stock request.
            #expect(try await Self.request(fixes: .stock, register: register, site: site) == stock)
            #expect(try await Self.request(fixes: LocalFixes(draw: [.formAsks]), register: register, site: nil) == stock)
            #expect(!stock.contains("Site: ") && !stock.contains(Spec.DrawFixWords.formAsks))
            // With both, the instructions end with the sentence and the prompt names the site after today's date.
            #expect(Spec.draw([.formAsks], register: register, site: true) == Spec.draw(register) + "\n\n" + Spec.DrawFixWords.formAsks)
            let fixed = try await Self.request(fixes: LocalFixes(draw: [.formAsks]), register: register, site: site).components(separatedBy: "\n")
            let today = try #require(fixed.firstIndex { $0.hasPrefix("Today: ") })
            #expect(fixed[today + 1] == Spec.DrawFixWords.site(site) && fixed.filter { $0.hasPrefix("Site: ") }.count == 1)
        }
        #expect(Spec.DrawFixWords.site(site) == "Site: \(site.name), \(site.domain). \(site.line)")
        // Every register's words: none of the shop's.
        #expect(["checkout", "cart", "shop", "delivery"].allSatisfy { !Spec.DrawFixWords.formAsks.lowercased().contains($0) })
        // Off in a run's configuration and in pass D's.
        #expect(!LocalFixes.chosen.draw.contains(.formAsks) && !OMLXModels.run.fixes.draw.contains(.formAsks))
        #expect(try LocalFixes("form-asks").draw == [.formAsks] && LocalFixes(draw: [.formAsks]).name == "form-asks")
    }
}
