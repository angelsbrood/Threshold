import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Draws an outline's picture (DESIGN-Outline, 2.5): 1280×800, black on white, one font
/// (Helvetica), Threshold's own fixed words for the header and the chips. Its only inputs are the
/// outline, the committed list it names, and the agent's own record of what it typed; nothing of
/// the real page reaches it.
public enum OutlineRenderer {
    public struct Refusal: Error, CustomStringConvertible, Equatable {
        public var description: String
    }

    /// The header's fixed words.
    public static let headerWords = "An outline of the page, drawn by Threshold"
    public static let moreAboveWords = "more above"
    public static let moreBelowWords = "more below"

    /// A chip as the renderer draws it.
    public static func words(_ chip: OutlineChip) -> String {
        switch chip {
        case .unlisted(nil): "▢"
        case .unlisted(let hint?): "▢ " + words(hint)
        case .filledByThreshold: "filled by Threshold"
        case .chosenByThreshold: "chosen by Threshold"
        case .chosenByYou: "chosen by you"
        }
    }

    /// The words after a chosen link's or button's chip: it's the way on, the agent's to click
    /// (milestone 8, C6: Claude and Inkling read "chosen by Threshold" on the clinic's chosen time
    /// as done already, and stopped there looking for another way on).
    public static let goOnWords = "click it to go on"

    /// A chip as drawn after a link or a button: a chosen one says it's the way on.
    public static func words(_ chip: OutlineChip, onLinkOrButton: Bool) -> String {
        switch chip {
        case .chosenByThreshold, .chosenByYou: onLinkOrButton ? words(chip) + ": " + goOnWords : words(chip)
        case .unlisted, .filledByThreshold: words(chip)
        }
    }

    public static func words(_ hint: OutlineFieldHint) -> String {
        switch hint {
        case .date: "a date"
        case .time: "a time"
        case .dateAndTime: "a date and time"
        case .number: "a number"
        case .email: "an email address"
        case .phone: "a phone number"
        case .name: "a name"
        case .address: "an address"
        case .file: "a file"
        case .password: "a password"
        case .code: "a code"
        }
    }

    /// The picture as a PNG. Refuses an outline whose list isn't `list`, a word number the list
    /// doesn't hold, and a typed index past the agent's record.
    public static func png(_ outline: Outline, list: WordList, typed: [String]) throws -> Data {
        guard outline.list == list.id else { throw Refusal(description: "the outline names another word list") }
        for element in outline.elements {
            for case .word(let number) in element.label where list.word(number) == nil {
                throw Refusal(description: "a label holds a number the list doesn't")
            }
            if case .typed(let index) = element.value, !typed.indices.contains(Int(index)) {
                throw Refusal(description: "a field shows typed text the agent's record doesn't hold")
            }
        }
        let width = OutlineLayout.width, height = OutlineLayout.height
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw Refusal(description: "no drawing context")
        }
        // Flipped, so y counts down from the top as the tools' coordinates do.
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        context.setFillColor(gray(1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))

        context.setFillColor(gray(0.93))
        context.fill(CGRect(x: 0, y: 0, width: width, height: OutlineLayout.header))
        draw(headerWords, in: context, at: CGPoint(x: OutlineLayout.margin, y: 18), font: font(16), color: gray(0.3))
        if OutlineLayout.moreAbove(outline) {
            drawRight(moreAboveWords, in: context, right: CGFloat(width - OutlineLayout.margin), y: 18, font: font(16), color: gray(0.3))
        }
        if OutlineLayout.moreBelow(outline) {
            drawRight(moreBelowWords, in: context, right: CGFloat(width - OutlineLayout.margin), y: CGFloat(height - OutlineLayout.footer + 12), font: font(16), color: gray(0.3))
        }

        for row in OutlineLayout.rows(outline) {
            let element = row.element
            let label = list.text(element.label)
            let x = row.rect.minX, baseline = row.rect.minY + 12
            let focused = outline.focus == element.id
            switch element.kind {
            case .heading(let level):
                draw(label, in: context, at: CGPoint(x: x, y: baseline - 2), font: font(level <= 1 ? 26 : level == 2 ? 22 : 20, bold: true), color: gray(0), width: row.rect.width)
            case .text, .row, .cell:
                draw(label, in: context, at: CGPoint(x: x, y: baseline), font: font(18), color: gray(0), width: row.rect.width)
            case .listItem:
                draw("•  " + label, in: context, at: CGPoint(x: x, y: baseline), font: font(18), color: gray(0), width: row.rect.width)
            case .button:
                let used = draw(label, in: context, at: CGPoint(x: x + 12, y: baseline), font: font(18, bold: true), color: gray(0), width: labelWidth(row))
                stroke(CGRect(x: x, y: row.rect.minY + 4, width: used + 24, height: row.rect.height - 8), in: context, width: focused ? 3 : 1.5)
                if case .chip(let chip) = element.value {
                    draw(words(chip, onLinkOrButton: true), in: context, at: CGPoint(x: x + used + 40, y: baseline), font: font(18, italic: true), color: gray(0.35))
                }
            case .link:
                let used = draw(label, in: context, at: CGPoint(x: x, y: baseline), font: font(18), color: gray(0), width: labelWidth(row))
                context.setFillColor(gray(0))
                context.fill(CGRect(x: x, y: baseline + 20, width: used, height: 1.5))
                if case .chip(let chip) = element.value {
                    draw(words(chip, onLinkOrButton: true), in: context, at: CGPoint(x: x + used + 16, y: baseline), font: font(18, italic: true), color: gray(0.35))
                }
                if focused { stroke(row.rect.insetBy(dx: -4, dy: 2), in: context, width: 3) }
            case .field(let kind):
                draw(label, in: context, at: CGPoint(x: x, y: baseline), font: font(18), color: gray(0), width: labelWidth(row))
                guard kind != .choice else { break }
                stroke(row.target, in: context, width: focused ? 3 : 1)
                draw(value: element.value, typed: typed, in: context, box: row.target)
            case .checkbox:
                let checked = element.value == .checked(true)
                draw((checked ? "☑  " : "☐  ") + label, in: context, at: CGPoint(x: x, y: baseline), font: font(18), color: gray(0), width: row.rect.width)
                if focused { stroke(row.rect.insetBy(dx: -4, dy: 2), in: context, width: 3) }
            case .option:
                let selected = element.value == .selected(true)
                let text = (selected ? "●  " : "○  ") + label
                let used = draw(text, in: context, at: CGPoint(x: x, y: baseline), font: font(18), color: gray(0), width: row.rect.width)
                if case .chip(let chip) = element.value {
                    draw(words(chip), in: context, at: CGPoint(x: x + used + 16, y: baseline), font: font(18, italic: true), color: gray(0.35))
                }
                if focused { stroke(row.rect.insetBy(dx: -4, dy: 2), in: context, width: 3) }
            case .padding:
                break
            }
        }

        guard let image = context.makeImage() else { throw Refusal(description: "no image") }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { throw Refusal(description: "no PNG writer") }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw Refusal(description: "the PNG wasn't written") }
        return data as Data
    }

    /// How wide an actionable row's label may be drawn before it's cut.
    private static func labelWidth(_ row: OutlineLayout.Row) -> CGFloat {
        switch row.element.kind {
        case .button: row.rect.width - 24
        case .field: CGFloat(OutlineLayout.fieldBoxX) - row.rect.minX - 16
        // Its box or circle and the space after it come first.
        case .checkbox, .option: row.rect.width - 32
        default: row.rect.width
        }
    }

    /// An actionable row's label as the picture shows it, for Threshold's own words about it: the
    /// words that fit whole, and "…" for a label the picture cuts.
    public static func labelDrawn(_ row: OutlineLayout.Row, list: WordList) -> String {
        let label = list.text(row.element.label)
        let font = Self.font(18, bold: row.element.kind == .button)
        func fits(_ text: String) -> Bool {
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font]))
            return CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)) <= labelWidth(row)
        }
        guard !fits(label) else { return label }
        var words = label.split(separator: " ")
        while !words.isEmpty, !fits(words.joined(separator: " ") + " …") { words.removeLast() }
        return (words + ["…"]).joined(separator: " ")
    }

    private static func draw(value: OutlineValue, typed: [String], in context: CGContext, box: CGRect) {
        let at = CGPoint(x: box.minX + 10, y: box.minY + 8)
        switch value {
        case .chip(let chip):
            draw(words(chip), in: context, at: at, font: font(18, italic: true), color: gray(0.35), width: box.width - 20)
        case .typed(let index):
            draw("\u{201C}" + typed[Int(index)] + "\u{201D}", in: context, at: at, font: font(18), color: gray(0), width: box.width - 20)
        case .none, .checked, .selected:
            break
        }
    }

    // MARK: - Drawing

    private static func gray(_ white: CGFloat) -> CGColor {
        CGColor(srgbRed: white, green: white, blue: white, alpha: 1)
    }

    private static func font(_ size: CGFloat, bold: Bool = false, italic: Bool = false) -> CTFont {
        let name = bold ? "Helvetica-Bold" : italic ? "Helvetica-Oblique" : "Helvetica"
        return CTFontCreateWithName(name as CFString, size, nil)
    }

    private static func stroke(_ rect: CGRect, in context: CGContext, width: CGFloat) {
        context.setStrokeColor(gray(0))
        context.setLineWidth(width)
        context.addPath(CGPath(roundedRect: rect, cornerWidth: 6, cornerHeight: 6, transform: nil))
        context.strokePath()
    }

    /// Draws one line of text with its top at `at` (flipped coordinates), cut with "…" to
    /// `width`, and returns the width it used.
    @discardableResult
    private static func draw(_ text: String, in context: CGContext, at: CGPoint, font: CTFont, color: CGColor, width: CGFloat = .greatestFiniteMagnitude) -> CGFloat {
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
        ]
        var line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
        if CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)) > width,
           let truncated = CTLineCreateTruncatedLine(line, Double(width), .end,
                                                     CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: attributes))) {
            line = truncated
        }
        context.saveGState()
        // Text draws upright in the flipped context.
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        context.textPosition = CGPoint(x: at.x, y: at.y + CTFontGetAscent(font))
        CTLineDraw(line, context)
        context.restoreGState()
        return CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
    }

    private static func drawRight(_ text: String, in context: CGContext, right: CGFloat, y: CGFloat, font: CTFont, color: CGColor) {
        let attributes: [NSAttributedString.Key: Any] = [NSAttributedString.Key(kCTFontAttributeName as String): font]
        let width = CGFloat(CTLineGetTypographicBounds(CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes)), nil, nil, nil))
        draw(text, in: context, at: CGPoint(x: right - width, y: y), font: font, color: color)
    }
}
