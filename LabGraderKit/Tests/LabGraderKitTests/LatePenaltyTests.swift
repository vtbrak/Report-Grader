import Foundation
import PDFKit
import SwiftData
import Testing
@testable import LabGraderKit

@Suite("Late penalty")
@MainActor
struct LatePenaltyTests {
    let workbooks = StudentWorkbookTests()

    @Test(.enabled(if: SampleFiles.exists(SampleFiles.rubricWorkbook)))
    func lateTakesFivePointsOffTheTotalOnly() throws {
        let setup = try workbooks.makeSetup(tab: "Rubric - Lab 3 full")
        _ = try workbooks.scoreEverything(setup)
        let submission = setup.submission
        let earned = submission.summary.earned
        #expect(submission.total == earned)

        submission.isLate = true
        #expect(submission.summary.earned == earned)          // the rubric scores as normal
        #expect(submission.latePenalty == 5)
        #expect(submission.total == earned - 5)
        #expect(submission.canMarkDone)
    }

    @Test func totalNeverGoesBelowZero() throws {
        let container = try CourseStore.inMemoryContainer()
        let submission = Submission()
        container.mainContext.insert(submission)
        submission.isLate = true
        #expect(submission.total == 0)
    }

    @Test(.enabled(if: SampleFiles.exists(SampleFiles.rubricWorkbook)))
    func gradebookGetsTheTotalAfterThePenalty() throws {
        let setup = try workbooks.makeSetup(tab: "Rubric - Lab 3 full")
        _ = try workbooks.scoreEverything(setup)
        setup.submission.isLate = true
        let column = "SDH - Lab 3 Report - Group A Points Grade"
        let (text, count) = GradebookExport.csv(
            course: setup.course, targets: [(setup.lab, 1)],
            columns: [.init(lab: setup.lab.uid, round: 1, group: "Group A"): column], include: { _ in true })
        #expect(count == 1)
        let row = try #require(CSV.parse(text).last)
        #expect(row[3] == ExportNames.number(setup.submission.summary.earned - 5))
    }

    @Test func feedbackPDFShowsThePenalty() throws {
        var sheet = FeedbackPDFTests.sheet
        sheet.latePenalty = 5
        sheet.earned = 30
        sheet.possible = 36
        let text = try #require(PDFDocument(data: RubricPDF.render(sheet))?.string)
        #expect(text.contains("Rubric: 30 / 36"))
        #expect(text.contains("Late penalty: −5"))
        #expect(text.contains("Total: 25 / 36"))
        #expect(!text.contains("Total: 30"))
        // Without it, there's no penalty line.
        let plain = try #require(PDFDocument(data: RubricPDF.render(FeedbackPDFTests.sheet))?.string)
        #expect(!plain.contains("Late penalty"))
    }

    @Test(.enabled(if: SampleFiles.exists(SampleFiles.rubricWorkbook)))
    func workbookTakesThePenaltyOffTheFinalGrade() throws {
        let setup = try workbooks.makeSetup(tab: "Rubric - Lab 3 full")
        _ = try workbooks.scoreEverything(setup)
        let template = try #require(setup.course.rubricWorkbook)
        setup.submission.isLate = true
        let (late, _) = try StudentWorkbook.update(existing: nil, template: template, submission: setup.submission)

        func gradeCell(_ data: Data) throws -> (formula: String?, note: String?) {
            let package = try XLSXPackage(data: data)
            let path = try #require(package.sheetPath(named: "Rubric - Lab 3 full"))
            let formula = SheetXML(try #require(package.text(path))).formulas(inColumn: 6)[2]
            let note = try XLSXWorkbook(data: data).sheet(named: "Rubric - Lab 3 full")?.value(row: 2, column: 7)
            return (formula, note)
        }
        let lateCell = try gradeCell(late)
        #expect(lateCell.formula?.hasPrefix("IF(SUM(F5:F314)&gt;0, MAX(0,SUM(E7,") == true)
        #expect(lateCell.formula?.contains(")-5),\"\")&amp;\"/\"&amp;SUM(B:B)") == true)
        #expect(lateCell.note == "Late: −5 points")
        KeptExports.keep(late, as: "Ocotpus, Gino (late).xlsx")

        // Exported again after the late mark is taken off: the plain formula, no note.
        setup.submission.isLate = false
        let (onTime, _) = try StudentWorkbook.update(existing: late, template: template, submission: setup.submission)
        let onTimeCell = try gradeCell(onTime)
        let templatePackage = try XLSXPackage(data: template)
        let templatePath = try #require(templatePackage.sheetPath(named: "Rubric - Lab 3 full"))
        #expect(onTimeCell.formula == SheetXML(try #require(templatePackage.text(templatePath))).formulas(inColumn: 6)[2])
        #expect(onTimeCell.note == nil)
    }
}
