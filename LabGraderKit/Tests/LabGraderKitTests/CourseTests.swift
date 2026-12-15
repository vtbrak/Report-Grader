import Foundation
import SwiftData
import Testing
@testable import LabGraderKit

@MainActor
@Suite("Courses and saving")
struct CourseTests {
    @Test func newCourseHasDefaultReportSections() throws {
        let container = try CourseStore.inMemoryContainer()
        defer { withExtendedLifetime(container) {} }
        let course = CourseFactory.makeNewCourse(in: container.mainContext)
        #expect(course.name == "Untitled Course")
        #expect(course.orderedCommentSections.map(\.name) == CourseFactory.defaultSectionNames)
    }

    @Test func courseLookupReusesTheExistingCourse() throws {
        let container = try CourseStore.inMemoryContainer()
        defer { withExtendedLifetime(container) {} }
        let first = try CourseFactory.course(in: container.mainContext)
        first.name = "BIO 211"
        let again = try CourseFactory.course(in: container.mainContext)
        #expect(again.persistentModelID == first.persistentModelID)
        #expect(try container.mainContext.fetchCount(FetchDescriptor<Course>()) == 1)
    }

    @Test func studentsAndLabsSortForDisplay() throws {
        let container = try CourseStore.inMemoryContainer()
        defer { withExtendedLifetime(container) {} }
        let course = CourseFactory.makeNewCourse(in: container.mainContext)
        for (first, last) in [("Steve", "Spider"), ("Bob", "Bobcat"), ("Angela", "Anaconda")] {
            Student(firstName: first, lastName: last).course = course
        }
        for (i, name) in ["Lab 3", "Lab 1", "Lab 2"].enumerated() {
            Lab(name: name, sortOrder: [2, 0, 1][i]).course = course
        }
        #expect(course.orderedStudents.map(\.lastName) == ["Anaconda", "Bobcat", "Spider"])
        #expect(course.orderedLabs.map(\.name) == ["Lab 1", "Lab 2", "Lab 3"])
        #expect(course.nextLabSortOrder == 3)
        #expect(course.orderedStudents.first?.initials == "AA")
    }

    @Test func labCountsStudentsWithWorkBeforeDeleting() throws {
        let container = try CourseStore.inMemoryContainer()
        defer { withExtendedLifetime(container) {} }
        let context = container.mainContext
        let course = CourseFactory.makeNewCourse(in: context)
        let lab = Lab(name: "Lab 3", shortName: "Lab 3")
        lab.course = course
        RubricImporter.apply(RubricDraft(sourceName: "Lab 3", title: "Lab 3", sections: [
            .init(title: "Methods", items: [.init(text: "Design", maxPoints: 4)]),
        ]), to: lab, context: context)
        #expect(lab.studentsWithWork == 0)

        func submission(for first: String, _ last: String) -> Submission {
            let student = Student(firstName: first, lastName: last)
            student.course = course
            let submission = Submission(d2lPrefix: "")
            submission.lab = lab
            submission.student = student
            return submission
        }
        _ = submission(for: "Steve", "Spider")          // nothing in it yet
        #expect(lab.studentsWithWork == 0)

        let bob = submission(for: "Bob", "Bobcat")
        try bob.setScore(.proficient, for: lab.orderedRubricSections[0].orderedItems[0])
        #expect(lab.studentsWithWork == 1)
        #expect(!lab.hasReportFiles)

        submission(for: "Sarah", "Snake").setReport(Data("%PDF".utf8), fileName: "Sarah.pdf")
        #expect(lab.studentsWithWork == 2)
        #expect(lab.hasReportFiles)
    }

    @Test func commentsShowOnlyInTheirLabs() throws {
        let container = try CourseStore.inMemoryContainer()
        defer { withExtendedLifetime(container) {} }
        let course = CourseFactory.makeNewCourse(in: container.mainContext)
        let lab2 = Lab(name: "Lab 2")
        let lab3 = Lab(name: "Lab 3")
        lab2.course = course
        lab3.course = course

        let onlyLab2 = BankComment(title: "light intensities", text: "What light intensities?")
        onlyLab2.course = course
        onlyLab2.labs = [lab2]
        let everywhere = BankComment(title: "units", text: "Include units in your paper", appliesToAllLabs: true)
        everywhere.course = course
        try container.mainContext.save()

        #expect(onlyLab2.isAvailable(in: lab2))
        #expect(!onlyLab2.isAvailable(in: lab3))
        #expect(everywhere.isAvailable(in: lab3))
        #expect(lab2.comments.map(\.title) == ["light intensities"])
    }

    @Test func courseSurvivesClosingAndReopening() throws {
        try TestWorkspace.withFolder { folder in
            let storeURL = folder.appending(path: "course.store")
            do {
                let container = try CourseStore.container(at: storeURL)
                let context = container.mainContext
                let course = CourseFactory.makeNewCourse(in: context, name: "BIO 211")
                course.term = "Fall 2026"
                let lab = Lab(name: "Lab 3", shortName: "Lab 3")
                lab.course = course
                let section = RubricSection(title: "Methods elements")
                section.lab = lab
                let item = RubricItem(text: "Experimental design", maxPoints: 4)
                item.section = section
                let student = Student(firstName: "Doug", lastName: "Dog", group: "Group B")
                student.course = course
                let submission = Submission(d2lPrefix: "3615298-4017958", pdfData: Data("%PDF-1.7".utf8))
                submission.lab = lab
                submission.student = student
                try submission.setScore(.needsImprovement, for: item, entered: 2.5)
                try context.save()
            }

            let reopened = try CourseStore.container(at: storeURL)
            let course = try CourseFactory.course(in: reopened.mainContext)
            #expect(course.name == "BIO 211")
            #expect(course.term == "Fall 2026")
            let lab = try #require(course.orderedLabs.first)
            let student = try #require(course.orderedStudents.first)
            let submission = try #require(student.submission(for: lab))
            #expect(submission.d2lPrefix == "3615298-4017958")
            #expect(submission.pdfData == Data("%PDF-1.7".utf8))
            #expect(submission.summary == ScoreSummary(earned: 2.5, possible: 4, unscoredCount: 0))
        }
    }
}
