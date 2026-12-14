import AppKit
import LabGraderKit
import PDFKit
import SwiftUI

/// The student's report, with comments beside the text.
struct ReportViewer: NSViewRepresentable {
    var controller: ReportController

    func makeNSView(context: Context) -> GradingPDFView {
        let view = GradingPDFView(controller: controller)
        controller.view = view
        view.showDocument(controller.document)
        return view
    }

    func updateNSView(_ view: GradingPDFView, context: Context) {
        if controller.view !== view { controller.view = view }
    }

    static func dismantleNSView(_ view: GradingPDFView, coordinator: ()) {
        view.tearDown()
    }
}

/// A PDF view that takes comments dropped from the sidebar and draws the
/// placed comments in a layer above the pages.
final class GradingPDFView: PDFView {
    let controller: ReportController
    let overlay: CommentOverlayView
    private var observers: [NSObjectProtocol] = []
    private var clickMonitor: Any?
    private var popover: NSPopover?
    /// Shown by selected text: writes a comment for this student on it.
    /// A filled button, so it stays readable on top of the report's text.
    private lazy var selectionButton: NSView = NSHostingView(rootView:
        Button { [weak self] in self?.controller.startOwnComment() } label: {
            Label("Add Comment", systemImage: "plus.bubble")
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.small)
        .help("Write a comment for this student on the selected text (⌥⌘M)")
        .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
        .padding(3))

    init(controller: ReportController) {
        self.controller = controller
        overlay = CommentOverlayView()
        super.init(frame: .zero)
        overlay.pdfView = self
        displayMode = .singlePageContinuous
        displaysPageBreaks = true
        autoScales = true
        backgroundColor = .underPageBackgroundColor
        registerForDraggedTypes([CommentDrag.type])

        overlay.frame = bounds
        overlay.autoresizingMask = [.width, .height]
        addSubview(overlay)

        selectionButton.isHidden = true
        addSubview(selectionButton)

        let center = NotificationCenter.default
        // Visible pages change after a new report is laid out, which PDFKit
        // finishes later; until then there are no pages to draw comments on.
        for name in [Notification.Name.PDFViewScaleChanged, .PDFViewDocumentChanged, .PDFViewDisplayModeChanged,
                     .PDFViewVisiblePagesChanged] {
            observers.append(center.addObserver(forName: name, object: self, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.watchScrolling()
                    self?.overlay.needsDisplay = true
                    self?.updateSelectionButton()
                }
            })
        }
        observers.append(center.addObserver(forName: .PDFViewPageChanged, object: self, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let page = self.currentPage, let index = self.controller.pageIndex(of: page) else { return }
                if self.controller.pageIndex != index { self.controller.pageIndex = index }
            }
        })
        observers.append(center.addObserver(forName: .PDFViewSelectionChanged, object: self, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.updateSelectionButton()
                guard let selection = self.currentSelection, !(selection.string ?? "").isEmpty else { return }
                if self.controller.selectedID != nil { self.controller.selectedID = nil }
            }
        })
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func tearDown() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = nil
        popover?.close()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        watchScrolling()
        if window != nil, clickMonitor == nil {
            // A click on the report (not on a comment) deselects the comment.
            clickMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
                MainActor.assumeIsolated {
                    guard let self, event.window === self.window else { return }
                    let point = self.convert(event.locationInWindow, from: nil)
                    if self.bounds.contains(point), self.overlay.hit(at: point) == nil,
                       self.controller.selectedID != nil {
                        self.controller.selectedID = nil
                    }
                }
                return event
            }
        }
    }

    private var watchedClipView: NSClipView?

    /// Redraws the comments as the report scrolls.
    private func watchScrolling() {
        guard let clipView = scrollView?.contentView, clipView !== watchedClipView else { return }
        watchedClipView = clipView
        clipView.postsBoundsChangedNotifications = true
        observers.append(NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification, object: clipView, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.overlay.needsDisplay = true
                    self?.updateSelectionButton()
                }
            })
    }

    var scrollView: NSScrollView? { documentView?.enclosingScrollView }

    /// The pages showing. PDFKit's `visiblePages` stays empty for a moment
    /// after a report loads, without saying when it fills in, so this falls
    /// back to the pages at the top and bottom of the view.
    var pagesOnScreen: [PDFPage] {
        let visible = visiblePages
        guard visible.isEmpty, let document, document.pageCount > 0 else { return visible }
        let area = scrollView.map { convert($0.contentView.bounds, from: $0.contentView) } ?? bounds
        let corners = [CGPoint(x: area.midX, y: area.minY + 1), CGPoint(x: area.midX, y: area.maxY - 1)]
        let indices = corners.compactMap { page(for: $0, nearest: true) }
            .map { document.index(for: $0) }
            .filter { $0 != NSNotFound }
        guard let first = indices.min(), let last = indices.max() else { return [] }
        return (first...last).compactMap { document.page(at: $0) }
    }

    /// A place in a report: a point on a page, and how far down the view
    /// that point was.
    struct ScrollSpot {
        var pageIndex: Int
        var pointOnPage: CGPoint
    }

    /// The point on the report at the top of the view.
    var scrollSpot: ScrollSpot? {
        guard let document, document.pageCount > 0 else { return nil }
        let top = CGPoint(x: bounds.midX, y: isFlipped ? bounds.minY + 1 : bounds.maxY - 1)
        guard let page = page(for: top, nearest: true) else { return nil }
        let index = document.index(for: page)
        guard index != NSNotFound else { return nil }
        return ScrollSpot(pageIndex: index, pointOnPage: convert(top, to: page))
    }

    /// Scrolls so the spot's point is at the top of the view again.
    private func scroll(to spot: ScrollSpot) {
        guard let page = document?.page(at: spot.pageIndex),
              let scrollView, let documentView else { return }
        layoutSubtreeIfNeeded()
        // Go to the page first, so PDFKit tracks the page it's showing.
        go(to: page)
        let clipView = scrollView.contentView
        let top = CGPoint(x: bounds.midX, y: isFlipped ? bounds.minY + 1 : bounds.maxY - 1)
        let now = documentView.convert(top, from: self)
        let wanted = documentView.convert(convert(spot.pointOnPage, from: page), from: self)
        var origin = clipView.bounds.origin
        origin.y += wanted.y - now.y
        clipView.scroll(to: clipView.constrainBoundsRect(NSRect(origin: origin, size: clipView.bounds.size)).origin)
        scrollView.reflectScrolledClipView(clipView)
    }

    /// Puts PDFKit's page tracking right if it points at a page the report
    /// doesn't have (it then has no current page, and text can't be
    /// selected), without moving the report.
    func repairPageTracking() {
        guard let document, document.pageCount > 0, currentPage == nil else { return }
        let spot = scrollSpot
        if let page = document.page(at: spot?.pageIndex ?? 0) { go(to: page) }
        if let spot { scroll(to: spot) }
    }

    func showDocument(_ document: PDFDocument?, at spot: ScrollSpot? = nil) {
        popover?.close()
        // Drop the old report's selected text first: PDFKit scrolls while it
        // takes in the new document, and the selection's pages would belong
        // to a document that's no longer showing.
        clearSelection()
        selectionButton.isHidden = true
        self.document = document
        // Start PDFKit on the new report's first page. Left to itself it can
        // keep the last report's page number, and when the new report is
        // shorter, that page doesn't exist: no text can be selected.
        if let first = document?.page(at: 0) { go(to: first) }
        autoScales = true
        watchScrolling()
        // Lay out again, which also puts the comment layer back on top of
        // the views PDFKit makes for the new document.
        needsLayout = true
        overlay.needsDisplay = true
        // Back to where the report was left, once PDFKit has laid out and
        // scaled the new pages.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.document === document else { return }
            if let spot { self.scroll(to: spot) }
            self.repairPageTracking()
            // PDFKit can report the old report's page while it switches.
            if let page = self.page(for: CGPoint(x: self.bounds.midX, y: self.bounds.midY), nearest: true), let index = self.controller.pageIndex(of: page), self.controller.pageIndex != index {
                self.controller.pageIndex = index
            }
        }
    }

    /// Highlights the find bar's matches, the current one more strongly.
    func showFindMatches(_ matches: [PDFSelection], current: PDFSelection?) {
        for match in matches { match.color = NSColor.systemYellow.withAlphaComponent(0.45) }
        current?.color = NSColor.systemOrange.withAlphaComponent(0.6)
        highlightedSelections = matches.isEmpty ? nil : matches
    }

    /// Scrolls so a rectangle on a page is in view, a little below the top.
    func reveal(_ rect: CGRect, onPage index: Int) {
        guard let page = document?.page(at: index) else { return }
        go(to: rect.insetBy(dx: -40, dy: -120), on: page)
        overlay.needsDisplay = true
    }

    func pagesResized() {
        layoutDocumentView()
        overlay.needsDisplay = true
    }

    func commentsChanged() {
        overlay.needsDisplay = true
    }

    override func layout() {
        super.layout()
        // Keep the comment layer, then the selection's button, above the
        // views PDFKit adds.
        if overlay.superview === self, subviews.suffix(2) != [overlay, selectionButton] {
            overlay.removeFromSuperview()
            addSubview(overlay)
            selectionButton.removeFromSuperview()
            addSubview(selectionButton)
        }
        overlay.needsDisplay = true
        updateSelectionButton()
    }

    // MARK: Typing a comment

    override func mouseDown(with event: NSEvent) {
        repairPageTracking()
        // Double-click: type a comment there, on the sentence or as a pin.
        if event.clickCount == 2, document != nil {
            let point = convert(event.locationInWindow, from: nil)
            if overlay.hit(at: point) == nil, let target = pagePoint(at: point) {
                clearSelection()
                controller.startOwnComment(on: target.page, at: target.point)
                return
            }
        }
        super.mouseDown(with: event)
        updateSelectionButton()
    }

    override func mouseUp(with event: NSEvent) {
        super.mouseUp(with: event)
        updateSelectionButton()
    }

    /// Puts the "Add Comment" button just below the end of the selected
    /// text, or hides it.
    func updateSelectionButton() {
        let pressed = NSEvent.pressedMouseButtons & 1 != 0
        guard !pressed, popover == nil || popover?.isShown == false,
              let selection = currentSelection, !(selection.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let line = selection.selectionsByLine().last, let page = line.pages.last,
              let document, page.document === document, document.index(for: page) != NSNotFound else {
            selectionButton.isHidden = true
            return
        }
        let lineRect = convert(line.bounds(for: page), from: page)
        let size = selectionButton.fittingSize
        var origin = CGPoint(x: lineRect.maxX - size.width,
                             y: isFlipped ? lineRect.maxY + 2 : lineRect.minY - 2 - size.height)
        origin.x = min(max(origin.x, bounds.minX + 4), bounds.maxX - size.width - 4)
        let frame = CGRect(origin: origin, size: size)
        selectionButton.frame = frame
        selectionButton.isHidden = !bounds.insetBy(dx: 0, dy: 2).contains(frame)
    }

    // MARK: Page coordinates

    /// Maps page coordinates to the overlay's coordinates.
    func transform(for page: PDFPage) -> CGAffineTransform {
        let origin = overlay.convert(convert(CGPoint.zero, from: page), from: self)
        let x = overlay.convert(convert(CGPoint(x: 1, y: 0), from: page), from: self)
        let y = overlay.convert(convert(CGPoint(x: 0, y: 1), from: page), from: self)
        return CGAffineTransform(a: x.x - origin.x, b: x.y - origin.y,
                                 c: y.x - origin.x, d: y.y - origin.y,
                                 tx: origin.x, ty: origin.y)
    }

    /// The page and page coordinates under a point in this view.
    func pagePoint(at point: CGPoint) -> (page: PDFPage, point: CGPoint)? {
        guard let page = page(for: point, nearest: true) else { return nil }
        return (page, convert(point, to: page))
    }

    /// A pin in the middle of the page in view, for a comment with no text selected.
    func centerPinTarget() -> ReportController.Target? {
        guard let scrollView, let page = currentPage, let index = controller.pageIndex(of: page),
              let bounds = controller.originalBounds(ofPage: index) else { return nil }
        let visible = convert(scrollView.contentView.bounds, from: scrollView.contentView)
        var point = convert(CGPoint(x: visible.midX, y: visible.midY), to: page)
        point.x = min(max(point.x, bounds.minX + 20), bounds.maxX - 20)
        point.y = min(max(point.y, bounds.minY + 20), bounds.maxY - 20)
        return .pin(page: index, point: point)
    }

    // MARK: Dropping comments

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard sender.draggingPasteboard.types?.contains(CommentDrag.type) == true else {
            return super.draggingEntered(sender)
        }
        return updateDropPreview(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard sender.draggingPasteboard.types?.contains(CommentDrag.type) == true else {
            return super.draggingUpdated(sender)
        }
        return updateDropPreview(sender)
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        overlay.dropPreview = nil
        super.draggingExited(sender)
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        sender.draggingPasteboard.types?.contains(CommentDrag.type) == true || super.prepareForDragOperation(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard sender.draggingPasteboard.types?.contains(CommentDrag.type) == true else {
            return super.performDragOperation(sender)
        }
        overlay.dropPreview = nil
        let point = convert(sender.draggingLocation, from: nil)
        guard let id = CommentDrag.commentID(from: sender.draggingPasteboard),
              let target = pagePoint(at: point) else { return false }
        controller.place(commentID: id, on: target.page, at: target.point)
        window?.makeFirstResponder(self)
        return true
    }

    private func updateDropPreview(_ sender: NSDraggingInfo) -> NSDragOperation {
        let point = convert(sender.draggingLocation, from: nil)
        guard let hit = pagePoint(at: point),
              let target = controller.target(forDropOn: hit.page, at: hit.point) else {
            overlay.dropPreview = nil
            return []
        }
        overlay.dropPreview = controller.previewRects(for: target)
        return .copy
    }

    // MARK: Keys and menus

    override func keyDown(with event: NSEvent) {
        if controller.selectedID != nil {
            switch event.keyCode {
            case 51, 117:                      // Delete, Forward Delete
                controller.deleteSelected()
                return
            case 53:                           // Escape
                controller.selectedID = nil
                return
            case 36, 76:                       // Return, Enter
                if let id = controller.selectedID { controller.edit(id) }
                return
            default: break
            }
        }
        super.keyDown(with: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event) ?? NSMenu()
        if let selection = currentSelection, !(selection.string ?? "").isEmpty {
            let item = NSMenuItem(title: "Add Your Own Comment…", action: #selector(addOwnComment(_:)), keyEquivalent: "")
            item.target = self
            menu.insertItem(.separator(), at: 0)
            menu.insertItem(item, at: 0)
        }
        return menu
    }

    @objc private func addOwnComment(_ sender: Any?) {
        controller.startOwnComment()
    }

    // MARK: Editing a comment's text

    /// Opens the editor beside a placed comment's box.
    func showEditor(for id: UUID) {
        guard let annotation = controller.annotation(id), let anchor = overlay.boxRect(for: id) else { return }
        let draft = CommentDraftText(text: annotation.text)
        draft.note = annotation.note
        let bankText = annotation.bankComment?.text
        let editor = PlacedCommentEditor(
            title: annotation.bankComment.map { $0.title.isEmpty ? "Comment" : $0.title } ?? "Your Own Comment",
            quoted: annotation.quotedText, bankText: bankText, showsNote: annotation.hasNoteOption,
            isNew: false, draft: draft,
            done: { [weak self] in self?.popover?.close() },
            delete: { [weak self] in
                draft.isDiscarded = true
                self?.popover?.close()
                self?.controller.delete(id)
            })
        present(NSHostingController(rootView: editor), at: anchor) { [weak self] in
            guard !draft.isDiscarded else { return }
            let text = draft.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { self?.controller.setText(text, of: id) }
            self?.controller.setNote(draft.note, of: id)
        }
    }

    /// Opens the note field under a placed comment.
    func showNoteEditor(for id: UUID) {
        guard let annotation = controller.annotation(id), let box = overlay.boxRect(for: id) else { return }
        let draft = CommentDraftText(text: annotation.text)
        draft.note = annotation.note
        let editor = CommentNoteEditor(
            commentText: annotation.text, draft: draft,
            done: { [weak self] in self?.popover?.close() },
            remove: annotation.note.isEmpty ? nil : { [weak self] in
                draft.note = ""
                self?.popover?.close()
            })
        // Opens below the comment, so it reads as the comment's next line.
        let anchor = CGRect(x: box.minX, y: box.minY, width: box.width, height: 1)
        present(NSHostingController(rootView: editor), at: anchor, edge: .minY) { [weak self] in
            self?.controller.setNote(draft.note, of: id)
        }
    }

    /// Opens the editor for a new comment written for this student only.
    func showNewCommentEditor(at target: ReportController.Target) {
        let preview = controller.previewRects(for: target)
        guard let page = document?.page(at: preview.page) else { return }
        let pageRect = preview.rects.first ?? CGRect(origin: preview.pin ?? .zero, size: .zero).insetBy(dx: -6, dy: -6)
        let anchor = pageRect.applying(transform(for: page))
        let draft = CommentDraftText(text: "")
        draft.isDiscarded = true                 // only "Add" keeps it
        overlay.dropPreview = preview
        let editor = PlacedCommentEditor(
            title: "Your Own Comment", quoted: quotedText(for: target), bankText: nil, isNew: true, draft: draft,
            done: { [weak self] in
                draft.isDiscarded = false
                self?.popover?.close()
            },
            delete: nil)
        selectionButton.isHidden = true
        present(NSHostingController(rootView: editor), at: anchor) { [weak self] in
            self?.overlay.dropPreview = nil
            self?.updateSelectionButton()
            let text = draft.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !draft.isDiscarded, !text.isEmpty else { return }
            self?.controller.add(text: text, from: nil, at: target)
        }
    }

    private func quotedText(for target: ReportController.Target) -> String {
        guard case .text(let pageIndex, let range) = target, let page = document?.page(at: pageIndex) else { return "" }
        return ReportText.highlight(on: page, range: range)?.quoted ?? ""
    }

    private func present(_ content: NSViewController, at anchor: CGRect, edge: NSRectEdge? = nil,
                         onClose: @escaping () -> Void) {
        popover?.close()
        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true
        popover.contentViewController = content
        let delegate = PopoverCloser(onClose: onClose)
        popover.delegate = delegate
        objc_setAssociatedObject(popover, &PopoverCloser.key, delegate, .OBJC_ASSOCIATION_RETAIN)
        self.popover = popover
        let visible = anchor.intersection(overlay.bounds)
        let rect = visible.isNull ? anchor : visible
        // Open toward the middle of the view, so a box in the right-hand
        // margin doesn't push the editor off the screen.
        let side: NSRectEdge = edge ?? (rect.midX > overlay.bounds.midX ? .minX : .maxX)
        popover.show(relativeTo: rect, of: overlay, preferredEdge: side)
    }
}

/// Runs a closure when a popover closes, however it closes.
private final class PopoverCloser: NSObject, NSPopoverDelegate {
    nonisolated(unsafe) static var key = 0
    let onClose: () -> Void
    init(onClose: @escaping () -> Void) { self.onClose = onClose }
    func popoverDidClose(_ notification: Notification) { onClose() }
}

/// Draws the placed comments over the report, and handles clicks on them.
/// Clicks anywhere else go through to the PDF, so text can be selected.
final class CommentOverlayView: NSView {
    weak var pdfView: GradingPDFView?

    /// Where a comment being dragged would go.
    var dropPreview: (page: Int, rects: [CGRect], pin: CGPoint?)? {
        didSet { needsDisplay = true }
    }

    private enum Drag {
        case handle(UUID, ReportController.Handle)
        case pin(UUID)
    }
    private var drag: Drag?
    private var dragStarted = false

    /// The comment under the pointer, which shows its note button.
    private var hoveredID: UUID? {
        didSet { if hoveredID != oldValue { needsDisplay = true } }
    }

    private var controller: ReportController? { pdfView?.controller }

    override var isOpaque: Bool { false }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let pdfView, let controller, let document = pdfView.document,
              let context = NSGraphicsContext.current?.cgContext else { return }
        let visible = pdfView.scrollView.map { convert($0.contentView.bounds, from: $0.contentView) } ?? bounds
        context.clip(to: visible)

        let pages = pdfView.pagesOnScreen
        if pages.isEmpty, document.pageCount > 0 { redrawSoon() }
        for page in pages {
            let index = document.index(for: page)
            let transform = pdfView.transform(for: page)
            context.saveGState()
            context.concatenate(transform)
            context.clip(to: page.bounds(for: pdfView.displayBox))
            let scale = max(transform.a, 0.01)
            let marks = controller.showsChanges ? controller.comparison?.pages[index] : nil
            if let marks { drawChangeTint(marks, in: context) }
            if let layout = controller.layout {
                CommentDrawing.draw(page: index, layout: layout, in: context,
                                    options: .init(selected: controller.selectedID))
            }
            if let marks { drawChangeMarks(marks, onPage: index, scale: scale, in: context) }
            if controller.showsDraftComments { drawDraftOutlines(onPage: index, scale: scale, in: context) }
            drawHandles(onPage: index, scale: scale, in: context)
            drawDropPreview(onPage: index, scale: scale, in: context)
            context.restoreGState()
        }
        drawNoteButtons()
        drawTip()
    }

    // MARK: Changes since the draft

    /// Added words: a coral underline, with a faint tint.
    static let addedColor = NSColor(srgbRed: 0.98, green: 0.42, blue: 0.33, alpha: 1)

    private func drawChangeTint(_ marks: ResubmissionComparison.PageMarks, in context: CGContext) {
        context.saveGState()
        context.setFillColor(Self.addedColor.withAlphaComponent(0.13).cgColor)
        for rect in marks.added { context.fill(rect.cgRect) }
        context.restoreGState()
    }

    private func drawChangeMarks(_ marks: ResubmissionComparison.PageMarks, onPage index: Int, scale: CGFloat,
                                 in context: CGContext) {
        guard let controller else { return }
        context.saveGState()
        // Underlines under added words.
        context.setStrokeColor(Self.addedColor.withAlphaComponent(0.9).cgColor)
        context.setLineWidth(max(1.2 / scale, 0.8))
        for rect in marks.added {
            let y = rect.y + 0.6
            context.move(to: CGPoint(x: rect.x, y: y))
            context.addLine(to: CGPoint(x: rect.x + rect.width, y: y))
        }
        context.strokePath()
        // Markers where words were deleted.
        context.setFillColor(NSColor.systemRed.cgColor)
        for deletion in marks.deletions {
            let marker = deletion.marker.cgRect
            context.fill(marker.insetBy(dx: -0.25, dy: -1))
            let cap = CGRect(x: marker.midX - 2, y: marker.maxY, width: 4, height: 1.2)
            context.fill(cap)
            context.fill(cap.offsetBy(dx: 0, dy: -marker.height - 1.2))
        }
        // A bar in the left margin by each changed line.
        if let left = controller.textColumn?.lowerBound {
            context.setFillColor(Self.addedColor.withAlphaComponent(0.75).cgColor)
            for line in marks.changedLines {
                context.fill(CGRect(x: left - 14, y: line.lowerBound, width: 2.5, height: line.upperBound - line.lowerBound))
            }
        }
        // The change stepped to last.
        if let current = controller.changeIndex, let stop = controller.comparison?.stops[safe: current], stop.page == index {
            context.setStrokeColor(NSColor.controlAccentColor.cgColor)
            context.setLineWidth(1.5 / scale)
            context.stroke(stop.rect.cgRect.insetBy(dx: -3, dy: -2))
        }
        context.restoreGState()
    }

    /// Dashed gray outlines where the draft's comments were. Never filled,
    /// so they can't be mistaken for comments placed on this report.
    private func drawDraftOutlines(onPage index: Int, scale: CGFloat, in context: CGContext) {
        guard let comparison = controller?.comparison else { return }
        let copied = Set(controller?.annotations.compactMap(\.copiedFrom) ?? [])
        context.saveGState()
        context.setLineWidth(max(1 / scale, 0.7))
        context.setLineDash(phase: 0, lengths: [3, 2])
        for comment in comparison.draftComments.values where comment.page == index && !copied.contains(comment.id) {
            let hovered = hoveredDraftID == comment.id
            context.setStrokeColor(NSColor(white: hovered ? 0.25 : 0.45, alpha: 0.95).cgColor)
            for rect in comment.outline {
                let path = CGPath(roundedRect: rect.cgRect.insetBy(dx: -1.5, dy: -1.5), cornerWidth: 2, cornerHeight: 2,
                                  transform: nil)
                context.addPath(path)
            }
            context.strokePath()
        }
        context.restoreGState()
    }

    /// The draft comment under the pointer, which shows a tip.
    private var hoveredDraftID: UUID? {
        didSet { if hoveredDraftID != oldValue { needsDisplay = true } }
    }
    /// The deletion marker under the pointer: its page and position in the
    /// page's list.
    private var hoveredDeletion: (page: Int, index: Int)? {
        didSet { if hoveredDeletion?.page != oldValue?.page || hoveredDeletion?.index != oldValue?.index { needsDisplay = true } }
    }

    /// The draft comment outline or deletion marker at a point in the PDF
    /// view's coordinates.
    private func comparisonHit(at point: CGPoint) -> (draft: UUID?, deletion: (page: Int, index: Int)?) {
        guard let pdfView, let controller, let comparison = controller.comparison,
              let (page, pagePoint) = pdfView.pagePoint(at: point),
              let index = controller.pageIndex(of: page) else { return (nil, nil) }
        let slack = 3 / max(pdfView.scaleFactor, 0.01)
        if controller.showsChanges, let deletions = comparison.pages[index]?.deletions {
            for (position, deletion) in deletions.enumerated()
            where deletion.marker.cgRect.insetBy(dx: -slack, dy: -slack).contains(pagePoint) {
                return (nil, (index, position))
            }
        }
        if controller.showsDraftComments {
            let copied = Set(controller.annotations.compactMap(\.copiedFrom))
            for comment in comparison.draftComments.values where comment.page == index && !copied.contains(comment.id) {
                if comment.outline.contains(where: { $0.cgRect.insetBy(dx: -slack, dy: -slack).contains(pagePoint) }) {
                    return (comment.id, nil)
                }
            }
        }
        return (nil, nil)
    }

    /// A tip by the draft comment or deletion marker under the pointer.
    private func drawTip() {
        guard let pdfView, let controller, let comparison = controller.comparison else { return }
        var text: String?
        var anchor: CGRect?
        var page: Int?
        if let id = hoveredDraftID, let placed = comparison.draftComments[id],
           let original = controller.submission?.draft?.annotations.first(where: { $0.uid == id }) {
            let fate = switch placed.fate {
            case .unchanged: "its text is unchanged"
            case .revised: "its text was revised"
            case .removed: "its text was removed"
            }
            var body = original.text
            if !original.note.isEmpty { body += "\n" + original.note }
            text = "Draft comment (\(fate)):\n" + body
            anchor = placed.outline.map(\.cgRect).reduce(CGRect.null) { $0.union($1) }
            page = placed.page
        } else if let hovered = hoveredDeletion,
                  let deletion = comparison.pages[hovered.page]?.deletions[safe: hovered.index] {
            let words = deletion.text.count > 300 ? String(deletion.text.prefix(300)) + "…" : deletion.text
            text = "Deleted: " + words
            anchor = deletion.marker.cgRect
            page = hovered.page
        }
        guard let text, let anchor, let page, let pdfPage = pdfView.document?.page(at: page) else { return }
        let rect = convert(anchor.applying(pdfView.transform(for: pdfPage)), from: pdfView)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12),
            .foregroundColor: NSColor.labelColor,
        ]
        let string = NSAttributedString(string: text, attributes: attributes)
        let size = string.boundingRect(with: CGSize(width: 320, height: 400),
                                       options: [.usesLineFragmentOrigin, .usesFontLeading]).size
        let padding: CGFloat = 8
        var box = CGRect(x: rect.minX, y: 0, width: ceil(size.width) + 2 * padding, height: ceil(size.height) + 2 * padding)
        // Below the outline, or above it if there's no room below.
        let below = isFlipped ? rect.maxY + 6 : rect.minY - box.height - 6
        let above = isFlipped ? rect.minY - box.height - 6 : rect.maxY + 6
        box.origin.y = below
        if box.minY < bounds.minY || box.maxY > bounds.maxY { box.origin.y = above }
        box.origin.x = min(max(box.minX, bounds.minX + 4), bounds.maxX - box.width - 4)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowBlurRadius = 4
        shadow.shadowOffset = NSSize(width: 0, height: -1)
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.25)
        shadow.set()
        NSColor.windowBackgroundColor.setFill()
        NSBezierPath(roundedRect: box, xRadius: 6, yRadius: 6).fill()
        NSGraphicsContext.restoreGraphicsState()
        NSColor.separatorColor.setStroke()
        NSBezierPath(roundedRect: box.insetBy(dx: 0.5, dy: 0.5), xRadius: 6, yRadius: 6).stroke()
        string.draw(with: box.insetBy(dx: padding, dy: padding), options: [.usesLineFragmentOrigin, .usesFontLeading])
    }

    // MARK: Note buttons

    /// Bank comments showing a note button: the one under the pointer and
    /// the selected one. (On screen only; exports never show it.)
    private var noteButtonIDs: [UUID] {
        guard let controller else { return [] }
        return [hoveredID, controller.selectedID].compactMap { $0 }
            .reduce(into: [UUID]()) { if !$0.contains($1) { $0.append($1) } }
            .filter { controller.annotation($0)?.hasNoteOption == true }
    }

    /// A round button hanging from the bottom edge of a comment's box,
    /// mostly below it so it doesn't cover the comment's last line.
    func noteButtonRect(for id: UUID) -> CGRect? {
        guard let box = boxRect(for: id) else { return nil }
        let size: CGFloat = 16
        return CGRect(x: box.midX - size / 2, y: box.minY - size + 3, width: size, height: size)
    }

    private func drawNoteButtons() {
        guard let controller else { return }
        for id in noteButtonIDs {
            guard let rect = noteButtonRect(for: id), let annotation = controller.annotation(id) else { continue }
            NSColor.controlAccentColor.setFill()
            NSBezierPath(ovalIn: rect).fill()
            NSColor.white.setStroke()
            let ring = NSBezierPath(ovalIn: rect.insetBy(dx: 0.5, dy: 0.5))
            ring.lineWidth = 1
            ring.stroke()
            let name = annotation.note.isEmpty ? "plus" : "pencil"
            let config = NSImage.SymbolConfiguration(pointSize: 8.5, weight: .bold)
                .applying(.init(paletteColors: [.white]))
            if let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
                .withSymbolConfiguration(config) {
                let size = symbol.size
                symbol.draw(in: CGRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2,
                                       width: size.width, height: size.height))
            }
        }
    }

    // MARK: Hovering

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited,
                                                              .activeInKeyWindow, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func mouseMoved(with event: NSEvent) {
        guard let pdfView else { return }
        let point = pdfView.convert(event.locationInWindow, from: nil)
        switch hit(at: point) {
        case .box(let id)?, .pin(let id)?, .note(let id)?:
            hoveredID = id
            hoveredDraftID = nil
            hoveredDeletion = nil
        case .handle?: break
        case nil:
            hoveredID = nil
            let under = comparisonHit(at: point)
            hoveredDraftID = under.draft
            hoveredDeletion = under.deletion
        }
    }

    override func mouseExited(with event: NSEvent) {
        hoveredID = nil
        hoveredDraftID = nil
        hoveredDeletion = nil
    }

    private var redrawTries = 0

    /// Tries again shortly while the report is still being laid out.
    private func redrawSoon() {
        guard redrawTries < 20 else { return }
        redrawTries += 1
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, let pdfView = self.pdfView else { return }
                if !pdfView.pagesOnScreen.isEmpty { self.redrawTries = 0 }
                self.needsDisplay = true
            }
        }
    }

    private func drawHandles(onPage index: Int, scale: CGFloat, in context: CGContext) {
        guard let annotation = controller?.annotation(controller?.selectedID), annotation.pageIndex == index,
              let ends = handlePoints(annotation) else { return }
        let radius = 4.5 / scale
        context.setFillColor(NSColor.controlAccentColor.cgColor)
        context.setStrokeColor(CGColor(gray: 1, alpha: 1))
        context.setLineWidth(1.5 / scale)
        for point in [ends.start, ends.end] {
            let circle = CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)
            context.fillEllipse(in: circle)
            context.strokeEllipse(in: circle)
        }
    }

    private func drawDropPreview(onPage index: Int, scale: CGFloat, in context: CGContext) {
        guard let preview = dropPreview, preview.page == index else { return }
        context.saveGState()
        context.setStrokeColor(NSColor.controlAccentColor.cgColor)
        context.setFillColor(NSColor.controlAccentColor.withAlphaComponent(0.15).cgColor)
        context.setLineWidth(1.5 / scale)
        context.setLineDash(phase: 0, lengths: [4 / scale, 3 / scale])
        for rect in preview.rects {
            context.fill(rect.insetBy(dx: -1, dy: -1))
            context.stroke(rect.insetBy(dx: -1, dy: -1))
        }
        if let pin = preview.pin {
            let radius = CommentLayout.Style.pinRadius
            let circle = CGRect(x: pin.x - radius, y: pin.y - radius, width: radius * 2, height: radius * 2)
            context.fillEllipse(in: circle)
            context.strokeEllipse(in: circle)
        }
        context.restoreGState()
    }

    /// Where a highlight's handles are: the start of its first line and the
    /// end of its last.
    func handlePoints(_ annotation: Annotation) -> (start: CGPoint, end: CGPoint)? {
        guard let first = annotation.highlightRects.first, let last = annotation.highlightRects.last else { return nil }
        return (CGPoint(x: first.x, y: first.y + first.height), CGPoint(x: last.x + last.width, y: last.y))
    }

    // MARK: Finding what's under the pointer

    enum Hit {
        case box(UUID)
        case pin(UUID)
        case handle(UUID, ReportController.Handle)
        /// The note button under a comment.
        case note(UUID)
    }

    /// The comment, pin, or handle at a point in the PDF view's coordinates.
    func hit(at point: CGPoint) -> Hit? {
        guard let pdfView, let controller, let layout = controller.layout,
              let (page, pagePoint) = pdfView.pagePoint(at: point),
              let index = controller.pageIndex(of: page) else { return nil }
        let scale = max(pdfView.scaleFactor, 0.01)

        if let selected = controller.annotation(controller.selectedID), selected.pageIndex == index,
           let ends = handlePoints(selected) {
            let reach = 7 / scale
            if hypot(pagePoint.x - ends.start.x, pagePoint.y - ends.start.y) < reach { return .handle(selected.uid, .start) }
            if hypot(pagePoint.x - ends.end.x, pagePoint.y - ends.end.y) < reach { return .handle(selected.uid, .end) }
        }
        let overlayPoint = convert(point, from: pdfView)
        for id in noteButtonIDs where noteButtonRect(for: id)?.insetBy(dx: -2, dy: -2).contains(overlayPoint) == true {
            return .note(id)
        }
        for box in layout.boxes(onPage: index) {
            if box.rect.contains(pagePoint) { return .box(box.id) }
            if let item = layout.items[box.id], item.highlight.isEmpty,
               hypot(pagePoint.x - item.pin.x, pagePoint.y - item.pin.y) < CommentLayout.Style.pinRadius + 3 / scale {
                return .pin(box.id)
            }
        }
        return nil
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        // `point` is in the superview's (the PDF view's) coordinates.
        guard let pdfView, superview === pdfView else { return nil }
        return hit(at: point) == nil ? nil : self
    }

    /// A comment box's rectangle in this view, for placing the editor.
    func boxRect(for id: UUID) -> CGRect? {
        guard let pdfView, let controller, let box = controller.layout?.boxes[id],
              let page = pdfView.document?.page(at: box.pageIndex) else { return nil }
        return box.rect.applying(pdfView.transform(for: page))
    }

    // MARK: Mouse

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        guard let pdfView, let controller else { return }
        let point = pdfView.convert(event.locationInWindow, from: nil)
        drag = nil
        dragStarted = false
        switch hit(at: point) {
        case .box(let id)?:
            controller.selectedID = id
            pdfView.clearSelection()
            window?.makeFirstResponder(pdfView)
            if event.clickCount >= 2 { controller.edit(id) }
        case .pin(let id)?:
            controller.selectedID = id
            pdfView.clearSelection()
            window?.makeFirstResponder(pdfView)
            if event.clickCount >= 2 { controller.edit(id) } else { drag = .pin(id) }
        case .handle(let id, let handle)?:
            drag = .handle(id, handle)
        case .note(let id)?:
            pdfView.clearSelection()
            controller.editNote(id)
        case nil:
            controller.selectedID = nil
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let drag, let pdfView, let controller else { return }
        let point = pdfView.convert(event.locationInWindow, from: nil)
        guard let (page, pagePoint) = pdfView.pagePoint(at: point) else { return }
        switch drag {
        case .handle(let id, let handle):
            guard controller.annotation(id).map({ pdfView.document?.page(at: $0.pageIndex) === page }) == true else { return }
            if !dragStarted { controller.beginMoving(id, highlight: true); dragStarted = true }
            controller.moveHandle(handle, of: id, to: pagePoint)
        case .pin(let id):
            guard controller.annotation(id).map({ pdfView.document?.page(at: $0.pageIndex) === page }) == true else { return }
            if !dragStarted { controller.beginMoving(id, highlight: false); dragStarted = true }
            controller.movePin(of: id, to: pagePoint)
        }
        autoscroll(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        drag = nil
        dragStarted = false
    }

    override func scrollWheel(with event: NSEvent) {
        pdfView?.scrollView?.scrollWheel(with: event)
    }

    override func resetCursorRects() {
        // Handles and pins can be dragged; boxes are clicked.
        discardCursorRects()
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let pdfView, let controller else { return nil }
        let id: UUID
        switch hit(at: pdfView.convert(event.locationInWindow, from: nil)) {
        case .box(let hitID)?, .pin(let hitID)?: id = hitID
        default: return nil
        }
        guard let annotation = controller.annotation(id) else { return nil }
        controller.selectedID = id
        let menu = NSMenu()
        menu.addItem(MenuAction.item("Edit Comment…") { controller.edit(id) })
        if annotation.isEdited, let bankText = annotation.bankComment?.text {
            menu.addItem(MenuAction.item("Use the Bank's Wording") { controller.setText(bankText, of: id) })
        }
        if annotation.hasNoteOption {
            menu.addItem(MenuAction.item(annotation.note.isEmpty ? "Add a Note…" : "Edit Note…") { controller.editNote(id) })
            if !annotation.note.isEmpty {
                menu.addItem(MenuAction.item("Remove Note") { controller.setNote("", of: id) })
            }
        }
        menu.addItem(.separator())
        menu.addItem(MenuAction.item("Delete Comment") { controller.delete(id) })
        return menu
    }
}

/// A menu item that runs a closure.
final class MenuAction: NSObject {
    let action: () -> Void
    init(_ action: @escaping () -> Void) { self.action = action }
    @objc func run(_ sender: Any?) { action() }

    static func item(_ title: String, _ action: @escaping () -> Void) -> NSMenuItem {
        let target = MenuAction(action)
        let item = NSMenuItem(title: title, action: #selector(run(_:)), keyEquivalent: "")
        item.target = target
        item.representedObject = target        // keeps the target alive
        return item
    }
}

extension Annotation {
    /// Bank comments can carry a note. A comment whose bank comment was
    /// deleted keeps any note it has, so the note can still be changed or
    /// removed.
    var hasNoteOption: Bool { bankComment != nil || !note.isEmpty }
}
