import CleanRoom
import Foundation
import Testing

@Suite("The watch on traffic into a room")
struct TrafficWatchTests {
    @Test("It counts every frame sent, and each pattern in them, in UTF-8 and UTF-16LE")
    func countsFramesAndPatterns() {
        let watch = TrafficWatch(patterns: ["sk-ant-"])
        #expect(watch.snapshot.frames == 0 && watch.snapshot.bytes == 0 && watch.snapshot.hits == ["sk-ant-": 0])
        watch.observe(Data(#"{"act":"type","text":"t-shirt"}"#.utf8))
        #expect(watch.snapshot.hits == ["sk-ant-": 0])
        watch.observe(Data("typed sk-ant-planted".utf8))
        watch.observe(Data("sk-ant-".utf16.flatMap { [UInt8(truncatingIfNeeded: $0), UInt8(truncatingIfNeeded: $0 >> 8)] }))
        let snapshot = watch.snapshot
        #expect(snapshot.frames == 3)
        #expect(snapshot.bytes == 31 + 20 + 14)
        #expect(snapshot.hits == ["sk-ant-": 2])
    }
}
