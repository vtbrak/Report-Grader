import Foundation
import SwiftData

/// The three levels on every rubric item.
public enum RubricLevel: String, Codable, CaseIterable, Sendable {
    /// 0 points.
    case unsatisfactory
    /// Points the instructor types in, more than 0 and less than the maximum.
    case needsImprovement
    /// The item's full points.
    case proficient

    public var title: String {
        switch self {
        case .unsatisfactory: "Unsatisfactory"
        case .needsImprovement: "Needs Improvement"
        case .proficient: "Proficient"
        }
    }
}

public enum ScoringError: Error, Equatable, LocalizedError {
    case needsImprovementRequiresPoints
    case needsImprovementOutOfRange(maxPoints: Double)

    public var errorDescription: String? {
        switch self {
        case .needsImprovementRequiresPoints:
            "Enter the points for Needs Improvement."
        case .needsImprovementOutOfRange(let max):
            "Needs Improvement must be more than 0 and less than \(Scoring.format(max))."
        }
    }
}

public enum Scoring {
    /// The points an item earns at a level. Needs Improvement uses the
    /// points typed in, which must be more than 0 and less than the maximum.
    public static func points(for level: RubricLevel, maxPoints: Double, entered: Double? = nil) throws -> Double {
        switch level {
        case .unsatisfactory:
            return 0
        case .proficient:
            return maxPoints
        case .needsImprovement:
            guard let entered else { throw ScoringError.needsImprovementRequiresPoints }
            guard entered > 0, entered < maxPoints else {
                throw ScoringError.needsImprovementOutOfRange(maxPoints: maxPoints)
            }
            return (entered * 100).rounded() / 100
        }
    }

    /// Points taken off the total of a report marked late.
    public static let latePenalty: Double = 5

    /// The smallest step a rubric score moves in.
    public static let pointStep: Double = 0.5

    /// The Needs Improvement points for an item where only one step of 0.5
    /// fits between 0 and the maximum, such as 0.5 on a 1-point item, so
    /// there's nothing to type. Nil when the points have to be typed in.
    public static func automaticNeedsImprovementPoints(maxPoints: Double) -> Double? {
        let steps = Int(((maxPoints - 0.000_001) / pointStep).rounded(.down))
        return steps == 1 ? pointStep : nil
    }

    /// Formats points without a trailing ".0": 4, 0.5, 2.25.
    public static func format(_ points: Double) -> String {
        points.formatted(.number.precision(.fractionLength(0...2)))
    }
}

/// Totals for one submission, worked out from its scores.
public struct ScoreSummary: Equatable, Sendable {
    public var earned: Double
    public var possible: Double
    /// Scored items that don't have a level yet.
    public var unscoredCount: Int

    public var isComplete: Bool { unscoredCount == 0 }
}

extension Submission {
    /// Totals for one rubric section.
    public func summary(for section: RubricSection) -> ScoreSummary {
        summary(for: section, points: pointsByItem())
    }

    /// Totals for the whole report.
    public var summary: ScoreSummary {
        let sections = lab?.rubricSections ?? []
        let points = pointsByItem()
        return sections.map { summary(for: $0, points: points) }
            .reduce(ScoreSummary(earned: 0, possible: 0, unscoredCount: 0)) {
                ScoreSummary(earned: $0.earned + $1.earned, possible: $0.possible + $1.possible,
                             unscoredCount: $0.unscoredCount + $1.unscoredCount)
            }
    }

    /// How much of the rubric has a score, from 0 to 1: scored items out
    /// of all the items that count for points.
    public var gradingProgress: Double {
        let ids = Set(scores.compactMap { $0.item?.persistentModelID })
        var total = 0
        var scored = 0
        for section in lab?.rubricSections ?? [] {
            for item in section.items where item.isScored {
                total += 1
                if ids.contains(item.persistentModelID) { scored += 1 }
            }
        }
        return total == 0 ? 0 : Double(scored) / Double(total)
    }

    /// Points taken off for being late: `Scoring.latePenalty`, or 0.
    public var latePenalty: Double { isLate ? Scoring.latePenalty : 0 }

    /// The grade: the rubric total less any late penalty, never below 0.
    public var total: Double { max(0, summary.earned - latePenalty) }

    /// Each scored item's points, read once, so totals don't search the
    /// scores again for every item.
    private func pointsByItem() -> [PersistentIdentifier: Double] {
        var table: [PersistentIdentifier: Double] = [:]
        for score in scores {
            if let item = score.item { table[item.persistentModelID] = score.points }
        }
        return table
    }

    private func summary(for section: RubricSection, points: [PersistentIdentifier: Double]) -> ScoreSummary {
        var earned = 0.0
        var unscored = 0
        var possible = 0.0
        for item in section.items where item.isScored {
            possible += item.maxPoints
            if let itemPoints = points[item.persistentModelID] {
                earned += itemPoints
            } else {
                unscored += 1
            }
        }
        return ScoreSummary(earned: earned, possible: possible, unscoredCount: unscored)
    }

    /// Sets an item's level, replacing any earlier score for that item.
    @discardableResult
    public func setScore(_ level: RubricLevel, for item: RubricItem, entered: Double? = nil) throws -> ItemScore {
        let points = try Scoring.points(for: level, maxPoints: item.maxPoints, entered: entered)
        if let existing = score(for: item) {
            existing.levelRaw = level.rawValue
            existing.points = points
            existing.fromFirstRound = false
            return existing
        }
        let score = ItemScore(level: level, points: points)
        score.item = item
        score.submission = self
        scores.append(score)
        return score
    }

    /// Whether the item's score was copied from the first submission, not
    /// set on this resubmission, and is below the item's top score: one the
    /// student may have fixed, so it's shown for review. Top scores and
    /// checks look like any other score.
    public func needsReview(_ item: RubricItem) -> Bool {
        guard let score = score(for: item), score.fromFirstRound, !item.isCheckOnly else { return false }
        return score.level != .proficient && score.points < item.maxPoints - 0.0001
    }

    public func clearScore(for item: RubricItem) {
        guard let existing = score(for: item) else { return }
        scores.removeAll { $0.persistentModelID == existing.persistentModelID }
        existing.modelContext?.delete(existing)
    }
}

// MARK: - Grading status and section shortcuts

extension Submission {
    /// Whether the rubric is finished: it has items, and every one is scored.
    public var canMarkDone: Bool {
        let summary = summary
        return summary.possible > 0 && summary.isComplete
    }

    /// Keeps the status in step after a score or comment changes: work that
    /// has started is in progress, and a finished report that loses a
    /// score is no longer done.
    public func updateStatus() {
        switch status {
        case .notStarted:
            if !scores.isEmpty || !annotations.isEmpty { status = .inProgress }
        case .done:
            if !canMarkDone { status = .inProgress }
        case .inProgress:
            break
        }
    }

    /// Marks the report done (only once every item is scored) or not done.
    public func setDone(_ done: Bool) {
        if done {
            guard canMarkDone else { return }
            status = .done
        } else if status == .done {
            status = .inProgress
        }
    }

    /// Gives every scored item in the section full points, as a starting
    /// point before taking points off. Items already scored keep their score.
    public func scoreUnscoredProficient(in section: RubricSection) {
        scoreUnscored(.proficient, in: section)
    }

    /// Gives every scored item in the section that has no score yet the
    /// level (Proficient or Unsatisfactory). Items already scored, and
    /// check-only items, are left alone.
    public func scoreUnscored(_ level: RubricLevel, in section: RubricSection) {
        precondition(level != .needsImprovement, "Needs Improvement needs points")
        for item in section.orderedItems where item.isScored && score(for: item) == nil {
            _ = try? setScore(level, for: item)
        }
        updateStatus()
    }

    /// Starts the rubric over: every score and check is removed, and the
    /// late and done marks are cleared. Comments stay. A resubmission goes
    /// back to starting from the first round's scores.
    public func resetScores() {
        for score in scores { score.modelContext?.delete(score) }
        scores.removeAll()
        isLate = false
        status = .notStarted
        if round > 1, let lab, let first = student?.submission(for: lab, round: 1) {
            copyScores(from: first)
        }
        updateStatus()
    }

    /// Whether Reset Scores would change anything.
    public var canResetScores: Bool {
        guard !scores.isEmpty || isLate || status == .done else { return false }
        // A resubmission that still has exactly the first round's scores
        // is already reset.
        if round > 1, !isLate, status != .done, scores.allSatisfy(\.fromFirstRound),
           let lab, let first = student?.submission(for: lab, round: 1), first.scores.count == scores.count {
            return false
        }
        return true
    }

    /// Removes every score in the section, checks included.
    public func clearScores(in section: RubricSection) {
        for item in section.items where !item.isHeading {
            clearScore(for: item)
        }
        updateStatus()
    }

    /// A 0-point item (such as "AI statement is included") is checked or not.
    /// Checks never change the total.
    public func isChecked(_ item: RubricItem) -> Bool { score(for: item) != nil }

    public func setChecked(_ checked: Bool, for item: RubricItem) {
        guard item.isCheckOnly else { return }
        if checked {
            if score(for: item) == nil { _ = try? setScore(.proficient, for: item) }
        } else {
            clearScore(for: item)
        }
        updateStatus()
    }
}
