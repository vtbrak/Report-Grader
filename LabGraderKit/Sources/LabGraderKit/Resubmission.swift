import Foundation
import SwiftData

/// The resubmission round. A lab marked `hasResubmission` (Lab 2) can be
/// graded a second time: the resubmission is its own submission, round 2,
/// with its own report, scores, and comments. It starts with copies of the
/// first round's scores.
extension Student {
    /// The student's submission for a lab and round, made if there isn't
    /// one yet. A new resubmission starts with the first round's scores.
    @MainActor
    @discardableResult
    public func makeSubmission(for lab: Lab, round: Int, prefix: String = "", context: ModelContext) -> Submission {
        if let existing = submission(for: lab, round: round) { return existing }
        let submission = Submission(d2lPrefix: prefix)
        submission.round = round
        context.insert(submission)
        submission.lab = lab
        submission.student = self
        // Both sides, so lists update before the next save.
        lab.submissions.append(submission)
        submissions.append(submission)
        if round > 1, let first = self.submission(for: lab, round: 1) {
            submission.copyScores(from: first)
        }
        return submission
    }
}

extension Submission {
    /// Starts this student's resubmission from this submission's scores,
    /// or returns the resubmission if it's already started.
    @MainActor
    @discardableResult
    public func makeResubmission() -> Submission {
        guard let lab, let student, let context = modelContext else { return self }
        return student.makeSubmission(for: lab, round: 2, context: context)
    }

    /// Copies another submission's scores (not its comments or report).
    func copyScores(from other: Submission) {
        for score in other.scores {
            guard let item = score.item else { continue }
            let copy = ItemScore(level: score.level ?? .proficient, points: score.points)
            copy.levelRaw = score.levelRaw
            copy.fromFirstRound = true
            copy.item = item
            copy.submission = self
            scores.append(copy)
        }
        updateStatus()
    }
}

// MARK: - Students who didn't resubmit

extension Lab {
    /// For the resubmission export: first submissions with scores whose
    /// student has nothing in the resubmission round (no report, no
    /// scores). In real life they keep their first grade.
    @MainActor
    public func firstSubmissionsWithoutResubmission() -> [Submission] {
        guard hasResubmission else { return [] }
        let order = (course?.orderedStudents ?? []).map(\.uid)
        return submissions
            .filter { first in
                guard first.round == 1, !first.scores.isEmpty, let student = first.student else { return false }
                guard let second = student.submission(for: self, round: 2) else { return true }
                return second.pdfData == nil && second.scores.isEmpty
            }
            .sorted { (order.firstIndex(of: $0.student?.uid ?? UUID()) ?? .max) < (order.firstIndex(of: $1.student?.uid ?? UUID()) ?? .max) }
    }

    /// The D2L assignment number of a group's resubmission, from the
    /// resubmissions already imported ("3304417-4017950" → "4017950"): the
    /// most common one among the group's students, or nil if none.
    @MainActor
    public func resubmissionAssignmentNumber(group: String) -> String? {
        let numbers = submissions
            .filter { $0.round == 2 && $0.student?.group == group }
            .compactMap { $0.d2lPrefix.split(separator: "-").count == 2 ? String($0.d2lPrefix.split(separator: "-")[1]) : nil }
        let counts = Dictionary(numbers.map { ($0, 1) }, uniquingKeysWith: +)
        return counts.max { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key }?.key
    }
}

extension Submission {
    /// Gives a student who didn't resubmit their first grade in the
    /// resubmission round: the same scores and late mark, no report, and
    /// done if the first submission was. The scores are final, so they
    /// aren't shown for review. The D2L prefix uses the student's D2L
    /// number and the group's resubmission assignment, when known, so the
    /// feedback PDF's name matches D2L's. Returns the resubmission.
    @MainActor
    @discardableResult
    public func carryForwardToResubmission(context: ModelContext) -> Submission {
        guard round == 1, let lab, let student else { return self }
        let second = student.makeSubmission(for: lab, round: 2, context: context)
        if second.scores.isEmpty { second.copyScores(from: self) }
        for score in second.scores { score.fromFirstRound = false }
        second.isLate = isLate
        if second.d2lPrefix.isEmpty,
           let user = d2lPrefix.split(separator: "-").first,
           let assignment = lab.resubmissionAssignmentNumber(group: student.group) {
            second.d2lPrefix = "\(user)-\(assignment)"
        }
        // Done only if the resubmission's rubric is finished too: it may
        // already have had some scores of its own.
        second.status = status == .done && second.canMarkDone ? .done : .inProgress
        return second
    }
}
