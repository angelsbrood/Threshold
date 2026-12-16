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
