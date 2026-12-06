import CoreGraphics
import CoreText
import Foundation
import ImageIO
import Invariants
import UniformTypeIdentifiers
import Vision

// What reads the run's frames and files for released values, on this Mac only. Milestone
// 2's probe 5 settled the OCR: Vision, accurate, no language correction, matched on text
// squashed to lower case without whitespace.

/// Recognized text, by Vision on this Mac.
public func recognizeText(_ png: Data) async throws -> [String] {
    var request = RecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.usesLanguageCorrection = false
    let observations = try await request.perform(on: png)
    return observations.compactMap { $0.topCandidates(1).first?.string }
}

/// Lower case, without whitespace, as OCR's lines and the canaries are compared.
public func squashed(_ text: String) -> String {
    Checks.squashed(text)
}

/// Runs text recognition once on a line of rendered text, and says how long it took. The
/// first request from a newly built binary took about 26 s (later runs of the same binary,
/// 70–140 ms), so a run starts this in the background as it starts, and the handoff waits
/// for it before it lifts anything: the release is never live while Vision gets ready.
public func warmUpTextRecognition() async -> Duration {
    let started = ContinuousClock.now
    if let png = renderedText("Threshold warms up 0123456789") { _ = try? await recognizeText(png) }
    return started.duration(to: .now)
}

/// A PNG of one line of black text on white.
public func renderedText(_ text: String) -> Data? {
    let width = 720, height = 80
    guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let attributes: [NSAttributedString.Key: Any] = [
        NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica" as CFString, 32, nil),
        NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(red: 0, green: 0, blue: 0, alpha: 1),
    ]
    context.textPosition = CGPoint(x: 16, y: 26)
    CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes)), context)
    guard let image = context.makeImage() else { return nil }
    let data = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { return nil }
    return data as Data
}
