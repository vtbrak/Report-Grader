import CoreGraphics
import CoreText
import Foundation

/// Highlight colors. Comments are colored by their report section; a
/// one-off comment, or every comment when colors by section are off, uses
/// the first color (yellow).
public enum CommentColors {
    static let palette: [(red: CGFloat, green: CGFloat, blue: CGFloat)] = [
        (1.00, 0.84, 0.20),   // yellow
        (0.36, 0.66, 1.00),   // blue
        (0.40, 0.80, 0.45),   // green
        (1.00, 0.52, 0.72),   // pink
        (1.00, 0.62, 0.26),   // orange
        (0.70, 0.56, 1.00),   // purple
        (0.30, 0.80, 0.80),   // teal
    ]

    public static var count: Int { palette.count }

    public static func color(_ index: Int, alpha: CGFloat = 1) -> CGColor {
        let entry = palette[((index % palette.count) + palette.count) % palette.count]
        return CGColor(srgbRed: entry.red, green: entry.green, blue: entry.blue, alpha: alpha)
    }

    /// A darker shade, for lines and box borders.
    public static func line(_ index: Int, alpha: CGFloat = 1) -> CGColor {
        let entry = palette[((index % palette.count) + palette.count) % palette.count]
        return CGColor(srgbRed: entry.red * 0.72, green: entry.green * 0.72, blue: entry.blue * 0.72, alpha: alpha)
    }
}

/// Draws a page's highlights, connectors, and comment boxes, in page
/// coordinates. The screen and exported PDFs both use this.
public enum CommentDrawing {
    public struct Options: Sendable {
        /// The comment drawn as selected (on screen only).
        public var selected: UUID?
        public init(selected: UUID? = nil) { self.selected = selected }
    }

    public static func draw(page pageIndex: Int, layout: CommentLayout, in context: CGContext,
                            options: Options = Options()) {
        let boxes = layout.boxes(onPage: pageIndex)
        guard !boxes.isEmpty else { return }

        // Highlights first, blended so the text shows through.
        context.saveGState()
        context.setBlendMode(.multiply)
        for box in boxes {
            guard let item = layout.items[box.id] else { continue }
            context.setFillColor(CommentColors.color(item.colorIndex, alpha: 0.45))
            for line in item.highlight {
                context.fill(line.insetBy(dx: -0.5, dy: -0.5))
            }
        }
        context.restoreGState()

        for box in boxes {
            guard let item = layout.items[box.id] else { continue }
            let isSelected = options.selected == box.id
            drawConnector(box, color: item.colorIndex, selected: isSelected, in: context)
            if item.isPin { drawPin(at: item.pin, color: item.colorIndex, selected: isSelected, in: context) }
            if isSelected, !item.highlight.isEmpty {
                context.saveGState()
                context.setStrokeColor(CommentColors.line(item.colorIndex))
                context.setLineWidth(1)
                for line in item.highlight { context.stroke(line.insetBy(dx: -1, dy: -1)) }
                context.restoreGState()
            }
            drawBox(box, text: item.text, note: item.note, color: item.colorIndex, selected: isSelected, in: context)
        }
    }

    static func drawConnector(_ box: CommentLayout.Box, color: Int, selected: Bool, in context: CGContext) {
        guard let first = box.connector.first else { return }
        context.saveGState()
        context.setStrokeColor(CommentColors.line(color, alpha: selected ? 1 : 0.8))
        context.setLineWidth(selected ? 1.2 : 0.75)
        context.setLineDash(phase: 0, lengths: [2, 1.5])
        context.move(to: first)
        for point in box.connector.dropFirst() { context.addLine(to: point) }
        context.strokePath()
        context.restoreGState()
    }

    static func drawPin(at point: CGPoint, color: Int, selected: Bool, in context: CGContext) {
        let radius = CommentLayout.Style.pinRadius
        let circle = CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)
        context.saveGState()
        context.setFillColor(CommentColors.color(color))
        context.fillEllipse(in: circle)
        context.setStrokeColor(CommentColors.line(color))
        context.setLineWidth(selected ? 1.5 : 0.75)
        context.strokeEllipse(in: circle)
        // Three dots, like a speech bubble.
        context.setFillColor(CGColor(gray: 1, alpha: 0.95))
        for dx in [-2.6, 0, 2.6] as [CGFloat] {
            context.fillEllipse(in: CGRect(x: point.x + dx - 0.9, y: point.y - 0.9, width: 1.8, height: 1.8))
        }
        context.restoreGState()
    }

    static func drawBox(_ box: CommentLayout.Box, text: String, note: String = "", color: Int, selected: Bool,
                        in context: CGContext) {
        let path = CGPath(roundedRect: box.rect, cornerWidth: 3, cornerHeight: 3, transform: nil)
        context.saveGState()
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.addPath(path)
        context.fillPath()
        context.setFillColor(CommentColors.color(color, alpha: 0.16))
        context.addPath(path)
        context.fillPath()
        context.setStrokeColor(CommentColors.line(color))
        context.setLineWidth(selected ? 1.6 : 0.75)
        context.addPath(path)
        context.strokePath()

        let padding = CommentLayout.Style.boxPadding
        let textRect = box.rect.insetBy(dx: padding, dy: padding)
        let framesetter = CTFramesetterCreateWithAttributedString(
            CommentText.attributed(text, note: note, fontSize: box.fontSize))
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: 0),
                                             CGPath(rect: textRect, transform: nil), nil)
        context.textMatrix = .identity
        CTFrameDraw(frame, context)
        context.restoreGState()
    }
}
