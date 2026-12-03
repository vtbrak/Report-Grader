import CoreGraphics
import CoreText
import Foundation

/// Where each comment box goes on a report, following the roadmap's
/// placement rules:
/// - a box sits level with its highlighted line, in the margin closest to
///   that text, so the connector is short;
/// - pages are widened only as much as the comment column needs, with the
///   column right next to the text;
/// - boxes that would overlap are moved apart as little as possible.
///
/// The screen and the exported PDF use the same layout.
public struct CommentLayout: Sendable {
    public enum Side: Sendable { case left, right }

    /// One comment to place.
    public struct Item: Sendable {
        public var id: UUID
        public var pageIndex: Int
        /// The highlighted lines, top line first. Empty for a pin.
        public var highlight: [CGRect]
        /// Where a pin sits, for a comment with no highlight.
        public var pin: CGPoint
        public var text: String
        /// The grader's addition, shown under the text. Empty for none.
        public var note: String
        /// Which `CommentColors` color to use.
        public var colorIndex: Int

        public init(id: UUID, pageIndex: Int, highlight: [CGRect], pin: CGPoint = .zero,
                    text: String, note: String = "", colorIndex: Int = 0) {
            self.id = id
            self.pageIndex = pageIndex
            self.highlight = highlight
            self.pin = pin
            self.text = text
            self.note = note
            self.colorIndex = colorIndex
        }

        var isPin: Bool { highlight.isEmpty }

        /// The line the box lines up with: the first highlighted line, or
        /// a small square around the pin.
        var anchor: CGRect {
            highlight.first ?? CGRect(x: pin.x - Style.pinRadius, y: pin.y - Style.pinRadius,
                                      width: Style.pinRadius * 2, height: Style.pinRadius * 2)
        }
    }

    /// A placed comment box.
    public struct Box: Sendable {
        public var id: UUID
        public var pageIndex: Int
        public var side: Side
        /// The box, in page coordinates.
        public var rect: CGRect
        public var fontSize: CGFloat
        /// The connector, from the highlight (or pin) to the box.
        public var connector: [CGPoint]
    }

    /// Sizes and spacing, in points.
    public enum Style {
        public static let columnWidth: CGFloat = 160
        /// Between the text and the comment column.
        public static let columnGap: CGFloat = 10
        /// Beyond the comment column, to the new page edge.
        public static let outerMargin: CGFloat = 10
        public static let boxSpacing: CGFloat = 4
        public static let boxPadding: CGFloat = 5
        public static let fontSize: CGFloat = 8.5
        public static let smallestFontSize: CGFloat = 6.5
        /// Kept clear at the top and bottom of the page.
        public static let pageInset: CGFloat = 14
        public static let pinRadius: CGFloat = 6
    }

    /// Each page's new bounds, widened for the comment columns.
    public var pageBounds: [Int: CGRect] = [:]
    public var boxes: [UUID: Box] = [:]
    /// The comments in each page, in the order they were given.
    public var items: [UUID: Item] = [:]

    /// - Parameters:
    ///   - pages: each page's original bounds, by page index.
    ///   - textColumn: where the report's text runs, left to right.
    public init(items: [Item], pages: [Int: CGRect], textColumn: ClosedRange<CGFloat>) {
        for item in items { self.items[item.id] = item }

        // Choose a side for each comment, then place each page's columns.
        var sides: [UUID: Side] = [:]
        for item in items { sides[item.id] = Self.closestSide(for: item.anchor, textColumn: textColumn) }

        let rightX = textColumn.upperBound + Style.columnGap
        let leftX = textColumn.lowerBound - Style.columnGap - Style.columnWidth
        for (pageIndex, page) in pages {
            let onPage = items.filter { $0.pageIndex == pageIndex }
            guard !onPage.isEmpty else { continue }
            let top = page.maxY - Style.pageInset
            let bottom = page.minY + Style.pageInset
            Self.balance(onPage, sides: &sides, height: top - bottom, textColumn: textColumn)

            for side in [Side.left, .right] {
                let column = onPage.filter { sides[$0.id] == side }
                guard !column.isEmpty else { continue }
                let x = side == .right ? rightX : leftX
                for box in Self.stack(column, side: side, x: x, top: top, bottom: bottom, textColumn: textColumn) {
                    boxes[box.id] = box
                }
            }
        }

        // Every page gets the same width, so the report doesn't change
        // width from page to page.
        let usesLeft = boxes.values.contains { $0.side == .left }
        let usesRight = boxes.values.contains { $0.side == .right }
        for (pageIndex, page) in pages {
            var bounds = page
            if usesRight {
                bounds.size.width = max(page.maxX, rightX + Style.columnWidth + Style.outerMargin) - page.minX
            }
            if usesLeft {
                let newMinX = min(page.minX, leftX - Style.outerMargin)
                bounds.size.width += bounds.minX - newMinX
                bounds.origin.x = newMinX
            }
            pageBounds[pageIndex] = bounds
        }
    }

    /// The boxes on one page.
    public func boxes(onPage pageIndex: Int) -> [Box] {
        boxes.values.filter { $0.pageIndex == pageIndex }.sorted { $0.rect.maxY > $1.rect.maxY }
    }

    // MARK: Choosing a side

    /// The margin nearer the highlighted line. A line that runs the full
    /// width goes right, like Word's comments.
    static func closestSide(for anchor: CGRect, textColumn: ClosedRange<CGFloat>) -> Side {
        let toLeft = anchor.minX - textColumn.lowerBound
        let toRight = textColumn.upperBound - anchor.maxX
        return toLeft + 12 < toRight ? .left : .right
    }

    /// When one side of a page has more comments than fit, the ones nearest
    /// the middle of the text move to the other side, if it has room.
    static func balance(_ items: [Item], sides: inout [UUID: Side], height: CGFloat,
                        textColumn: ClosedRange<CGFloat>) {
        func needed(_ side: Side) -> CGFloat {
            items.filter { sides[$0.id] == side }
                .reduce(0) { $0 + boxSize(for: $1.text, note: $1.note, fontSize: Style.fontSize).height + Style.boxSpacing }
        }
        let middle = (textColumn.lowerBound + textColumn.upperBound) / 2
        for side in [Side.right, .left] {
            let other: Side = side == .right ? .left : .right
            var candidates = items.filter { sides[$0.id] == side }
                .sorted { abs($0.anchor.midX - middle) < abs($1.anchor.midX - middle) }
            while needed(side) > height, !candidates.isEmpty {
                let item = candidates.removeFirst()
                let size = boxSize(for: item.text, note: item.note, fontSize: Style.fontSize).height + Style.boxSpacing
                guard needed(other) + size <= height else { break }
                sides[item.id] = other
            }
        }
    }

    // MARK: Stacking a column

    /// Places one column's boxes level with their lines, moving them apart
    /// only as much as needed. Boxes keep the order of their lines.
    static func stack(_ items: [Item], side: Side, x: CGFloat, top: CGFloat, bottom: CGFloat,
                      textColumn: ClosedRange<CGFloat>) -> [Box] {
        let ordered = items.sorted {
            $0.anchor.maxY != $1.anchor.maxY ? $0.anchor.maxY > $1.anchor.maxY : $0.anchor.minX < $1.anchor.minX
        }
        // Shrink the text if the column can't hold every box.
        var fontSize = Style.fontSize
        var heights: [CGFloat] = []
        repeat {
            heights = ordered.map { boxSize(for: $0.text, note: $0.note, fontSize: fontSize).height }
            let total = heights.reduce(0, +) + Style.boxSpacing * CGFloat(max(0, heights.count - 1))
            if total <= top - bottom || fontSize <= Style.smallestFontSize { break }
            fontSize -= 0.5
        } while true

        // Work downward from the top: `wanted` is how far below `top` each
        // box's top would like to be.
        let wanted = ordered.map { top - $0.anchor.maxY }
        let positions = spread(wanted: wanted, heights: heights, spacing: Style.boxSpacing,
                               limit: top - bottom)

        return ordered.indices.map { index in
            let item = ordered[index]
            let rect = CGRect(x: x, y: top - positions[index] - heights[index],
                              width: Style.columnWidth, height: heights[index])
            return Box(id: item.id, pageIndex: item.pageIndex, side: side, rect: rect, fontSize: fontSize,
                       connector: connector(from: item, to: rect, side: side, textColumn: textColumn))
        }
    }

    /// Top positions for boxes stacked in order, each as close to where it
    /// wants to be as possible without overlapping, all within 0...limit.
    /// Overlapping boxes are grouped, and each group is centered on what its
    /// boxes want (this keeps the total distance moved smallest).
    static func spread(wanted: [CGFloat], heights: [CGFloat], spacing: CGFloat, limit: CGFloat) -> [CGFloat] {
        struct Group {
            var first: Int
            var count: Int
            var height: CGFloat
            /// Sum over the group of (wanted top − offset within the group).
            var sum: CGFloat
            var start: CGFloat
        }
        func clamp(_ start: CGFloat, _ height: CGFloat) -> CGFloat {
            max(0, min(start, limit - height))
        }
        var groups: [Group] = []
        for index in wanted.indices {
            groups.append(Group(first: index, count: 1, height: heights[index], sum: wanted[index],
                                start: clamp(wanted[index], heights[index])))
            while groups.count > 1 {
                let last = groups[groups.count - 1]
                let previous = groups[groups.count - 2]
                guard previous.start + previous.height + spacing > last.start else { break }
                let shift = previous.height + spacing
                var merged = Group(first: previous.first, count: previous.count + last.count,
                                   height: previous.height + spacing + last.height,
                                   sum: previous.sum + last.sum - shift * CGFloat(last.count), start: 0)
                merged.start = clamp(merged.sum / CGFloat(merged.count), merged.height)
                groups.removeLast(2)
                groups.append(merged)
            }
        }
        var positions = Array(repeating: CGFloat(0), count: wanted.count)
        for group in groups {
            var y = group.start
            for index in group.first..<(group.first + group.count) {
                positions[index] = y
                y += heights[index] + spacing
            }
        }
        return positions
    }

    /// A line from the end of the highlighted line (or the pin) out to the
    /// margin, then to the box.
    static func connector(from item: Item, to box: CGRect, side: Side,
                          textColumn: ClosedRange<CGFloat>) -> [CGPoint] {
        let anchor = item.anchor
        let start = item.isPin
            ? CGPoint(x: anchor.midX, y: anchor.midY)
            : CGPoint(x: side == .right ? anchor.maxX : anchor.minX, y: anchor.midY)
        let edgeX = side == .right ? textColumn.upperBound + 2 : textColumn.lowerBound - 2
        let boxX = side == .right ? box.minX : box.maxX
        let inset = min(8, box.height / 2)
        let endY = min(max(start.y, box.minY + inset), box.maxY - inset)
        var points = [start]
        if side == .right ? start.x < edgeX : start.x > edgeX {
            points.append(CGPoint(x: edgeX, y: start.y))
        }
        points.append(CGPoint(x: boxX, y: endY))
        return points
    }

    // MARK: Measuring text

    /// The size of a box that shows this text at this size.
    public static func boxSize(for text: String, note: String = "", fontSize: CGFloat) -> CGSize {
        let width = Style.columnWidth - Style.boxPadding * 2
        let framesetter = CTFramesetterCreateWithAttributedString(
            CommentText.attributed(text, note: note, fontSize: fontSize))
        let size = CTFramesetterSuggestFrameSizeWithConstraints(
            framesetter, CFRange(location: 0, length: 0), nil,
            CGSize(width: width, height: .greatestFiniteMagnitude), nil)
        return CGSize(width: Style.columnWidth, height: ceil(size.height) + Style.boxPadding * 2)
    }
}

/// How comment text is set: the same on screen and in exported PDFs.
public enum CommentText {
    public static func font(size: CGFloat) -> CTFont {
        CTFontCreateUIFontForLanguage(.system, size, nil) ?? CTFontCreateWithName("Helvetica" as CFString, size, nil)
    }

    public static func italicFont(size: CGFloat) -> CTFont {
        let regular = font(size: size)
        return CTFontCreateCopyWithSymbolicTraits(regular, size, nil, .traitItalic, .traitItalic) ?? regular
    }

    /// The comment's text, then the grader's note (if any) in italics on
    /// its own line below.
    public static func attributed(_ text: String, note: String = "", fontSize: CGFloat) -> CFAttributedString {
        let shown = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let added = note.trimmingCharacters(in: .whitespacesAndNewlines)
        let color = CGColor(srgbRed: 0.1, green: 0.1, blue: 0.12, alpha: 1)
        let result = NSMutableAttributedString(string: shown.isEmpty ? " " : shown, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font(size: fontSize),
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
        ])
        if !added.isEmpty {
            // A little space between the comment and the note.
            var spacing = fontSize * 0.35
            let style = withUnsafeBytes(of: &spacing) { bytes in
                var setting = CTParagraphStyleSetting(spec: .paragraphSpacingBefore,
                                                      valueSize: MemoryLayout<CGFloat>.size,
                                                      value: bytes.baseAddress!)
                return CTParagraphStyleCreate(&setting, 1)
            }
            result.append(NSAttributedString(string: "\n" + added, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): italicFont(size: fontSize),
                NSAttributedString.Key(kCTForegroundColorAttributeName as String):
                    CGColor(srgbRed: 0.12, green: 0.22, blue: 0.42, alpha: 1),
                NSAttributedString.Key(kCTParagraphStyleAttributeName as String): style,
            ]))
        }
        return result as CFAttributedString
    }
}
