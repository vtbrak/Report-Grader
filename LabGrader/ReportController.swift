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

    // Comparing a resubmission with its draft.

    /// Marks what changed since the draft on a resubmission.
    var showsChanges = UserDefaults.standard.bool(forKey: "showsChanges") {
        didSet {
            UserDefaults.standard.set(showsChanges, forKey: "showsChanges")
            changeIndex = nil
            updateComparison()
            view?.commentsChanged()
        }
    }
    /// Outlines where the draft's comments were on a resubmission.
    var showsDraftComments = UserDefaults.standard.bool(forKey: "showsDraftComments") {
        didSet {
            UserDefaults.standard.set(showsDraftComments, forKey: "showsDraftComments")
            updateComparison()
            view?.commentsChanged()
        }
    }
    /// The comparison for the resubmission showing, once it's worked out.
    private(set) var comparison: ResubmissionComparison?
    /// Why the resubmission showing can't be compared, if it can't.
    private(set) var comparisonProblem: String?
    private(set) var isComparing = false
    /// The change last stepped to with the next and previous change buttons.
    private(set) var changeIndex: Int? {
        didSet { if changeIndex != oldValue { view?.commentsChanged() } }
    }
    @ObservationIgnored private var comparisons: [String: Result<ResubmissionComparison, ResubmissionComparison.Problem>] = [:]
    @ObservationIgnored private var comparing: Set<String> = []

    /// The find bar over the report: whether it's open, what's typed, the
    /// matches in the report showing, and the one stepped to.
    var isFinding = false
    var findText = ""
    var findMatches: [ReportSearch.Match] = []
    var findIndex: Int?
    /// Goes up to put the cursor in the find field.
    var findFocusRequest = 0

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
            changeIndex = nil
            updateComparison()
            if isFinding { updateFind(jump: false) }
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
        updateComparison()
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

    /// Where the report's lines of text start and end, across the page.
    var textColumn: ClosedRange<CGFloat>? { pages?.textColumn }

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

// MARK: - Comparing with the draft

extension ReportController {
    /// Whether the report showing is a resubmission that can be compared
    /// with its draft.
    var canCompare: Bool { submission?.canCompareWithDraft == true }

    /// Identifies a comparison: both reports, and the comments on the draft.
    private func comparisonKey(for submission: Submission) -> String? {
        guard submission.canCompareWithDraft, let draft = submission.draft,
              let draftID = draft.reportID, let reportID = submission.reportID else { return nil }
        var hasher = Hasher()
        for input in draft.commentInputs { hasher.combine(input) }
        return "\(draftID)-\(reportID)-\(hasher.finalize())"
    }

    /// Shows the comparison for the report showing, working it out in the
    /// background the first time. Only done while changes or draft
    /// comments are shown.
    func updateComparison() {
        guard let submission, showsChanges || showsDraftComments, let key = comparisonKey(for: submission) else {
            if comparison != nil { comparison = nil }
            if comparisonProblem != nil { comparisonProblem = nil }
            if isComparing { isComparing = false }
            return
        }
        if let known = comparisons[key] {
            show(known)
            return
        }
        comparison = nil
        comparisonProblem = nil
        isComparing = true
        guard !comparing.contains(key) else { return }
        Task {
            let result = await self.comparison(for: submission)
            guard let current = self.submission, self.comparisonKey(for: current) == key, let result else { return }
            self.isComparing = false
            self.show(result)
        }
    }

    private func show(_ result: Result<ResubmissionComparison, ResubmissionComparison.Problem>) {
        isComparing = false
        switch result {
        case .success(let comparison):
            self.comparison = comparison
            comparisonProblem = nil
        case .failure(let problem):
            comparison = nil
            comparisonProblem = problem.message
        }
        view?.commentsChanged()
    }

    /// A resubmission compared with its draft, worked out off the main
    /// thread and kept for next time. Nil if it has no draft report.
    func comparison(for submission: Submission) async -> Result<ResubmissionComparison, ResubmissionComparison.Problem>? {
        guard let key = comparisonKey(for: submission), let draft = submission.draft,
              let draftData = draft.pdfData, let reportData = submission.pdfData else { return nil }
        if let known = comparisons[key] { return known }
        let inputs = draft.commentInputs
        comparing.insert(key)
        let result = await Task.detached(priority: .userInitiated) {
            ResubmissionComparison.compare(draft: draftData, resubmission: reportData, comments: inputs)
        }.value
        comparing.remove(key)
        comparisons[key] = result
        return result
    }

    // MARK: Stepping through changes

    var changeCount: Int { comparison?.stops.count ?? 0 }

    /// Scrolls to the next change (1) or the previous one (-1), starting
    /// from the part of the report in view.
    func goToChange(_ step: Int) {
        guard showsChanges, let stops = comparison?.stops, !stops.isEmpty else { return }
        let index: Int
        if let changeIndex {
            index = min(max(changeIndex + step, 0), stops.count - 1)
        } else if let spot = view?.scrollSpot {
            // The first change below the top of the view, or the last above it.
            let below = stops.firstIndex { $0.page > spot.pageIndex
                || ($0.page == spot.pageIndex && $0.rect.y + $0.rect.height <= spot.pointOnPage.y + 1) }
            index = step > 0 ? (below ?? stops.count - 1) : max((below ?? stops.count) - 1, 0)
        } else {
            index = step > 0 ? 0 : stops.count - 1
        }
        changeIndex = index
        view?.reveal(stops[index].rect.cgRect, onPage: stops[index].page)
    }

    // MARK: Copying draft comments

    /// Copies the draft's comments onto a resubmission (the one showing,
    /// by default), and says what was done.
    func copyDraftComments(to target: Submission? = nil) {
        guard let submission = target ?? submission, submission.canCompareWithDraft else { return }
        guard !submission.draftCommentsToCopy.isEmpty else {
            showHint(submission.draft?.annotations.isEmpty == false
                     ? "The draft's comments are already on this resubmission."
                     : "The draft has no comments to copy.")
            return
        }
        Task {
            guard let result = await comparison(for: submission) else { return }
            switch result {
            case .failure(let problem):
                showHint("Couldn’t copy the draft comments. \(problem.message)")
            case .success(let comparison):
                let copied = history.perform("Copy Draft Comments", scope: .report(of: submission)) {
                    submission.copyDraftComments(using: comparison)
                }
                if submission === self.submission { refresh() }
                showHint(copied.copied == 0
                         ? "No draft comments could be placed."
                         : "Copied \(copied.copied) draft \(copied.copied == 1 ? "comment" : "comments"): \(copied.breakdown).")
            }
        }
    }
}

extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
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

// MARK: - Finding text in the report

extension ReportController {
    /// Opens the find bar, or puts the cursor back in it.
    func showFind() {
        isFinding = true
        findFocusRequest += 1
        updateFind(jump: false)
    }

    func closeFind() {
        isFinding = false
        findMatches = []
        findIndex = nil
        view?.showFindMatches([], current: nil)
    }

    /// The text typed in the find bar changed.
    func findTextChanged(_ text: String) {
        findText = text
        updateFind(jump: true)
    }

    /// Moves to the next (1) or previous (-1) match, going round at the ends.
    func findNext(_ step: Int) {
        if !isFinding { showFind() }
        guard !findMatches.isEmpty else { return }
        let count = findMatches.count
        findIndex = findIndex.map { (($0 + step) % count + count) % count } ?? (step > 0 ? 0 : count - 1)
        showFindResults(reveal: true)
    }

    /// Searches the report showing. With `jump`, goes to the first match
    /// from where the report is scrolled to.
    func updateFind(jump: Bool) {
        guard isFinding, let document else {
            findMatches = []
            findIndex = nil
            view?.showFindMatches([], current: nil)
            return
        }
        findMatches = ReportSearch.matches(of: findText, in: document)
        findIndex = nil
        if jump, !findMatches.isEmpty {
            let top = view?.scrollSpot?.pageIndex ?? 0
            findIndex = findMatches.firstIndex { $0.page >= top } ?? 0
        }
        showFindResults(reveal: jump)
    }

    private func showFindResults(reveal: Bool) {
        guard let document else { return }
        let selections = findMatches.map { document.page(at: $0.page)?.selection(for: $0.range) }
        view?.showFindMatches(selections.compactMap { $0 }, current: findIndex.flatMap { selections[safe: $0] ?? nil })
        if reveal, let index = findIndex, let match = findMatches[safe: index],
           let page = document.page(at: match.page), let selection = selections[index] {
            view?.reveal(selection.bounds(for: page), onPage: match.page)
        }
    }

    /// "3 of 12", or why there's nothing to step through.
    var findStatus: String {
        if findText.trimmingCharacters(in: .whitespaces).isEmpty { return "" }
        if findMatches.isEmpty { return "Not found" }
        if let findIndex { return "\(findIndex + 1) of \(findMatches.count)" }
        return findMatches.count == 1 ? "1 match" : "\(findMatches.count) matches"
    }
}
