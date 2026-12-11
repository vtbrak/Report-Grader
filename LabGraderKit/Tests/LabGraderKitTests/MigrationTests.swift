import Foundation
import SwiftData
import Testing
@testable import LabGraderKit

@MainActor
@Suite("Opening older course files")
struct MigrationTests {
    /// A course saved in the version 1 layout (before favorites), made with
    /// the app's code as it was on 2026-12-03.
    static let version1Store = Bundle.module.url(forResource: "Fixtures/Version1Course", withExtension: "store")!

    @Test func version1CourseOpensWithEverythingKept() throws {
        try TestWorkspace.withFolder { folder in
            let url = folder.appending(path: "Course.store")
            try FileManager.default.copyItem(at: Self.version1Store, to: url)
            let container = try CourseStore.container(at: url)
            let context = container.mainContext

            let course = try #require(try context.fetch(FetchDescriptor<Course>()).first)
            #expect(course.name == "Fixture Course")
            let lab = try #require(course.labs.first)
            #expect(lab.maxPoints == 4)
            let comment = try #require(course.comments.first)
            #expect(comment.title == "Add axis label")
            #expect(comment.section?.name == "Figures")
            #expect(comment.isAvailable(in: lab))
            #expect(comment.isFavorite == false)
            let student = try #require(course.students.first)
            #expect(student.fullName == "Gino Ocotpus")
            let submission = try #require(student.submission(for: lab))
            #expect(submission.annotations.first?.bankComment?.uid == comment.uid)

            #expect(submission.annotations.first?.copiedFrom == nil)

            // The new fields save and read back.
            comment.isFavorite = true
            let copiedFrom = UUID()
            submission.annotations.first?.copiedFrom = copiedFrom
            try context.save()
            let reread = ModelContext(container)
            let annotation = try #require(try reread.fetch(FetchDescriptor<Annotation>()).first)
            #expect(annotation.copiedFrom == copiedFrom)
        }
    }
}
