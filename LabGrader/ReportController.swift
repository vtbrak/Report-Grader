import AppKit
import LabGraderKit
import PDFKit
import SwiftData
import SwiftUI

/// The report being graded in one window: its PDF, the comments placed on
/// it, and every change to those comments. The sidebar, menus, and the PDF
/// view all go through this.
@MainActor
@Observable
final class ReportController {
    @ObservationIgnored var context: ModelContext?
    @ObservationIgnored var history: CourseHistory?

    var colorsBySection = true {
        didSet { if colorsBySection != oldValue { refresh() } }
    }

    private(set) var submission: Submission?
    private(set) var document: PDFDocument?
    private(set) var layout: CommentLayout?
    @ObservationIgnored private var pages: ReportPages?
    @ObservationIgnored private var loadedReportID: UUID?
    /// Where each report was scrolled to when you left it, so going back to
    /// it opens at the same place.
    @ObservationIgnored private var scrollSpots: [UUID: GradingPDFView.ScrollSpot] = [:]
    /// Each report's page sizes and text column, worked out once: reading
    /// every line of a long report takes a noticeable moment.
    @ObservationIgnored private var pagesByReport: [UUID: ReportPages] = [:]
    @ObservationIgnored private var preparing: Set<UUID> = []

    /// The selected comment on the report.
    var selectedID: UUID? {
        didSet { view?.commentsChanged() }
    }

    /// A short tip shown over the report, such as how to place a comment.
    private(set) var hint: String?
    @ObservationIgnored private var hintTask: Task<Void, Never>?

    var pageIndex = 0
    var pageCount = 0

    @ObservationIgnored weak var view: GradingPDFView?

    // MARK: Showing a report

    /// Shows a submission's report, loading its PDF only when it's a
    /// different report from the one already showing.
    func show(_ submission: Submission?) {
        self.submission = submission
        let reportID = submission?.pdfData == nil ? nil : submission?.reportID
        if reportID != loadedReportID || (reportID == nil && document != nil) {
            if let leaving = loadedReportID, let spot = view?.scrollSpot { scrollSpots[leaving] = spot }
            loadedReportID = reportID
            selectedID = nil
            if let data = submission?.pdfData, let document = PDFDocument(data: data) {
                let pages = reportID.flatMap { pagesByReport[$0] } ?? ReportPages(document: document)
                if let reportID { pagesByReport[reportID] = pages }
                self.pages = pages
                self.document = document
            } else {
                pages = nil
                document = nil
            }
            pageCount = document?.pageCount ?? 0
            pageIndex = 0
            // Widen the pages before the view sees the document: a PDF view
            // keeps the page sizes it was given and draws nothing over
            // pages that change size while it's still taking them in.
            applyLayout()
            view?.showDocument(document, at: reportID.flatMap { scrollSpots[$0] })
            return
        }
        refresh()
    }

    /// Works out the page layout of reports likely to be opened next (the
    /// students before and after), in the background, so they open faster.
    func prepare(_ upcoming: [Submission]) {
        for submission in upcoming {
            guard let id = submission.reportID, pagesByReport[id] == nil, !preparing.contains(id),
                  let data = submission.pdfData else { continue }
            preparing.insert(id)
            Task.detached(priority: .utility) {
                let pages = PDFDocument(data: data).map { ReportPages(document: $0) }
                await MainActor.run { [weak self] in
                    self?.preparing.remove(id)
                    if let pages { self?.pagesByReport[id] = pages }
                }
            }
        }
    }

    /// Lays the comments out again and redraws them, after any change.
    func refresh() {
        if applyLayout() { view?.pagesResized() }
        view?.commentsChanged()
    }

    /// Lays the comments out and widens the pages for them. Returns whether
    /// any page changed size.
    @discardableResult
    private func applyLayout() -> Bool {
        guard let submission, let pages, let document else {
            layout = nil
            return false
        }
        let annotations = submission.annotations
        if let selectedID, !annotations.contains(where: { $0.uid == selectedID }) {
            self.selectedID = nil
        }
        let layout = pages.layout(for: annotations, colorsBySection: colorsBySection)
        self.layout = layout

        // Widen the pages for the comment columns.
        var widened = false
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { continue }
            let bounds = layout.pageBounds[index] ?? pages.bounds[index] ?? page.bounds(for: .mediaBox)
            if page.bounds(for: .mediaBox) != bounds {
                page.setBounds(bounds, for: .mediaBox)
                page.setBounds(bounds, for: .cropBox)
                widened = true
            }
        }
        return widened
    }

    var annotations: [Annotation] { submission?.annotations ?? [] }

    func annotation(_ id: UUID?) -> Annotation? {
        guard let id else { return nil }
        return annotations.first { $0.uid == id }
    }

    func pageIndex(of page: PDFPage) -> Int? {
        guard let document else { return nil }
        let index = document.index(for: page)
        return index == NSNotFound ? nil : index
    }

    /// The report page as it was before widening.
    func originalBounds(ofPage index: Int) -> CGRect? { pages?.bounds[index] }

    // MARK: Placing comments

    /// Where a comment dropped on a page goes: the selected text if it was
    /// dropped on it, otherwise the sentence under the pointer, otherwise a
    /// pin on blank space.
    enum Target {
        case text(page: Int, range: NSRange)
        case pin(page: Int, point: CGPoint)
    }

    func target(forDropOn page: PDFPage, at point: CGPoint) -> Target? {
        guard let index = pageIndex(of: page) else { return nil }
        if let selection = view?.currentSelection, selection.pages.contains(page),
           let range = ReportText.range(of: selection, on: page),
           selection.selectionsByLine().contains(where: {
               $0.pages.contains(page) && $0.bounds(for: page).insetBy(dx: -6, dy: -4).contains(point)
           }) {
            return .text(page: index, range: range)
        }
        if let range = ReportText.sentence(on: page, at: point) {
            return .text(page: index, range: range)
        }
        guard let bounds = pages?.bounds[index] else { return nil }
        let inset = CommentLayout.Style.pinRadius
        let clamped = CGPoint(x: min(max(point.x, bounds.minX + inset), bounds.maxX - inset),
                              y: min(max(point.y, bounds.minY + inset), bounds.maxY - inset))
        return .pin(page: index, point: clamped)
    }

    /// The selected text, as a place for a comment.
    var selectionTarget: Target? {
        guard let selection = view?.currentSelection,
              let page = selection.pages.first,
              let index = pageIndex(of: page),
              let range = ReportText.range(of: selection, on: page) else { return nil }
        return .text(page: index, range: range)
    }

    /// The lines a target would highlight, for showing where a drop lands.
    func previewRects(for target: Target) -> (page: Int, rects: [CGRect], pin: CGPoint?) {
        switch target {
        case .text(let page, let range):
            guard let pdfPage = document?.page(at: page),
                  let highlight = ReportText.highlight(on: pdfPage, range: range) else { return (page, [], nil) }
            return (page, highlight.rects.map(\.cgRect), nil)
        case .pin(let page, let point):
            return (page, [], point)
        }
    }

    /// Places a bank comment dropped on the report.
    func place(commentID: UUID, on page: PDFPage, at point: CGPoint) {
        guard let comment = bankComment(commentID), let target = target(forDropOn: page, at: point) else { return }
        add(text: comment.text, from: comment, at: target)
    }

    /// Places a bank comment on the selected text (clicking it in the sidebar).
    func placeOnSelection(_ comment: BankComment) {
        guard document != nil else {
            showHint("Open a student's report to place comments on it.")
            return
        }
        guard let target = selectionTarget else {
            showHint("Select text in the report first, or drag the comment onto the report.")
            return
        }
        add(text: comment.text, from: comment, at: target)
    }

    /// Adds a comment to the report. Returns it, or nil if the target
    /// couldn't be highlighted.
    @discardableResult
    func add(text: String, from comment: BankComment?, at target: Target) -> Annotation? {
        guard let submission, let context, let document else { return nil }
        let annotation: Annotation
        switch target {
        case .text(let pageIndex, let range):
            guard let page = document.page(at: pageIndex),
                  let highlight = ReportText.highlight(on: page, range: range) else { return nil }
            annotation = Annotation(pageIndex: pageIndex, highlightRects: highlight.rects,
                                    quotedText: highlight.quoted, text: text)
            annotation.textRange = range
        case .pin(let pageIndex, let point):
            annotation = Annotation(pageIndex: pageIndex, text: text)
            annotation.pin = point
        }
        history.perform("Add Comment", scope: .report(of: submission)) {
            context.insert(annotation)
            // Link from the submission's side too, so views showing its
            // comments update now rather than after the next save.
            annotation.submission = submission
            submission.annotations.append(annotation)
            annotation.bankComment = comment
            if submission.status == .notStarted { submission.status = .inProgress }
        }
        view?.clearSelection()
        selectedID = annotation.uid
        refresh()
        return annotation
    }

    private func bankComment(_ id: UUID) -> BankComment? {
        guard let context else { return nil }
        return try? context.fetch(FetchDescriptor<BankComment>(predicate: #Predicate { $0.uid == id })).first
    }

    // MARK: Changing placed comments

    func setText(_ text: String, of id: UUID) {
        guard let annotation = annotation(id), annotation.text != text else { return }
        history.perform("Edit Comment", scope: .report(of: annotation.submission)) { annotation.text = text }
        refresh()
    }

    /// Sets the note written under a placed comment. An empty note removes it.
    func setNote(_ note: String, of id: UUID) {
        guard let annotation = annotation(id) else { return }
        let note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard annotation.note != note else { return }
        let name = note.isEmpty ? "Remove Note" : annotation.note.isEmpty ? "Add Note" : "Edit Note"
        history.perform(name, scope: .report(of: annotation.submission)) { annotation.note = note }
        refresh()
    }

    func delete(_ id: UUID) {
        guard let submission, let annotation = annotation(id) else { return }
        history.perform("Delete Comment", scope: .report(of: submission)) {
            submission.annotations.removeAll { $0.uid == id }
            context?.delete(annotation)
        }
        if selectedID == id { selectedID = nil }
        refresh()
    }

    func deleteSelected() {
        if let selectedID { delete(selectedID) }
    }

    /// Records the start of a drag (a highlight handle or a pin) as one undo step.
    func beginMoving(_ id: UUID, highlight: Bool) {
        history?.record(highlight ? "Adjust Highlight" : "Move Comment", scope: .report(of: submission))
    }

    enum Handle { case start, end }

    /// Moves one end of a highlight to the character under a point.
    func moveHandle(_ handle: Handle, of id: UUID, to point: CGPoint) {
        guard let annotation = annotation(id), let range = annotation.textRange,
              let page = document?.page(at: annotation.pageIndex),
              let index = ReportText.characterIndex(on: page, at: point) else { return }
        var newRange: NSRange
        switch handle {
        case .start:
            let end = NSMaxRange(range)
            let start = min(index, end - 1)
            newRange = NSRange(location: start, length: end - start)
        case .end:
            let end = max(index + 1, range.location + 1)
            newRange = NSRange(location: range.location, length: end - range.location)
        }
        newRange = ReportText.wholeWords(newRange, on: page)
        guard newRange != range, let highlight = ReportText.highlight(on: page, range: newRange) else { return }
        annotation.textRange = newRange
        annotation.highlightRects = highlight.rects
        annotation.quotedText = highlight.quoted
        refresh()
    }

    func movePin(of id: UUID, to point: CGPoint) {
        guard let annotation = annotation(id), annotation.isPinned,
              let bounds = pages?.bounds[annotation.pageIndex] else { return }
        let inset = CommentLayout.Style.pinRadius
        annotation.pin = CGPoint(x: min(max(point.x, bounds.minX + inset), bounds.maxX - inset),
                                 y: min(max(point.y, bounds.minY + inset), bounds.maxY - inset))
        refresh()
    }

    // MARK: Editing text

    /// Opens the editor for a placed comment.
    func edit(_ id: UUID) {
        selectedID = id
        view?.showEditor(for: id)
    }

    /// Opens the note editor under a placed comment.
    func editNote(_ id: UUID) {
        selectedID = id
        view?.showNoteEditor(for: id)
    }

    /// Starts a typed comment where the report was double-clicked: on the
    /// sentence there, or as a pin on blank space (the same place a dropped
    /// comment would go).
    func startOwnComment(on page: PDFPage, at point: CGPoint) {
        guard let view, let target = target(forDropOn: page, at: point) else { return }
        view.showNewCommentEditor(at: target)
    }

    /// Starts a comment written just for this student, on the selected text
    /// or as a pin on the page in view.
    func startOwnComment() {
        guard let view, document != nil else {
            showHint("Open a student's report to add a comment to it.")
            return
        }
        let target = selectionTarget ?? view.centerPinTarget()
        guard let target else { return }
        view.showNewCommentEditor(at: target)
    }

    // MARK: Zoom and pages

    func zoomIn() { view?.zoomIn(nil) }
    func zoomOut() { view?.zoomOut(nil) }
    func zoomToFit() { view?.autoScales = true }

    func showHint(_ text: String) {
        hint = text
        hintTask?.cancel()
        hintTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            self?.hint = nil
        }
    }
}

extension PageRect {
    var cgRect: CGRect { CGRect(x: x, y: y, width: width, height: height) }
}

extension Optional where Wrapped == CourseHistory {
    func record(_ name: String) { self?.record(name) }
}

extension EnvironmentValues {
    @Entry var reportController: ReportController? = nil
}

/// Dragging a bank comment from the sidebar onto a report.
enum CommentDrag {
    static let type = NSPasteboard.PasteboardType("app.labgrader.bank-comment")

    static func provider(for comment: BankComment) -> NSItemProvider {
        let provider = NSItemProvider()
        let id = comment.uid.uuidString
        provider.registerDataRepresentation(forTypeIdentifier: type.rawValue, visibility: .ownProcess) { done in
            done(Data(id.utf8), nil)
            return nil
        }
        provider.suggestedName = comment.title
        return provider
    }

    static func commentID(from pasteboard: NSPasteboard) -> UUID? {
        guard let data = pasteboard.data(forType: type) else { return nil }
        return UUID(uuidString: String(decoding: data, as: UTF8.self))
    }
}
