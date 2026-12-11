import Foundation
import SwiftData

/// Comments placed on a student's draft, compared with and copied onto
/// their resubmission.
extension Submission {
    /// The draft this resubmission revises: the same student's first-round
    /// submission for the lab. Nil for a first-round submission.
    public var draft: Submission? {
        guard round > 1, let lab, let student else { return nil }
        return student.submission(for: lab, round: 1)
    }

    /// What the comparison needs of the comments placed on this submission.
    public var commentInputs: [ResubmissionComparison.DraftCommentInput] {
        annotations
            .sorted { $0.createdAt < $1.createdAt }
            .map { .init(id: $0.uid, page: $0.pageIndex, range: $0.textRange, pin: $0.pin) }
    }

    /// Whether this resubmission and its draft both have reports, so they
    /// can be compared.
    public var canCompareWithDraft: Bool {
        round > 1 && pdfData != nil && draft?.pdfData != nil
    }

    /// The draft comments not yet copied onto this resubmission.
    public var draftCommentsToCopy: [Annotation] {
        guard let draft else { return [] }
        let copied = Set(annotations.compactMap(\.copiedFrom))
        return draft.annotations
            .filter { !copied.contains($0.uid) }
            .sorted { $0.createdAt < $1.createdAt }
    }

    /// How many of the draft's comments are already on this resubmission.
    public var copiedDraftCommentCount: Int {
        guard let draft else { return 0 }
        let ids = Set(draft.annotations.map(\.uid))
        return annotations.filter { $0.copiedFrom.map(ids.contains) ?? false }.count
    }

    /// Copies the draft's comments onto this resubmission where the
    /// comparison places them: on the same words, on the wording that
    /// replaced them, or as a pin where the text was removed. Each keeps its
    /// text, note, and comment-bank link, and remembers which draft comment
    /// it came from, so none is copied twice. The draft keeps its comments.
    @MainActor
    @discardableResult
    public func copyDraftComments(using comparison: ResubmissionComparison) -> DraftCopyResult {
        var result = DraftCopyResult()
        guard let context = modelContext else { return result }
        let start = Date.now
        for (offset, original) in draftCommentsToCopy.enumerated() {
            guard let place = comparison.draftComments[original.uid] else {
                result.notPlaced += 1
                continue
            }
            let copy = Annotation(pageIndex: place.page, highlightRects: place.highlight, quotedText: place.quoted,
                                  text: original.text, createdAt: start.addingTimeInterval(Double(offset) / 1000))
            copy.note = original.note
            copy.copiedFrom = original.uid
            if let range = place.range {
                copy.textRange = range
            } else {
                copy.textRange = nil
                copy.pin = place.pin ?? .zero
            }
            context.insert(copy)
            copy.submission = self
            annotations.append(copy)
            copy.bankComment = original.bankComment
            switch place.fate {
            case .unchanged where place.range != nil: result.sameWords += 1
            case .unchanged: result.pins += 1
            case .revised: result.revised += 1
            case .removed: result.removedAsPins += 1
            }
        }
        if result.copied > 0, status == .notStarted { status = .inProgress }
        return result
    }
}

/// What copying draft comments forward did.
public struct DraftCopyResult: Equatable, Sendable {
    /// Put on the same words.
    public var sameWords = 0
    /// Put on the wording that replaced the draft's.
    public var revised = 0
    /// Made pins where the text was removed.
    public var removedAsPins = 0
    /// Comments pinned on the draft, pinned at the same place.
    public var pins = 0
    /// Couldn't be placed (their words couldn't be found at all).
    public var notPlaced = 0

    public init() {}

    public var copied: Int { sameWords + revised + removedAsPins + pins }

    public static func + (a: Self, b: Self) -> Self {
        var sum = a
        sum.sameWords += b.sameWords
        sum.revised += b.revised
        sum.removedAsPins += b.removedAsPins
        sum.pins += b.pins
        sum.notPlaced += b.notPlaced
        return sum
    }

    /// "30 on the same words, 8 on revised text, 3 as pins where the text
    /// was removed", leaving out the kinds that didn't happen.
    public var breakdown: String {
        var parts: [String] = []
        if sameWords > 0 { parts.append("\(sameWords) on the same words") }
        if revised > 0 { parts.append("\(revised) on revised text") }
        if removedAsPins > 0 { parts.append("\(removedAsPins) as \(removedAsPins == 1 ? "a pin" : "pins") where the text was removed") }
        if pins > 0 { parts.append("\(pins) pinned in the same place") }
        if notPlaced > 0 { parts.append("\(notPlaced) couldn’t be placed") }
        return parts.joined(separator: ", ")
    }
}
