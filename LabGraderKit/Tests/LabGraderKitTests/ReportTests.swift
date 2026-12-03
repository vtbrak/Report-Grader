import CoreGraphics
import Foundation
import PDFKit
import Testing
@testable import LabGraderKit

@Suite("Finding text in a report")
struct ReportTextTests {
    func firstPage() throws -> PDFPage {
        let document = try #require(PDFDocument(url: SampleFiles.practiceReport))
        return try #require(document.page(at: 0))
    }

    @Test(.enabled(if: SampleFiles.exists(SampleFiles.practiceReport)))
    func sentenceUnderPointerRunsAcrossLines() throws {
        let page = try firstPage()
        // A word in the first line under "Introduction".
        let range = try #require(ReportText.sentence(on: page, at: CGPoint(x: 200, y: 625)))
        let text = (page.string! as NSString).substring(with: range)
        #expect(text.hasPrefix("In this experiment, the change response"))
        #expect(text.hasSuffix("in the mitochondria."))
        #expect(!text.contains("Introduction"))

        let highlight = try #require(ReportText.highlight(on: page, range: range))
        #expect(highlight.rects.count == 2)
        #expect(highlight.quoted.contains("enzyme kinetics"))   // the line break became a space
    }

    /// Lab 3a's first page has a large title that runs wider than the body
    /// text; it mustn't make every body line look like a paragraph's end.
    @Test(.enabled(if: SampleFiles.exists(SampleFiles.practiceReportA)))
    func sentenceUnderWideTitleRunsAcrossLines() throws {
        let document = try #require(PDFDocument(url: SampleFiles.practiceReportA))
        let page = try #require(document.page(at: 0))
        let text = try #require(page.string as NSString?)
        let word = text.range(of: "this process for eukaryotes")
        #expect(word.location != NSNotFound)
        let range = try #require(ReportText.sentence(on: page, containing: word.location + 5))
        let sentence = text.substring(with: range).replacingOccurrences(of: "\n", with: " ")
        #expect(sentence.hasPrefix("Mitochondria represent an important piece"))
        #expect(sentence.hasSuffix("tissue damage."))
    }

    @Test(.enabled(if: SampleFiles.exists(SampleFiles.practiceReport)))
    func headingIsItsOwnSentence() throws {
        let page = try firstPage()
        let range = try #require(ReportText.sentence(on: page, at: CGPoint(x: 100, y: 647)))
        #expect((page.string! as NSString).substring(with: range) == "Introduction")
    }

    @Test(.enabled(if: SampleFiles.exists(SampleFiles.practiceReport)))
    func blankMarginHasNoSentence() throws {
        let page = try firstPage()
        #expect(ReportText.sentence(on: page, at: CGPoint(x: 580, y: 600)) == nil)
    }

    @Test(.enabled(if: SampleFiles.exists(SampleFiles.practiceReport)))
    func reportPagesFindTheTextColumn() throws {
        let document = try #require(PDFDocument(url: SampleFiles.practiceReport))
        #expect(ReportText.hasText(document))
        let pages = ReportPages(document: document)
        #expect(pages.bounds.count == 4)
        #expect(abs(pages.textColumn.lowerBound - 72) < 2)
        #expect(pages.textColumn.upperBound > 520 && pages.textColumn.upperBound < 545)
    }

    @Test func d2lPrefix() {
        #expect(D2LFileName.prefix(of: "2207450-4017958 - Gino Ocotpus - Nov 17, 2026 849 PM - LAB 3 - Final Report.pdf")
                == "2207450-4017958")
        #expect(D2LFileName.prefix(of: "Lab 3b.pdf") == "")
    }
}

@Suite("Placing comment boxes")
struct CommentLayoutTests {
    let page = CGRect(x: 0, y: 0, width: 612, height: 792)
    let column: ClosedRange<CGFloat> = 72...540

    func item(_ y: CGFloat, x: CGFloat = 100, width: CGFloat = 300, page: Int = 0,
              text: String = "Include units in your paper") -> CommentLayout.Item {
        CommentLayout.Item(id: UUID(), pageIndex: page, highlight: [CGRect(x: x, y: y, width: width, height: 13)],
                           text: text)
    }

    @Test func boxSitsLevelWithItsLineNextToTheText() throws {
        let one = item(600, x: 240, width: 300)
        let layout = CommentLayout(items: [one], pages: [0: page, 1: page], textColumn: column)
        let box = try #require(layout.boxes[one.id])
        #expect(box.side == .right)
        #expect(box.rect.maxY == 613)                              // top of box = top of line
        #expect(box.rect.minX == 540 + CommentLayout.Style.columnGap)
        // Widened only as much as needed, and every page the same.
        let width = 540 + CommentLayout.Style.columnGap + CommentLayout.Style.columnWidth + CommentLayout.Style.outerMargin
        #expect(layout.pageBounds[0]?.width == width)
        #expect(layout.pageBounds[1]?.width == width)
        #expect(layout.pageBounds[0]?.minX == 0)
        #expect(box.connector.first == CGPoint(x: 540, y: 606.5))
        #expect(box.connector.last?.x == box.rect.minX)
    }

    @Test func noCommentsLeavesPagesAlone() {
        let layout = CommentLayout(items: [], pages: [0: page], textColumn: column)
        #expect(layout.pageBounds[0] == page)
    }

    @Test func textNearTheLeftEdgeGetsALeftBox() throws {
        let one = item(500, x: 72, width: 60)
        let layout = CommentLayout(items: [one], pages: [0: page], textColumn: column)
        let box = try #require(layout.boxes[one.id])
        #expect(box.side == .left)
        #expect(box.rect.maxX == 72 - CommentLayout.Style.columnGap)
        #expect((layout.pageBounds[0]?.minX ?? 0) < 0)
        #expect(layout.pageBounds[0]?.maxX == 612)
    }

    @Test func crowdedBoxesMoveApartAsLittleAsPossible() {
        // Two boxes that both want the same place share the difference.
        let positions = CommentLayout.spread(wanted: [100, 100], heights: [30, 30], spacing: 4, limit: 700)
        #expect(positions == [83, 117])
        // Boxes that don't touch stay put.
        #expect(CommentLayout.spread(wanted: [10, 200], heights: [30, 30], spacing: 4, limit: 700) == [10, 200])
        // Near the bottom they're pushed up to fit, keeping their order.
        #expect(CommentLayout.spread(wanted: [690, 690], heights: [30, 30], spacing: 4, limit: 700) == [636, 670])
    }

    @Test func boxesOnOnePageNeverOverlap() {
        let items = (0..<8).map { item(500 - CGFloat($0) * 4, text: String(repeating: "Explain the trend. ", count: $0 + 1)) }
        let layout = CommentLayout(items: items, pages: [0: page], textColumn: column)
        let boxes = layout.boxes(onPage: 0)
        #expect(boxes.count == 8)
        for (upper, lower) in zip(boxes, boxes.dropFirst()) where upper.side == lower.side {
            #expect(upper.rect.minY >= lower.rect.maxY + CommentLayout.Style.boxSpacing - 0.01)
        }
        #expect(boxes.allSatisfy { $0.rect.minY >= CommentLayout.Style.pageInset - 0.01 })
    }

    @Test func overflowingColumnSpillsToTheOtherSide() {
        let long = String(repeating: "This needs a clearer explanation of the method. ", count: 6)
        let items = (0..<9).map { item(700 - CGFloat($0) * 60, text: long) }
        let layout = CommentLayout(items: items, pages: [0: page], textColumn: column)
        let sides = Set(layout.boxes.values.map(\.side))
        #expect(sides == [.left, .right])
    }

    @Test func noteMakesTheBoxTallerAndKeepsItsPlace() throws {
        let plain = item(600, x: 240)
        var noted = plain
        noted.note = "See the example in the lab manual, page 4."
        let before = try #require(CommentLayout(items: [plain], pages: [0: page], textColumn: column).boxes[plain.id])
        let after = try #require(CommentLayout(items: [noted], pages: [0: page], textColumn: column).boxes[noted.id])
        #expect(after.rect.height > before.rect.height)
        #expect(after.rect.maxY == before.rect.maxY)                // still level with its line
        // Spaces alone aren't a note.
        noted.note = "  \n "
        #expect(CommentLayout.boxSize(for: noted.text, note: noted.note, fontSize: 8.5)
                == CommentLayout.boxSize(for: noted.text, fontSize: 8.5))
    }

    @Test func pinnedCommentConnectsFromThePin() throws {
        let pin = CommentLayout.Item(id: UUID(), pageIndex: 0, highlight: [], pin: CGPoint(x: 500, y: 300),
                                     text: "Where is Figure 2?")
        let layout = CommentLayout(items: [pin], pages: [0: page], textColumn: column)
        let box = try #require(layout.boxes[pin.id])
        #expect(box.side == .right)
        #expect(box.connector.first == CGPoint(x: 500, y: 300))
    }
}

@Suite("Drawing comments")
struct CommentDrawingTests {
    /// Draws a commented page into a new PDF and reads it back: the
    /// report's text and the comment are both there.
    @Test(.enabled(if: SampleFiles.exists(SampleFiles.practiceReportA)))
    func commentedPageKeepsTextAndShowsComment() throws {
        let document = try #require(PDFDocument(url: SampleFiles.practiceReportA))
        let page = try #require(document.page(at: 0))
        let pages = ReportPages(document: document)
        let title = try #require(page.selection(for: page.bounds(for: .mediaBox))?.selectionsByLine().first)
        let item = CommentLayout.Item(id: UUID(), pageIndex: 0, highlight: [title.bounds(for: page)],
                                      text: "State the purpose of the experiment more clearly.",
                                      note: "Start with the question you tested.", colorIndex: 1)
        let layout = CommentLayout(items: [item], pages: pages.bounds, textColumn: pages.textColumn)
        var bounds = try #require(layout.pageBounds[0])

        let data = NSMutableData()
        let consumer = try #require(CGDataConsumer(data: data as CFMutableData))
        let context = try #require(CGContext(consumer: consumer, mediaBox: &bounds, nil))
        context.beginPDFPage([kCGPDFContextMediaBox: NSData(bytes: &bounds, length: MemoryLayout<CGRect>.size)] as CFDictionary)
        page.draw(with: .mediaBox, to: context)
        CommentDrawing.draw(page: 0, layout: layout, in: context)
        context.endPDFPage()
        context.closePDF()

        let output = try #require(PDFDocument(data: data as Data))
        let text = try #require(output.page(at: 0)?.string)
        #expect(text.contains("Succinate"))
        #expect(text.replacingOccurrences(of: "\n", with: " ").contains("purpose of the experiment"))
        #expect(text.replacingOccurrences(of: "\n", with: " ").contains("question you tested"))
        #expect(bounds.width > 612)
    }
}

@Suite("Adjusting a highlight")
struct HighlightHandleTests {
    @Test(.enabled(if: SampleFiles.exists(SampleFiles.practiceReportA)))
    func handlesSnapToWholeWords() throws {
        let document = try #require(PDFDocument(url: SampleFiles.practiceReportA))
        let page = try #require(document.page(at: 0))
        let text = try #require(page.string as NSString?)
        let phrase = text.range(of: "the electron transport chain")
        #expect(phrase.location != NSNotFound)
        // From partway into "electron" to partway into "transport".
        let partial = NSRange(location: phrase.location + 7, length: 12)
        let snapped = ReportText.wholeWords(partial, on: page)
        #expect(text.substring(with: snapped) == "electron transport")
        // Whole words are left alone.
        let whole = text.range(of: "electron")
        #expect(ReportText.wholeWords(whole, on: page) == whole)
    }
}
