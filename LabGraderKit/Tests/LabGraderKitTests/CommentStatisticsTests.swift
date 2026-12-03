import Foundation
import SwiftData
import Testing
@testable import LabGraderKit

@MainActor
@Suite("Comment statistics")
struct CommentStatisticsTests {
    /// Lab 1 and Lab 2, three bank comments, and four students in Lab 1.
    func makeCourse() throws -> (ModelContainer, Course, Lab, Lab) {
        let container = try CourseStore.inMemoryContainer()
        let course = CourseFactory.makeNewCourse(in: container.mainContext, name: "BIO 211")
        let lab1 = Lab(name: "Lab 1", shortName: "Lab 1", sortOrder: 0)
        let lab2 = Lab(name: "Lab 2", shortName: "Lab 2", sortOrder: 1)
        lab2.hasResubmission = true
        for lab in [lab1, lab2] {
            lab.course = course
            course.labs.append(lab)
        }
        CommentImporter.apply([
            CommentDraft(row: 2, section: "Figures", title: "axis label", text: "Label the axes.", labs: "all"),
            CommentDraft(row: 3, section: "Methods", title: "units", text: "Give units.", labs: "Lab 1"),
            CommentDraft(row: 4, section: "Results", title: "stats", text: "Report the statistics.", labs: "Lab 2"),
        ], to: course)
        return (container, course, lab1, lab2)
    }

    func comment(_ title: String, in course: Course) -> BankComment {
        course.comments.first { $0.title == title }!
    }

    @discardableResult
    func report(for name: String, in lab: Lab, round: Int = 1, placing comments: [BankComment?]) -> Submission {
        let student = Student(firstName: name, lastName: "Test")
        student.course = lab.course
        let submission = student.makeSubmission(for: lab, round: round, context: lab.modelContext!)
        for comment in comments {
            let annotation = Annotation(pageIndex: 0, text: comment?.text ?? "My own words")
            annotation.submission = submission
            annotation.bankComment = comment
        }
        return submission
    }

    @Test func countsUsesAndReportsMostUsedFirst() throws {
        let (container, course, lab1, _) = try makeCourse()
        defer { withExtendedLifetime(container) {} }
        let axis = comment("axis label", in: course)
        let units = comment("units", in: course)
        report(for: "Angela", in: lab1, placing: [axis, axis, units])
        report(for: "Bob", in: lab1, placing: [axis, nil])
        report(for: "Carol", in: lab1, placing: [axis])
        // A report with no comments yet still counts toward the share.
        report(for: "Doug", in: lab1, placing: []).setReport(Data("%PDF".utf8), fileName: "Doug.pdf")

        let stats = CommentStatistics(lab: lab1)
        // Lab 2's "stats" comment isn't listed for Lab 1.
        #expect(stats.rows.map(\.title) == ["axis label", "units"])
        #expect(stats.rows[0].uses == 4)
        #expect(stats.rows[0].reports == 3)
        #expect(stats.rows[0].section == "Figures")
        #expect(stats.rows[1].uses == 1)
        #expect(stats.reportCount == 4)
        #expect(stats.placedCount == 6)
        #expect(stats.ownCount == 1)
        #expect(stats.share(of: stats.rows[0]) == 0.75)
    }

    @Test func unusedCommentsAreListedLast() throws {
        let (container, course, _, lab2) = try makeCourse()
        defer { withExtendedLifetime(container) {} }
        report(for: "Angela", in: lab2, placing: [comment("stats", in: course)])
        let stats = CommentStatistics(lab: lab2)
        #expect(stats.rows.map(\.title) == ["stats", "axis label"])
        #expect(stats.rows.map(\.uses) == [1, 0])
    }

    @Test func roundsCanBeCountedApartOrTogether() throws {
        let (container, course, _, lab2) = try makeCourse()
        defer { withExtendedLifetime(container) {} }
        let stats = comment("stats", in: course)
        report(for: "Angela", in: lab2, round: 1, placing: [stats])
        report(for: "Bob", in: lab2, round: 2, placing: [stats, stats])
        #expect(CommentStatistics(lab: lab2, round: 1).rows.first?.uses == 1)
        #expect(CommentStatistics(lab: lab2, round: 2).rows.first?.uses == 2)
        let both = CommentStatistics(lab: lab2)
        #expect(both.rows.first?.uses == 3)
        #expect(both.reportCount == 2)
    }

    @Test func aCommentNoLongerInTheLabStillCountsWhereItWasUsed() throws {
        let (container, course, lab1, _) = try makeCourse()
        defer { withExtendedLifetime(container) {} }
        let stats = comment("stats", in: course)   // a Lab 2 comment
        report(for: "Angela", in: lab1, placing: [stats])
        #expect(CommentStatistics(lab: lab1).rows.first { $0.title == "stats" }?.uses == 1)
    }

    @Test func aLabWithNoReportsHasNoShare() throws {
        let (container, _, lab1, _) = try makeCourse()
        defer { withExtendedLifetime(container) {} }
        let stats = CommentStatistics(lab: lab1)
        #expect(stats.reportCount == 0)
        #expect(stats.rows.allSatisfy { $0.uses == 0 && stats.share(of: $0) == 0 })
    }
}
