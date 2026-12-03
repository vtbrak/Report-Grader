import AppKit
import SwiftUI

extension View {
    /// The left and right arrow keys move to the previous and next student,
    /// wherever the course window's focus is, except while typing (where
    /// the arrows move the text cursor) or while a sheet is open.
    func studentArrowKeys(previous: (() -> Void)?, next: (() -> Void)?) -> some View {
        background(StudentArrowKeys(previous: previous, next: next))
    }
}

/// Watches the window's key presses for the arrow keys. A menu shortcut
/// can't be used for plain arrows: it would take them from text fields too.
private struct StudentArrowKeys: NSViewRepresentable {
    var previous: (() -> Void)?
    var next: (() -> Void)?

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        context.coordinator.view = view
        context.coordinator.start()
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        context.coordinator.previous = previous
        context.coordinator.next = next
    }

    static func dismantleNSView(_ view: NSView, coordinator: Coordinator) {
        coordinator.stop()
    }

    @MainActor
    final class Coordinator {
        weak var view: NSView?
        var previous: (() -> Void)?
        var next: (() -> Void)?
        private var monitor: Any?

        func start() {
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                // Plain values only cross into the main actor; NSEvent can't.
                let key = KeyPress(code: event.keyCode, flags: event.modifierFlags.rawValue,
                                   window: event.windowNumber)
                let handled = MainActor.assumeIsolated { self?.handle(key) ?? false }
                return handled ? nil : event
            }
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }

        struct KeyPress: Sendable {
            var code: UInt16
            var flags: UInt
            var window: Int
        }

        /// Returns true when the key press moved to another student.
        private func handle(_ key: KeyPress) -> Bool {
            let leftArrow: UInt16 = 123, rightArrow: UInt16 = 124
            guard key.code == leftArrow || key.code == rightArrow,
                  NSEvent.ModifierFlags(rawValue: key.flags).intersection([.command, .option, .control, .shift]).isEmpty,
                  let window = view?.window, key.window == window.windowNumber,
                  window.attachedSheet == nil, !isTyping(in: window) else { return false }
            let action = key.code == leftArrow ? previous : next
            // At the first or last student there's nowhere to go; keep the
            // key from doing anything else.
            action?()
            return true
        }

        /// Whether a text field or text area has the keyboard.
        private func isTyping(in window: NSWindow) -> Bool {
            guard let responder = window.firstResponder else { return false }
            if let text = responder as? NSTextView { return text.isEditable || text.isFieldEditor }
            return responder is NSTextField
        }
    }
}
