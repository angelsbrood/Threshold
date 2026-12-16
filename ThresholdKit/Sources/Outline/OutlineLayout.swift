import CoreGraphics

/// Where each element of an outline sits in its picture (DESIGN-Outline, 2.5): one element per
/// row, in reading order, in one column, with a fixed row height under a header bar. It's
/// computed from the outline alone, never from the real page, so the page's own layout never
/// shows. Points are in the picture's pixels from its top-left corner, as the tools give them.
public enum OutlineLayout {
    public static let width = 1280
    public static let height = 800
    public static let header = 56
    public static let footer = 40
    public static let rowHeight = 40
    public static let margin = 32
    public static let indent = 32
    /// Where a field's value box starts, and how wide it is at depth 0.
    public static let fieldBoxX = 640
    public static let fieldBoxWidth = 600

    /// How many rows the picture shows at once.
    public static let rowsInView = (height - header - footer) / rowHeight

    public struct Row: Sendable, Equatable {
        public var element: OutlineElement
        /// The row's whole band, from the margin to the right edge's margin.
        public var rect: CGRect
        /// Where a click acts on it: the field's box for a field, the row for the rest.
        public var target: CGRect
    }

    /// The rows in view, from the outline's window.
    public static func rows(_ outline: Outline) -> [Row] {
        let first = max(0, min(outline.window, max(0, outline.elements.count - 1)))
        return outline.elements.dropFirst(first).prefix(rowsInView).enumerated().map { offset, element in
            let top = header + offset * rowHeight
            let x = margin + Int(element.depth) * indent
            let rect = CGRect(x: x, y: top, width: width - margin - x, height: rowHeight)
            var target = rect
            if case .field = element.kind, element.kind != .field(.choice) {
                target = CGRect(x: fieldBoxX, y: top + 4, width: width - margin - fieldBoxX, height: rowHeight - 8)
            }
            return Row(element: element, rect: rect, target: target)
        }
    }

    /// The actionable element whose row holds the point, or nil for none.
    public static func hit(_ outline: Outline, x: Int, y: Int) -> OutlineElement? {
        let point = CGPoint(x: x, y: y)
        return rows(outline).first { $0.element.isActionable && $0.rect.contains(point) }?.element
    }

    /// Whether rows sit above or below the window.
    public static func moreAbove(_ outline: Outline) -> Bool { outline.window > 0 }
    public static func moreBelow(_ outline: Outline) -> Bool { outline.window + rowsInView < outline.elements.count }

    /// The outline with row `row` in view: as it is when the row is in view already, else with
    /// its window moved so the row sits two rows from the top, kept in the outline.
    public static func revealing(_ outline: Outline, row: Int) -> Outline {
        guard row < outline.window || row >= outline.window + rowsInView else { return outline }
        return scrolled(outline, by: max(0, row - 2) - outline.window)
    }

    /// The window after a scroll of `rows` rows, down for a positive count, kept in the outline.
    public static func scrolled(_ outline: Outline, by rows: Int) -> Outline {
        var moved = outline
        let last = max(0, outline.elements.count - rowsInView)
        moved.window = max(0, min(last, outline.window + rows))
        return moved
    }
}
