import Foundation
import SwiftData

/// Deleting several students' reports at once, from Course Settings.
extension Lab {
    /// The submissions in one round with something to delete (a report, a
    /// score, or a placed comment), in class-list order.
    @MainActor
    public func submissionsWithWork(round: Int) -> [Submission] {
        let order = (course?.orderedStudents ?? []).map(\.uid)
        return submissions
            .filter { $0.round == round && $0.hasWork }
            .sorted { a, b in
                (order.firstIndex(of: a.student?.uid ?? UUID()) ?? .max)
                    < (order.firstIndex(of: b.student?.uid ?? UUID()) ?? .max)
            }
    }

    /// Deletes these submissions so the students start over in this lab and
    /// round: the report, placed comments, rubric scores, other files, the
    /// data file and tracker marks, and the late mark.
    @MainActor
    public func deleteSubmissions(_ doomed: [Submission], context: ModelContext) {
        let ids = Set(doomed.map(\.persistentModelID))
        for submission in doomed where submission.lab?.persistentModelID == persistentModelID {
            submission.student?.submissions.removeAll { ids.contains($0.persistentModelID) }
            context.delete(submission)
        }
        submissions.removeAll { ids.contains($0.persistentModelID) }
    }
}

/// What deleting some submissions would remove, for the confirmation.
public struct ReportDeletionSummary: Equatable, Sendable {
    public var students = 0
    public var reports = 0
    public var withScores = 0
    public var withComments = 0
    public var done = 0

    public init(students: Int, reports: Int, withScores: Int, withComments: Int, done: Int) {
        (self.students, self.reports, self.withScores, self.withComments, self.done)
            = (students, reports, withScores, withComments, done)
    }

    @MainActor
    public init(_ submissions: [Submission]) {
        students = submissions.count
        reports = submissions.filter { $0.pdfData != nil }.count
        withScores = submissions.filter { !$0.scores.isEmpty }.count
        withComments = submissions.filter { !$0.annotations.isEmpty }.count
        done = submissions.filter { $0.status == .done }.count
    }
}
