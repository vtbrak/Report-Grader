import Foundation
import NaturalLanguage
import PDFKit

/// Finds text on a report page: the sentence under the pointer, the
/// rectangles to highlight for a range of characters, and so on.
///
/// Ranges are in the page's own text (`PDFPage.string`), so they stay
/// valid as long as the PDF doesn't change.
public enum ReportText {
    /// The longest sentence that's highlighted whole. Anything longer (such
    /// as a table read as one run-on line) highlights just the line instead.
    static let longestSentence = 600

    /// The character under a point on the page, or nil over blank space.
    public static func characterIndex(on page: PDFPage, at point: CGPoint) -> Int? {
        let index = page.characterIndex(at: point)
        guard index >= 0, index != NSNotFound, index < (page.string as NSString?)?.length ?? 0 else { return nil }
        return index
    }

    /// The sentence that contains a character, without surrounding spaces.
    public static func sentence(on page: PDFPage, containing index: Int) -> NSRange? {
        guard let text = page.string as NSString?, index >= 0, index < text.length else { return nil }
        let paragraph = paragraphRange(in: text, containing: index, page: page)
        let flowing = (text.substring(with: paragraph) as String)
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")

        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = flowing
        let offset = index - paragraph.location
        var found: NSRange?
        tokenizer.enumerateTokens(in: flowing.startIndex..<flowing.endIndex) { range, _ in
            let local = NSRange(range, in: flowing)
            if NSLocationInRange(offset, local) || (found == nil && local.location > offset) {
                found = local
                return false
            }
            return true
        }
        guard var range = found else { return nil }
        range.location += paragraph.location
        range = trimmed(range, in: text)
        if range.length > longestSentence {
            return line(on: page, containing: index)
        }
        return range.length > 0 ? range : nil
    }

    /// The sentence under a point, or nil over blank space.
    public static func sentence(on page: PDFPage, at point: CGPoint) -> NSRange? {
        characterIndex(on: page, at: point).flatMap { sentence(on: page, containing: $0) }
    }

    /// The text line that contains a character.
    public static func line(on page: PDFPage, containing index: Int) -> NSRange? {
        guard let text = page.string as NSString?, index < text.length else { return nil }
        let range = trimmed(text.lineRange(for: NSRange(location: index, length: 0)), in: text)
        return range.length > 0 ? range : nil
    }

    /// A range widened to whole words, so a highlight handle never stops
    /// partway through a word.
    public static func wholeWords(_ range: NSRange, on page: PDFPage) -> NSRange {
        guard let text = page.string as NSString?, range.length > 0, NSMaxRange(range) <= text.length else { return range }
        func isWordCharacter(_ position: Int) -> Bool {
            guard let scalar = Unicode.Scalar(text.character(at: position)) else { return false }
            return !CharacterSet.whitespacesAndNewlines.contains(scalar)
        }
        var start = range.location
        while start > 0, isWordCharacter(start), isWordCharacter(start - 1) { start -= 1 }
        var end = NSMaxRange(range)
        while end < text.length, isWordCharacter(end - 1), isWordCharacter(end) { end += 1 }
        return NSRange(location: start, length: end - start)
    }

    /// What to draw for a highlight: one rectangle per line, and the words.
    public static func highlight(on page: PDFPage, range: NSRange) -> (rects: [PageRect], quoted: String)? {
        guard let text = page.string as NSString?, range.length > 0,
              NSMaxRange(range) <= text.length,
              let selection = page.selection(for: range) else { return nil }
        let rects = selection.selectionsByLine()
            .map { $0.bounds(for: page) }
            .filter { $0.width > 0.5 && $0.height > 0.5 }
            .map { PageRect(x: $0.minX, y: $0.minY, width: $0.width, height: $0.height) }
        guard !rects.isEmpty else { return nil }
        let quoted = text.substring(with: range)
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespaces)
        return (rects, quoted)
    }

    /// The part of a selection that's on one page, as a range.
    public static func range(of selection: PDFSelection, on page: PDFPage) -> NSRange? {
        guard let text = page.string as NSString? else { return nil }
        var union: NSRange?
        for index in 0..<selection.numberOfTextRanges(on: page) {
            let part = selection.range(at: index, on: page)
            guard part.location != NSNotFound, part.length > 0 else { continue }
            union = union.map { NSUnionRange($0, part) } ?? part
        }
        guard let union else { return nil }
        let range = trimmed(NSIntersectionRange(union, NSRange(location: 0, length: text.length)), in: text)
        return range.length > 0 ? range : nil
    }

    /// Whether a page has text that can be highlighted. Scanned pages don't.
    public static func hasText(_ document: PDFDocument) -> Bool {
        (0..<document.pageCount).contains { index in
            !(document.page(at: index)?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    // MARK: Paragraphs

    /// The paragraph around a character. Lines in PDF text all end in a
    /// line break, so a break only ends a paragraph after a line that
    /// stops short: one with room left for the next line's first word.
    /// (A full line stops short too, but only because that word didn't fit.)
    static func paragraphRange(in text: NSString, containing index: Int, page: PDFPage) -> NSRange {
        let rightEdge = textRightEdge(of: page)
        func isSpace(_ position: Int) -> Bool {
            CharacterSet.whitespacesAndNewlines.contains(Unicode.Scalar(text.character(at: position)) ?? " ")
        }
        func endsParagraph(lineBreakAt position: Int) -> Bool {
            guard position > 0 else { return true }
            var last = position - 1
            while last > 0, isSpace(last) { last -= 1 }
            // A one-character selection, not `characterBounds(at:)`, which
            // gives wrong positions in some reports (Lab 3a).
            guard let character = page.selection(for: NSRange(location: last, length: 1)) else { return true }
            let bounds = character.bounds(for: page)
            guard !bounds.isEmpty else { return true }
            let room = rightEdge - bounds.maxX
            if room < 8 { return false }
            // The next line's first word, and how wide it is.
            var wordStart = position + 1
            while wordStart < text.length, isSpace(wordStart) { wordStart += 1 }
            var wordEnd = wordStart
            while wordEnd < text.length, !isSpace(wordEnd) { wordEnd += 1 }
            guard wordEnd > wordStart,
                  let word = page.selection(for: NSRange(location: wordStart, length: wordEnd - wordStart)) else {
                return room > 36
            }
            let width = word.bounds(for: page).width
            // Plus a space before it.
            return room > width + max(3, bounds.height * 0.3)
        }
        func isBreak(_ position: Int) -> Bool {
            let character = text.character(at: position)
            return character == 10 || character == 13
        }

        var start = index
        while start > 0 {
            if isBreak(start - 1), endsParagraph(lineBreakAt: start - 1) { break }
            start -= 1
        }
        var end = index
        while end < text.length {
            if isBreak(end), endsParagraph(lineBreakAt: end) { break }
            end += 1
        }
        return NSRange(location: start, length: end - start)
    }

    /// Where full lines of text end in this page's report. It's measured
    /// over the whole report, so a page with a wide title or a table
    /// doesn't throw it off, and remembered for each report.
    static func textRightEdge(of page: PDFPage) -> CGFloat {
        guard let document = page.document else { return rightEdge(ofLinesIn: [page]) ?? page.bounds(for: .mediaBox).maxX }
        edgeLock.lock()
        defer { edgeLock.unlock() }
        if let known = rightEdges.object(forKey: document) { return CGFloat(known.doubleValue) }
        let pages = (0..<document.pageCount).compactMap { document.page(at: $0) }
        let edge = rightEdge(ofLinesIn: pages) ?? page.bounds(for: .mediaBox).maxX
        rightEdges.setObject(NSNumber(value: Double(edge)), forKey: document)
        return edge
    }

    nonisolated(unsafe) private static let rightEdges = NSMapTable<PDFDocument, NSNumber>.weakToStrongObjects()
    private static let edgeLock = NSLock()

    private static func rightEdge(ofLinesIn pages: [PDFPage]) -> CGFloat? {
        var edges: [CGFloat] = []
        for page in pages {
            guard let selection = page.selection(for: page.bounds(for: .mediaBox)) else { continue }
            for line in selection.selectionsByLine() {
                let rect = line.bounds(for: page)
                if rect.width > 20 { edges.append(rect.maxX) }
            }
        }
        guard !edges.isEmpty else { return nil }
        edges.sort()
        // Most lines in a paragraph run to the margin; use a high percentile
        // so a stray wide line (a table, a URL) doesn't set the edge.
        return edges[min(edges.count - 1, Int(Double(edges.count) * 0.9))]
    }

    static func trimmed(_ range: NSRange, in text: NSString) -> NSRange {
        var start = range.location
        var end = NSMaxRange(range)
        let skip = CharacterSet.whitespacesAndNewlines
        while start < end, let scalar = Unicode.Scalar(text.character(at: start)), skip.contains(scalar) { start += 1 }
        while end > start, let scalar = Unicode.Scalar(text.character(at: end - 1)), skip.contains(scalar) { end -= 1 }
        return NSRange(location: start, length: end - start)
    }
}
