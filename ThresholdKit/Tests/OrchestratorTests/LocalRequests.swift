import Foundation

/// Requests to the kit's local servers in this test process, one at a time.
///
/// CFNetwork asks the system's URL filter about each task as it resumes. With no URL filter
/// installed, the check's XPC endpoint is rejected, and when tasks resume in the same instant one
/// check's answer can be lost: that task never opens a connection and waits out its 60 s timeout,
/// the server never seeing it. Load bunches tasks into the same instant. Seen in 3 of 111 test
/// processes over 30 h (GroundTests' walks starting together), and alone: 8 tasks resumed together
/// lost one in 45 of 120 processes, with distinct URLs or a shared session alike, and none of 960
/// once their starts were 2 ms apart. A local request takes milliseconds, so taking them in turn
/// costs the suite nothing, and no two of this process's requests resume together.
enum LocalRequests {
    static func data(_ session: URLSession = .shared, for request: URLRequest) async throws -> (Data, URLResponse) {
        await turns.enter()
        do {
            let answer = try await session.data(for: request)
            await turns.leave()
            return answer
        } catch {
            await turns.leave()
            throw error
        }
    }

    private static let turns = Turns()

    /// A first-come queue: one holder at a time.
    private actor Turns {
        private var held = false
        private var waiting: [CheckedContinuation<Void, Never>] = []

        func enter() async {
            guard held else { held = true; return }
            await withCheckedContinuation { waiting.append($0) }
        }

        func leave() {
            if waiting.isEmpty { held = false } else { waiting.removeFirst().resume() }
        }
    }
}
