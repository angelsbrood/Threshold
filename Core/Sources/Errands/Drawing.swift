import CleanRoom
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import Mask

/// A picture for Claude, drawn anew from the page's shapes and colours. It isn't the page's own: nothing gets into it but what's
/// drawn here, so no word of the real page can, and the words in it are those of the page as the mask shows it.
enum Drawing {
    struct Shapes {
        struct Shape {
            enum Kind: String { case box, drawn, hidden }
            var kind: Kind
            var rect: CGRect
            var layer: Double
            var points: [CGPoint]
            var fill, line: [Double]
            var width, round: Double
        }

        var size: CGSize
        var shapes: [Shape]
        /// Where each line of the page stands, by its place.
        var spots: [Int: CGRect]

        init?(_ json: JSONValue) {
            func number(_ value: JSONValue?) -> Double { value.flatMap(RoomPage.number) ?? 0 }
            func numbers(_ value: JSONValue?) -> [Double] { value?.array?.map { number($0) } ?? [] }
            size = CGSize(width: number(json["width"]), height: number(json["height"]))
            guard size.width >= 1, size.height >= 1, size.width <= 4000, size.height <= 4000, let all = json["shapes"]?.array else { return nil }
            shapes = all.compactMap { shape in
                guard let kind = shape["kind"]?.string.flatMap(Shape.Kind.init) else { return nil }
                return Shape(kind: kind, rect: CGRect(x: number(shape["x"]), y: number(shape["y"]), width: number(shape["w"]), height: number(shape["h"])), layer: number(shape["layer"]),
                             points: shape["points"]?.array?.map { let at = numbers($0); return at.count == 2 ? CGPoint(x: at[0], y: at[1]) : .zero } ?? [],
                             fill: numbers(shape["fill"]), line: numbers(shape["line"]), width: number(shape["width"]), round: number(shape["round"]))
            }
            spots = (json["spots"]?.object ?? [:]).reduce(into: [:]) { spots, spot in
                let its = numbers(spot.value)
                if let place = Int(spot.key), its.count == 4 { spots[place] = CGRect(x: its[0], y: its[1], width: its[2], height: its[3]) }
            }
        }
    }

    static func png(_ shapes: Shapes, words page: Page) -> Data? {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let context = CGContext(data: nil, width: Int(shapes.size.width), height: Int(shapes.size.height), bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        func colour(_ its: [Double]) -> CGColor? { its.count == 4 && its[3] > 0 ? CGColor(colorSpace: space, components: [its[0] / 255, its[1] / 255, its[2] / 255, its[3]].map { CGFloat($0) }) : nil }
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(origin: .zero, size: shapes.size))
        context.translateBy(x: 0, y: shapes.size.height)
        context.scaleBy(x: 1, y: -1)
        // Those of one layer in the page's order.
        for (_, shape) in shapes.shapes.enumerated().sorted(by: { ($0.element.layer, $0.offset) < ($1.element.layer, $1.offset) }) {
            let path = CGMutablePath()
            switch shape.kind {
            case .hidden: path.addRect(shape.rect)
            case .box:
                let round = min(shape.round, shape.rect.width / 2, shape.rect.height / 2)
                path.addRoundedRect(in: shape.rect, cornerWidth: round, cornerHeight: round)
            case .drawn: path.addLines(between: shape.points)
            }
            if let fill = shape.kind == .hidden ? CGColor(gray: 0, alpha: 1) : colour(shape.fill) { context.setFillColor(fill); context.addPath(path); context.fillPath() }
            if shape.width > 0, let line = colour(shape.line) { context.setStrokeColor(line); context.setLineWidth(shape.width); context.addPath(path); context.strokePath() }
        }
        for line in page.lines { if let spot = shapes.spots[line.place] { write(line, in: spot, to: context, height: shapes.size.height) } }
        guard let image = context.makeImage() else { return nil }
        let data = NSMutableData()
        guard let writer = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(writer, image, nil)
        return CGImageDestinationFinalize(writer) ? data as Data : nil
    }

    /// A line's number and words at its place, as much of them as fits, dark on a light rim so they stand out on any colour.
    private static func write(_ line: Line, in spot: CGRect, to context: CGContext, height: CGFloat) {
        let words = [line.number.map { "[\($0)]" }, line.kind == .box ? line.holds.flatMap { $0.isEmpty ? nil : $0 } ?? line.words : line.words].compactMap(\.self).joined(separator: " ")
        guard !words.isEmpty else { return }
        let size = min(max(spot.height * 0.7, 9), 14), font = CTFontCreateUIFontForLanguage(.system, size, nil)!, width = max(spot.width, 26)
        func setter(_ gray: CGFloat, rim: CGFloat) -> CTFramesetter {
            let colour = CGColor(gray: gray, alpha: 1), attributes: [CFString: Any] = [kCTFontAttributeName: font, kCTForegroundColorAttributeName: colour, kCTStrokeColorAttributeName: colour, kCTStrokeWidthAttributeName: -rim]
            return CTFramesetterCreateWithAttributedString(CFAttributedStringCreate(nil, words as CFString, attributes as CFDictionary)!)
        }
        context.saveGState()
        // Letters stand upright only in a picture counted from below.
        context.scaleBy(x: 1, y: -1)
        context.translateBy(x: 0, y: -height)
        let rect = CGRect(x: spot.minX, y: height - spot.minY - max(spot.height, size * 1.4), width: width, height: max(spot.height, size * 1.4))
        for (gray, rim) in [(1, 30), (0, 0)] as [(CGFloat, CGFloat)] { CTFrameDraw(CTFramesetterCreateFrame(setter(gray, rim: rim), CFRange(), CGPath(rect: rect, transform: nil), nil), context) }
        context.restoreGState()
    }
}
