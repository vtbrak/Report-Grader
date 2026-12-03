import LabGraderKit
import SwiftData
import SwiftUI

extension EnvironmentValues {
    /// The undo history of the course in this window.
    @Entry var courseHistory: CourseHistory? = nil
}

/// Identifies one field of one record, so typing in it is one undo step.
struct FieldKey: Hashable {
    var record: PersistentIdentifier
    var field: String

    init(_ model: some PersistentModel, _ field: String) {
        record = model.persistentModelID
        self.field = field
    }
}

extension Binding where Value: Equatable {
    /// Records an undo step before the value changes. Typing in the same
    /// field is grouped into one step.
    func undoable(_ history: CourseHistory?, _ name: String, key: FieldKey) -> Binding<Value> {
        Binding {
            wrappedValue
        } set: { newValue in
            guard newValue != wrappedValue else { return }
            history?.record(name, coalescing: key)
            wrappedValue = newValue
        }
    }
}

extension Optional where Wrapped == CourseHistory {
    /// Records an undo step, then makes the change. Without a history (in
    /// previews) the change is just made.
    func perform<T>(_ name: String, scope: CourseState.ReportScope? = nil,
                    _ change: () throws -> T) rethrows -> T {
        if let history = self { return try history.perform(name, scope: scope, change) }
        return try change()
    }
}

extension CourseState.ReportScope {
    /// The report a submission belongs to: its student's work on its lab.
    /// Nil for a submission not linked to both, so the whole course is kept.
    @MainActor
    static func report(of submission: Submission?) -> Self? {
        guard let student = submission?.student, let lab = submission?.lab else { return nil }
        return Self(student: student, lab: lab)
    }
}
