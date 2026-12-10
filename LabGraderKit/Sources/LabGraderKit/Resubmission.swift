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
