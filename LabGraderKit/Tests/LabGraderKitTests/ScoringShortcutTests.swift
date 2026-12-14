import Foundation
import SwiftData
import Testing
@testable import LabGraderKit

/// Marking the rest of a section Unsatisfactory, resetting a report's
/// scores, and carrying a done mark forward only to a finished rubric.
@MainActor
@Suite("Unsatisfactory, Reset Scores and the done mark")
struct ScoringShortcutTests {
    typealias Fixture = ResubmissionReviewTests.Fixture

    @Test func markingTheRestUnsatisfactoryLeavesScoresAndChecks() throws {
        try TestWorkspace.withFolder { folder in
            let f = try Fixture(folder: folder)
            defer { withExtendedLifetime(f.container) {} }
            let section = f.lab.orderedRubricSections[0]
            let ginos = f.gino.makeSubmission(for: f.lab, round: 1, context: f.context)
            try ginos.setScore(.proficient, for: f.units)

            f.undo.beginUndoGrouping()
            f.history.perform("Mark Section Unsatisfactory", scope: .init(student: f.gino, lab: f.lab)) {
                ginos.scoreUnscored(.unsatisfactory, in: section)
            }
            f.undo.endUndoGrouping()
            #expect(ginos.score(for: f.design)?.level == .unsatisfactory)
            #expect(ginos.score(for: f.design)?.points == 0)
            #expect(ginos.score(for: f.units)?.level == .proficient)    // already scored
            #expect(!ginos.isChecked(f.check))                           // checks are left alone
            #expect(ginos.summary.isComplete && ginos.canMarkDone)

            try f.context.save()
            f.undo.undo()
            #expect(ginos.score(for: f.design) == nil)
            #expect(ginos.score(for: f.units)?.level == .proficient)
        }
    }

    @Test func resetClearsScoresMarksButNotComments() throws {
        try TestWorkspace.withFolder { folder in
            let f = try Fixture(folder: folder)
            defer { withExtendedLifetime(f.container) {} }
            f.first.isLate = true
            f.first.setDone(true)
            #expect(f.first.status == .done && f.first.canResetScores)

            f.undo.beginUndoGrouping()
            f.history.perform("Reset Scores", scope: .init(student: f.bob, lab: f.lab)) { f.first.resetScores() }
            f.undo.endUndoGrouping()
            #expect(f.first.scores.isEmpty)
            #expect(!f.first.isChecked(f.check))
            #expect(!f.first.isLate)
            #expect(f.first.status == .inProgress)    // its comment is still there
            #expect(f.first.annotations.count == 1)
            #expect(!f.first.canResetScores)          // nothing left to reset

            try f.context.save()
            f.undo.undo()
            #expect(f.first.scores.count == 3)
            #expect(f.first.isLate && f.first.status == .done)
        }
    }

    @Test func resettingAResubmissionGoesBackToTheFirstRoundsScores() throws {
        try TestWorkspace.withFolder { folder in
            let f = try Fixture(folder: folder)
            defer { withExtendedLifetime(f.container) {} }
            let second = f.first.makeResubmission()
            #expect(!second.canResetScores)           // just the first round's scores
            try second.setScore(.proficient, for: f.design)
            second.isLate = true
            #expect(second.canResetScores)

            second.resetScores()
            #expect(!second.isLate)
            #expect(second.score(for: f.design)?.points == 2)      // the first round's Needs Improvement
            #expect(second.needsReview(f.design))                  // shown for review again
            #expect(second.isChecked(f.check))
            #expect(second.scores.allSatisfy { $0.fromFirstRound })
            #expect(!second.canResetScores)
        }
    }

    @Test func aDoneMarkCarriesForwardOnlyToAFinishedRubric() throws {
        try TestWorkspace.withFolder { folder in
            let f = try Fixture(folder: folder)
            defer { withExtendedLifetime(f.container) {} }
            f.first.setDone(true)
            // Bob started a resubmission but scored only one item.
            let second = f.bob.makeSubmission(for: f.lab, round: 2, context: f.context)
            for score in second.scores { second.clearScore(for: score.item!) }
            try second.setScore(.proficient, for: f.units)

            let carried = f.first.carryForwardToResubmission(context: f.context)
            #expect(carried === second)
            #expect(!carried.canMarkDone)
            #expect(carried.status == .inProgress)
        }
    }
}

@MainActor
@Suite("Feedback folder names")
struct FeedbackFolderNameTests {
    func course() throws -> (ModelContainer, Course, [String: Lab]) {
        let container = try CourseStore.inMemoryContainer()
        let course = CourseFactory.makeNewCourse(in: container.mainContext, name: "BIO 211")
        var labs: [String: Lab] = [:]
        for (index, (name, short, sheet)) in [("Introduction to Graphing", "Intro", "Rubric - Intro"),
                                              ("Lab 1 - Fractionation", "Lab 1", "Rubric - Lab 1"),
                                              ("Lab 2 - Introduction, Methods, Results", "Lab 2", "Rubric - Lab 2"),
                                              ("Lab 3 - Full Report", "Lab 3", "Rubric - Lab 3 full"),
                                              ("Independent Project Proposal", "IP", "Rubric - Proposal")].enumerated() {
            let lab = Lab(name: name, shortName: short, sortOrder: index)
            lab.rubricSheetName = sheet
            lab.hasResubmission = short == "Lab 2"
            lab.course = course
            course.labs.append(lab)
            labs[short] = lab
        }
        return (container, course, labs)
    }

    @Test func eachLabGetsAShortFolderName() throws {
        let (container, course, labs) = try course()
        defer { withExtendedLifetime(container) {} }
        func name(_ short: String, _ round: Int = 1) -> String { ExportNames.feedbackFolderName(for: labs[short]!, round: round) }
        #expect(name("Intro") == "Intro")
        #expect(name("Lab 1") == "Lab 1")
        #expect(name("Lab 2") == "Draft")
        #expect(name("Lab 2", 2) == "Final")
        #expect(name("Lab 3") == "Lab 3")
        #expect(name("IP") == "Proposal")
        #expect(course.sharedFeedbackFolders.isEmpty)
    }

    @Test func aFolderNameCanBeChangedAndClashesAreKeptApart() throws {
        let (container, course, labs) = try course()
        defer { withExtendedLifetime(container) {} }
        labs["Lab 3"]!.feedbackFolderSetting = "  Full Report "
        #expect(ExportNames.feedbackFolderName(for: labs["Lab 3"]!, round: 1) == "Full Report")

        // Two labs named "Lab 1": each gets its short name added.
        labs["Intro"]!.feedbackFolderSetting = "lab 1"
        #expect(course.sharedFeedbackFolders == ["lab 1"])     // as the first lab spells it
        #expect(ExportNames.feedbackFolderName(for: labs["Intro"]!, round: 1) == "lab 1 (Intro)")
        #expect(ExportNames.feedbackFolderName(for: labs["Lab 1"]!, round: 1) == "Lab 1 (Lab 1)")

        // Both rounds of Lab 2 given the same name.
        labs["Lab 2"]!.feedbackFolderSetting = "Lab 2"
        labs["Lab 2"]!.resubmissionFeedbackFolderSetting = "Lab 2"
        #expect(ExportNames.feedbackFolderName(for: labs["Lab 2"]!, round: 1) == "Lab 2")
        #expect(ExportNames.feedbackFolderName(for: labs["Lab 2"]!, round: 2) == "Lab 2 (resubmission)")
    }

    @Test func folderNamesAreUndone() throws {
        let container = try CourseStore.inMemoryContainer()
        let context = container.mainContext
        let undo = UndoManager()
        undo.groupsByEvent = false
        let history = CourseHistory(context: context, undoManager: undo)
        let course = CourseFactory.makeNewCourse(in: context, name: "BIO 211")
        let lab = Lab(name: "Lab 2", shortName: "Lab 2")
        lab.hasResubmission = true
        lab.course = course
        course.labs.append(lab)
        try context.save()

        undo.beginUndoGrouping()
        history.perform("Change Folder Name") {
            lab.feedbackFolderSetting = "Lab 2 Draft"
            lab.resubmissionFeedbackFolderSetting = "Lab 2 Final"
        }
        undo.endUndoGrouping()
        try context.save()
        undo.undo()
        #expect(lab.feedbackFolderSetting.isEmpty && lab.resubmissionFeedbackFolderSetting.isEmpty)
        #expect(lab.feedbackFolder(round: 2) == "Final")
    }
}
