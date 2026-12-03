import AppKit
import SwiftUI

/// A text area for comment text that marks misspelled words with a red
/// underline as you type. Right-click a marked word for suggestions. Words
/// are never changed for you, so names and scientific terms stay as typed.
struct CommentTextEditor: NSViewRepresentable {
    @Binding var text: String
    var placeholder = ""
    /// Takes the keyboard when it appears, ready for typing.
    var focusOnAppear = false

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> CommentScrollView {
        let scrollView = CommentScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = false

        let textView = PlaceholderTextView()
        textView.isRichText = false
        textView.importsGraphics = false
        // ⌘Z undoes typing, as in any text area.
        textView.allowsUndo = true
        textView.font = .systemFont(ofSize: NSFont.systemFontSize)
        textView.textColor = .labelColor
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 0, height: 3)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.minSize = .zero
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = true
        textView.isContinuousSpellCheckingEnabled = true
        textView.isGrammarCheckingEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.string = text
        textView.placeholder = placeholder
        textView.delegate = context.coordinator

        scrollView.documentView = textView
        scrollView.focusOnAppear = focusOnAppear
        return scrollView
    }

    func updateNSView(_ scrollView: CommentScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = scrollView.documentView as? PlaceholderTextView else { return }
        if textView.string != text {
            // Changed from outside (Undo, or "Use the Bank's Wording").
            textView.string = text
            textView.needsDisplay = true
        }
        textView.placeholder = placeholder
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: CommentTextEditor

        init(_ parent: CommentTextEditor) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            parent.text = textView.string
        }
    }
}

/// Puts the keyboard in the text view once it's in a window.
final class CommentScrollView: NSScrollView {
    var focusOnAppear = false

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard focusOnAppear, let window, let textView = documentView else { return }
        focusOnAppear = false
        DispatchQueue.main.async { window.makeFirstResponder(textView) }
    }
}

/// A text view that shows gray hint text while it's empty.
final class PlaceholderTextView: NSTextView {
    var placeholder = "" {
        didSet { if placeholder != oldValue { needsDisplay = true } }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty, !placeholder.isEmpty else { return }
        let origin = NSPoint(x: textContainerInset.width + (textContainer?.lineFragmentPadding ?? 0),
                             y: textContainerInset.height)
        (placeholder as NSString).draw(at: origin, withAttributes: [
            .font: font ?? .systemFont(ofSize: NSFont.systemFontSize),
            .foregroundColor: NSColor.placeholderTextColor,
        ])
    }

    override func didChangeText() {
        super.didChangeText()
        needsDisplay = true
    }
}

enum SpellChecking {
    /// macOS can be set to never mark misspellings while typing, for every
    /// app (this Mac is). That setting would leave comment text unchecked,
    /// so Lab Grader allows it for itself; other apps keep their setting.
    static func allowForThisApp() {
        UserDefaults.standard.set(true, forKey: "NSAllowContinuousSpellChecking")
    }
}
