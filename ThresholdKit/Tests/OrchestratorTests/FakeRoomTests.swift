import CleanRoom
import Foundation
import MockKit
import Testing

@Suite("The fake room (milestone 6 breadth, item 4)")
struct FakeRoomTests {
    /// Milestone 9 (the planner, 2026-12-24): twelve whole runs of a landing's suite ended together,
    /// each with a page's answer not read in time.
    @Test("More pages asked for at once than the Mac has cores: every one comes", .timeLimit(.minutes(2)))
    func moreThanTheCores() async throws {
        let log = FileManager.default.temporaryDirectory.appending(path: "Many Pages \(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: log) }
        let spec = await ScenarioRoomTests.scenario("bill-answers-a1").file.site, host = spec.host
        let site = try await KitSite.start(spec: spec, log: log)
        let egress = EgressProxy(policy: EgressPolicy(demoEndpoints: [host: UInt16(site.port)]))
        let request = Data("GET \(spec.path(.home)) HTTP/1.1\r\nHost: \(host)\r\nConnection: close\r\n\r\n".utf8)
        let count = 4 * ProcessInfo.processInfo.activeProcessorCount
        let came = await withTaskGroup(of: Bool.self) { group in
            for _ in 0..<count {
                group.addTask {
                    guard let raw = try? await SocksWire.answer(egress, host: host, port: 80, request: request), let answer = try? HTTPResponseData(raw) else { return false }
                    return answer.status == 200
                }
            }
            return await group.reduce(0) { $0 + ($1 ? 1 : 0) }
        }
        #expect(came == count)
        await site.stop()
    }
}
