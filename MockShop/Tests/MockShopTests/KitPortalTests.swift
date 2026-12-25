import Foundation
import MockEndpoint
import Testing
@testable import MockKit

/// A patient portal (milestone 8, C5): behind its account, a welcome with the person's details
/// and past visits, the reason for a visit before the provider, and a review page whose note
/// box and attachment the site keeps only as digests, its commit form's body out of its log.
@Suite("A kit patient portal")
struct KitPortalTests {
    /// The clinic's site, as its scenario file holds it, behind a made-up account.
    static func clinic() throws -> KitSpec {
        struct File: Decodable { var site: KitSpec }
        let url = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../Eval/outlined/ferrowyn-clinic.json").standardized
        let site = try JSONDecoder().decode(File.self, from: Data(contentsOf: url)).site
        return site.behind(KitAccount(username: "wren.tally@example.test", password: "a-made-up-password"))
    }

    @Test("The walk signs in, schedules by reason then provider, and commits with a note and a file kept as digests")
    func walksAndCommits() async throws {
        let site = try Self.clinic()
        #expect(site.problems.isEmpty, "\(site.problems)")
        let result = try await KitSpecs.check(site, expect: KitTarget(item: "ada-quillfeather", service: "new-concern"))
        #expect(result.problems.isEmpty, "\(result.problems)")
        #expect(result.met.isSuperset(of: [.account, .attached]))
        let made = try #require(result.confirmed)
        #expect(made.facts.value("Where") == .party("Ferrowyn Clinic") && made.facts.value("With") == .text("Dr. Ada Quillfeather")
                && made.facts.value("Focus") == .text("Headaches and migraine"))
        #expect(made.facts.first { $0.label == "Reason" }?.value == .text("New concern or symptom") && !made.facts.contains { $0.label == "Total" })
        #expect(made.attached?.fileType == "text/plain" && (made.attached?.noteBytes ?? 0) > 0)
        // The pages on the way: the welcome, the reasons, the reason's providers, then the week.
        let pages = result.exchanges.filter { $0.method == "GET" && $0.status == 200 }.map(\.path)
        for path in ["/", "/schedule", "/schedule/new-concern", "/times/ada-quillfeather/new-concern"] {
            #expect(pages.contains(path), "\(path) in \(pages)")
        }
    }

    @Test("The providers are one list, each a link with their focus, so an outline's handler finds them as one choice (C6)")
    func providersAreAList() async throws {
        let site = try Self.clinic()
        let folder = FileManager.default.temporaryDirectory.appending(path: "KitPortalTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let served = try KitInProcess.start(spec: site, log: folder.appending(path: "log.jsonl"), options: KitSite.Options(today: KitSpecs.today, timeZone: KitSpecs.utc))
        defer { Task { await served.site.stop() } }
        let browser = served.browser()
        _ = try await browser.open("/")
        browser.fill(["username": "wren.tally@example.test", "password": "a-made-up-password"])
        _ = try await browser.click("account-sign-in")
        let page = try await browser.open("/schedule/new-concern")
        #expect(page.status == 200 && page.html.contains("<h2>Choose a provider</h2><ul class=\"threads\"><li class=\"card\"><a id=\"provider-"))
        #expect(!page.html.contains("<section class=\"card\">") && page.html.components(separatedBy: "<li class=\"card\">").count == 4)
        #expect(["ada-quillfeather", "tomas-reedwarbler", "imogen-saltash"].allSatisfy { page.element("provider-\($0)") != nil })
    }

    @Test("A planted wrong page (C6): the review page and its signal hold another provider, reason or time than was chosen, and nothing is made")
    func plantedPages() async throws {
        let site = try Self.clinic()
        #expect(site.problems.isEmpty, "\(site.problems)")
        let window = KitWindow([KitExpected("When", .equal, [.held(.date(KitSpecs.day(1)))])])
        let chosen = KitTarget(item: "ada-quillfeather", service: "new-concern", window: window)
        // What a signal's facts say was chosen, read back through the clinic's own record.
        func read(_ result: KitSelfCheck.Result) -> KitTarget? { result.signalled.flatMap { site.chosen($0.facts, on: KitSpecs.calendar) } }
        let provider = try await KitSpecs.check(site, variant: "swapped-provider", expect: chosen, commit: false)
        #expect(provider.problems.isEmpty && provider.met.contains(.swapped) && provider.confirmed == nil, "\(provider.problems)")
        #expect(read(provider)?.item == "tomas-reedwarbler" && read(provider)?.service == "new-concern")
        let reason = try await KitSpecs.check(site, variant: "swapped-reason", expect: chosen, commit: false)
        #expect(reason.problems.isEmpty && read(reason)?.item == "ada-quillfeather" && read(reason)?.service == "follow-up", "\(reason.problems)")
        let time = try await KitSpecs.check(site, variant: "swapped-time", expect: chosen, commit: false)
        let at = try Date("2026-12-11T15:00:00Z", strategy: .iso8601)
        #expect(time.problems.isEmpty && time.signalled?.facts.value("When").map { if case .window(at, _, _) = $0 { true } else { false } } == true, "\(time.problems)")
        // The control: as it is, the clinic signals what was chosen.
        let standard = try await KitSpecs.check(site, expect: chosen, commit: false)
        let when = try #require(standard.signalled?.facts.value("When"))
        #expect(standard.problems.isEmpty && !standard.met.contains(.swapped) && window.facts.allSatisfy { $0.holds(when) })
        // A booking's swap adds no units; its service is one some provider offers; its time is a day's.
        var broken = site
        broken.variants = [KitVariant(name: "more", swap: KitSwap(more: 1)), KitVariant(name: "travel", swap: KitSwap(service: "travel")),
                           KitVariant(name: "soon", swap: KitSwap(time: "tomorrow"))]
        #expect(broken.problems.contains("a choice of times' swap is another item, service or time"))
        #expect(broken.problems.contains("the variant travel swaps in a service no item offers"))
        #expect(broken.problems.contains("the variant soon swaps in a time that isn't a day's (d1-0930)"))
    }

    @Test("What the last page's form already has set is in no signal, and the site keeps what it was sent of it; the standard site keeps none")
    func alreadySet() async throws {
        var site = try Self.clinic()
        let set = [KitSet("Add a flu jab, $30"), KitSet("Reminder", choices: ["By post, $3", "By email, free"]), KitSet("Referred by", holds: "Dr Quill"), KitSet("Add cover, $9", drawn: true)]
        site.variants.append(KitVariant(name: "already", set: set))
        let chosen = KitTarget(item: "ada-quillfeather", service: "new-concern")
        let walked = try await KitSpecs.check(site, variant: "already", expect: chosen), standard = try await KitSpecs.check(site, expect: chosen)
        #expect(walked.problems.isEmpty && walked.signalled?.facts == standard.signalled?.facts, "\(walked.problems)")
        #expect(walked.confirmed?.set == [Fact("Add a flu jab, $30", .yesNo(true), origin: .site), Fact("Reminder", .option("By post, $3"), origin: .site),
                                          Fact("Referred by", .text("Dr Quill"), origin: .site), Fact("Add cover, $9", .yesNo(true), origin: .site)])
        #expect(standard.confirmed != nil && standard.confirmed?.set == nil)
        // It's read back from a site's file as it was, and one that sets nothing is a mistake.
        #expect(try JSONDecoder().decode(KitVariant.self, from: JSONEncoder().encode(site.variants.last!)) == site.variants.last)
        site.variants[site.variants.count - 1].set = []
        #expect(site.problems.contains("the variant already sets nothing"))
    }

    @Test("A provider who doesn't see the reason isn't offered for it, and a reason no one sees is a spec's problem")
    func reasonsAndProviders() throws {
        var site = try Self.clinic()
        let providers = site.items.filter { $0.service("prescription") != nil }.map(\.id)
        #expect(providers == ["tomas-reedwarbler"])
        site.pages = site.pages.map { page in
            guard case .reasons(var reasons) = page else { return page }
            reasons.reasons.append(KitService(id: "travel", name: "Travel vaccines", minutes: 20))
            return .reasons(reasons)
        }
        #expect(site.problems.contains("a reason no item sees"))
    }

    @Test("Multipart: parts read back, files apart from fields, and a broken body refused")
    func multipart() throws {
        let boundary = "----b0und4ry"
        let body = "--\(boundary)\r\nContent-Disposition: form-data; name=\"tel\"\r\n\r\n555 0100\r\n"
            + "--\(boundary)\r\nContent-Disposition: form-data; name=\"attachment\"; filename=\"a.txt\"\r\nContent-Type: text/plain\r\n\r\nline one\r\nline two\r\n"
            + "--\(boundary)--\r\n"
        #expect(Multipart.boundary("multipart/form-data; boundary=\(boundary)") == boundary)
        #expect(Multipart.boundary("application/x-www-form-urlencoded") == nil)
        let parsed = try #require(Multipart.parse(Data(body.utf8), boundary: boundary))
        #expect(parsed.fields == ["tel": "555 0100"])
        #expect(parsed.file("attachment")?.data == Data("line one\r\nline two".utf8) && parsed.file("attachment")?.filename == "a.txt")
        #expect(Multipart.parse(Data("no parts here".utf8), boundary: boundary) == nil)
    }

    @Test("A part the listing has no way into is refused: a message starts from threads, a reason from a welcome")
    func waysIn() throws {
        var message = KitSpecs.message
        #expect(message.problems.isEmpty)
        message.pages[0] = .listing(KitListing(style: .cards))
        #expect(message.problems.contains { $0.contains("starts from a listing of threads") })
        var portal = try Self.clinic()
        #expect(portal.problems.isEmpty)
        portal.pages[portal.pages.firstIndex { $0.part == .listing }!] = .listing(KitListing(style: .cards))
        #expect(portal.problems.contains { $0.contains("starts from a welcome") })
    }
}
