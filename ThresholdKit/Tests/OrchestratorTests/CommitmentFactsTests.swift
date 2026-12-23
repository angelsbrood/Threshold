import Fields
import Foundation
import MockKit
@testable import Orchestrator
import Testing

/// A commitment is a site's facts (milestone 9, A1; the kit's own record from A2): every
/// development site, walked in process to its signal, gives one the phone can show and count,
/// which reads back through its JSON as the same commitment and signs the same bytes.
@Suite("Commitments kept as facts")
struct CommitmentFactsTests {
    struct File: Decodable {
        struct Ask: Decodable {
            var id: String
            var expects: [KitExpected]?
        }
        var site: KitSpec
        var asks: [Ask]
    }

    struct Walked {
        var sites = Set<String>()
        var commitments = 0
        var facts = 0
    }

    /// Each development site's asks walked to their signals, `check` given each commitment as
    /// its site's record holds it.
    static func walk(_ check: (Commitment) throws -> Void) async throws -> Walked {
        let eval = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appending(path: "Eval")
        let folder = FileManager.default.temporaryDirectory.appending(path: "CommitmentFactsTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        var walked = Walked()
        for name in ["scenarios", "originals", "outlined"] {
            for url in try FileManager.default.contentsOfDirectory(at: eval.appending(path: name), includingPropertiesForKeys: nil)
                .sorted(by: { $0.path < $1.path }) where url.pathExtension == "json" {
                let file = try JSONDecoder().decode(File.self, from: Data(contentsOf: url))
                for ask in file.asks {
                    guard let expects = ask.expects else { continue }
                    let run = try await KitSelfCheck.run(file.site, expect: expects, commit: false, folder: folder, today: GroundKitTests.today)
                    guard let signalled = run.signalled else { continue }
                    let commitment = ThresholdSignal(kit: signalled, site: file.site).commitment
                    try check(commitment)
                    walked.sites.insert(file.site.host)
                    walked.commitments += 1
                    walked.facts += commitment.facts.count
                }
            }
        }
        return walked
    }

    /// `threshold-release/7`'s bytes for `commitment`, the rest of the ask fixed.
    static func signed(_ commitment: Commitment) -> Data {
        ReleaseProof.message(request: UUID(uuidString: "00112233-4455-6677-8899-AABBCCDDEEFF")!, profile: UUID(uuidString: "5EED0000-0000-4000-8000-000000000002")!,
                             nonce: Data([1, 2, 3]), endpoint: "http://site.threshold.test", fields: [.name], fromDefault: [], commitment: commitment,
                             approvedAt: Date(timeIntervalSince1970: 1_800_000_000))
    }

    @Test("Every development site's signalled record, as a commitment, is showable and countable and reads back through its JSON as the same, signing the same bytes")
    func everySiteReadsBack() async throws {
        let walked = try await Self.walk { commitment in
            #expect(commitment.facts.allSatisfy { $0.problem == nil }, "\(commitment.facts)")
            #expect(commitment.isShowable && (commitment.count ?? 0) >= 1, "\(commitment)")
            let decoded = try JSONDecoder().decode(Commitment.self, from: JSONEncoder().encode(commitment))
            #expect(decoded == commitment)
            #expect(Self.signed(decoded) == Self.signed(commitment))
        }
        // Of the 187 sites, 25 answer (no commitment) and 10 have only asks that end with none:
        // the other 152, and every ask of theirs that ends at a commitment.
        #expect(walked.sites.count == 152 && walked.commitments == 242, "\(walked.sites.count) sites, \(walked.commitments) commitments")
    }
}
