import Foundation
import SwiftData
import Testing
@testable import LabGraderKit

@MainActor
@Suite("Feedback folders by lab group")
struct FeedbackFoldersTests {
    /// Lab 3 and the Independent Project, with students in two groups.
    func course(_ context: ModelContext, gradebook: Bool) throws -> (Course, lab3: Lab, project: Lab) {
        let (course, lab3) = makeCourse(context, students: [("Gino", "Ocotpus", "Group B"), ("Steve", "Spider", "Group A"),
                                                            ("Doug", "Dog", "")])
        let project = Lab(name: "Independent Project", shortName: "IP", sortOrder: 1)
        project.course = course
        course.labs.append(project)
        for (lab, points) in [(lab3, 68.0), (project, 52.0)] {
            let section = RubricSection(title: "All")
            let item = RubricItem(text: "Everything", maxPoints: points, sortOrder: 0)
            context.insert(section)
            context.insert(item)
            section.lab = lab
            lab.rubricSections.append(section)
            item.section = section
            section.items.append(item)
        }
        if gradebook { course.gradebookColumns = try #require(try CSV.read(SampleFiles.gradebook).first) }
        return (course, lab3, project)
    }

    @Test(.enabled(if: SampleFiles.exists(SampleFiles.gradebook)))
    func groupAssignmentsComeFromTheGradebook() throws {
        let container = try CourseStore.inMemoryContainer()
        let (course, lab3, project) = try course(container.mainContext, gradebook: true)
        #expect(GradebookExport.hasGroupAssignments(for: lab3, round: 1, course: course))
        #expect(!GradebookExport.hasGroupAssignments(for: project, round: 1, course: course))
        // A Lab 2 resubmission has its own column per group too.
        let lab2 = Lab(name: "Lab 2 - Introduction, Methods, Results", shortName: "Lab 2", sortOrder: 2)
        lab2.course = course
        course.labs.append(lab2)
        let section = RubricSection(title: "All")
        let item = RubricItem(text: "Everything", maxPoints: 64, sortOrder: 0)
        container.mainContext.insert(section)
        container.mainContext.insert(item)
        section.lab = lab2
        lab2.rubricSections.append(section)
        item.section = section
        section.items.append(item)
        #expect(GradebookExport.hasGroupAssignments(for: lab2, round: 2, course: course))
    }

    @Test func withoutAGradebookLabsGoByName() throws {
        let container = try CourseStore.inMemoryContainer()
        let (course, lab3, project) = try course(container.mainContext, gradebook: false)
        #expect(GradebookExport.hasGroupAssignments(for: lab3, round: 1, course: course))
        #expect(!GradebookExport.hasGroupAssignments(for: project, round: 1, course: course))
        // With everyone in one group there's nothing to split.
        for student in course.students where student.group == "Group B" { student.group = "Group A" }
        #expect(!GradebookExport.hasGroupAssignments(for: lab3, round: 1, course: course))
    }

    @Test func pdfsGoInTheirGroupsFolder() throws {
        let container = try CourseStore.inMemoryContainer()
        let context = container.mainContext
        let (course, lab3, _) = try course(context, gradebook: false)
        func submission(_ first: String, prefix: String) -> Submission {
            let student = course.students.first { $0.firstName == first }!
            let submission = student.makeSubmission(for: lab3, round: 1, prefix: prefix, context: context)
            submission.d2lPrefix = prefix
            return submission
        }
        let gino = submission("Gino", prefix: "3287730-4017959")
        let steve = submission("Steve", prefix: "3304417-4017958")
        let doug = submission("Doug", prefix: "3340261-4017959")

        try TestWorkspace.withFolder { root in
            let folder = root.appending(path: ExportNames.feedbackFolderName(for: lab3, round: 1))
            // Left from an export before group folders, and from when Gino was in Group A.
            try FileManager.default.createDirectory(at: folder.appending(path: "Group A"), withIntermediateDirectories: true)
            let ginoName = ExportNames.feedbackFileName(for: gino)
            for old in [folder.appending(path: ginoName), folder.appending(path: "Group A/\(ginoName)")] {
                try Data("old".utf8).write(to: old)
            }

            let ginoURL = try ExportNames.feedbackURL(for: gino, in: folder, byGroup: true)
            try Data("pdf".utf8).write(to: ginoURL)
            #expect(ginoURL.deletingLastPathComponent().lastPathComponent == "Group B")
            #expect(ginoURL.lastPathComponent == "3287730-4017959 - Gino Ocotpus - Lab 3 - Full Report - Feedback.pdf")
            #expect(try ExportNames.feedbackURL(for: steve, in: folder, byGroup: true)
                .deletingLastPathComponent().lastPathComponent == "Group A")
            // No group: the main folder.
            #expect(try ExportNames.feedbackURL(for: doug, in: folder, byGroup: true).deletingLastPathComponent()
                .standardizedFileURL == folder.standardizedFileURL)
            // The older copies are gone, so Gino is uploaded once.
            let files = FileManager.default
            #expect(!files.fileExists(atPath: folder.appending(path: ginoName).path))
            #expect(!files.fileExists(atPath: folder.appending(path: "Group A/\(ginoName)").path))
            #expect(files.fileExists(atPath: ginoURL.path))

            // Without group folders, everything is in the main folder, and
            // the group copy goes.
            let flat = try ExportNames.feedbackURL(for: gino, in: folder, byGroup: false)
            #expect(flat.deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL)
            #expect(!files.fileExists(atPath: ginoURL.path))
        }
    }
}
