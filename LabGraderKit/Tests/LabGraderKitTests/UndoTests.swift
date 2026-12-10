import Foundation
import SwiftData
import Testing
@testable import LabGraderKit

/// Undo and Redo, checked against what's actually saved in the file.
///
/// The app's summaries say “Choose Edit ▸ Undo to take it back”, so undo
/// must work after autosaves too. (SwiftData's built-in undo didn't: after
/// a save it changed values on screen without saving them.)
@MainActor
@Suite("Undo and Redo")
struct UndoTests {
    /// A course saved in a file, with Lab 1's rubric, one student with a
    /// score, and one comment.
    @MainActor
    struct Fixture {
        let container: ModelContainer
        let context: ModelContext
        let undo: UndoManager
        let history: CourseHistory
        let course: Course
        let lab: Lab
        let item: RubricItem

        init(folder: URL) throws {
            container = try CourseStore.container(at: folder.appending(path: "course.store"))
            context = container.mainContext
            undo = UndoManager()
            undo.groupsByEvent = false
            history = CourseHistory(context: context, undoManager: undo)
            course = CourseFactory.makeNewCourse(in: context, name: "BIO 211")
            lab = Lab(name: "Lab 1", shortName: "Lab 1")
            lab.course = course
            course.labs.append(lab)
            RubricImporter.apply(RubricDraft(sourceName: "Lab 1", title: "Lab 1", sections: [
                .init(title: "Methods", items: [.init(text: "Design", maxPoints: 4), .init(text: "Units", maxPoints: 1)]),
                .init(title: "Results", items: [.init(text: "Stats", maxPoints: 2)]),
            ]), to: lab, context: context)
            item = lab.orderedRubricSections[0].orderedItems[0]
            let student = Student(firstName: "Bob", lastName: "Bobcat")
            student.course = course
            course.students.append(student)
            let submission = Submission(d2lPrefix: "1-2")
            submission.lab = lab
            submission.student = student
            try submission.setScore(.proficient, for: item)
            CommentImporter.apply([CommentDraft(row: 2, section: "Methods", title: "stats", text: "Add stats", labs: "Lab 1")],
                                  to: course)
            try context.save()
        }

        /// One user action: an undo group, as the app gets from one event.
        func step(_ name: String, key: AnyHashable? = nil, scope: CourseState.ReportScope? = nil,
                  _ change: () throws -> Void) rethrows {
            undo.beginUndoGrouping()
            history.record(name, coalescing: key, scope: scope)
            try change()
            undo.endUndoGrouping()
        }

        /// What's in the file, read with a separate context.
        func saved() throws -> ModelContext {
            try context.save()
            return ModelContext(container)
        }
    }

    func savedItem(_ fixture: Fixture) throws -> RubricItem? {
        let uid = fixture.item.uid
        return try fixture.saved().fetch(FetchDescriptor<RubricItem>(predicate: #Predicate { $0.uid == uid })).first
    }

    @Test func pointsChangeIsUndoneAndSaved() throws {
        try TestWorkspace.withFolder { folder in
            let f = try Fixture(folder: folder)
            defer { withExtendedLifetime(f.container) {} }
            f.step("Change Points") { f.item.maxPoints = 6 }
            try f.context.save()                      // an autosave in between
            #expect(try savedItem(f)?.maxPoints == 6)

            f.undo.undo()
            #expect(f.item.maxPoints == 4)
            #expect(f.lab.maxPoints == 7)
            #expect(try savedItem(f)?.maxPoints == 4)

            f.undo.redo()
            #expect(f.lab.maxPoints == 9)
            #expect(try savedItem(f)?.maxPoints == 6)
        }
    }

    @Test func deletedItemComesBackWithItsScores() throws {
        try TestWorkspace.withFolder { folder in
            let f = try Fixture(folder: folder)
            defer { withExtendedLifetime(f.container) {} }
            let uid = f.item.uid
            let section = f.item.section!
            f.step("Delete Item") {
                section.items.removeAll { $0.uid == uid }
                f.context.delete(f.item)
            }
            try f.context.save()
            #expect(try f.saved().fetchCount(FetchDescriptor<ItemScore>()) == 0)

            f.undo.undo()
            try f.context.save()
            let restored = section.items.first { $0.uid == uid }
            #expect(restored?.maxPoints == 4)
            #expect(restored?.scores.count == 1)
            let saved = try f.saved()
            #expect(try saved.fetchCount(FetchDescriptor<ItemScore>()) == 1)
            let savedScore = try saved.fetch(FetchDescriptor<ItemScore>()).first
            #expect(savedScore?.item?.uid == uid)
            #expect(savedScore?.submission?.student?.lastName == "Bobcat")
        }
    }

    /// Deleting a bank comment the way the Comment Bank does takes it out
    /// of its section's list at once, and Undo puts it back there.
    @Test func deletedBankCommentLeavesItsSectionAndComesBack() throws {
        try TestWorkspace.withFolder { folder in
            let f = try Fixture(folder: folder)
            defer { withExtendedLifetime(f.container) {} }
            let comment = try #require(f.course.comments.first)
            let uid = comment.uid
            let section = try #require(comment.section)
            f.step("Delete Comment") {
                section.comments.removeAll { $0.uid == uid }
                f.course.comments.removeAll { $0.uid == uid }
                comment.section = nil
                comment.labs = []
                comment.course = nil
                f.context.delete(comment)
            }
            #expect(!section.orderedComments.contains { $0.uid == uid })
            try f.context.save()
            #expect(try f.saved().fetchCount(FetchDescriptor<BankComment>()) == 0)

            f.undo.undo()
            try f.context.save()
            let restored = section.orderedComments.first { $0.uid == uid }
            #expect(restored?.text == "Add stats")
            #expect(restored?.labs.map(\.uid) == [f.lab.uid])
            #expect(f.course.comments.contains { $0.uid == uid })
            #expect(try f.saved().fetchCount(FetchDescriptor<BankComment>()) == 1)
        }
    }

    @Test func commentImportIsUndoneAndRedone() throws {
        try TestWorkspace.withFolder { folder in
            let f = try Fixture(folder: folder)
            defer { withExtendedLifetime(f.container) {} }
            f.step("Import Comments") {
                CommentImporter.apply([
                    CommentDraft(row: 2, section: "Abstract", title: "short", text: "Shorten it", labs: "Lab 1"),
                    CommentDraft(row: 3, section: "General", title: "units", text: "Units", labs: "all"),
                ], to: f.course)
            }
            try f.context.save()
            #expect(f.course.comments.count == 3)

            f.undo.undo()
            #expect(f.course.comments.count == 1)
            #expect(!f.course.commentSections.contains { $0.name == "Abstract" })
            #expect(try f.saved().fetchCount(FetchDescriptor<BankComment>()) == 1)

            f.undo.redo()
            #expect(f.course.comments.count == 3)
            #expect(f.course.comments.filter { $0.isAvailable(in: f.lab) }.count == 3)
            let saved = try f.saved()
            #expect(try saved.fetchCount(FetchDescriptor<BankComment>()) == 3)
            #expect(try saved.fetch(FetchDescriptor<CommentSection>()).contains { $0.name == "Abstract" })
        }
    }

    @Test func deletedLabComesBackWithRubricAndComments() throws {
        try TestWorkspace.withFolder { folder in
            let f = try Fixture(folder: folder)
            defer { withExtendedLifetime(f.container) {} }
            let labUID = f.lab.uid
            f.step("Delete Lab") {
                f.course.labs.removeAll { $0.uid == labUID }
                f.context.delete(f.lab)
            }
            try f.context.save()
            #expect(try f.saved().fetchCount(FetchDescriptor<RubricItem>()) == 0)

            f.undo.undo()
            try f.context.save()
            let lab = try #require(f.course.labs.first { $0.uid == labUID })
            #expect(lab.maxPoints == 7)
            #expect(lab.submissions.first?.scores.count == 1)
            #expect(f.course.comments.filter { $0.isAvailable(in: lab) }.count == 1)
            let saved = try f.saved()
            #expect(try saved.fetchCount(FetchDescriptor<RubricItem>()) == 3)
            #expect(try saved.fetch(FetchDescriptor<BankComment>()).first?.labs.first?.uid == labUID)
        }
    }

    @Test func typingInOneFieldIsOneUndoStep() throws {
        try TestWorkspace.withFolder { folder in
            let f = try Fixture(folder: folder)
            defer { withExtendedLifetime(f.container) {} }
            let key = "item-text"
            // The first keystroke records; the next ones are grouped with it,
            // so they register nothing (in the app, no undo group is opened).
            f.step("Typing", key: key) { f.item.text = "D" }
            for text in ["De", "Des"] {
                f.history.record("Typing", coalescing: key)
                f.item.text = text
            }
            #expect(f.item.text == "Des")
            f.step("Change Points") { f.item.maxPoints = 5 }
            f.undo.undo()
            #expect(f.item.text == "Des")    // the points change is undone first
            #expect(f.item.maxPoints == 4)
            f.undo.undo()
            #expect(f.item.text == "Design")
            #expect(!f.undo.canUndo)
        }
    }

    @Test func deletedReportComesBackWithItsPDF() throws {
        try TestWorkspace.withFolder { folder in
            let f = try Fixture(folder: folder)
            defer { withExtendedLifetime(f.container) {} }
            let submission = try #require(f.lab.submissions.first)
            let pdf = Data("%PDF-1.4 Bob's report".utf8)
            f.step("Add Report") { submission.setReport(pdf, fileName: "Bob.pdf") }
            let reportID = submission.reportID
            f.step("Delete Lab") {
                f.course.labs.removeAll { $0.uid == f.lab.uid }
                f.context.delete(f.lab)
            }
            try f.context.save()
            #expect(try f.saved().fetchCount(FetchDescriptor<Submission>()) == 0)

            f.undo.undo()
            try f.context.save()
            let saved = try f.saved().fetch(FetchDescriptor<Submission>()).first
            #expect(saved?.pdfData == pdf)
            #expect(saved?.reportID == reportID)
            #expect(saved?.originalFileName == "Bob.pdf")

            f.undo.undo()                     // and adding the report is undone too
            #expect(try f.saved().fetch(FetchDescriptor<Submission>()).first?.pdfData == nil)
            f.undo.redo()
            #expect(try f.saved().fetch(FetchDescriptor<Submission>()).first?.pdfData == pdf)
        }
    }

    @Test func replacedReportIsPutBack() throws {
        try TestWorkspace.withFolder { folder in
            let f = try Fixture(folder: folder)
            defer { withExtendedLifetime(f.container) {} }
            let submission = try #require(f.lab.submissions.first)
            let first = Data("%PDF first".utf8)
            let second = Data("%PDF second".utf8)
            submission.setReport(first, fileName: "a.pdf")
            try f.context.save()
            f.step("Replace Report") { submission.setReport(second, fileName: "b.pdf") }
            try f.context.save()
            f.undo.undo()
            #expect(try f.saved().fetch(FetchDescriptor<Submission>()).first?.pdfData == first)
            f.undo.redo()
            #expect(try f.saved().fetch(FetchDescriptor<Submission>()).first?.pdfData == second)
        }
    }

    @Test func movedHighlightAndPinAreUndone() throws {
        try TestWorkspace.withFolder { folder in
            let f = try Fixture(folder: folder)
            defer { withExtendedLifetime(f.container) {} }
            let submission = try #require(f.lab.submissions.first)
            let comment = try #require(f.course.comments.first)
            let highlighted = Annotation(pageIndex: 0, highlightRects: [PageRect(x: 72, y: 600, width: 300, height: 13)],
                                         quotedText: "The rate rose.", text: comment.text)
            highlighted.textRange = NSRange(location: 40, length: 14)
            let pinned = Annotation(pageIndex: 1, text: "Where is Figure 2?")
            pinned.pin = CGPoint(x: 300, y: 400)
            f.step("Add Comment") {
                highlighted.submission = submission
                highlighted.bankComment = comment
                pinned.submission = submission
            }
            f.step("Add Note") { highlighted.note = "Look at Figure 1 again." }
            f.step("Adjust Highlight") {
                highlighted.textRange = NSRange(location: 40, length: 30)
                highlighted.highlightRects.append(PageRect(x: 72, y: 586, width: 100, height: 13))
                pinned.pin = CGPoint(x: 320, y: 120)
            }
            try f.context.save()
            f.undo.undo()
            let saved = try f.saved().fetch(FetchDescriptor<Annotation>())
            let savedHighlight = try #require(saved.first { !$0.isPinned })
            let savedPin = try #require(saved.first { $0.isPinned })
            #expect(savedHighlight.textRange == NSRange(location: 40, length: 14))
            #expect(savedHighlight.highlightRects.count == 1)
            #expect(savedHighlight.bankComment?.uid == comment.uid)
            #expect(!savedHighlight.isEdited)
            #expect(savedPin.pin == CGPoint(x: 300, y: 400))
            #expect(savedHighlight.note == "Look at Figure 1 again.")

            f.undo.undo()
            #expect(try f.saved().fetch(FetchDescriptor<Annotation>()).allSatisfy { $0.note.isEmpty })

            f.undo.undo()
            #expect(try f.saved().fetchCount(FetchDescriptor<Annotation>()) == 0)
        }
    }

    @Test func recordsSharingAnIDAreGivenTheirOwn() throws {
        try TestWorkspace.withFolder { folder in
            let f = try Fixture(folder: folder)
            defer { withExtendedLifetime(f.container) {} }
            // As in a file saved before records had uids.
            let shared = UUID()
            for item in f.lab.rubricSections.flatMap(\.items) { item.uid = shared }
            f.lab.uid = shared
            #expect(try CourseState.makeIDsUnique(in: f.context) == 3)
            let items = f.lab.rubricSections.flatMap(\.items)
            #expect(Set(items.map(\.uid) + [f.lab.uid]).count == 4)

            f.step("Change Points") { f.item.maxPoints = 6 }
            f.undo.undo()
            #expect(f.lab.maxPoints == 7)
            #expect(try f.saved().fetchCount(FetchDescriptor<RubricItem>()) == 3)
        }
    }

    @Test func manyUndoAndRedoRoundsWithSavesKeepLinks() throws {
        try TestWorkspace.withFolder { folder in
            let f = try Fixture(folder: folder)
            defer { withExtendedLifetime(f.container) {} }
            f.step("Change Points") { f.item.maxPoints = 6 }
            f.step("Rename Section") { f.lab.orderedRubricSections[1].title = "Results elements" }
            for _ in 0..<3 {
                try f.context.save()
                f.undo.undo()
                try f.context.save()
                f.undo.undo()
                try f.context.save()
                #expect(f.lab.rubricSections.count == 2)
                #expect(f.lab.maxPoints == 7)
                f.undo.redo()
                f.undo.redo()
                #expect(f.lab.maxPoints == 9)
            }
            let savedLab = try f.saved().fetch(FetchDescriptor<Lab>()).first
            #expect(savedLab?.maxPoints == 9)
            #expect(savedLab?.orderedRubricSections.map(\.title) == ["Methods", "Results elements"])
        }
    }

    // MARK: Undo for one student's report

    /// Bob Bobcat's report for Lab 1.
    func bobsScope(_ f: Fixture) -> CourseState.ReportScope {
        CourseState.ReportScope(student: f.course.students[0], lab: f.lab)
    }

    @Test func scoreChangeInOneReportIsUndoneAndRedone() throws {
        try TestWorkspace.withFolder { folder in
            let f = try Fixture(folder: folder)
            defer { withExtendedLifetime(f.container) {} }
            let submission = try #require(f.course.students[0].submission(for: f.lab))
            let units = f.lab.orderedRubricSections[0].orderedItems[1]
            f.step("Score", scope: bobsScope(f)) {
                _ = try? submission.setScore(.unsatisfactory, for: f.item)
                _ = try? submission.setScore(.proficient, for: units)
                submission.updateStatus()
            }
            #expect(submission.summary.earned == 1)
            try f.context.save()
            f.undo.undo()
            #expect(submission.summary.earned == 4)
            #expect(submission.score(for: units) == nil)
            let saved = try f.saved().fetch(FetchDescriptor<Submission>()).first
            #expect(saved?.scores.count == 1)
            #expect(saved?.summary.earned == 4)
            f.undo.redo()
            #expect(submission.summary.earned == 1)
            #expect(try f.saved().fetchCount(FetchDescriptor<ItemScore>()) == 2)
        }
    }

    @Test func reportMadeByAScoreIsRemovedByUndo() throws {
        try TestWorkspace.withFolder { folder in
            let f = try Fixture(folder: folder)
            defer { withExtendedLifetime(f.container) {} }
            let student = Student(firstName: "Carol", lastName: "Cake")
            student.course = f.course
            try f.context.save()
            let scope = CourseState.ReportScope(student: student, lab: f.lab)
            f.step("Score", scope: scope) {
                let submission = student.makeSubmission(for: f.lab, round: 1, context: f.context)
                _ = try? submission.setScore(.proficient, for: f.item)
            }
            let uid = try #require(student.submission(for: f.lab)?.uid)
            f.undo.undo()
            #expect(student.submission(for: f.lab) == nil)
            #expect(try f.saved().fetchCount(FetchDescriptor<Submission>()) == 1)   // Bob's only
            f.undo.redo()
            let back = try #require(student.submission(for: f.lab))
            #expect(back.uid == uid)
            #expect(back.score(for: f.item)?.points == 4)
            // Bob's report was left alone throughout.
            #expect(f.course.students.first { $0.lastName == "Bobcat" }?.submission(for: f.lab)?.summary.earned == 4)
        }
    }

    @Test func placedCommentInOneReportIsUndoneWithItsBankLink() throws {
        try TestWorkspace.withFolder { folder in
            let f = try Fixture(folder: folder)
            defer { withExtendedLifetime(f.container) {} }
            let submission = try #require(f.course.students[0].submission(for: f.lab))
            let bank = try #require(f.course.comments.first)
            f.step("Add Comment", scope: bobsScope(f)) {
                let annotation = Annotation(pageIndex: 0, quotedText: "data", text: bank.text)
                annotation.submission = submission
                annotation.bankComment = bank
                submission.updateStatus()
            }
            #expect(bank.annotations.count == 1)
            f.undo.undo()
            #expect(submission.annotations.isEmpty)
            #expect(bank.annotations.isEmpty)
            #expect(try f.saved().fetchCount(FetchDescriptor<Annotation>()) == 0)
            f.undo.redo()
            #expect(submission.annotations.first?.bankComment?.uid == bank.uid)
            #expect(try f.saved().fetch(FetchDescriptor<Annotation>()).first?.bankComment?.title == "stats")
        }
    }

    /// Deleting a report takes its PDF and placed comments but keeps the
    /// scores; Undo brings the PDF and comments back.
    @Test func deletedReportKeepsScoresAndUndoBringsItBack() throws {
        try TestWorkspace.withFolder { folder in
            let f = try Fixture(folder: folder)
            defer { withExtendedLifetime(f.container) {} }
            let submission = try #require(f.course.students[0].submission(for: f.lab))
            let pdf = Data("%PDF-1.4 Bob's report".utf8)
            f.step("Add Report", scope: bobsScope(f)) {
                submission.setReport(pdf, fileName: "1-2 - Bob Bobcat - Report.pdf")
                let annotation = Annotation(pageIndex: 0, quotedText: "data", text: "Add stats")
                annotation.submission = submission
                submission.updateStatus()
            }
            f.step("Delete Report", scope: bobsScope(f)) { submission.removeReport(context: f.context) }
            #expect(submission.pdfData == nil)
            #expect(submission.annotations.isEmpty)
            #expect(submission.scores.count == 1)
            #expect(submission.status == .inProgress)    // it still has a score
            let saved = try f.saved()
            #expect(try saved.fetchCount(FetchDescriptor<Annotation>()) == 0)
            #expect(try saved.fetchCount(FetchDescriptor<ItemScore>()) == 1)

            f.undo.undo()
            #expect(submission.pdfData == pdf)
            #expect(submission.annotations.count == 1)
            #expect(try f.saved().fetchCount(FetchDescriptor<Annotation>()) == 1)
        }
    }

    @Test func replacedReportDropsOldCommentsAndUndoPutsThemBack() throws {
        try TestWorkspace.withFolder { folder in
            let f = try Fixture(folder: folder)
            defer { withExtendedLifetime(f.container) {} }
            let submission = try #require(f.course.students[0].submission(for: f.lab))
            let old = Data("%PDF-1.4 wrong file".utf8)
            let new = Data("%PDF-1.4 right file".utf8)
            f.step("Add Report", scope: bobsScope(f)) {
                submission.setReport(old, fileName: "Wrong.pdf")
                Annotation(pageIndex: 0, quotedText: "x", text: "y").submission = submission
            }
            let oldID = submission.reportID
            f.step("Replace Report", scope: bobsScope(f)) {
                submission.replaceReport(with: new, fileName: "Right.pdf", context: f.context)
            }
            #expect(submission.pdfData == new)
            #expect(submission.originalFileName == "Right.pdf")
            #expect(submission.reportID != oldID)
            #expect(submission.annotations.isEmpty)
            #expect(submission.scores.count == 1)
            #expect(submission.d2lPrefix == "1-2")    // already set, so kept

            f.undo.undo()
            #expect(submission.pdfData == old)
            #expect(submission.reportID == oldID)
            #expect(submission.annotations.count == 1)
        }
    }

    @Test func deletedOtherFileComesBackWithUndo() throws {
        try TestWorkspace.withFolder { folder in
            let f = try Fixture(folder: folder)
            defer { withExtendedLifetime(f.container) {} }
            let submission = try #require(f.course.students[0].submission(for: f.lab))
            f.step("Add File", scope: bobsScope(f)) {
                let file = SubmissionFile(fileName: "data.xlsx", data: Data("cells".utf8))
                f.context.insert(file)
                file.submission = submission
            }
            let file = try #require(submission.files.first)
            f.step("Delete File", scope: bobsScope(f)) { submission.deleteFile(file, context: f.context) }
            #expect(submission.files.isEmpty)
            #expect(try f.saved().fetchCount(FetchDescriptor<SubmissionFile>()) == 0)

            f.undo.undo()
            #expect(submission.files.first?.fileName == "data.xlsx")
            #expect(submission.files.first?.data == Data("cells".utf8))
            #expect(try f.saved().fetchCount(FetchDescriptor<SubmissionFile>()) == 1)
        }
    }

    @Test func handInMarksAndLabSettingsAreUndone() throws {
        try TestWorkspace.withFolder { folder in
            let f = try Fixture(folder: folder)
            defer { withExtendedLifetime(f.container) {} }
            let submission = try #require(f.course.students[0].submission(for: f.lab))
            f.step("Mark Data File Handed In", scope: bobsScope(f)) { submission.setHandIn(.handedIn, for: .dataFile) }
            f.step("Expect Research Tracker") { f.lab.trackerExpectedSetting = true }
            #expect(try f.saved().fetch(FetchDescriptor<Submission>()).first?.dataFileRaw == "handedIn")
            f.undo.undo()
            #expect(f.lab.trackerExpectedSetting == nil)
            #expect(submission.handIn(.dataFile) == .handedIn)
            f.undo.undo()
            #expect(submission.handIn(.dataFile) == nil)
            f.undo.redo()
            f.undo.redo()
            #expect(submission.handIn(.dataFile) == .handedIn && f.lab.trackerExpectedSetting == true)

            // Backups keep the marks.
            let snapshot = CourseSnapshot(course: f.course, savedAt: .now)
            let saved = try #require(snapshot.students.flatMap(\.submissions).first)
            #expect(saved.dataFile == "handedIn" && saved.researchTracker == nil)
        }
    }

    @Test func lateMarkIsUndoneAndSaved() throws {
        try TestWorkspace.withFolder { folder in
            let f = try Fixture(folder: folder)
            defer { withExtendedLifetime(f.container) {} }
            let submission = try #require(f.course.students[0].submission(for: f.lab))
            f.step("Mark as Late", scope: bobsScope(f)) { submission.isLate = true }
            #expect(try f.saved().fetch(FetchDescriptor<Submission>()).first?.isLate == true)
            f.undo.undo()
            #expect(!submission.isLate)
            #expect(try f.saved().fetch(FetchDescriptor<Submission>()).first?.isLate == false)
            f.undo.redo()
            #expect(submission.isLate)
            // A whole-course step keeps it too.
            f.step("Rename Course") { f.course.name = "BIO 211 Fall" }
            f.undo.undo()
            #expect(submission.isLate)
        }
    }

    @Test func reportStepsAndCourseStepsUndoInTurn() throws {
        try TestWorkspace.withFolder { folder in
            let f = try Fixture(folder: folder)
            defer { withExtendedLifetime(f.container) {} }
            let submission = try #require(f.course.students[0].submission(for: f.lab))
            let bank = try #require(f.course.comments.first)
            f.step("Add to Favorites") { bank.isFavorite = true }
            f.step("Score", scope: bobsScope(f)) { _ = try? submission.setScore(.needsImprovement, for: f.item, entered: 2) }
            f.step("Change Points") { f.item.maxPoints = 6 }
            f.undo.undo()
            f.undo.undo()
            #expect(f.item.maxPoints == 4)
            #expect(submission.score(for: f.item)?.points == 4)
            #expect(bank.isFavorite)
            f.undo.undo()
            #expect(!bank.isFavorite)
            #expect(try f.saved().fetch(FetchDescriptor<BankComment>()).first?.isFavorite == false)
            f.undo.redo()
            f.undo.redo()
            f.undo.redo()
            #expect(bank.isFavorite)
            #expect(submission.score(for: f.item)?.points == 2)
            #expect(f.item.maxPoints == 6)
        }
    }

    @Test func preloadingChangesNothing() async throws {
        let folder = TestWorkspace.root.appending(path: "run-\(ProcessInfo.processInfo.processIdentifier)-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let f = try Fixture(folder: folder)
        let fresh = ModelContext(f.container)
        await CourseState.preload(in: fresh, pause: .zero)
        #expect(!fresh.hasChanges)
        let state = try CourseState.capture(in: fresh)
        #expect(state.scores.count == 1)
        #expect(state.comments.count == 1)
    }
}
