import CoreGraphics
import CoreText
import Foundation
import SwiftData
import Testing
@testable import LabGraderKit

@MainActor
func makeCourse(_ context: ModelContext, students: [(String, String, String)] = []) -> (Course, Lab) {
    let course = CourseFactory.makeNewCourse(in: context, name: "BIO 211")
    let lab = Lab(name: "Lab 3 - Full Report", shortName: "Lab 3")
    lab.course = course
    course.labs.append(lab)
    for (first, last, group) in students {
        let student = Student(firstName: first, lastName: last, group: group)
        student.course = course
        course.students.append(student)
    }
    return (course, lab)
}

/// A one-page PDF. With `text`, it has that text to select; without, it's
/// just a gray box, like a scanned page.
func makePDF(_ text: String?) -> Data {
    let data = NSMutableData()
    var box = CGRect(x: 0, y: 0, width: 612, height: 792)
    let consumer = CGDataConsumer(data: data as CFMutableData)!
    let context = CGContext(consumer: consumer, mediaBox: &box, nil)!
    context.beginPDFPage(nil)
    if let text {
        let font = CTFontCreateWithName("Helvetica" as CFString, 12, nil)
        let string = CFAttributedStringCreate(nil, text as CFString, [kCTFontAttributeName: font] as CFDictionary)!
        let frame = CTFramesetterCreateFrame(CTFramesetterCreateWithAttributedString(string), CFRange(),
                                             CGPath(rect: CGRect(x: 72, y: 72, width: 468, height: 648), transform: nil), nil)
        CTFrameDraw(frame, context)
    } else {
        context.setFillColor(gray: 0.5, alpha: 1)
        context.fill(CGRect(x: 72, y: 72, width: 468, height: 648))
    }
    context.endPDFPage()
    context.closePDF()
    return data as Data
}

func d2lName(_ prefix: String, _ student: String, _ file: String) -> String {
    "\(prefix) - \(student) - Nov 17, 2026 849 PM - \(file)"
}

@Suite("Names")
struct NameKeyTests {
    @Test func caseAccentsAndPunctuationDontMatter() {
        #expect(NameKey.key("José  O'Neil") == NameKey.key("jose oneil"))
        #expect(NameKey.key("Mary-Ann Smith") == "mary ann smith")
        #expect(NameKey.key(first: "Gino", last: "Ocotpus") == NameKey.key("GINO OCOTPUS"))
        #expect(NameKey.key("Steve Spider") != NameKey.key("Steven Spider"))
    }
}

@MainActor
@Suite("Class list import")
struct RosterImportTests {
    @Test(.enabled(if: SampleFiles.exists(SampleFiles.gradebook)))
    func readsTheGradebookExport() throws {
        let drafts = try RosterReader.students(fromCSV: CSV.read(SampleFiles.gradebook))
        #expect(drafts.count == 7)
        #expect(drafts[0] == RosterDraft(row: 2, orgDefinedID: "#0000001", lastName: "Ocotpus", firstName: "Gino", group: "Group B"))
        #expect(drafts.filter { $0.group == "Group A" }.count == 3)
    }

    @Test func needsNameColumns() {
        #expect(throws: RosterError.missingColumns(["Last Name", "First Name"])) {
            try RosterReader.students(fromCSV: [["OrgDefinedId", "Email"], ["#1", "a@b.c"]])
        }
    }

    @Test(.enabled(if: SampleFiles.exists(SampleFiles.gradebook)))
    func addsNewStudentsAndUpdatesKnownOnes() throws {
        let container = try CourseStore.inMemoryContainer()
        let context = container.mainContext
        // Bob was typed in by hand, with no OrgDefinedId or group yet.
        let (course, _) = makeCourse(context, students: [("bob", "BOBCAT", "")])
        let drafts = try RosterReader.students(fromCSV: CSV.read(SampleFiles.gradebook))

        let plan = RosterPlan(drafts: drafts, course: course)
        let bob = try #require(plan.rows.first { $0.draft.lastName == "Bobcat" })
        #expect(bob.change == .update(["name", "group", "OrgDefinedId"]))
        #expect(plan.rows.filter { $0.change == .add }.count == 6)

        let result = plan.apply(to: course, context: context)
        #expect(result == RosterPlan.Result(added: 6, updated: 1, unchanged: 0))
        #expect(course.students.count == 7)
        let updated = try #require(course.students.first { $0.lastName == "Bobcat" })
        #expect(updated.firstName == "Bob" && updated.orgDefinedID == "#0000006" && updated.group == "Group A")

        // Importing the same list again changes nothing.
        let again = RosterPlan(drafts: drafts, course: course)
        #expect(again.rows.allSatisfy { $0.change == .unchanged })
        #expect(again.notInFile.isEmpty)
    }
}

@Suite("D2L downloads")
struct D2LDownloadTests {
    @Test func readsD2LFileNames() throws {
        let parts = try #require(D2LFileName.parse("2207450-4017958 - Gino Ocotpus - Nov 17, 2026 849 PM - LAB 3 - Final Report.pdf"))
        #expect(parts.prefix == "2207450-4017958")
        #expect(parts.studentName == "Gino Ocotpus")
        #expect(parts.originalName == "LAB 3 - Final Report.pdf")
        let date = try #require(parts.submittedAt)
        let components = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        #expect(components == DateComponents(year: 2026, month: 11, day: 17, hour: 20, minute: 49))
        #expect(D2LFileName.parse("1-2 - Gino Ocotpus - Nov 7, 2026 1144 AM - x.pdf")?.submittedAt != nil)
        #expect(D2LFileName.parse("Lab 3b.pdf") == nil)
        #expect(D2LFileName.prefix(of: "Lab 3b.pdf") == "")
    }

    @Test func assignmentNameGroupAndLab() async throws {
        let download = D2LDownload(name: "A SDH - Lab 3 Report Final Download Dec 2, 2026 717 PM", entries: [])
        #expect(download.assignmentName == "A SDH - Lab 3 Report Final")
        #expect(download.groupGuess == "Group A")
        #expect(D2LDownload(name: "SDH - Lab 3 Report - Group B Download Dec 2, 2026 717 PM", entries: []).groupGuess == "Group B")
        #expect(D2LDownload(name: "Lab 3 Report", entries: []).groupGuess == nil)

        try await MainActor.run {
            let container = try CourseStore.inMemoryContainer()
            let (course, lab3) = makeCourse(container.mainContext)
            for (name, short) in [("Lab 1", "Lab 1"), ("Lab 10", "Lab 10")] {
                let lab = Lab(name: name, shortName: short)
                lab.course = course
                course.labs.append(lab)
            }
            #expect(download.labGuess(in: course.labs) === lab3)
            let ten = D2LDownload(name: "Lab 10 Report Download Dec 2, 2026 717 PM", entries: [])
            #expect(ten.labGuess(in: course.labs)?.shortName == "Lab 10")
        }
    }

    @Test(.enabled(if: SampleFiles.exists(SampleFiles.d2lFolder)))
    func readsTheSampleDownloadFolder() throws {
        let download = try D2LDownload(url: SampleFiles.d2lFolder)
        #expect(download.assignmentName == "SDH - Lab 3 Report - Group B")
        #expect(download.submissions.map(\.studentName).sorted() == ["Angela Anaconda", "Doug Dog", "Gino Ocotpus", "Sarah Snake"])
        #expect(download.otherFiles.isEmpty)   // index.html is D2L's own
        // Gino's draft and final; Doug's report and his tracker as a PDF.
        let twoPDFs = download.submissions.filter { $0.pdfs.count == 2 }
        #expect(twoPDFs.map(\.prefix).sorted() == ["3287730-4017959", "3340261-4017959"])
        #expect(download.submissions.allSatisfy { $0.prefix.hasSuffix("-4017959") && $0.submittedAt != nil })
    }

    @Test(.enabled(if: SampleFiles.exists(SampleFiles.d2lZip)))
    func readsTheSampleDownloadZip() throws {
        let download = try D2LDownload(url: SampleFiles.d2lZip)
        #expect(download.submissions.count == 4)
        #expect(download.submissions.flatMap(\.files).count == 13)
        #expect(download.submissions.flatMap(\.files).filter { !$0.isPDF }.count == 7)   // spreadsheets
    }
}

@MainActor
@Suite("Importing D2L submissions")
struct SubmissionImportTests {
    /// A download with a student who matches, one who goes by a nickname,
    /// one with two PDFs (one scanned), one with only a Word file, and one
    /// who isn't in the class list.
    static func download() -> D2LDownload {
        D2LDownload(name: "A SDH - Lab 3 Report Final Download Dec 2, 2026 717 PM", entries: [
            (d2lName("100-9", "Gino Ocotpus", "Lab 3.pdf"), makePDF("Gino's report about succinate.")),
            (d2lName("100-9", "Gino Ocotpus", "photo.png"), Data("image".utf8)),
            (d2lName("200-9", "Steven Spider", "lab3 final.pdf"), makePDF("Steve's report.")),
            (d2lName("300-9", "Sarah Snake", "scan.pdf"), makePDF(nil)),
            (d2lName("300-9", "Sarah Snake", "draft.pdf"), makePDF("Short draft.")),
            (d2lName("300-9", "Sarah Snake", "final.pdf"), makePDF(String(repeating: "Sarah's full final report. ", count: 40))),
            (d2lName("400-9", "Carol Cake", "Lab 3.docx"), Data("word".utf8)),
            (d2lName("500-9", "Doug Dog", "Lab 3.pdf"), makePDF("Doug's report.")),
            ("index.html", Data("<html></html>".utf8)),
        ])
    }

    static func classList(_ context: ModelContext) -> (Course, Lab) {
        makeCourse(context, students: [("Gino", "Ocotpus", "Group B"), ("Steve", "Spider", "Group A"),
                                       ("Sarah", "Snake", "Group B"), ("Carol", "Cake", "Group A")])
    }

    @Test func matchesStudentsAndChoosesReports() throws {
        let container = try CourseStore.inMemoryContainer()
        let context = container.mainContext
        let (course, lab) = Self.classList(context)
        let plan = SubmissionImportPlan(download: Self.download(), course: course, lab: lab)
        let rows = Dictionary(uniqueKeysWithValues: plan.rows.map { ($0.submission.studentName, $0) })

        let gino = try #require(rows["Gino Ocotpus"])
        #expect(gino.matchedAutomatically && gino.reportFile?.hasSuffix("Lab 3.pdf") == true)
        #expect(plan.isInOtherGroup(gino, group: "Group A", course: course))
        #expect(!plan.isInOtherGroup(gino, group: "Group B", course: course))

        let steven = try #require(rows["Steven Spider"])
        #expect(!steven.matchedAutomatically && steven.owner == .newStudent)

        let sarah = try #require(rows["Sarah Snake"])
        #expect(sarah.pdfsWithoutText.count == 1)
        #expect(sarah.hasReportChoice)
        #expect(sarah.reportFile?.hasSuffix("final.pdf") == true)   // the biggest

        let carol = try #require(rows["Carol Cake"])
        #expect(carol.hasNoReport)
        #expect(rows["Doug Dog"]?.owner == .newStudent)
    }

    @Test func importsAndRemembersHandPairings() throws {
        let container = try CourseStore.inMemoryContainer()
        let context = container.mainContext
        let (course, lab) = Self.classList(context)
        var plan = SubmissionImportPlan(download: Self.download(), course: course, lab: lab)
        let steve = try #require(course.students.first { $0.firstName == "Steve" })
        plan.setOwner(.student(steve.persistentModelID), ofRow: "200-9", course: course, lab: lab)

        let result = plan.apply(to: lab, course: course, group: "Group A", context: context)
        #expect(result.imported == 5)
        #expect(result.newStudents == 1)
        #expect(result.namesRemembered == 1)
        #expect(result.withoutReport == ["Carol Cake"])

        #expect(steve.d2lNames == ["Steven Spider"])
        let doug = try #require(course.students.first { $0.lastName == "Dog" })
        #expect(doug.firstName == "Doug" && doug.group == "Group A")

        let gino = try #require(course.students.first { $0.firstName == "Gino" }?.submission(for: lab))
        #expect(gino.d2lPrefix == "100-9" && gino.pdfData != nil && gino.reportID != nil)
        #expect(gino.status == .notStarted && gino.submittedAt != nil)
        #expect(gino.orderedFiles.map(\.fileName) == ["photo.png"])

        let sarah = try #require(course.students.first { $0.firstName == "Sarah" }?.submission(for: lab))
        #expect(sarah.originalFileName.hasSuffix("final.pdf"))
        #expect(sarah.orderedFiles.map(\.fileName) == ["draft.pdf", "scan.pdf"])

        let carol = try #require(course.students.first { $0.firstName == "Carol" }?.submission(for: lab))
        #expect(carol.pdfData == nil && carol.d2lPrefix == "400-9")
        #expect(carol.orderedFiles.map(\.fileName) == ["Lab 3.docx"])

        // The next download matches Steven by the remembered name, and
        // reports already imported are kept unless you choose to replace them.
        let again = SubmissionImportPlan(download: Self.download(), course: course, lab: lab)
        let steven = try #require(again.rows.first { $0.id == "200-9" })
        #expect(steven.matchedAutomatically && steven.owner == .student(steve.persistentModelID))
        #expect(steven.existingReport && !steven.willImport)
        #expect(again.apply(to: lab, course: course, group: "Group A", context: context).skipped == 4)
    }

    @Test func replacingAReportRemovesItsComments() throws {
        let container = try CourseStore.inMemoryContainer()
        let context = container.mainContext
        let (course, lab) = Self.classList(context)
        SubmissionImportPlan(download: Self.download(), course: course, lab: lab)
            .apply(to: lab, course: course, group: nil, context: context)
        let gino = try #require(course.students.first { $0.firstName == "Gino" }?.submission(for: lab))
        let firstReport = gino.reportID
        let note = Annotation(pageIndex: 0, text: "Nice")
        context.insert(note)
        note.submission = gino
        gino.annotations.append(note)

        var plan = SubmissionImportPlan(download: Self.download(), course: course, lab: lab)
        let index = try #require(plan.rows.firstIndex { $0.id == "100-9" })
        #expect(plan.rows[index].existingComments == 1)
        plan.rows[index].replaceExisting = true
        let result = plan.apply(to: lab, course: course, group: nil, context: context)
        #expect(result.replaced == 1)
        #expect(gino.annotations.isEmpty && gino.reportID != firstReport)
        #expect(gino.files.count == 1)   // the spreadsheet, not two copies
    }

    @Test func gradingTheOtherPDFInstead() throws {
        let container = try CourseStore.inMemoryContainer()
        let context = container.mainContext
        let (course, lab) = Self.classList(context)
        SubmissionImportPlan(download: Self.download(), course: course, lab: lab)
            .apply(to: lab, course: course, group: nil, context: context)
        let sarah = try #require(course.students.first { $0.firstName == "Sarah" }?.submission(for: lab))
        let final = sarah.pdfData
        let draft = try #require(sarah.files.first { $0.fileName == "draft.pdf" })
        let note = Annotation(pageIndex: 0, text: "Nice")
        context.insert(note)
        note.submission = sarah
        sarah.annotations.append(note)

        sarah.gradeInstead(draft, context: context)
        #expect(sarah.originalFileName == "draft.pdf" && sarah.pdfData != final)
        #expect(sarah.annotations.isEmpty)
        #expect(sarah.orderedFiles.map(\.fileName) == ["final.pdf", "scan.pdf"])
        #expect(sarah.files.first { $0.fileName == "final.pdf" }?.data == final)
    }

    @Test func undoTakesAnImportBackAndRedoBringsTheFilesBack() throws {
        try TestWorkspace.withFolder { folder in
            let container = try CourseStore.container(at: folder.appending(path: "course.store"))
            let context = container.mainContext
            let undo = UndoManager()
            undo.groupsByEvent = false
            let history = CourseHistory(context: context, undoManager: undo)
            let (course, lab) = Self.classList(context)
            try context.save()

            undo.beginUndoGrouping()
            history.perform("Import Submissions") {
                _ = SubmissionImportPlan(download: Self.download(), course: course, lab: lab)
                    .apply(to: lab, course: course, group: nil, context: context)
            }
            undo.endUndoGrouping()
            try context.save()
            #expect(try context.fetch(FetchDescriptor<SubmissionFile>()).count == 4)

            undo.undo()
            try context.save()
            #expect(try context.fetch(FetchDescriptor<Submission>()).isEmpty)
            #expect(try context.fetch(FetchDescriptor<SubmissionFile>()).isEmpty)
            #expect(course.students.count == 4)

            undo.redo()
            try context.save()
            let files = try context.fetch(FetchDescriptor<SubmissionFile>())
            #expect(files.count == 4 && files.allSatisfy { $0.data != nil && $0.submission != nil })
            #expect(try context.fetch(FetchDescriptor<Submission>()).filter { $0.pdfData != nil }.count == 4)
            // Steven Spider (not paired by hand here) and Doug Dog are new.
            #expect(try context.fetch(FetchDescriptor<Student>()).count == 6)
            #expect(course.students.count == 6)
        }
    }
}

@MainActor
@Suite("Grading status")
struct GradingStatusTests {
    @Test func statusFollowsScoring() throws {
        let container = try CourseStore.inMemoryContainer()
        let context = container.mainContext
        let (course, lab) = makeCourse(context, students: [("Bob", "Bobcat", "")])
        RubricImporter.apply(RubricDraft(sourceName: "Lab 3", title: "Lab 3", sections: [
            .init(title: "Title", items: [.init(text: "Explanatory", maxPoints: 1), .init(text: "AI statement", maxPoints: 0)]),
            .init(title: "Methods", items: [.init(text: "Design", maxPoints: 4), .init(text: "Units", maxPoints: 2)]),
        ]), to: lab, context: context)
        let submission = Submission()
        context.insert(submission)
        submission.lab = lab
        submission.student = course.students[0]
        let title = lab.orderedRubricSections[0]
        let methods = lab.orderedRubricSections[1]

        #expect(!submission.canMarkDone)
        submission.setDone(true)
        #expect(submission.status == .notStarted)

        submission.scoreUnscoredProficient(in: title)
        #expect(submission.status == .inProgress)
        #expect(submission.summary.earned == 1 && submission.summary.unscoredCount == 2)

        // A check never counts toward the total or the items left.
        let check = title.orderedItems[1]
        submission.setChecked(true, for: check)
        #expect(submission.isChecked(check) && submission.summary.earned == 1)

        try submission.setScore(.needsImprovement, for: methods.orderedItems[0], entered: 2.5)
        submission.scoreUnscoredProficient(in: methods)   // keeps the 2.5
        #expect(submission.summary == ScoreSummary(earned: 5.5, possible: 7, unscoredCount: 0))
        #expect(submission.canMarkDone)
        submission.setDone(true)
        #expect(submission.status == .done)

        submission.clearScores(in: methods)
        #expect(submission.status == .inProgress)
        #expect(submission.summary(for: methods).unscoredCount == 2)
    }
}
