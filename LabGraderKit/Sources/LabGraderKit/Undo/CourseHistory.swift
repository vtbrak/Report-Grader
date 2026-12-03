import Foundation
import SwiftData

/// The course's undo history. Each change records the course as it was
/// before, and Edit ▸ Undo puts that back (see `CourseState`).
///
/// Typing in one field counts as one change: keystrokes with the same
/// `coalescing` key a few seconds apart are undone together.
@MainActor
public final class CourseHistory {
    public let undoManager: UndoManager
    let context: ModelContext
    /// Report PDFs, kept once for every undo step that needs them.
    let reports = ReportVault()
    private var lastKey: AnyHashable?
    private var lastChange = Date.distantPast
    /// How long a pause in typing starts a new undo step.
    var typingPause: TimeInterval = 3

    public init(context: ModelContext, undoManager: UndoManager) {
        self.context = context
        self.undoManager = undoManager
        turnOffBuiltInUndo()
        _ = try? CourseState.makeIDsUnique(in: context)
    }

    /// SwiftData's own undo must stay off, or both would register steps.
    private func turnOffBuiltInUndo() {
        if context.undoManager != nil { context.undoManager = nil }
    }

    /// Call just before changing the course. `name` is shown in the Edit
    /// menu, as in “Undo Delete Comment”. Give `scope` when the change is
    /// to one student's report only (a score, a comment, Done), so just that
    /// report is kept: keeping the whole course takes long in a big class.
    public func record(_ name: String, coalescing key: AnyHashable? = nil,
                       scope: CourseState.ReportScope? = nil, now: Date = .now) {
        defer {
            lastKey = key
            lastChange = now
        }
        if let key, key == lastKey, now.timeIntervalSince(lastChange) < typingPause, undoManager.canUndo {
            return
        }
        turnOffBuiltInUndo()
        guard let before = try? Self.capture(scope, in: context, reports: reports) else { return }
        register(before, name: name)
    }

    /// Records, then makes the change.
    @discardableResult
    public func perform<T>(_ name: String, scope: CourseState.ReportScope? = nil,
                           _ change: () throws -> T) rethrows -> T {
        record(name, scope: scope)
        return try change()
    }

    /// Registers putting `state` back; doing so registers the reverse, which
    /// is how Redo works.
    private func register(_ state: CourseState, name: String) {
        undoManager.registerUndo(withTarget: self) { history in
            MainActor.assumeIsolated {
                history.lastKey = nil
                let current = try? Self.capture(state.scope, in: history.context, reports: history.reports)
                try? state.restore(in: history.context, reports: history.reports)
                if let current { history.register(current, name: name) }
            }
        }
        undoManager.setActionName(name)
    }

    private static func capture(_ scope: CourseState.ReportScope?, in context: ModelContext,
                                reports: ReportVault) throws -> CourseState {
        if let scope { return try CourseState.capture(scope, in: context, reports: reports) }
        return try CourseState.capture(in: context, reports: reports)
    }
}
