import Foundation
import SwiftData
import Testing
@testable import LabGraderKit

@MainActor
@Suite("Resubmission scores to review, and deleting several reports")
struct ResubmissionReviewTests {
    /// Lab 2 with a 4-point item, a 1-point item, and a check; Bob's first
    /// submission scored, with a comment and another file.
    @MainActor
    struct Fixture {
        let container: ModelContainer
        let context: ModelContext
        let undo = UndoManager()
        let history: CourseHistory
        let course: Course
        let lab: Lab
        let design, units, check: RubricItem
        let bob, gino: Student
        let first: Submission

        init(folder: URL) throws {
            container = try CourseStore.container(at: folder.appending(path: "course.store"))
            context = container.mainContext
            undo.groupsByEvent = false
            history = CourseHistory(context: context, undoManager: undo)
            course = CourseFactory.makeNewCourse(in: context, name: "BIO 211")
            lab = Lab(name: "Lab 2", shortName: "Lab 2")
            lab.hasResubmission = true
            lab.course = course
            course.labs.append(lab)
            RubricImporter.apply(RubricDraft(sourceName: "Lab 2", title: "Lab 2", sections: [
                .init(title: "Methods", items: [.init(text: "Design", maxPoints: 4), .init(text: "Units", maxPoints: 1),
                                                .init(text: "AI statement is included", maxPoints: 0)]),
            ]), to: lab, context: context)
            let items = lab.orderedRubricSections[0].orderedItems
            (design, units, check) = (items[0], items[1], items[2])
            bob = Student(firstName: "Bob", lastName: "Bobcat", group: "Group A")
            gino = Student(firstName: "Gino", lastName: "Ocotpus", group: "Group B")
            for student in [bob, gino] {
                student.course = course
                course.students.append(student)
            }
            first = bob.makeSubmission(for: lab, round: 1, context: context)
            first.setReport(makePDF("Bob's draft."), fileName: "draft.pdf")
            try first.setScore(.needsImprovement, for: design, entered: 2)
            try first.setScore(.proficient, for: units)
            first.setChecked(true, for: check)
            let comment = Annotation(pageIndex: 0, text: "Add units")
            context.insert(comment)
            comment.submission = first
            first.annotations.append(comment)
            let file = SubmissionFile(fileName: "data.xlsx", data: Data("x".utf8))
            context.insert(file)
            file.submission = first
            first.files.append(file)
            try context.save()
        }
    }

    @Test func copiedScoresBelowTheTopAreShownForReview() throws {
        try TestWorkspace.withFolder { folder in
            let f = try Fixture(folder: folder)
            defer { withExtendedLifetime(f.container) {} }
            let resubmission = f.first.makeResubmission()
            #expect(resubmission.scores.allSatisfy { $0.fromFirstRound })
            #expect(resubmission.needsReview(f.design))      // Needs Improvement: review it
            #expect(!resubmission.needsReview(f.units))      // full points: looks normal
            #expect(!resubmission.needsReview(f.check))      // checks aren't marked
            #expect(!f.first.needsReview(f.design))          // the first submission's own scores
            // Not counted as left to score, so Done works as before.
            #expect(resubmission.summary.isComplete)

            // Setting it again, even to the same score, makes it normal.
            f.undo.beginUndoGrouping()
            f.history.record("Score", scope: .init(student: f.bob, lab: f.lab))
            try resubmission.setScore(.needsImprovement, for: f.design, entered: 2)
            f.undo.endUndoGrouping()
            #expect(!resubmission.needsReview(f.design))
            try f.context.save()
            // Undo brings the mark back.
            f.undo.undo()
            #expect(resubmission.needsReview(f.design))
        }
    }

    /// A student who didn't resubmit keeps their first grade in the
    /// resubmission round: same scores and late mark, no report, final.
    @Test func studentWhoDidntResubmitKeepsTheirFirstGrade() throws {
        try TestWorkspace.withFolder { folder in
            let f = try Fixture(folder: folder)
            defer { withExtendedLifetime(f.container) {} }
            f.first.d2lPrefix = "3329054-4017944"
            f.first.isLate = true
            f.first.status = .done
            // Gino resubmitted; his prefix gives Group B's resubmission number,
            // and a Group A classmate gives Group A's.
            let classmate = Student(firstName: "Carol", lastName: "Cake", group: "Group A")
            classmate.course = f.course
            f.course.students.append(classmate)
            let theirs = classmate.makeSubmission(for: f.lab, round: 2, context: f.context)
            theirs.d2lPrefix = "3311862-4017950"
            theirs.setReport(makePDF("Carol's revision."), fileName: "rev.pdf")

            #expect(f.lab.firstSubmissionsWithoutResubmission().map(\.persistentModelID) == [f.first.persistentModelID])
            #expect(f.lab.resubmissionAssignmentNumber(group: "Group A") == "4017950")
            let second = f.first.carryForwardToResubmission(context: f.context)
            #expect(second.round == 2 && second.pdfData == nil)
            #expect(second.summary.earned == f.first.summary.earned && second.total == f.first.total)
            #expect(second.isLate && second.status == .done)
            #expect(second.d2lPrefix == "3329054-4017950")
            #expect(!second.needsReview(f.design))      // final, not for review
            #expect(f.lab.firstSubmissionsWithoutResubmission().isEmpty)
            #expect(ExportNames.feedbackFileName(for: second).hasPrefix("3329054-4017950 - Bob Bobcat - Lab 2 Resubmission"))
        }
    }

    @Test func listsAndDeletesSeveralReports() throws {
        try TestWorkspace.withFolder { folder in
            let f = try Fixture(folder: folder)
            defer { withExtendedLifetime(f.container) {} }
            let resubmission = f.first.makeResubmission()
            let ginos = f.gino.makeSubmission(for: f.lab, round: 1, context: f.context)
            ginos.setReport(makePDF("Gino's draft."), fileName: "gino.pdf")
            // A submission with nothing in it isn't listed.
            let empty = Student(firstName: "Doug", lastName: "Dog")
            empty.course = f.course
            f.course.students.append(empty)
            _ = empty.makeSubmission(for: f.lab, round: 1, context: f.context)
            try f.context.save()

            #expect(f.lab.submissionsWithWork(round: 1).map { $0.student?.firstName } == ["Bob", "Gino"])
            #expect(f.lab.submissionsWithWork(round: 2).map { $0.student?.firstName } == ["Bob"])
            let summary = ReportDeletionSummary([f.first, ginos])
            #expect(summary == ReportDeletionSummary(students: 2, reports: 2, withScores: 1, withComments: 1, done: 0))

            f.undo.beginUndoGrouping()
            f.history.perform("Delete Reports") {
                f.lab.deleteSubmissions([f.first, ginos], context: f.context)
            }
            f.undo.endUndoGrouping()
            try f.context.save()
            #expect(f.bob.submission(for: f.lab, round: 1) == nil)
            #expect(f.gino.submission(for: f.lab, round: 1) == nil)
            #expect(try f.context.fetchCount(FetchDescriptor<Annotation>()) == 0)
            #expect(try f.context.fetchCount(FetchDescriptor<SubmissionFile>()) == 0)
            // The resubmission is its own record and stays.
            #expect(f.bob.submission(for: f.lab, round: 2)?.persistentModelID == resubmission.persistentModelID)
            #expect(f.lab.submissionsWithWork(round: 1).isEmpty)

            // Undo brings back the reports, scores, comment, and file.
            f.undo.undo()
            let back = try #require(f.bob.submission(for: f.lab, round: 1))
            #expect(back.pdfData != nil && back.score(for: f.design)?.level == .needsImprovement)
            #expect(back.annotations.count == 1 && back.files.first?.data == Data("x".utf8))
            #expect(f.gino.submission(for: f.lab, round: 1)?.pdfData != nil)
        }
    }
}
