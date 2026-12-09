import Foundation
import SwiftData
import Testing
@testable import LabGraderKit

@Suite("The Lab Report column")
struct LabListTests {
    @Test func readsListsOfLabs() throws {
        #expect(try LabListReader.names(in: "all") == nil)
        #expect(try LabListReader.names(in: " All ") == nil)
        #expect(try LabListReader.names(in: "Lab 2") == ["Lab 2"])
        #expect(try LabListReader.names(in: "Lab 1, 2, 3, IP") == ["Lab 1", "Lab 2", "Lab 3", "IP"])
        #expect(try LabListReader.names(in: "Lab 3, IP") == ["Lab 3", "IP"])
        #expect(try LabListReader.names(in: "Lab 2,3 and IP") == ["Lab 2", "Lab 3", "IP"])
        #expect(try LabListReader.names(in: "Lab 2; Lab 4") == ["Lab 2", "Lab 4"])
    }

    @Test(arguments: ["", "method - centrifuge speed", "2, 3"])
    func rejectsTextThatIsntAListOfLabs(field: String) {
        #expect(throws: LabListProblem.self) { try LabListReader.names(in: field) }
    }
}

@MainActor
@Suite("Importing the comment list")
struct CommentImportTests {
    func makeCourse(labs: [String] = ["Lab 1", "Lab 2", "Lab 3", "IP"]) throws -> (ModelContainer, Course) {
        let container = try CourseStore.inMemoryContainer()
        let course = CourseFactory.makeNewCourse(in: container.mainContext, name: "BIO 211")
        for (index, short) in labs.enumerated() {
            let lab = Lab(name: short == "IP" ? "Independent Project" : short, shortName: short, sortOrder: index)
            lab.course = course
            course.labs.append(lab)
        }
        return (container, course)
    }

    func count(in course: Course, lab short: String) -> Int {
        let lab = course.orderedLabs.first { $0.shortName == short }!
        return course.comments.filter { $0.isAvailable(in: lab) }.count
    }

    @Test func readsColumnsByName() throws {
        let drafts = try CommentListReader.comments(fromCSV: [
            ["Lab Report", "Comment", "Title", "Section", "Extra"],
            ["Lab 2", "What light intensities?", "light intensities", "Methods", "x"],
            ["all", "", "skipped because there's no comment", "General", ""],
            ["all", "Include units in your paper", "", "General", ""],
        ])
        #expect(drafts.count == 2)
        #expect(drafts[0] == CommentDraft(row: 2, section: "Methods", title: "light intensities",
                                          text: "What light intensities?", labs: "Lab 2"))
        #expect(drafts[1].title == "Include units in your paper")   // title made from the text
        #expect(drafts[1].row == 4)
        #expect(throws: CommentListError.missingColumns(["Section", "Lab Report"])) {
            try CommentListReader.comments(fromCSV: [["Title", "Comment"], ["a", "b"]])
        }
    }

    @Test func labNamesMatchShortNamesOrFullNames() throws {
        let (container, course) = try makeCourse()
        defer { withExtendedLifetime(container) {} }
        #expect(LabListReader.assignment(for: "all", in: course) == .allLabs)
        guard case .labs(let ids) = LabListReader.assignment(for: "lab 1, 2, independent project", in: course) else {
            Issue.record("expected labs"); return
        }
        #expect(ids.count == 3)
        guard case .problem(let message) = LabListReader.assignment(for: "Lab 4", in: course) else {
            Issue.record("expected a problem"); return
        }
        #expect(message.contains("“Lab 4”"))
    }

    /// A course imported before the Results comments included Lab 2 gets
    /// Lab 2 added to those 7 comments by importing the list again, with
    /// no second copies.
    @Test(.enabled(if: SampleFiles.exists(SampleFiles.commentList)))
    func importingAgainAddsLab2ToTheResultsComments() throws {
        let (container, course) = try makeCourse()
        defer { withExtendedLifetime(container) {} }
        let drafts = try CommentListReader.comments(fromCSV: CSV.read(SampleFiles.commentList))
        let before = drafts.map { draft in
            var old = draft
            if draft.section == "Results" { old.labs = "Lab 3, IP" }
            return old
        }
        CommentImporter.apply(before, to: course)
        #expect(count(in: course, lab: "Lab 2") == 38)

        let result = CommentImporter.apply(drafts, to: course)
        #expect(result.updated == 7)
        #expect(result.added == 0)
        #expect(count(in: course, lab: "Lab 2") == 45)
        #expect(course.comments.count == 45)
    }

    @Test(.enabled(if: SampleFiles.exists(SampleFiles.commentList)))
    func importsTheRealCommentList() throws {
        let (container, course) = try makeCourse()
        defer { withExtendedLifetime(container) {} }
        let drafts = try CommentListReader.comments(fromCSV: CSV.read(SampleFiles.commentList))
        #expect(drafts.count == 46)

        let problems = drafts.filter {
            if case .problem = LabListReader.assignment(for: $0.labs, in: course) { return true }
            return false
        }
        #expect(problems.map(\.title) == ["centrifuge speed"])

        let result = CommentImporter.apply(drafts, to: course)
        #expect(result.added == 45)
        #expect(result.skipped == 1)
        #expect(result.sectionsAdded.isEmpty)    // every section already exists
        #expect(count(in: course, lab: "Lab 1") == 30)
        #expect(count(in: course, lab: "Lab 2") == 45)    // the Results comments include Lab 2 (2026-12-09)
        #expect(count(in: course, lab: "Lab 3") == 40)
        #expect(count(in: course, lab: "IP") == 40)

        // Importing the same file again doesn't make copies.
        let again = CommentImporter.apply(drafts, to: course)
        #expect(again.added == 0)
        #expect(again.unchanged == 45)
        #expect(course.comments.count == 45)
    }

    @Test func reimportUpdatesLabsAndAddsNewSections() throws {
        let (container, course) = try makeCourse()
        defer { withExtendedLifetime(container) {} }
        CommentImporter.apply([CommentDraft(row: 2, section: "Methods", title: "stats", text: "Add stats", labs: "Lab 2")], to: course)
        let result = CommentImporter.apply([
            CommentDraft(row: 2, section: "methods", title: "stats", text: "Add  stats", labs: "Lab 2, 3"),
            CommentDraft(row: 3, section: "Abstract", title: "too long", text: "Shorten the abstract", labs: "all"),
        ], to: course)
        #expect(result.updated == 1)
        #expect(result.added == 1)
        #expect(result.sectionsAdded == ["Abstract"])
        #expect(count(in: course, lab: "Lab 3") == 2)
        #expect(count(in: course, lab: "Lab 1") == 1)
    }
}

@MainActor
@Suite("Course setup files and copying labs")
struct CourseSetupTests {
    func makeFullCourse() throws -> (ModelContainer, Course) {
        let container = try CourseStore.inMemoryContainer()
        let course = CourseFactory.makeNewCourse(in: container.mainContext, name: "BIO 211")
        for (index, short) in ["Lab 2", "Lab 3"].enumerated() {
            let lab = Lab(name: short, shortName: short, sortOrder: index)
            lab.course = course
            course.labs.append(lab)
            RubricImporter.apply(RubricDraft(sourceName: short, title: short, sections: [
                .init(title: "Methods elements", items: [.init(text: "Design", maxPoints: 4 + Double(index))]),
            ]), to: lab, context: container.mainContext)
        }
        CommentImporter.apply([
            CommentDraft(row: 2, section: "General", title: "units", text: "Include units", labs: "all"),
            CommentDraft(row: 3, section: "Methods", title: "light", text: "What light intensities?", labs: "Lab 2"),
        ], to: course)
        let student = Student(firstName: "Bob", lastName: "Bobcat")
        student.course = course
        try container.mainContext.save()
        return (container, course)
    }

    @Test func setupMovesLabsRubricsAndCommentsButNotStudents() throws {
        let (sourceContainer, source) = try makeFullCourse()
        defer { withExtendedLifetime(sourceContainer) {} }
        let data = try CourseSetup(course: source).encoded()

        let container = try CourseStore.inMemoryContainer()
        defer { withExtendedLifetime(container) {} }
        let target = CourseFactory.makeNewCourse(in: container.mainContext, name: "Next semester")
        let result = try CourseSetup.decode(data).apply(to: target, context: container.mainContext)
        #expect(result.labsAdded == ["Lab 2", "Lab 3"])
        #expect(target.orderedLabs.map(\.maxPoints) == [4, 5])
        #expect(target.comments.count == 2)
        #expect(target.students.isEmpty)
        let lab2 = target.orderedLabs[0]
        let lab3 = target.orderedLabs[1]
        #expect(target.comments.filter { $0.isAvailable(in: lab2) }.count == 2)
        #expect(target.comments.filter { $0.isAvailable(in: lab3) }.count == 1)

        // Applying it again changes nothing.
        let again = try CourseSetup.decode(data).apply(to: target, context: container.mainContext)
        #expect(again.labsAdded.isEmpty)
        #expect(again.comments.added == 0)
        #expect(target.labs.count == 2)
        #expect(target.comments.count == 2)
    }

    @Test func duplicatingALabCopiesItsRubricAndComments() throws {
        let (container, course) = try makeFullCourse()
        defer { withExtendedLifetime(container) {} }
        let lab2 = course.orderedLabs[0]
        let copy = LabCopier.duplicate(lab2, in: course, context: container.mainContext)
        #expect(copy.name == "Lab 2 copy")
        #expect(copy.maxPoints == lab2.maxPoints)
        #expect(copy.rubricSections.first?.items.first?.persistentModelID != lab2.rubricSections.first?.items.first?.persistentModelID)
        #expect(course.comments.filter { $0.isAvailable(in: copy) }.count == 2)
        #expect(course.orderedLabs.last?.persistentModelID == copy.persistentModelID)
    }
}
