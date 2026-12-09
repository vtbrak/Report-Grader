import Foundation
import SwiftData
import Testing
@testable import LabGraderKit

@MainActor
@Suite("Backups")
struct BackupTests {
    let start = Date(timeIntervalSince1970: 1_796_000_000)

    func makeCourse() throws -> (ModelContainer, Course) {
        let container = try CourseStore.inMemoryContainer()
        let course = CourseFactory.makeNewCourse(in: container.mainContext, name: "BIO 211")
        let lab = Lab(name: "Lab 3", shortName: "Lab 3")
        lab.course = course
        let section = RubricSection(title: "Title elements")
        section.lab = lab
        let item = RubricItem(text: "Title is explanatory", maxPoints: 0.5)
        item.section = section
        let comment = BankComment(title: "units", text: "Include units in your paper")
        comment.course = course
        comment.section = course.orderedCommentSections.first { $0.name == "General" }
        comment.labs = [lab]
        let student = Student(firstName: "Bob", lastName: "Bobcat", orgDefinedID: "#7654321", group: "Group B")
        student.course = course
        let submission = Submission(d2lPrefix: "3667728-4017958", pdfData: Data("%PDF".utf8))
        submission.lab = lab
        submission.student = student
        try submission.setScore(.proficient, for: item)
        let note = Annotation(pageIndex: 1, highlightRects: [PageRect(x: 72, y: 600, width: 200, height: 12)],
                              quotedText: "the rate was fast", text: comment.text)
        note.bankComment = comment
        note.submission = submission
        try container.mainContext.save()
        return (container, course)
    }

    @Test func backupGoesInAFolderBesideTheDocument() throws {
        let (container, course) = try makeCourse()
        defer { withExtendedLifetime(container) {} }
        try TestWorkspace.withFolder { folder in
            let doc = folder.appending(path: "BIO 211 Fall 2026.labgrader")
            let url = try #require(try BackupService().backUp(course, documentURL: doc, now: start))
            #expect(url.deletingLastPathComponent().path ==
                    folder.appending(path: "Lab Grader Backups/BIO 211 Fall 2026").path)
            #expect(url.lastPathComponent.hasPrefix("BIO 211 Fall 2026 "))
            #expect(FileManager.default.fileExists(atPath: url.path))
        }
    }

    @Test func backupHoldsTheCourseButNotThePDFs() throws {
        let (container, course) = try makeCourse()
        defer { withExtendedLifetime(container) {} }
        try TestWorkspace.withFolder { folder in
            let doc = folder.appending(path: "Course.labgrader")
            let url = try #require(try BackupService().backUp(course, documentURL: doc, now: start))
            let snapshot = try BackupService.load(url)
            #expect(snapshot == CourseSnapshot(course: course, savedAt: start))
            #expect(snapshot.labs.first?.rubric.first?.items.first?.maxPoints == 0.5)
            #expect(snapshot.comments.first?.labs == ["Lab 3"])
            #expect(snapshot.comments.first?.section == "General")
            let submission = try #require(snapshot.students.first?.submissions.first)
            #expect(submission.hasPDF)
            #expect(submission.isLate == nil)
            #expect(submission.scores.first?.points == 0.5)
            #expect(submission.annotations.first?.bankCommentTitle == "units")
            let json = try String(contentsOf: url, encoding: .utf8)
            #expect(!json.contains("pdfData"))

            // A report marked late says so in the next backup.
            course.students.first?.submissions.first?.isLate = true
            let later = try #require(try BackupService().backUp(course, documentURL: doc, now: start.addingTimeInterval(3600)))
            #expect(try BackupService.load(later).students.first?.submissions.first?.isLate == true)
        }
    }

    @Test func backupsTooCloseTogetherAreSkippedUnlessForced() throws {
        let (container, course) = try makeCourse()
        defer { withExtendedLifetime(container) {} }
        try TestWorkspace.withFolder { folder in
            let doc = folder.appending(path: "Course.labgrader")
            let service = BackupService(minimumInterval: 600)
            let first = try service.backUp(course, documentURL: doc, now: start)
            let tooSoon = try service.backUp(course, documentURL: doc, now: start + 60)
            let forced = try service.backUp(course, documentURL: doc, now: start + 120, force: true)
            let later = try service.backUp(course, documentURL: doc, now: start + 900)
            #expect(first != nil)
            #expect(tooSoon == nil)
            #expect(forced != nil)
            #expect(later != nil)
            #expect(service.backups(for: doc).count == 3)
        }
    }

    @Test func onlyTheNewestBackupsAreKept() throws {
        let (container, course) = try makeCourse()
        defer { withExtendedLifetime(container) {} }
        try TestWorkspace.withFolder { folder in
            let doc = folder.appending(path: "Course.labgrader")
            let service = BackupService(keepCount: 3, minimumInterval: 0)
            for hour in 0..<5 {
                try service.backUp(course, documentURL: doc, now: start + Double(hour) * 3600)
            }
            let kept = service.backups(for: doc)
            #expect(kept.count == 3)
            #expect(kept.first.flatMap(BackupService.date(fromBackupName:)) == start + 4 * 3600)
            #expect(kept.last.flatMap(BackupService.date(fromBackupName:)) == start + 2 * 3600)
        }
    }
}

@Suite("Test workspace")
struct TestWorkspaceTests {
    @Test func foldersAreRemovedAfterUseAndAfterKilledRuns() throws {
        // A folder named for a process that isn't running stands in for a
        // run that was killed.
        let stale = TestWorkspace.root.appending(path: "run-999999-leftover", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: stale, withIntermediateDirectories: true)
        #expect(!TestWorkspace.isRunning(999_999))

        var used: URL?
        try TestWorkspace.withFolder { folder in
            used = folder
            try Data("x".utf8).write(to: folder.appending(path: "file.txt"))
        }
        #expect(!FileManager.default.fileExists(atPath: stale.path))
        #expect(!FileManager.default.fileExists(atPath: try #require(used).path))
        #expect(TestWorkspace.root.path.hasSuffix("Report Grading/.test-runs"))
    }
}
