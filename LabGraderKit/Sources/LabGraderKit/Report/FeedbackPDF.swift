import CoreGraphics
import CoreText
import Foundation
import PDFKit

// MARK: - The filled rubric, as plain values

/// A student's filled rubric, ready to draw. Built from a submission with
/// `Submission.rubricSheet`.
public struct RubricSheet: Sendable {
    public enum RowKind: Sendable { case heading, scored, check }

    public struct Row: Sendable {
        public var text: String
        public var kind: RowKind
        public var possible: Double
        public var level: RubricLevel?
        public var points: Double?
        public var checked: Bool

        public init(text: String, kind: RowKind, possible: Double = 0, level: RubricLevel? = nil,
                    points: Double? = nil, checked: Bool = false) {
            self.text = text
            self.kind = kind
            self.possible = possible
            self.level = level
            self.points = points
            self.checked = checked
        }
    }

    public struct Section: Sendable {
        public var title: String
        public var rows: [Row]
        public var earned: Double
        public var possible: Double

        public init(title: String, rows: [Row], earned: Double, possible: Double) {
            self.title = title
            self.rows = rows
            self.earned = earned
            self.possible = possible
        }
    }

    public var labName: String
    /// "Resubmission" for a lab's second round, or empty.
    public var roundName: String
    public var studentName: String
    public var sections: [Section]
    /// The rubric's points, before any late penalty.
    public var earned: Double
    public var possible: Double
    public var unscoredCount: Int
    /// Points taken off for handing in late, or 0.
    public var latePenalty: Double

    /// The grade: rubric points less the late penalty, never below 0.
    public var total: Double { max(0, earned - latePenalty) }

    public init(labName: String, roundName: String = "", studentName: String, sections: [Section],
                earned: Double, possible: Double, unscoredCount: Int, latePenalty: Double = 0) {
        self.labName = labName
        self.roundName = roundName
        self.studentName = studentName
        self.sections = sections
        self.earned = earned
        self.possible = possible
        self.unscoredCount = unscoredCount
        self.latePenalty = latePenalty
    }
}

extension Submission {
    /// This submission's filled rubric.
    @MainActor
    public var rubricSheet: RubricSheet {
        let sections = (lab?.orderedRubricSections ?? []).map { section in
            let rows = section.orderedItems.map { item -> RubricSheet.Row in
                if item.isHeading { return RubricSheet.Row(text: item.text, kind: .heading) }
                let score = score(for: item)
                if item.isCheckOnly {
                    return RubricSheet.Row(text: item.text, kind: .check, checked: score != nil)
                }
                return RubricSheet.Row(text: item.text, kind: .scored, possible: item.maxPoints,
                                       level: score?.level, points: score?.points)
            }
            let summary = summary(for: section)
            return RubricSheet.Section(title: section.title, rows: rows, earned: summary.earned,
                                       possible: summary.possible)
        }
        let total = summary
        return RubricSheet(labName: lab?.name ?? "", roundName: round > 1 ? "Resubmission" : "",
                           studentName: student?.fullName ?? "", sections: sections,
                           earned: total.earned, possible: total.possible, unscoredCount: total.unscoredCount,
                           latePenalty: latePenalty)
    }
}

// MARK: - Drawing the rubric

/// Draws a filled rubric as a PDF on US Letter pages.
public enum RubricPDF {
    static let pageSize = CGSize(width: 612, height: 792)
    static let margin: CGFloat = 48
    /// Column widths: item, possible, level, points.
    static let columns: [CGFloat] = [282, 54, 122, 58]

    public static func render(_ sheet: RubricSheet) -> Data {
        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: pageSize)
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &box, [
                  kCGPDFContextTitle as String: "\(sheet.labName) Rubric – \(sheet.studentName)",
                  kCGPDFContextCreator as String: "Lab Grader",
              ] as CFDictionary) else { return Data() }
        var renderer = Renderer(context: context, sheet: sheet)
        renderer.draw()
        context.closePDF()
        return data as Data
    }

    /// Draws the pages one row at a time, starting a new page when a row
    /// doesn't fit.
    struct Renderer {
        let context: CGContext
        let sheet: RubricSheet
        var y: CGFloat = 0
        var pageOpen = false

        static var regular: CTFont { CommentText.font(size: 9.5) }
        static var bold: CTFont { CTFontCreateUIFontForLanguage(.emphasizedSystem, 9.5, nil) ?? CommentText.font(size: 9.5) }
        static var small: CTFont { CommentText.font(size: 8.5) }
        static var smallBold: CTFont { CTFontCreateUIFontForLanguage(.emphasizedSystem, 8.5, nil) ?? CommentText.font(size: 8.5) }
        static var title: CTFont { CTFontCreateUIFontForLanguage(.emphasizedSystem, 16, nil) ?? CommentText.font(size: 16) }
        static var large: CTFont { CommentText.font(size: 12) }
        static var largeBold: CTFont { CTFontCreateUIFontForLanguage(.emphasizedSystem, 13, nil) ?? CommentText.font(size: 13) }

        static let ink = CGColor(gray: 0.1, alpha: 1)
        static let secondary = CGColor(gray: 0.42, alpha: 1)
        static let rule = CGColor(gray: 0.82, alpha: 1)
        static let band = CGColor(gray: 0.92, alpha: 1)
        static let missing = CGColor(srgbRed: 0.72, green: 0.20, blue: 0.16, alpha: 1)

        var left: CGFloat { RubricPDF.margin }
        var width: CGFloat { RubricPDF.pageSize.width - RubricPDF.margin * 2 }
        var bottom: CGFloat { RubricPDF.margin }

        func columnX(_ index: Int) -> CGFloat {
            left + RubricPDF.columns.prefix(index).reduce(0, +)
        }

        mutating func newPage() {
            if pageOpen { context.endPDFPage() }
            context.beginPDFPage(nil)
            pageOpen = true
            y = RubricPDF.pageSize.height - RubricPDF.margin
        }

        mutating func draw() {
            newPage()
            drawHeader()
            for section in sheet.sections {
                drawSectionHeader(section.title, continued: false)
                for row in section.rows {
                    drawRow(row, sectionTitle: section.title)
                }
                drawSectionTotal(section)
            }
            drawGrandTotal()
            if pageOpen { context.endPDFPage() }
        }

        mutating func drawHeader() {
            let title = sheet.roundName.isEmpty ? "\(sheet.labName) Rubric" : "\(sheet.labName) Rubric – \(sheet.roundName)"
            let titleHeight = Self.height(title, font: Self.title, width: width)
            Self.text(title, font: Self.title, color: Self.ink,
                      in: CGRect(x: left, y: y - titleHeight, width: width, height: titleHeight), context: context)
            y -= titleHeight + 6

            let total = "Total: \(Scoring.format(sheet.total)) / \(Scoring.format(sheet.possible))"
            let totalWidth: CGFloat = 200
            let lineHeight = Self.height("Ag", font: Self.largeBold, width: width)
            Self.text(sheet.studentName, font: Self.large, color: Self.ink,
                      in: CGRect(x: left, y: y - lineHeight, width: width - totalWidth, height: lineHeight), context: context)
            Self.text(total, font: Self.largeBold, color: Self.ink,
                      in: CGRect(x: left + width - totalWidth, y: y - lineHeight, width: totalWidth, height: lineHeight),
                      alignment: .right, context: context)
            y -= lineHeight + 2
            if sheet.unscoredCount > 0 {
                let note = sheet.unscoredCount == 1 ? "1 item isn't scored yet." : "\(sheet.unscoredCount) items aren't scored yet."
                let height = Self.height(note, font: Self.small, width: width)
                Self.text(note, font: Self.small, color: Self.missing,
                          in: CGRect(x: left, y: y - height, width: width, height: height), alignment: .right, context: context)
                y -= height
            }
            y -= 12
        }

        mutating func drawSectionHeader(_ title: String, continued: Bool) {
            let label = continued ? "\(title) (continued)" : title
            let height = max(Self.height(label, font: Self.bold, width: RubricPDF.columns[0] - 8), 12) + 8
            // Keep a section's header with at least its first row.
            if y - height - 24 < bottom { newPage() }
            context.setFillColor(Self.band)
            context.fill(CGRect(x: left, y: y - height, width: width, height: height))
            Self.text(label, font: Self.bold, color: Self.ink,
                      in: CGRect(x: left + 4, y: y - height + 4, width: RubricPDF.columns[0] - 8, height: height - 8),
                      context: context)
            for (index, name) in [(1, "Possible"), (2, "Level"), (3, "Points")] {
                Self.text(name, font: Self.smallBold, color: Self.secondary,
                          in: CGRect(x: columnX(index) + (index == 2 ? 10 : 2), y: y - height + 4,
                                     width: RubricPDF.columns[index] - (index == 2 ? 12 : 4), height: height - 8),
                          alignment: index == 2 ? .left : .right, context: context)
            }
            y -= height
        }

        mutating func drawRow(_ row: RubricSheet.Row, sectionTitle: String) {
            let font = row.kind == .heading ? Self.bold : Self.regular
            let textWidth = RubricPDF.columns[0] - 8
            let levelText: String
            var levelColor = Self.ink
            switch row.kind {
            case .heading:
                levelText = ""
            case .check:
                levelText = row.checked ? "✓ Done" : "Not done"
                if !row.checked { levelColor = Self.secondary }
            case .scored:
                if let level = row.level {
                    levelText = level.title
                } else {
                    levelText = "Not scored"
                    levelColor = Self.missing
                }
            }
            let height = max(Self.height(row.text, font: font, width: textWidth),
                             Self.height(levelText.isEmpty ? "A" : levelText, font: Self.regular,
                                         width: RubricPDF.columns[2] - 4)) + 7
            if y - height < bottom {
                newPage()
                drawSectionHeader(sectionTitle, continued: true)
            }
            let top = y
            Self.text(row.text, font: font, color: Self.ink,
                      in: CGRect(x: left + 4, y: top - height + 3.5, width: textWidth, height: height - 7),
                      context: context)
            if row.kind == .scored {
                Self.text(Scoring.format(row.possible), font: Self.regular, color: Self.secondary,
                          in: cell(1, top: top, height: height), alignment: .right, context: context)
                Self.text(row.points.map(Scoring.format) ?? "–", font: Self.bold, color: Self.ink,
                          in: cell(3, top: top, height: height), alignment: .right, context: context)
            }
            if !levelText.isEmpty {
                Self.text(levelText, font: Self.regular, color: levelColor,
                          in: cell(2, top: top, height: height), context: context)
            }
            y -= height
            context.setStrokeColor(Self.rule)
            context.setLineWidth(0.5)
            context.move(to: CGPoint(x: left, y: y))
            context.addLine(to: CGPoint(x: left + width, y: y))
            context.strokePath()
        }

        func cell(_ column: Int, top: CGFloat, height: CGFloat) -> CGRect {
            // The level column starts a little in, clear of the points before it.
            let inset: CGFloat = column == 2 ? 10 : 2
            return CGRect(x: columnX(column) + inset, y: top - height + 3.5,
                          width: RubricPDF.columns[column] - inset - 2, height: height - 7)
        }

        mutating func drawSectionTotal(_ section: RubricSheet.Section) {
            // A section of checks only (such as the AI statement) has no points.
            guard section.possible > 0 else {
                y -= 12
                return
            }
            let height: CGFloat = 18
            if y - height < bottom { newPage() }
            let text = "\(Scoring.format(section.earned)) / \(Scoring.format(section.possible))"
            Self.text("Section total", font: Self.bold, color: Self.ink,
                      in: cell(2, top: y, height: height), context: context)
            Self.text(text, font: Self.bold, color: Self.ink,
                      in: CGRect(x: columnX(3) - 20, y: y - height + 3.5, width: RubricPDF.columns[3] + 18, height: height - 7),
                      alignment: .right, context: context)
            y -= height + 12
        }

        mutating func drawGrandTotal() {
            let height: CGFloat = 26
            let penaltyHeight: CGFloat = sheet.latePenalty > 0 ? 36 : 0
            if y - height - penaltyHeight < bottom { newPage() }
            if sheet.latePenalty > 0 {
                let rubric = "Rubric: \(Scoring.format(sheet.earned)) / \(Scoring.format(sheet.possible))"
                let late = "Late penalty: −\(Scoring.format(sheet.latePenalty))"
                for line in [rubric, late] {
                    Self.text(line, font: Self.large, color: Self.ink,
                              in: CGRect(x: left, y: y - 18 + 2, width: width, height: 16),
                              alignment: .right, context: context)
                    y -= 18
                }
            }
            context.setStrokeColor(Self.ink)
            context.setLineWidth(1)
            context.move(to: CGPoint(x: left, y: y))
            context.addLine(to: CGPoint(x: left + width, y: y))
            context.strokePath()
            let text = "Total: \(Scoring.format(sheet.total)) / \(Scoring.format(sheet.possible))"
            Self.text(text, font: Self.largeBold, color: Self.ink,
                      in: CGRect(x: left, y: y - height + 4, width: width, height: height - 8),
                      alignment: .right, context: context)
            y -= height
        }

        // MARK: Text

        static func attributed(_ text: String, font: CTFont, color: CGColor,
                               alignment: CTTextAlignment = .left) -> CFAttributedString {
            var align = alignment
            let style = withUnsafeBytes(of: &align) { pointer in
                var setting = CTParagraphStyleSetting(spec: .alignment, valueSize: MemoryLayout<CTTextAlignment>.size,
                                                      value: pointer.baseAddress!)
                return CTParagraphStyleCreate(&setting, 1)
            }
            return NSAttributedString(string: text, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
                NSAttributedString.Key(kCTParagraphStyleAttributeName as String): style,
            ])
        }

        static func height(_ text: String, font: CTFont, width: CGFloat) -> CGFloat {
            let framesetter = CTFramesetterCreateWithAttributedString(attributed(text, font: font, color: ink))
            let size = CTFramesetterSuggestFrameSizeWithConstraints(
                framesetter, CFRange(location: 0, length: 0), nil,
                CGSize(width: width, height: .greatestFiniteMagnitude), nil)
            return ceil(size.height)
        }

        static func text(_ text: String, font: CTFont, color: CGColor, in rect: CGRect,
                         alignment: CTTextAlignment = .left, context: CGContext) {
            let framesetter = CTFramesetterCreateWithAttributedString(
                attributed(text, font: font, color: color, alignment: alignment))
            // Let the frame run a little taller so the last line is never cut.
            let frameRect = CGRect(x: rect.minX, y: rect.minY - 4, width: rect.width, height: rect.height + 4)
            let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: 0),
                                                 CGPath(rect: frameRect, transform: nil), nil)
            context.saveGState()
            context.textMatrix = .identity
            CTFrameDraw(frame, context)
            context.restoreGState()
        }
    }
}

// MARK: - The combined feedback PDF

/// One student's feedback for D2L: the filled rubric, then their report
/// with the comments drawn on it as they appear on screen.
public struct FeedbackPDF: Sendable {
    public enum Method: Sendable, Equatable {
        /// The report's pages were redrawn with the comments (most PDFs).
        case redrawn
        /// Redrawing lost the report's text, so the comments and rubric were
        /// added to the student's PDF and its pages were left untouched.
        case originalPages
        /// There's no report, only the rubric.
        case rubricOnly
    }

    public var data: Data
    public var method: Method
    /// False when the report's text couldn't be kept selectable. The pages
    /// still look right.
    public var textKept: Bool
    public var rubricPageCount: Int

    /// Builds the feedback PDF. `layout` places the comments; pass nil for
    /// a report with none.
    public static func make(rubric: RubricSheet, report: Data?, layout: CommentLayout?) -> FeedbackPDF {
        let rubricData = RubricPDF.render(rubric)
        let rubricPages = PDFDocument(data: rubricData)?.pageCount ?? 1
        guard let report, let original = PDFDocument(data: report),
              let provider = CGDataProvider(data: report as CFData),
              let source = CGPDFDocument(provider) else {
            return FeedbackPDF(data: rubricData, method: .rubricOnly, textKept: true, rubricPageCount: rubricPages)
        }

        let redrawn = combine(rubric: rubricData, report: source, layout: layout)
        if let copy = PDFDocument(data: redrawn), textKept(original: original, copy: copy, offset: rubricPages) {
            return FeedbackPDF(data: redrawn, method: .redrawn, textKept: true, rubricPageCount: rubricPages)
        }
        if let updated = try? addToOriginal(report: report, source: source, layout: layout, rubric: rubricData),
           let copy = PDFDocument(data: updated), copy.pageCount == rubricPages + original.pageCount,
           textKept(original: original, copy: copy, offset: rubricPages) {
            return FeedbackPDF(data: updated, method: .originalPages, textKept: true, rubricPageCount: rubricPages)
        }
        return FeedbackPDF(data: redrawn, method: .redrawn, textKept: false, rubricPageCount: rubricPages)
    }

    /// Whether the copy still has the original's words, page by page (from
    /// `offset` on in the copy). Words can split or join differently when a
    /// page is redrawn, so most, not all, have to match.
    public static func textKept(original: PDFDocument, copy: PDFDocument, offset: Int = 0) -> Bool {
        guard copy.pageCount >= original.pageCount + offset else { return false }
        for index in 0..<original.pageCount {
            let wanted = words(original.page(at: index)?.string)
            guard wanted.count >= 5 else { continue }
            let found = words(copy.page(at: index + offset)?.string)
            let kept = Double(wanted.intersection(found).count) / Double(wanted.count)
            if kept < 0.85 { return false }
        }
        return true
    }

    static func words(_ text: String?) -> Set<String> {
        Set((text ?? "").lowercased().split { !$0.isLetter }.map(String.init).filter { $0.count >= 4 })
    }

    // MARK: Redrawing

    /// The rubric's pages, then the report's pages redrawn with comments.
    static func combine(rubric: Data, report: CGPDFDocument, layout: CommentLayout?) -> Data {
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: nil, [
                  kCGPDFContextCreator as String: "Lab Grader",
              ] as CFDictionary) else { return Data() }

        if let provider = CGDataProvider(data: rubric as CFData), let rubricDocument = CGPDFDocument(provider) {
            for number in stride(from: 1, through: rubricDocument.numberOfPages, by: 1) {
                guard let page = rubricDocument.page(at: number) else { continue }
                beginPage(page.getBoxRect(.mediaBox).size, in: context)
                context.drawPDFPage(page)
                context.endPDFPage()
            }
        }

        for number in stride(from: 1, through: report.numberOfPages, by: 1) {
            guard let page = report.page(at: number) else { continue }
            let index = number - 1
            let bounds = layout?.pageBounds[index] ?? page.getBoxRect(.mediaBox)
            let rotation = ((Int(page.rotationAngle) % 360) + 360) % 360
            let size = rotation % 180 == 0 ? bounds.size : CGSize(width: bounds.height, height: bounds.width)
            beginPage(size, in: context)
            context.saveGState()
            context.concatenate(rotationTransform(rotation, size: bounds.size))
            context.translateBy(x: -bounds.minX, y: -bounds.minY)
            context.saveGState()
            context.drawPDFPage(page)
            context.restoreGState()
            if let layout { CommentDrawing.draw(page: index, layout: layout, in: context) }
            context.restoreGState()
            context.endPDFPage()
        }
        context.closePDF()
        return data as Data
    }

    static func beginPage(_ size: CGSize, in context: CGContext) {
        var box = CGRect(origin: .zero, size: size)
        let info = [kCGPDFContextMediaBox as String: Data(bytes: &box, count: MemoryLayout<CGRect>.size)]
        context.beginPDFPage(info as CFDictionary)
    }

    /// Turns a page the way its /Rotate setting shows it (clockwise).
    static func rotationTransform(_ rotation: Int, size: CGSize) -> CGAffineTransform {
        switch rotation {
        case 90: CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: size.width)
        case 180: CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: size.width, ty: size.height)
        case 270: CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: size.height, ty: 0)
        default: .identity
        }
    }

    // MARK: Adding to the original

    /// Name of the drawing of the comments, in each page's resources.
    static let overlayName = "LabGraderComments"

    /// Keeps the student's PDF as it is and appends to it: the rubric pages
    /// go in front, and each page is widened with the comments drawn over
    /// it. Used when redrawing would lose the report's text.
    static func addToOriginal(report: Data, source: CGPDFDocument, layout: CommentLayout?, rubric: Data) throws -> Data {
        let reader = try PDFReader(data: report)
        let pages = try reader.pages()
        guard pages.count == source.numberOfPages else { throw PDFError.unreadable("page count differs") }
        let writer = PDFUpdateWriter(reader: reader)

        if let layout, !layout.boxes.isEmpty {
            let overlay = try PDFReader(data: drawOverlay(pageCount: pages.count, source: source, layout: layout))
            let overlayPages = try overlay.pages()
            var copied: [Int: Int] = [:]
            for (index, page) in pages.enumerated() where index < overlayPages.count {
                guard let bounds = layout.pageBounds[index] else { continue }
                let overlayPage = overlayPages[index]
                let resources = overlay.resolve(overlayPage.value("Resources")) ?? .dictionary([:])
                let form = writer.add(.stream([
                    "Type": .name("XObject"),
                    "Subtype": .name("Form"),
                    "BBox": rectangle(CGRect(origin: .zero, size: bounds.size)),
                    "Matrix": .array([.int(1), .int(0), .int(0), .int(1), .real(bounds.minX), .real(bounds.minY)]),
                    "Resources": writer.copy(resources, from: overlay, map: &copied),
                ], try overlay.contents(of: overlayPage)))

                var dictionary = page.dictionary
                dictionary["MediaBox"] = rectangle(bounds)
                dictionary["CropBox"] = rectangle(bounds)
                var resourceEntries = reader.resolve(page.value("Resources"))?.dictionary ?? [:]
                var xObjects = reader.resolve(resourceEntries["XObject"])?.dictionary ?? [:]
                var name = overlayName
                var counter = 1
                while xObjects[name] != nil {
                    counter += 1
                    name = "\(overlayName)\(counter)"
                }
                xObjects[name] = form
                resourceEntries["XObject"] = .dictionary(xObjects)
                dictionary["Resources"] = .dictionary(resourceEntries)
                // The student's drawing runs inside q … Q, so whatever it
                // leaves set doesn't move the comments.
                let open = writer.add(.stream([:], Array("q\n".utf8)))
                let close = writer.add(.stream([:], Array("\nQ\nq /\(name) Do Q\n".utf8)))
                dictionary["Contents"] = .array([open] + reader.contentReferences(of: page) + [close])
                writer.set(page.number, .dictionary(dictionary), generation: page.generation)
            }
        }

        // The rubric pages go first in the page tree.
        guard let (treeNumber, treeGeneration) = reader.pagesReference,
              var tree = try reader.object(treeNumber)?.dictionary else { throw PDFError.unreadable("no page tree") }
        let rubricReader = try PDFReader(data: rubric)
        var copied: [Int: Int] = [:]
        var newPages: [PDFObject] = []
        for page in try rubricReader.pages() {
            let resources = writer.copy(rubricReader.resolve(page.value("Resources")) ?? .dictionary([:]),
                                        from: rubricReader, map: &copied)
            let contents = writer.add(.stream([:], try rubricReader.contents(of: page)))
            newPages.append(writer.add(.dictionary([
                "Type": .name("Page"),
                "Parent": .reference(treeNumber, treeGeneration),
                "MediaBox": page.value("MediaBox") ?? rectangle(CGRect(origin: .zero, size: RubricPDF.pageSize)),
                "Resources": resources,
                "Contents": contents,
                "Rotate": .int(0),
            ])))
        }
        let kids = reader.resolve(tree["Kids"])?.array ?? []
        tree["Kids"] = .array(newPages + kids)
        tree["Count"] = .int((reader.resolve(tree["Count"])?.int ?? pages.count) + newPages.count)
        writer.set(treeNumber, .dictionary(tree), generation: treeGeneration)
        return writer.finish()
    }

    /// The comments alone, one page per report page, each the size of the
    /// widened page with its lower-left corner at the origin.
    static func drawOverlay(pageCount: Int, source: CGPDFDocument, layout: CommentLayout) -> Data {
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: nil, nil) else { return Data() }
        for index in 0..<pageCount {
            let bounds = layout.pageBounds[index]
                ?? source.page(at: index + 1)?.getBoxRect(.mediaBox)
                ?? CGRect(origin: .zero, size: RubricPDF.pageSize)
            beginPage(bounds.size, in: context)
            context.translateBy(x: -bounds.minX, y: -bounds.minY)
            CommentDrawing.draw(page: index, layout: layout, in: context)
            context.endPDFPage()
        }
        context.closePDF()
        return data as Data
    }

    static func rectangle(_ rect: CGRect) -> PDFObject {
        .array([rect.minX, rect.minY, rect.maxX, rect.maxY].map { .real(Double($0)) })
    }
}

extension Submission {
    /// This student's feedback PDF: the filled rubric, then the report
    /// with comments.
    @MainActor
    public func feedbackPDF(colorsBySection: Bool) -> FeedbackPDF {
        var layout: CommentLayout?
        if let pdfData, !annotations.isEmpty, let document = PDFDocument(data: pdfData) {
            layout = ReportPages(document: document).layout(for: annotations, colorsBySection: colorsBySection)
        }
        return FeedbackPDF.make(rubric: rubricSheet, report: pdfData, layout: layout)
    }
}
