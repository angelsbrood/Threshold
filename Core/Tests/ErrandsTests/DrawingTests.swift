import CleanRoom
@testable import Errands
import Foundation
import ImageIO
import Mask
import Testing
import WebKit

/// The picture for Claude: the page's shapes and colours, the mask's words, and nothing of the page's own that could be read.
@MainActor
struct DrawingTests {
    private static let page = """
        <h1>Seats for Hettie Calloway</h1>
        <svg id=plan width=400 height=120>
          <text x=150 y=20>STAGE HETTIE</text>
          <rect id=free role=button tabindex=0 style="cursor:pointer" x=20 y=40 width=50 height=50 fill="#00aa44"/>
          <circle id=taken role=button style="cursor:pointer" cx=120 cy=65 r=25 fill="#888888"/>
        </svg>
        <div id=photo style="width:200px;height:60px;background-image:url(data:image/gif;base64,R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7)">HETTIE</div>
        <canvas id=ticket width=300 height=60></canvas>
        <svg id=code width=200 height=60><path d="M10 10 L190 50" stroke="#c00" stroke-width=9></path></svg>
        <button id=icon style="width:60px;height:60px;background:#fff;border:2px solid #000"><svg width=40 height=40><circle cx=20 cy=20 r=15 fill="#0000ff"/></svg></button>
        <button id=worded style="display:block">Knee <svg width=60 height=60 style="background:#fff"><circle cx=30 cy=30 r=25 fill="#ff00ff"/></svg></button>
        <script>const c = ticket.getContext('2d'); c.font = '30px sans-serif'; c.fillText('Hettie Calloway', 5, 40);</script>
        """

    private func drawn(_ hide: (String) -> String) async throws -> (picture: Data, at: (String) async throws -> [Int]) {
        let view = await Browser.view(Self.page), world = WKContentWorld.world(name: PageScript.world)
        func run(_ script: String) async throws -> JSONValue {
            let result = try await view.evaluateJavaScript("JSON.stringify(\(script)) ?? 'null'", in: nil, contentWorld: world) as? String
            return try JSONDecoder().decode(JSONValue.self, from: Data((result ?? "null").utf8))
        }
        _ = try await view.evaluateJavaScript(PageScript.shared + "\ntrue", in: nil, contentWorld: world)
        let read = try await run(PageScript.read)
        let lines = try #require(read["lines"]?.array).map { Line(Line.Kind(rawValue: $0["kind"]?.string ?? "")!, hide($0["words"]?.string ?? ""), number: $0["kind"]?.string == "button" ? 7 : nil, place: $0["place"]?.int ?? 0) }
        let shapes = try #require(Drawing.Shapes(try await run(PageScript.shapes(around: -1))))
        let picture = try #require(Drawing.png(shapes, words: Page(title: "", lines: lines)))
        let image = try #require(CGImageSourceCreateWithData(picture as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }), bytes = try #require(image.dataProvider?.data as Data?)
        return (picture, { id in
            // Under the middle, clear of the number.
            let at = try await run("(() => { const r = document.getElementById('\(id)').getBoundingClientRect(); return [r.left + r.width / 2, r.top + r.height * 0.6]; })()").array!.compactMap(RoomPage.number)
            let start = Int(at[1]) * image.bytesPerRow + Int(at[0]) * 4
            return bytes[start..<start + 3].map(Int.init)
        })
    }

    private func words(in picture: Data) throws -> RecordCheck {
        let folder = URL.temporaryDirectory.appending(path: "drawing-\(UUID().uuidString)")
        for name in ["claude", "sheets"] { try FileManager.default.createDirectory(at: folder.appending(path: name), withIntermediateDirectories: true) }
        try picture.write(to: folder.appending(path: "claude/001-picture.png"))
        try JSONEncoder().encode(Record.Secrets(real: ["Hettie", "Calloway"], madeUp: ["Robin", "Ashdown"])).write(to: folder.appending(path: "secrets.json"))
        return try RecordCheck(of: folder)
    }

    @Test func shapesAndColoursStayAndWordsAreTheMasks() async throws {
        let (picture, at) = try await drawn { $0.replacingOccurrences(of: "Hettie Calloway", with: "Robin Ashdown").replacingOccurrences(of: "HETTIE", with: "ROBIN") }
        #expect(try await at("free") == [0, 170, 68])
        #expect(try await at("taken") == [136, 136, 136])
        for id in ["photo", "ticket", "code"] { #expect(try await at(id) == [0, 0, 0], "\(id)") }
        #expect(try await at("icon") == [0, 0, 255])
        // A sign beside words of its own could give away what the words no longer say.
        #expect(try await at("worded") != [255, 0, 255])
        let check = try words(in: picture)
        #expect(check.toClaude.isEmpty && check.controls[0] == 2, "\(check)")
    }

    @Test func aRealWordInAPictureIsFound() async throws {
        let check = try words(in: try await drawn { $0 }.picture)
        #expect(Set(check.toClaude.map(\.secret)) == ["Hettie", "Calloway"])
    }
}
