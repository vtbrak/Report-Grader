import Foundation
import PDFKit

/// What the layout needs to know about a report's pages: their original
/// sizes (before the comment columns widen them) and where the text runs.
public struct ReportPages: Sendable {
    public var bounds: [Int: CGRect]
    public var textColumn: ClosedRange<CGFloat>

    public init(bounds: [Int: CGRect], textColumn: ClosedRange<CGFloat>) {
        self.bounds = bounds
        self.textColumn = textColumn
    }

    /// Reads a report. Call it before any page is widened.
    public init(document: PDFDocument) {
        var bounds: [Int: CGRect] = [:]
        var lefts: [CGFloat] = []
        var rights: [CGFloat] = []
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { continue }
            let box = page.bounds(for: .mediaBox)
            bounds[index] = box
            guard let selection = page.selection(for: box) else { continue }
            for line in selection.selectionsByLine() {
                let rect = line.bounds(for: page)
                guard rect.width > 20 else { continue }
                lefts.append(rect.minX)
                rights.append(rect.maxX)
            }
        }
        self.bounds = bounds
        // Use where most lines start and end, so a stray wide line (a table,
        // a long URL) doesn't push the comments away from the text.
        lefts.sort()
        rights.sort()
        let page = bounds[0] ?? CGRect(x: 0, y: 0, width: 612, height: 792)
        let left = lefts.isEmpty ? page.minX + 72 : lefts[Int(Double(lefts.count - 1) * 0.1)]
        let right = rights.isEmpty ? page.maxX - 72 : rights[Int(Double(rights.count - 1) * 0.9)]
        textColumn = left...max(right, left + 1)
    }

    /// The layout for a submission's placed comments.
    @MainActor
    public func layout(for annotations: [Annotation], colorsBySection: Bool) -> CommentLayout {
        let items = annotations
            .filter { bounds[$0.pageIndex] != nil }
            .sorted { $0.createdAt < $1.createdAt }
            .map { annotation in
                CommentLayout.Item(
                    id: annotation.uid, pageIndex: annotation.pageIndex,
                    highlight: annotation.highlightRects.map { CGRect(x: $0.x, y: $0.y, width: $0.width, height: $0.height) },
                    pin: annotation.pin, text: annotation.text, note: annotation.note,
                    colorIndex: colorsBySection ? Self.colorIndex(for: annotation) : 0)
            }
        return CommentLayout(items: items, pages: bounds, textColumn: textColumn)
    }

    /// A comment's color: its report section's place in the course's list.
    @MainActor
    static func colorIndex(for annotation: Annotation) -> Int {
        guard let section = annotation.bankComment?.section,
              let course = section.course,
              let index = course.orderedCommentSections.firstIndex(where: { $0.uid == section.uid }) else { return 0 }
        return index % CommentColors.count
    }
}
