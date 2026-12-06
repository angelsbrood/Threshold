#if canImport(Musl)
import Envelope
import Foundation
import Musl

/// The helper's end of the narrow door. The host is its only client, so it serves
/// one connection at a time: `Ready` first, then one answer for each request.
enum Helper {
    static let port: UInt32 = 6000
    /// How long to wait for Chromium's window before answering with an error.
    static let windowTimeout: Duration = .seconds(60)

    static func run() -> Never {
        signal(SIGPIPE, SIG_IGN)
        let listener = listenVsock(port: port)
        print("threshold-guest: listening on vsock port \(port)")
        while true {
            let connection = accept4(listener, nil, nil, Int32(SOCK_CLOEXEC))
            guard connection >= 0 else { continue }
            serve(connection)
            close(connection)
        }
    }

    private static func serve(_ connection: Int32) {
        guard let window = Screen.chromiumWindow(within: windowTimeout) else {
            _ = send(connection, Door.ErrorFrame("no Chromium window after \(windowTimeout)"))
            return
        }
        // Keys go to the focused window. Chromium is the only one, but focus it anyway.
        Screen.activate(window)
        guard let (width, height) = Screen.size() else {
            _ = send(connection, Door.ErrorFrame("xdotool couldn't read the display's size"))
            return
        }
        guard send(connection, Door.Ready(window: window, width: width, height: height)) else { return }

        var reassembler = FrameReassembler<Door.FrameType>()
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let count = read(connection, &buffer, buffer.count)
            guard count > 0 else { return }  // the host hung up
            let frames: [RawFrame<Door.FrameType>]
            do {
                frames = try reassembler.feed(Data(buffer[0..<count]))
            } catch EnvelopeError.unknownFrameType(let type, _) where DevTools.FrameType(rawValue: type) == .devtools {
                // The relay's frame: outside the door's vocabulary. Named, as before the split.
                _ = send(connection, Door.ErrorFrame("the helper doesn't take devtools frames"))
                return
            } catch {
                // Unknown types and broken framing end the connection: the stream can't be trusted.
                _ = send(connection, Door.ErrorFrame("\(error)"))
                return
            }
            for frame in frames {
                guard answer(frame, on: connection, width: width, height: height) else { return }
            }
        }
    }

    /// Answers one request. Returns false when the connection should close.
    private static func answer(_ frame: RawFrame<Door.FrameType>, on connection: Int32, width: Int, height: Int) -> Bool {
        switch frame.type {
        case .screenshot:
            do {
                _ = try frame.decode(Door.Screenshot.self)
            } catch {
                _ = send(connection, Door.ErrorFrame("\(error)"))
                return false
            }
            do {
                let png = try Screen.capture()
                guard let size = PNGHeader.size(of: png) else { throw ToolFailure("scrot didn't write a PNG") }
                return send(connection, Door.Image(width: size.width, height: size.height, png: png))
            } catch {
                return send(connection, Door.ErrorFrame("screenshot failed: \(error)"))
            }
        case .act:
            let act: Door.Act
            do {
                act = try frame.decode(Door.Act.self)
            } catch {
                _ = send(connection, Door.ErrorFrame("\(error)"))
                return false
            }
            let started = ContinuousClock.now
            do {
                try act.action.validate(width: width, height: height)
                try Actions.perform(act.action)
                let took = started.duration(to: .now)
                let milliseconds = Int(took.components.seconds) * 1000 + Int(took.components.attoseconds / 1_000_000_000_000_000)
                return send(connection, Door.ActResult(milliseconds: milliseconds))
            } catch {
                return send(connection, Door.ErrorFrame("\(error)"))
            }
        case .ready, .image, .actResult, .errorFrame:
            _ = send(connection, Door.ErrorFrame("the helper doesn't take \(frame.type) frames"))
            return false
        }
    }

    private static func send(_ connection: Int32, _ frame: some WireFrame<Door.FrameType>) -> Bool {
        guard let data = try? FrameCodec.encode(frame) else { return false }
        return data.withUnsafeBytes { writeAll(connection, $0.baseAddress!, count: $0.count) }
    }
}

/// A PNG's size, from its IHDR chunk.
enum PNGHeader {
    static func size(of data: Data) -> (width: Int, height: Int)? {
        let bytes = [UInt8](data.prefix(24))
        guard bytes.count == 24, bytes[0..<8] == [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A],
              bytes[12..<16] == [0x49, 0x48, 0x44, 0x52] else { return nil }
        let number = { (offset: Int) in bytes[offset..<offset + 4].reduce(0) { $0 << 8 | Int($1) } }
        return (number(16), number(20))
    }
}
#endif
