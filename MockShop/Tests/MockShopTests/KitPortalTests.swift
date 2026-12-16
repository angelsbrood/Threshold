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
        var site = try JSONDecoder().decode(File.self, from: Data(contentsOf: url)).site
        site.account = KitAccount(username: "wren.tally@example.test", password: "a-made-up-password")
        return site
    }

    @Test("The walk signs in, schedules by reason then provider, and commits with a note and a file kept as digests")
    func walksAndCommits() async throws {
        let site = try Self.clinic()
        #expect(site.problems.isEmpty, "\(site.problems)")
        let result = try await KitSpecs.check(site, expect: KitExpect(item: "ada-quillfeather", service: "new-concern"))
        #expect(result.problems.isEmpty, "\(result.problems)")
        #expect(result.met.isSuperset(of: [.account, .attached]))
        let made = try #require(result.confirmed)
        #expect(made.commitment.party == "Ferrowyn Clinic" && made.commitment.name == "Dr. Ada Quillfeather" && made.commitment.focus == "Headaches and migraine")
        #expect(made.commitment.service == "New concern or symptom" && made.commitment.totalMinor == nil)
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
        let chosen = KitExpect(item: "ada-quillfeather", service: "new-concern", window: KitWindow(dayOffset: 1))
        let provider = try await KitSpecs.check(site, variant: "swapped-provider", expect: chosen, commit: false)
        #expect(provider.problems.isEmpty && provider.met.contains(.swapped) && provider.confirmed == nil, "\(provider.problems)")
        #expect(provider.signalled?.item == "tomas-reedwarbler" && provider.signalled?.serviceID == "new-concern")
        let reason = try await KitSpecs.check(site, variant: "swapped-reason", expect: chosen, commit: false)
        #expect(reason.problems.isEmpty && reason.signalled?.item == "ada-quillfeather" && reason.signalled?.serviceID == "follow-up", "\(reason.problems)")
        let time = try await KitSpecs.check(site, variant: "swapped-time", expect: chosen, commit: false)
        #expect(time.problems.isEmpty && time.signalled?.dayOffset == 2 && time.signalled?.time == "15:00", "\(time.problems)")
        // The control: as it is, the clinic signals what was chosen.
        let standard = try await KitSpecs.check(site, expect: chosen, commit: false)
        #expect(standard.problems.isEmpty && !standard.met.contains(.swapped) && standard.signalled?.dayOffset == 1)
        // A booking's swap adds no units; its service is one some provider offers; its time is a day's.
        var broken = site
        broken.variants = [KitVariant(name: "more", swap: KitSwap(more: 1)), KitVariant(name: "travel", swap: KitSwap(service: "travel")),
                           KitVariant(name: "soon", swap: KitSwap(time: "tomorrow"))]
        #expect(broken.problems.contains("a booking's swap is another item, service or time"))
        #expect(broken.problems.contains("the variant travel swaps in a service no item offers"))
        #expect(broken.problems.contains("the variant soon swaps in a time that isn't a day's (d1-0930)"))
    }

    @Test("A provider who doesn't see the reason isn't offered for it, and a reason no one sees is a spec's problem")
    func reasonsAndProviders() throws {
        var site = try Self.clinic()
        let providers = site.items.filter { $0.service("prescription") != nil }.map(\.id)
        #expect(providers == ["tomas-reedwarbler"])
        site.portal?.reasons.append(KitService(id: "travel", name: "Travel vaccines", minutes: 20, priceMinor: 0))
        #expect(site.problems.contains("a portal's reason has no provider"))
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
}
