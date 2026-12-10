import CoreGraphics
import Foundation
import PDFKit
import SwiftData
import Testing
@testable import LabGraderKit

/// Set `LABGRADER_KEEP_EXPORTS` to a folder to keep copies of the exported
/// files there for a look (the test folders themselves are always removed).
enum KeptExports {
    static func keep(_ data: Data, as name: String) {
        guard let path = ProcessInfo.processInfo.environment["LABGRADER_KEEP_EXPORTS"] else { return }
        try? data.write(to: URL(fileURLWithPath: path).appending(path: name))
    }
}

@Suite("Feedback PDFs")
struct FeedbackPDFTests {
    static let sheet = RubricSheet(
        labName: "Lab 3 - Full Report", studentName: "Gino Ocotpus",
        sections: [
            RubricSheet.Section(title: "AI statement", rows: [
                .init(text: "The AI statement is included", kind: .check, checked: true),
            ], earned: 0, possible: 0),
            RubricSheet.Section(title: "Introduction elements", rows: [
                .init(text: "Introduction content", kind: .heading),
                .init(text: "States the purpose of the experiment", kind: .scored, possible: 2,
                      level: .proficient, points: 2),
                .init(text: "Gives background with citations", kind: .scored, possible: 3,
                      level: .needsImprovement, points: 1.5),
                .init(text: "States a hypothesis", kind: .scored, possible: 1),
            ], earned: 3.5, possible: 6),
        ],
        earned: 3.5, possible: 6, unscoredCount: 1)

    /// One comment on the first line of the report's first page.
    func layout(for document: PDFDocument) throws -> CommentLayout {
        let page = try #require(document.page(at: 0))
        let line = try #require(page.selection(for: page.bounds(for: .mediaBox))?.selectionsByLine()
            .first { $0.bounds(for: page).width > 100 })
        let item = CommentLayout.Item(id: UUID(), pageIndex: 0, highlight: [line.bounds(for: page)],
                                      text: "Say what question you tested.", note: "See the lab manual, page 4.")
        let pages = ReportPages(document: document)
        return CommentLayout(items: [item], pages: pages.bounds, textColumn: pages.textColumn)
    }

    @Test func rubricShowsScoresAndTotal() throws {
        let data = RubricPDF.render(Self.sheet)
        let document = try #require(PDFDocument(data: data))
        #expect(document.pageCount == 1)
        let text = try #require(document.string)
        #expect(text.contains("Gino Ocotpus"))
        #expect(text.contains("Total: 3.5 / 6"))
        #expect(text.contains("Needs Improvement"))
        #expect(text.contains("Not scored"))
        #expect(text.contains("✓ Done"))
        KeptExports.keep(data, as: "rubric.pdf")
    }

    @Test func longRubricRunsOntoMorePages() throws {
        var sheet = Self.sheet
        sheet.sections = Array(repeating: Self.sheet.sections[1], count: 14)
        let document = try #require(PDFDocument(data: RubricPDF.render(sheet)))
        #expect(document.pageCount >= 2)
        #expect(document.page(at: 1)?.string?.contains("(continued)") == true
                    || document.page(at: 1)?.string?.contains("Introduction elements") == true)
    }

    @Test(.enabled(if: SampleFiles.exists(SampleFiles.practiceReportA)))
    func redrawnReportKeepsItsText() throws {
        let data = try Data(contentsOf: SampleFiles.practiceReportA)
        let original = try #require(PDFDocument(data: data))
        let result = FeedbackPDF.make(rubric: Self.sheet, report: data, layout: try layout(for: original))
        #expect(result.method == .redrawn)
        #expect(result.textKept)
        let document = try #require(PDFDocument(data: result.data))
        #expect(document.pageCount == original.pageCount + result.rubricPageCount)
        let firstReportPage = try #require(document.page(at: result.rubricPageCount))
        #expect(firstReportPage.bounds(for: .mediaBox).width > 612)   // widened for the comment
        #expect(firstReportPage.string?.contains("question you tested") == true)
        #expect(document.page(at: 0)?.string?.contains("Gino Ocotpus") == true)
        KeptExports.keep(result.data, as: "feedback-lab3.pdf")
    }

    /// Redrawing this Word PDF loses its text, so the comments and rubric
    /// are added to the student's own PDF instead.
    @Test(.enabled(if: SampleFiles.exists(SampleFiles.textLosingReport)))
    func reportThatLosesTextIsAddedToInstead() throws {
        let data = try Data(contentsOf: SampleFiles.textLosingReport)
        let original = try #require(PDFDocument(data: data))
        let result = FeedbackPDF.make(rubric: Self.sheet, report: data, layout: try layout(for: original))
        #expect(result.method == .originalPages)
        #expect(result.textKept)
        #expect(result.data.prefix(data.count) == data)   // the original bytes are untouched
        let document = try #require(PDFDocument(data: result.data))
        #expect(document.pageCount == original.pageCount + result.rubricPageCount)
        let firstReportPage = try #require(document.page(at: result.rubricPageCount))
        #expect(firstReportPage.bounds(for: .mediaBox).width > 612)
        let text = try #require(firstReportPage.string)
        #expect(text.contains("Succinate Dehydrogenase"))
        #expect(text.contains("question you tested"))
        #expect(document.page(at: 0)?.string?.contains("Total: 3.5 / 6") == true)

        // Every page still draws: nothing in the update broke the file.
        for index in 0..<document.pageCount {
            let page = try #require(document.page(at: index))
            #expect(page.thumbnail(of: CGSize(width: 60, height: 80), for: .mediaBox).size.width > 0)
        }
        KeptExports.keep(result.data, as: "feedback-word.pdf")
    }

    @Test(.enabled(if: SampleFiles.exists(SampleFiles.practiceReport)))
    func reportWithoutCommentsStillGetsTheRubric() throws {
        let data = try Data(contentsOf: SampleFiles.practiceReport)
        let original = try #require(PDFDocument(data: data))
        let result = FeedbackPDF.make(rubric: Self.sheet, report: data, layout: nil)
        let document = try #require(PDFDocument(data: result.data))
        #expect(document.pageCount == original.pageCount + result.rubricPageCount)
        #expect(result.textKept)
    }

    @Test func noReportMeansRubricOnly() throws {
        let result = FeedbackPDF.make(rubric: Self.sheet, report: nil, layout: nil)
        #expect(result.method == .rubricOnly)
        #expect(PDFDocument(data: result.data)?.pageCount == 1)
    }
}

@Suite("Writing ZIP archives")
struct ZipWriterTests {
    @Test func archiveReadsBack() throws {
        var writer = ZipWriter()
        let big = Data(String(repeating: "Lab report feedback. ", count: 500).utf8)
        writer.add("2207450-4017958 - Gino Ocotpus - Lab 3 - Feedback.pdf", data: big)
        writer.add("small.txt", data: Data("hi".utf8))
        writer.add("small.txt", data: Data("ignored".utf8))
        let archive = try ZipArchive(data: writer.finish())
        #expect(archive.entries.map(\.path) == ["2207450-4017958 - Gino Ocotpus - Lab 3 - Feedback.pdf", "small.txt"])
        #expect(try archive.contents(of: "small.txt") == Data("hi".utf8))
        #expect(try archive.contents(of: archive.entries[0]) == big)
        #expect(archive.entries[0].method == 8)   // compressed
    }

    @Test func checksumMatchesKnownValue() {
        #expect(CRC32.checksum(Data("123456789".utf8)) == 0xCBF4_3926)
    }

    @Test func unzipOpensTheArchive() throws {
        try TestWorkspace.withFolder { folder in
            var writer = ZipWriter()
            writer.add("Ocotpus, Gino – feedback.txt", data: Data(String(repeating: "x", count: 1000).utf8))
            let url = folder.appending(path: "test.zip")
            try writer.finish().write(to: url)
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
            process.arguments = ["-tq", url.path]
            process.standardOutput = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
            #expect(process.terminationStatus == 0)
        }
    }
}

@Suite("Student rubric workbooks")
@MainActor
struct StudentWorkbookTests {
    struct Setup {
        let container: ModelContainer
        let course: Course
        let lab: Lab
        let student: Student
        let submission: Submission
    }

    /// A course with one lab whose rubric came from a tab of the real workbook.
    func makeSetup(tab: String) throws -> Setup {
        let container = try CourseStore.inMemoryContainer()
        let context = container.mainContext
        let course = CourseFactory.makeNewCourse(in: context, name: "BIO 211")
        let template = try Data(contentsOf: SampleFiles.rubricWorkbook)
        course.rubricWorkbook = template
        let draft = try #require(RubricWorkbookReader.rubrics(in: try XLSXWorkbook(data: template))
            .first { $0.sourceName == tab })
        let lab = Lab(name: draft.suggestedLabName, shortName: draft.suggestedShortName)
        lab.rubricSheetName = draft.sourceName
        lab.course = course
        course.labs.append(lab)
        RubricImporter.apply(draft, to: lab, context: context)
        let student = Student(firstName: "Gino", lastName: "Ocotpus", orgDefinedID: "#100", group: "Group A")
        student.course = course
        course.students.append(student)
        let submission = Submission(d2lPrefix: "2207450-4017958")
        context.insert(submission)
        submission.lab = lab
        submission.student = student
        lab.submissions.append(submission)
        student.submissions.append(submission)
        return Setup(container: container, course: course, lab: lab, student: student, submission: submission)
    }

    /// Scores every item: the first scored item Needs Improvement (half
    /// points), the second Unsatisfactory, the rest Proficient, and every
    /// check checked.
    func scoreEverything(_ setup: Setup) throws -> [RubricItem] {
        let items = setup.lab.orderedRubricSections.flatMap(\.orderedItems).filter { !$0.isHeading }
        let scored = items.filter(\.isScored)
        for item in items {
            if item.isCheckOnly {
                setup.submission.setChecked(true, for: item)
            } else if item === scored[0] {
                try setup.submission.setScore(.needsImprovement, for: item, entered: item.maxPoints / 2)
            } else if item === scored[1] {
                try setup.submission.setScore(.unsatisfactory, for: item)
            } else {
                try setup.submission.setScore(.proficient, for: item)
            }
        }
        return scored
    }

    func rowOf(_ item: RubricItem, in sheet: XLSXWorkbook.Sheet) -> Int? {
        sheet.rowNumbers.first { Text.key(sheet.value(row: $0, column: 1) ?? "") == Text.key(item.text) }
    }

    /// Scores written to a student's workbook can be read back, to rebuild
    /// a lab's scores after the course file loses them.
    @Test(.enabled(if: SampleFiles.exists(SampleFiles.rubricWorkbook)))
    func scoresAreReadBackFromTheWorkbook() throws {
        let setup = try makeSetup(tab: "Rubric - Lab 3 full")
        let scored = try scoreEverything(setup)
        setup.submission.isLate = true
        let template = try #require(setup.course.rubricWorkbook)
        let (data, _) = try StudentWorkbook.update(existing: nil, template: template, submission: setup.submission)
        let before = setup.submission.scores.map { ($0.item!.uid, $0.levelRaw, $0.points) }.sorted { $0.0.uuidString < $1.0.uuidString }
        let total = setup.submission.summary.earned

        let read = try StudentWorkbook.readScores(workbook: data, template: template, lab: setup.lab, round: 1)
        #expect(read.tabName == "Rubric - Lab 3 full" && read.unmatchedItems.isEmpty)
        #expect(read.scoredCount == setup.submission.scores.count)
        #expect(abs(read.total - total) < 0.001)

        // Lost: every score cleared, then put back from the workbook.
        for item in scored { setup.submission.clearScore(for: item) }
        setup.submission.scores.forEach { setup.submission.clearScore(for: $0.item!) }
        #expect(setup.submission.scores.isEmpty)
        StudentWorkbook.apply(read, to: setup.submission)
        let after = setup.submission.scores.map { ($0.item!.uid, $0.levelRaw, $0.points) }.sorted { $0.0.uuidString < $1.0.uuidString }
        #expect(after.map(\.0) == before.map(\.0) && after.map(\.1) == before.map(\.1) && after.map(\.2) == before.map(\.2))
        #expect(setup.submission.scores.allSatisfy { !$0.fromFirstRound })

        // A workbook without the round's tab says so.
        #expect(throws: StudentWorkbookError.missingTab("Rubric - Lab 3 full Resubmit")) {
            try StudentWorkbook.readScores(workbook: data, template: template, lab: setup.lab, round: 2)
        }
        // An item cleared in the workbook (no mark) is cleared in the app.
        let blank = try StudentWorkbook.update(existing: data, template: template, submission: {
            setup.submission.clearScore(for: scored[2]); return setup.submission }()).0
        try setup.submission.setScore(.proficient, for: scored[2])
        StudentWorkbook.apply(try StudentWorkbook.readScores(workbook: blank, template: template, lab: setup.lab, round: 1),
                              to: setup.submission)
        #expect(setup.submission.score(for: scored[2]) == nil)
    }

    @Test(.enabled(if: SampleFiles.exists(SampleFiles.rubricWorkbook)))
    func fillsTheLabTabAndLeavesTheRest() throws {
        let setup = try makeSetup(tab: "Rubric - Lab 3 full")
        let scored = try scoreEverything(setup)
        let template = try #require(setup.course.rubricWorkbook)
        let (data, result) = try StudentWorkbook.update(existing: nil, template: template, submission: setup.submission)
        #expect(result.tabName == "Rubric - Lab 3 full")
        #expect(result.unmatchedItems.isEmpty)
        #expect(!result.addedTab)
        KeptExports.keep(data, as: "Ocotpus, Gino.xlsx")

        let book = try XLSXWorkbook(data: data)
        #expect(book.sheets.map(\.name) == (try XLSXWorkbook(data: template)).sheets.map(\.name))
        let sheet = try #require(book.sheet(named: "Rubric - Lab 3 full"))

        let ni = try #require(rowOf(scored[0], in: sheet))
        #expect(sheet.value(row: ni, column: 4) == "x")
        #expect(sheet.value(row: ni, column: 3) == nil)
        #expect(sheet.value(row: ni, column: 6) == ExportNames.number(scored[0].maxPoints / 2))
        let unsatisfactory = try #require(rowOf(scored[1], in: sheet))
        #expect(sheet.value(row: unsatisfactory, column: 3) == "x")
        #expect(sheet.value(row: unsatisfactory, column: 6) == "0")
        let proficient = try #require(rowOf(scored[2], in: sheet))
        #expect(sheet.value(row: proficient, column: 5) == "x")
        #expect(sheet.value(row: proficient, column: 6) == ExportNames.number(scored[2].maxPoints))

        let package = try XLSXPackage(data: data)
        let original = try XLSXPackage(data: template)
        // The proficient row keeps its formula; the Needs Improvement row has a plain number.
        let path = try #require(package.sheetPath(named: "Rubric - Lab 3 full"))
        let formulas = SheetXML(try #require(package.text(path))).formulas(inColumn: 6)
        #expect(formulas[proficient] != nil)
        #expect(formulas[ni] == nil)
        #expect(!(package.text(path) ?? "").contains("t=\"shared\""))
        // Excel recalculates on opening, and the old calculation order is gone.
        #expect(package.text("xl/workbook.xml")?.contains("fullCalcOnLoad=\"1\"") == true)
        #expect(package.data("xl/calcChain.xml") == nil)
        #expect(package.text("[Content_Types].xml")?.contains("calcChain") == false)
        #expect(package.text("xl/_rels/workbook.xml.rels")?.contains("calcChain") == false)
        // Other tabs are untouched.
        for name in ["Grade Breakdown", "Rubric - Lab 2", "Rubric - Intro"] {
            let tabPath = try #require(original.sheetPath(named: name))
            #expect(package.data(tabPath) == original.data(tabPath))
        }
    }

    @Test(.enabled(if: SampleFiles.exists(SampleFiles.rubricWorkbook)))
    func exportingAgainKeepsYourOwnEdits() throws {
        let setup = try makeSetup(tab: "Rubric - Lab 3 full")
        let scored = try scoreEverything(setup)
        let template = try #require(setup.course.rubricWorkbook)
        let (first, _) = try StudentWorkbook.update(existing: nil, template: template, submission: setup.submission)

        // The instructor types a note into the Grade Breakdown tab.
        var edited = try XLSXPackage(data: first)
        let breakdown = try #require(edited.sheetPath(named: "Grade Breakdown"))
        let breakdownXML = try #require(edited.text(breakdown)).replacingOccurrences(
            of: "</sheetData>", with: "<row r=\"90\"><c r=\"A90\" t=\"inlineStr\"><is><t>Met in office hours</t></is></c></row></sheetData>")
        edited.setText(breakdown, breakdownXML)

        // The Needs Improvement item becomes Proficient, and one score is cleared.
        try setup.submission.setScore(.proficient, for: scored[0])
        setup.submission.clearScore(for: scored[3])
        let (second, _) = try StudentWorkbook.update(existing: edited.data(), template: template,
                                                     submission: setup.submission)
        let book = try XLSXWorkbook(data: second)
        #expect(book.sheet(named: "Grade Breakdown")?.value(row: 90, column: 1) == "Met in office hours")
        let sheet = try #require(book.sheet(named: "Rubric - Lab 3 full"))
        let row = try #require(rowOf(scored[0], in: sheet))
        #expect(sheet.value(row: row, column: 4) == nil)
        #expect(sheet.value(row: row, column: 5) == "x")
        let package = try XLSXPackage(data: second)
        let tabPath = try #require(package.sheetPath(named: "Rubric - Lab 3 full"))
        let formulas = SheetXML(try #require(package.text(tabPath))).formulas(inColumn: 6)
        #expect(formulas[row] != nil)   // the formula is back
        let cleared = try #require(rowOf(scored[3], in: sheet))
        #expect((3...5).allSatisfy { sheet.value(row: cleared, column: $0) == nil })
        #expect(formulas[cleared] != nil)
    }

    @Test(.enabled(if: SampleFiles.exists(SampleFiles.rubricWorkbook)))
    func resubmissionGetsItsOwnTab() throws {
        let setup = try makeSetup(tab: "Rubric - Lab 2")
        _ = try scoreEverything(setup)
        let template = try #require(setup.course.rubricWorkbook)
        let (first, _) = try StudentWorkbook.update(existing: nil, template: template, submission: setup.submission)

        // The resubmission starts from the first round's scores.
        let resubmission = setup.submission.makeResubmission()
        let items = setup.lab.orderedRubricSections.flatMap(\.orderedItems)
        let item = try #require(items.first { $0.isScored })
        try resubmission.setScore(.proficient, for: item)
        let (second, result) = try StudentWorkbook.update(existing: first, template: template, submission: resubmission)
        #expect(result.tabName == "Rubric - Lab 2 Resubmit")
        #expect(result.addedTab)
        KeptExports.keep(second, as: "Ocotpus, Gino (resubmit).xlsx")

        let book = try XLSXWorkbook(data: second)
        #expect(book.sheets.map(\.name) == [
            "Grade Breakdown", "Rubric - Intro", "Rubric - Lab 1", "Rubric - Lab 2", "Rubric - Lab 2 Resubmit",
            "Rubric - Lab 3 full", "Rubric - Proposal",
        ])
        let firstRound = try #require(book.sheet(named: "Rubric - Lab 2"))
        let secondRound = try #require(book.sheet(named: "Rubric - Lab 2 Resubmit"))
        let row = try #require(rowOf(item, in: secondRound))
        #expect(secondRound.value(row: row, column: 5) == "x")
        #expect(firstRound.value(row: row, column: 4) == "x")   // first round: Needs Improvement, unchanged

        // The first round's tab is byte for byte what the first export wrote.
        let before = try XLSXPackage(data: first)
        let after = try XLSXPackage(data: second)
        let path = try #require(before.sheetPath(named: "Rubric - Lab 2"))
        #expect(before.data(path) == after.data(path))
        // Print areas still point at the same tabs after the new tab moved them along.
        let workbook = try #require(after.text("xl/workbook.xml"))
        #expect(workbook.contains("localSheetId=\"5\">'Rubric - Lab 3 full'"))
        #expect(workbook.contains("localSheetId=\"6\">'Rubric - Proposal'"))

        // Exporting the resubmission again reuses the tab.
        let (third, again) = try StudentWorkbook.update(existing: second, template: template, submission: resubmission)
        #expect(!again.addedTab)
        #expect(try XLSXWorkbook(data: third).sheets.count == 7)
    }

    @Test func formulasMoveLikeExcelCopiesThem() {
        #expect(FormulaShift.shift("IF(ISTEXT(C16),0,IF(ISTEXT(E16),B16,&quot;&quot;))", rows: 2, columns: 0)
                    == "IF(ISTEXT(C18),0,IF(ISTEXT(E18),B18,\"\"))")
        #expect(FormulaShift.shift("SUM($B$4:B7)&amp;\"B5\"", rows: 1, columns: 1) == "SUM($B$4:C8)&amp;\"B5\"")
        #expect(FormulaShift.shift("LOG10(A1)+'Sheet 1'!A1", rows: 1, columns: 0) == "LOG10(A2)+'Sheet 1'!A2")
    }
}

@Suite("Gradebook CSV")
struct GradebookExportTests {
    func headers() throws -> [String] {
        try #require(try CSV.read(SampleFiles.gradebook).first)
    }

    func column(_ headers: [String], _ shortName: String, _ max: Double, round: Int = 1, group: String) -> String? {
        GradebookExport.suggestedColumn(in: headers, shortName: shortName, maxPoints: max, round: round,
                                        group: group, groups: ["Group A", "Group B"])
    }

    @Test(.enabled(if: SampleFiles.exists(SampleFiles.gradebook)))
    func choosesEachLabsReportColumn() throws {
        let headers = try headers()
        #expect(column(headers, "Lab 3", 68, group: "Group A")
                    == "SDH - Lab 3 Report - Group A Points Grade <Numeric MaxPoints:68 Category:Lab 3>")
        #expect(column(headers, "Lab 3", 68, group: "Group B")
                    == "SDH - Lab 3 Report - Group B Points Grade <Numeric MaxPoints:68 Category:Lab 3>")
        #expect(column(headers, "Lab 1", 36, group: "Group B")
                    == "Fractionation - Lab 1 Report - Group B Points Grade <Numeric MaxPoints:36 Category:Lab 1>")
        #expect(column(headers, "Lab 2", 64, group: "Group A")
                    == "Photosynthesis - Lab 2 Report - Group A Points Grade <Numeric MaxPoints:64 Category:Lab 2>")
        #expect(column(headers, "Lab 2", 64, round: 2, group: "Group B")
                    == "Photosynthesis - Lab 2 Resubmit - Group B Points Grade <Numeric MaxPoints:64 Category:Lab 2>")
        #expect(column(headers, "Intro", 15, group: "Group A")
                    == "Introduction Report Points Grade <Numeric MaxPoints:15 Category:Intro Report>")
        #expect(column(headers, "IP", 52, group: "Group A")
                    == "Proposal: Final Report Points Grade <Numeric MaxPoints:52 Category:Independent Project>")
        // Only Lab 2 has a Resubmit column.
        #expect(column(headers, "Lab 3", 68, round: 2, group: "Group A") == nil)
        #expect(GradebookExport.hasResubmitColumn(in: headers, shortName: "Lab 2"))
        #expect(!GradebookExport.hasResubmitColumn(in: headers, shortName: "Lab 3"))
    }

    /// Only the written report columns are offered: Intro, Lab 1, Lab 2 and
    /// its resubmission, Lab 3, and the proposal's final report.
    @Test(.enabled(if: SampleFiles.exists(SampleFiles.gradebook)))
    func onlyReportColumnsAreOffered() throws {
        let offered = GradebookExport.reportColumns(in: try headers())
            .map { $0.replacing(/\s*Points Grade.*$/, with: "") }
        #expect(offered == [
            "Introduction Report",
            "Fractionation - Lab 1 Report - Group A",
            "Fractionation - Lab 1 Report - Group B",
            "Photosynthesis - Lab 2 Report - Group A",
            "Photosynthesis - Lab 2 Resubmit - Group A",
            "Photosynthesis - Lab 2 Report - Group B",
            "Photosynthesis - Lab 2 Resubmit - Group B",
            "SDH - Lab 3 Report - Group A",
            "SDH - Lab 3 Report - Group B",
            "Proposal: Final Report",
        ])
    }

    @Test func csvMatchesTheGradebookLayout() {
        let a = "SDH - Lab 3 Report - Group A Points Grade <Numeric MaxPoints:68 Category:Lab 3>"
        let b = "SDH - Lab 3 Report - Group B Points Grade <Numeric MaxPoints:68 Category:Lab 3>"
        let text = GradebookExport.csv(columns: [a, b], rows: [
            .init(orgDefinedID: "#100", lastName: "Ocotpus", firstName: "Gino", scores: [a: 61.5]),
            .init(orgDefinedID: "#101", lastName: "Spider", firstName: "Steve", scores: [b: 68]),
        ])
        let rows = CSV.parse(text)
        #expect(rows[0] == ["OrgDefinedId", "Last Name", "First Name", a, b, "End-of-Line Indicator"])
        #expect(rows[1] == ["#100", "Ocotpus", "Gino", "61.5", "", "#"])
        #expect(rows[2] == ["#101", "Spider", "Steve", "", "68", "#"])
    }

    @Test func numbersUseAPoint() {
        #expect(ExportNames.number(12.5) == "12.5")
        #expect(ExportNames.number(52) == "52")
        #expect(ExportNames.number(1.25) == "1.25")
        #expect(ExportNames.number(1234) == "1234")
    }
}

@Suite("Resubmission round")
@MainActor
struct ResubmissionTests {
    @Test func resubmissionStartsFromFirstRoundScoresAndStaysSeparate() throws {
        let container = try CourseStore.inMemoryContainer()
        let context = container.mainContext
        let course = CourseFactory.makeNewCourse(in: context, name: "BIO 211")
        let lab = Lab(name: "Lab 2", shortName: "Lab 2")
        lab.hasResubmission = true
        lab.course = course
        course.labs.append(lab)
        let section = RubricSection(title: "Results", sortOrder: 0)
        section.lab = lab
        lab.rubricSections.append(section)
        let first = RubricItem(text: "Figure has a caption", maxPoints: 2, sortOrder: 0)
        let second = RubricItem(text: "Axes are labeled", maxPoints: 2, sortOrder: 1)
        for item in [first, second] {
            item.section = section
            section.items.append(item)
        }
        let student = Student(firstName: "Steve", lastName: "Spider")
        student.course = course
        course.students.append(student)

        let round1 = student.makeSubmission(for: lab, round: 1, context: context)
        try round1.setScore(.needsImprovement, for: first, entered: 1)
        try round1.setScore(.proficient, for: second)
        round1.setDone(true)

        let round2 = student.makeSubmission(for: lab, round: 2, context: context)
        #expect(round2.round == 2)
        #expect(round2.summary.earned == 3)
        #expect(round2.status == .inProgress)
        try round2.setScore(.proficient, for: first)
        #expect(round2.summary.earned == 4)
        #expect(round1.summary.earned == 3)   // the first round is unchanged
        #expect(student.submission(for: lab)?.uid == round1.uid)
        #expect(student.submission(for: lab, round: 2)?.uid == round2.uid)
        #expect(student.makeSubmission(for: lab, round: 2, context: context).uid == round2.uid)
        #expect(round2.rubricSheet.roundName == "Resubmission")
    }
}

@Suite("Student workbook names")
@MainActor
struct WorkbookNameTests {
    func student() throws -> (ModelContainer, Student) {
        let container = try CourseStore.inMemoryContainer()
        let student = Student(firstName: "Bob", lastName: "Bobcat")
        container.mainContext.insert(student)
        return (container, student)
    }

    @Test func nameIsFollowedByTheRubricWorkbooksName() throws {
        let (container, bob) = try student()
        defer { withExtendedLifetime(container) {} }
        #expect(ExportNames.workbookFileName(for: bob, workbookName: "211 - Rubrics 202630.xlsx")
                == "Bobcat, Bob 211 - Rubrics 202630.xlsx")
        // A course without a workbook name keeps the older name.
        #expect(ExportNames.workbookFileName(for: bob, workbookName: "") == "Bobcat, Bob.xlsx")
        // The Export sheet describes the name with this.
        #expect(ExportNames.workbookFileNamePattern(workbookName: "211 - Rubrics 202630.xlsx")
                    == "Last, First 211 - Rubrics 202630.xlsx")
        #expect(ExportNames.workbookFileNamePattern(workbookName: "") == "Last, First.xlsx")
    }

    @Test func olderWorkbookIsRenamedNotCopied() throws {
        let (container, bob) = try student()
        defer { withExtendedLifetime(container) {} }
        try TestWorkspace.withFolder { folder in
            let older = folder.appending(path: "Bobcat, Bob.xlsx")
            try Data("filled in".utf8).write(to: older)
            let url = try ExportNames.workbookURL(for: bob, workbookName: "211 - Rubrics 202630.xlsx", in: folder)
            #expect(url.lastPathComponent == "Bobcat, Bob 211 - Rubrics 202630.xlsx")
            #expect(try String(contentsOf: url, encoding: .utf8) == "filled in")
            #expect(!FileManager.default.fileExists(atPath: older.path))
            // Already renamed: asking again finds the same file.
            #expect(try ExportNames.workbookURL(for: bob, workbookName: "211 - Rubrics 202630.xlsx", in: folder) == url)
            #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == [url.lastPathComponent])
        }
    }

    @Test func newerWorkbookWinsOverAnOlderOne() throws {
        let (container, bob) = try student()
        defer { withExtendedLifetime(container) {} }
        try TestWorkspace.withFolder { folder in
            try Data("old".utf8).write(to: folder.appending(path: "Bobcat, Bob.xlsx"))
            let newer = folder.appending(path: "Bobcat, Bob 211 - Rubrics 202630.xlsx")
            try Data("new".utf8).write(to: newer)
            let url = try ExportNames.workbookURL(for: bob, workbookName: "211 - Rubrics 202630.xlsx", in: folder)
            #expect(try String(contentsOf: url, encoding: .utf8) == "new")
        }
    }
}
