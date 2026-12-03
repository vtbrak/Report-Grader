import Foundation
import SwiftData

/// How often each comment in the bank was placed on one lab's reports. The
/// most used comments point to the most common mistakes, which helps with
/// teaching.
public struct CommentStatistics: Equatable, Sendable {
    public struct Row: Identifiable, Equatable, Sendable {
        /// The bank comment's uid.
        public var id: UUID
        public var title: String
        public var text: String
        /// The report section it's filed under, or "Other".
        public var section: String
        public var sectionOrder: Int
        public var isFavorite: Bool
        /// Times it was placed, counting each placement.
        public var uses: Int
        /// Reports it was placed on at least once.
        public var reports: Int
    }

    /// Every comment the lab uses, and any other comment placed on its
    /// reports, most used first.
    public var rows: [Row]
    /// Reports in the lab: students with a report file, or with scores or
    /// comments.
    public var reportCount: Int
    /// Comments placed on the lab's reports, from the bank or your own.
    public var placedCount: Int
    /// Placed comments you wrote yourself instead of taking from the bank.
    public var ownCount: Int

    /// `round` is 1 for the first round, 2 for the resubmission, or nil for
    /// both together.
    @MainActor
    public init(lab: Lab, round: Int? = nil) {
        let submissions = lab.submissions.filter { submission in
            (round == nil || submission.round == round)
                && (submission.reportID != nil || !submission.scores.isEmpty || !submission.annotations.isEmpty)
        }
        var uses: [UUID: Int] = [:]
        var reports: [UUID: Set<UUID>] = [:]
        var placedComments: [UUID: BankComment] = [:]
        var own = 0
        var placed = 0
        for submission in submissions {
            for annotation in submission.annotations {
                placed += 1
                guard let comment = annotation.bankComment else {
                    own += 1
                    continue
                }
                uses[comment.uid, default: 0] += 1
                reports[comment.uid, default: []].insert(submission.uid)
                placedComments[comment.uid] = comment
            }
        }

        var comments = (lab.course?.comments ?? []).filter { $0.isAvailable(in: lab) }
        let listed = Set(comments.map(\.uid))
        comments += placedComments.values.filter { !listed.contains($0.uid) }

        rows = comments.map { comment in
            Row(id: comment.uid, title: comment.title, text: comment.text,
                section: comment.section?.name ?? "Other", sectionOrder: comment.section?.sortOrder ?? .max,
                isFavorite: comment.isFavorite, uses: uses[comment.uid] ?? 0,
                reports: reports[comment.uid]?.count ?? 0)
        }
        .sorted { a, b in
            if a.uses != b.uses { return a.uses > b.uses }
            if a.sectionOrder != b.sectionOrder { return a.sectionOrder < b.sectionOrder }
            return a.title.localizedStandardCompare(b.title) == .orderedAscending
        }
        reportCount = submissions.count
        placedCount = placed
        ownCount = own
    }

    /// The share of the lab's reports a comment was placed on, from 0 to 1.
    public func share(of row: Row) -> Double {
        reportCount == 0 ? 0 : Double(row.reports) / Double(reportCount)
    }
}
