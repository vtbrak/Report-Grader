import Foundation
import SwiftData
import Testing
@testable import LabGraderKit

@Suite("Rubric level points")
struct ScoringRuleTests {
    @Test func unsatisfactoryIsZero() throws {
        #expect(try Scoring.points(for: .unsatisfactory, maxPoints: 4) == 0)
    }

    @Test func proficientIsFullPoints() throws {
        #expect(try Scoring.points(for: .proficient, maxPoints: 4) == 4)
        #expect(try Scoring.points(for: .proficient, maxPoints: 0.5) == 0.5)
    }

    @Test func needsImprovementIsHalfAPointOnOnePointItems() throws {
        #expect(Scoring.automaticNeedsImprovementPoints(maxPoints: 1) == 0.5)
        // Anything bigger still has the points typed in.
        for max in [1.5, 2, 3, 4, 10] {
            #expect(Scoring.automaticNeedsImprovementPoints(maxPoints: max) == nil)
        }
        // No step of 0.5 fits under a half-point item.
        #expect(Scoring.automaticNeedsImprovementPoints(maxPoints: 0.5) == nil)
        #expect(try Scoring.points(for: .needsImprovement, maxPoints: 1, entered: 0.5) == 0.5)
    }

    @Test(arguments: [0.5, 1, 2.5, 3.75])
    func needsImprovementUsesEnteredPoints(entered: Double) throws {
        #expect(try Scoring.points(for: .needsImprovement, maxPoints: 4, entered: entered) == entered)
    }

    @Test func needsImprovementNeedsAValue() {
        #expect(throws: ScoringError.needsImprovementRequiresPoints) {
            try Scoring.points(for: .needsImprovement, maxPoints: 4)
        }
    }

    @Test(arguments: [0, 4, 5, -1])
    func needsImprovementMustBeBetweenZeroAndMax(entered: Double) {
        #expect(throws: ScoringError.needsImprovementOutOfRange(maxPoints: 4)) {
            try Scoring.points(for: .needsImprovement, maxPoints: 4, entered: entered)
        }
    }

    @Test func formatsPointsWithoutTrailingZeros() {
        #expect(Scoring.format(4) == "4")
        #expect(Scoring.format(0.5) == "0.5")
        #expect(Scoring.format(2.25) == "2.25")
    }
}

@MainActor
@Suite("Totals for a submission")
struct SubmissionTotalsTests {
    /// A small Lab 3-style rubric: Title (0.5 + 0.5), an AI check worth 0,
    /// and Methods with a heading line and items worth 4 and 1.
    struct Fixture {
        let container: ModelContainer
        let lab: Lab
        let title: RubricSection
        let methods: RubricSection
        let submission: Submission

        var titleItems: [RubricItem] { title.orderedItems }
        var methodItems: [RubricItem] { methods.orderedItems.filter(\.isScored) }
    }

    func makeFixture() throws -> Fixture {
        let container = try CourseStore.inMemoryContainer()
        let context = container.mainContext
        let course = CourseFactory.makeNewCourse(in: context, name: "BIO 211")
        let lab = Lab(name: "Lab 3", shortName: "Lab 3")
        lab.course = course

        let title = RubricSection(title: "Title elements", sortOrder: 0)
        title.lab = lab
        for (i, (text, pts)) in [("Title is explanatory", 0.5), ("Names are present", 0.5)].enumerated() {
            let item = RubricItem(text: text, maxPoints: pts, sortOrder: i)
            item.section = title
        }
        let ai = RubricItem(text: "AI statement is included", maxPoints: 0, sortOrder: 2)
        ai.section = title

        let methods = RubricSection(title: "Methods elements", sortOrder: 1)
        methods.lab = lab
        RubricItem(text: "Methods content", isHeading: true, sortOrder: 0).section = methods
        RubricItem(text: "Experimental design", maxPoints: 4, sortOrder: 1).section = methods
        RubricItem(text: "Reagents", maxPoints: 1, sortOrder: 2).section = methods

        let student = Student(firstName: "Gino", lastName: "Ocotpus", orgDefinedID: "#1234567", group: "Group A")
        student.course = course
        let submission = Submission(d2lPrefix: "2207450-4017958")
        submission.lab = lab
        submission.student = student
        try context.save()
        return Fixture(container: container, lab: lab, title: title, methods: methods, submission: submission)
    }

    @Test func maxPointsIgnoreHeadingsAndChecks() throws {
        let f = try makeFixture()
        defer { withExtendedLifetime(f.container) {} }
        #expect(f.title.maxPoints == 1)
        #expect(f.methods.maxPoints == 5)
        #expect(f.lab.maxPoints == 6)
        #expect(f.title.orderedItems.filter(\.isCheckOnly).count == 1)
    }

    @Test func emptySubmissionHasEverythingUnscored() throws {
        let f = try makeFixture()
        defer { withExtendedLifetime(f.container) {} }
        #expect(f.submission.summary == ScoreSummary(earned: 0, possible: 6, unscoredCount: 4))
        #expect(!f.submission.summary.isComplete)
        #expect(f.submission.gradingProgress == 0)
    }

    @Test func totalsRecalculateAsItemsAreScored() throws {
        let f = try makeFixture()
        defer { withExtendedLifetime(f.container) {} }
        try f.submission.setScore(.proficient, for: f.titleItems[0])
        try f.submission.setScore(.unsatisfactory, for: f.titleItems[1])
        #expect(f.submission.summary(for: f.title) == ScoreSummary(earned: 0.5, possible: 1, unscoredCount: 0))

        try f.submission.setScore(.needsImprovement, for: f.methodItems[0], entered: 2.5)
        #expect(f.submission.summary == ScoreSummary(earned: 3, possible: 6, unscoredCount: 1))
        #expect(f.submission.gradingProgress == 0.75)    // 3 of the 4 items that count

        try f.submission.setScore(.proficient, for: f.methodItems[1])
        #expect(f.submission.summary == ScoreSummary(earned: 4, possible: 6, unscoredCount: 0))
        #expect(f.submission.summary.isComplete)
        #expect(f.submission.gradingProgress == 1)
    }

    @Test func changingALevelReplacesTheOldScore() throws {
        let f = try makeFixture()
        defer { withExtendedLifetime(f.container) {} }
        let item = f.methodItems[0]
        try f.submission.setScore(.proficient, for: item)
        try f.submission.setScore(.needsImprovement, for: item, entered: 3)
        #expect(f.submission.scores.count == 1)
        #expect(f.submission.score(for: item)?.level == .needsImprovement)
        #expect(f.submission.summary(for: f.methods).earned == 3)
    }

    @Test func invalidNeedsImprovementLeavesScoreUnchanged() throws {
        let f = try makeFixture()
        defer { withExtendedLifetime(f.container) {} }
        let item = f.methodItems[0]
        try f.submission.setScore(.proficient, for: item)
        #expect(throws: ScoringError.self) {
            try f.submission.setScore(.needsImprovement, for: item, entered: 4)
        }
        #expect(f.submission.score(for: item)?.points == 4)
    }

    @Test func clearingAScoreMakesItUnscoredAgain() throws {
        let f = try makeFixture()
        defer { withExtendedLifetime(f.container) {} }
        let item = f.methodItems[1]
        try f.submission.setScore(.proficient, for: item)
        f.submission.clearScore(for: item)
        #expect(f.submission.score(for: item) == nil)
        #expect(f.submission.summary.unscoredCount == 4)
    }
}
