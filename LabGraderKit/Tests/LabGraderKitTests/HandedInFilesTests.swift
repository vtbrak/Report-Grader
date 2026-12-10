import Foundation
import SwiftData
import Testing
@testable import LabGraderKit

/// A small .xlsx with these rows on one sheet.
func makeWorkbook(_ rows: [[String]]) -> Data {
    func column(_ index: Int) -> String { String(UnicodeScalar(UInt8(65 + index))) }
    var sheet = #"<?xml version="1.0" encoding="UTF-8"?><worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData>"#
    for (r, row) in rows.enumerated() {
        sheet += "<row r=\"\(r + 1)\">"
        for (c, value) in row.enumerated() where !value.isEmpty {
            let ref = "\(column(c))\(r + 1)"
            if Double(value) != nil {
                sheet += "<c r=\"\(ref)\"><v>\(value)</v></c>"
            } else {
                sheet += "<c r=\"\(ref)\" t=\"inlineStr\"><is><t>\(value)</t></is></c>"
            }
        }
        sheet += "</row>"
    }
    sheet += "</sheetData></worksheet>"
    var zip = ZipWriter()
    zip.add("[Content_Types].xml", data: Data(#"<?xml version="1.0" encoding="UTF-8"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"/>"#.utf8))
    zip.add("xl/workbook.xml", data: Data(#"<?xml version="1.0" encoding="UTF-8"?><workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets><sheet name="Sheet1" sheetId="1" r:id="rId1"/></sheets></workbook>"#.utf8))
    zip.add("xl/_rels/workbook.xml.rels", data: Data(#"<?xml version="1.0" encoding="UTF-8"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/></Relationships>"#.utf8))
    zip.add("xl/worksheets/sheet1.xml", data: Data(sheet.utf8))
    return zip.finish()
}

let dataRows = [["Light (lux)", "Rep 1", "Rep 2", "Rep 3"], ["4500", "0.012", "0.015", "0.011"],
                ["11000", "0.021", "0.019", "0.024"], ["15500", "0.022", "0.025", "0.020"]]
let trackerRows = [["Article link", "Citation", "Why it's useful"],
                   ["https://doi.org/10.1/abc", "Smith 2019", "Shows photoinhibition"]]

@Suite("Spotting the data file and research tracker")
struct ExtraFileDetectorTests {
    @Test func spreadsheets() {
        #expect(ExtraFileDetector.kind(fileName: "Hill data.xlsx", data: makeWorkbook(dataRows)) == .dataFile)
        #expect(ExtraFileDetector.kind(fileName: "sources.xlsx", data: makeWorkbook(trackerRows)) == .researchTracker)
        #expect(ExtraFileDetector.kind(fileName: "Research Tracker.xlsx", data: makeWorkbook(dataRows)) == .researchTracker)
        // A spreadsheet without numbers, like a writing reflection, is neither.
        #expect(ExtraFileDetector.kind(fileName: "reflection.xlsx", data: makeWorkbook([["I learned a lot"]])) == nil)
        #expect(ExtraFileDetector.kind(fileName: "data.csv", data: Data("a,b\n1,2\n3,4\n5,6\n".utf8)) == .dataFile)
        // Old .xls files can't be read, so the name decides.
        #expect(ExtraFileDetector.kind(fileName: "results.xls", data: Data("binary".utf8)) == .dataFile)
        #expect(ExtraFileDetector.kind(fileName: "my tracker.xls", data: Data("binary".utf8)) == .researchTracker)
        #expect(ExtraFileDetector.kind(fileName: "Lab 3.docx", data: Data("word".utf8)) == nil)
    }

    @Test func pdfs() {
        let numbers = (1...40).map { String(format: "%.3f", Double($0) / 7) }.joined(separator: " ")
        #expect(ExtraFileDetector.kind(fileName: "printout.pdf", data: makePDF("Rate data " + numbers)) == .dataFile)
        #expect(ExtraFileDetector.kind(fileName: "sources.pdf", data: makePDF("Article link Citation Notes https://doi.org")) == .researchTracker)
        #expect(ExtraFileDetector.kind(fileName: "Research tracker.pdf", data: makePDF("anything")) == .researchTracker)
        #expect(ExtraFileDetector.kind(fileName: "Lab 3.pdf", data: makePDF(String(repeating: "Succinate dehydrogenase was measured at 600 nm in 3 reactions. ", count: 20))) == nil)
    }

    @Test(.enabled(if: SampleFiles.exists(SampleFiles.practiceReportA)))
    func aRealReportIsNeither() throws {
        #expect(ExtraFileDetector.kind(fileName: "Lab 3a.pdf", data: try Data(contentsOf: SampleFiles.practiceReportA)) == nil)
        #expect(ExtraFileDetector.kind(fileName: "Lab 3b.pdf", data: try Data(contentsOf: SampleFiles.practiceReport)) == nil)
    }

    /// The real download has 3 data files and 2 research trackers as Excel
    /// files, and one data file sent as a PDF (a student's second PDF).
    /// None of the reports is mistaken for either.
    @Test(.enabled(if: SampleFiles.exists(SampleFiles.d2lZip)))
    func realDownloadsFilesAreSorted() throws {
        let submissions = try D2LDownload(url: SampleFiles.d2lZip).submissions
        let kinds = submissions.flatMap(\.files).map { ExtraFileDetector.kind(fileName: $0.parts.originalName, data: $0.data) }
        #expect(kinds.filter { $0 == .dataFile }.count == 4)
        #expect(kinds.filter { $0 == .researchTracker }.count == 2)
        #expect(kinds.filter { $0 == nil }.count == 6)
        let pdfKinds = submissions.flatMap(\.pdfs).map { ExtraFileDetector.kind(fileName: $0.parts.originalName, data: $0.data) }
        #expect(pdfKinds.filter { $0 == .dataFile }.count == 1)
        // So the student with two PDFs no longer has a report to choose between.
        let twoPDFs = try #require(submissions.first { $0.pdfs.count == 2 })
        #expect(twoPDFs.pdfs.filter { ExtraFileDetector.kind(fileName: $0.parts.originalName, data: $0.data) == nil }.count == 1)
    }
}

@MainActor
@Suite("Data file and research tracker on import")
struct HandedInImportTests {
    /// A lab whose rubric has both items, like Lab 2 and Lab 3.
    static func course(_ context: ModelContext) -> (Course, Lab, data: RubricItem, tracker: RubricItem) {
        let (course, lab) = makeCourse(context, students: [("Gino", "Ocotpus", ""), ("Sarah", "Snake", ""),
                                                           ("Carol", "Cake", ""), ("Bob", "Bobcat", "")])
        let section = RubricSection(title: "Figure Elements")
        let data = RubricItem(text: "Excel File is submitted, clearly labeled, and calculations are present", maxPoints: 2, sortOrder: 0)
        let tracker = RubricItem(text: "Research Tracker is submitted on D2L", maxPoints: 1, sortOrder: 1)
        context.insert(section)
        section.lab = lab
        lab.rubricSections.append(section)
        for item in [data, tracker] {
            context.insert(item)
            item.section = section
            section.items.append(item)
        }
        return (course, lab, data, tracker)
    }

    static func download() -> D2LDownload {
        let numbers = (1...40).map { String(format: "%.3f", Double($0) / 7) }.joined(separator: " ")
        return D2LDownload(name: "Lab 3 Report Download Dec 2, 2026 717 PM", entries: [
            // Both, as Excel files.
            (d2lName("100-9", "Gino Ocotpus", "Lab 3.pdf"), makePDF("Gino's report about succinate.")),
            (d2lName("100-9", "Gino Ocotpus", "data.xlsx"), makeWorkbook(dataRows)),
            (d2lName("100-9", "Gino Ocotpus", "sources.xlsx"), makeWorkbook(trackerRows)),
            // A data file sent as a PDF bigger than the report, and no tracker.
            (d2lName("200-9", "Sarah Snake", "final.pdf"), makePDF("Sarah's report.")),
            (d2lName("200-9", "Sarah Snake", "printout.pdf"), makePDF(String(repeating: numbers + " ", count: 6))),
            // Neither, plus a file that's neither.
            (d2lName("300-9", "Carol Cake", "Lab 3.pdf"), makePDF("Carol's report.")),
            (d2lName("300-9", "Carol Cake", "notes.docx"), Data("word".utf8)),
        ])
    }

    @Test func spotsTheFilesAndLeavesThemOut() throws {
        let container = try CourseStore.inMemoryContainer()
        let context = container.mainContext
        let (course, lab, dataItem, trackerItem) = Self.course(context)
        let plan = SubmissionImportPlan(download: Self.download(), course: course, lab: lab)
        let rows = Dictionary(uniqueKeysWithValues: plan.rows.map { ($0.submission.studentName, $0) })

        let gino = try #require(rows["Gino Ocotpus"])
        #expect(gino.handIn(.dataFile) == .handedIn && gino.handIn(.researchTracker) == .handedIn)
        #expect(gino.keptFiles.isEmpty)
        let sarah = try #require(rows["Sarah Snake"])
        #expect(sarah.handIn(.dataFile) == .handedInAsPDF && sarah.handIn(.researchTracker) == .missing)
        // The bigger PDF is the data file, so it isn't picked as the report.
        #expect(sarah.reportFile?.hasSuffix("final.pdf") == true)
        #expect(!sarah.hasReportChoice)
        let carol = try #require(rows["Carol Cake"])
        #expect(carol.handIn(.dataFile) == .missing && carol.handIn(.researchTracker) == .missing)
        #expect(carol.keptFiles.map(\.parts.originalName) == ["notes.docx"])

        let result = plan.apply(to: lab, course: course, group: nil, context: context)
        #expect(result.missing == [.dataFile: 1, .researchTracker: 2])
        #expect(result.itemsScored == 6)

        func submission(_ first: String) throws -> Submission {
            try #require(course.students.first { $0.firstName == first }?.submission(for: lab))
        }
        let ginos = try submission("Gino")
        #expect(ginos.files.isEmpty)              // the data file and tracker aren't kept
        #expect(ginos.handIn(.dataFile) == .handedIn)
        #expect(ginos.score(for: dataItem)?.level == .proficient)
        #expect(ginos.score(for: trackerItem)?.points == 1)
        #expect(ginos.status == .notStarted)      // scored for them, not started by the grader
        let sarahs = try submission("Sarah")
        #expect(sarahs.originalFileName.hasSuffix("final.pdf"))
        #expect(sarahs.handIn(.dataFile) == .handedInAsPDF)
        #expect(sarahs.score(for: dataItem)?.level == .proficient)
        #expect(sarahs.score(for: trackerItem)?.level == .unsatisfactory)
        let carols = try submission("Carol")
        #expect(carols.files.map(\.fileName) == ["notes.docx"])
        #expect(carols.score(for: dataItem)?.points == 0)
        // Not in the download: nothing marked or scored.
        #expect(course.students.first { $0.firstName == "Bob" }?.submission(for: lab) == nil)
    }

    @Test func marksCanBeChangedByHand() throws {
        let container = try CourseStore.inMemoryContainer()
        let context = container.mainContext
        let (course, lab, dataItem, trackerItem) = Self.course(context)
        var plan = SubmissionImportPlan(download: Self.download(), course: course, lab: lab)
        let sarah = try #require(plan.rows.first { $0.submission.studentName == "Sarah Snake" })
        let printout = try #require(sarah.submission.files.first { $0.fileName.hasSuffix("printout.pdf") })

        // The printout was really the tracker: moving it there takes it off the data file.
        plan.setHandIn(.file(printout.fileName), for: .researchTracker, ofRow: sarah.id)
        var row = try #require(plan.rows.first { $0.id == sarah.id })
        #expect(row.handIn(.researchTracker) == .handedInAsPDF && row.handIn(.dataFile) == .missing)
        // The data file was handed in some other way.
        plan.setHandIn(.elsewhere, for: .dataFile, ofRow: sarah.id)
        // Neither after all: the printout is kept, and could be graded.
        plan.setHandIn(.missing, for: .researchTracker, ofRow: sarah.id)
        row = try #require(plan.rows.first { $0.id == sarah.id })
        #expect(row.handIn(.dataFile) == .handedIn && row.handIn(.researchTracker) == .missing)
        #expect(row.keptFiles.map(\.fileName) == [printout.fileName])
        #expect(row.hasReportChoice)

        // An item already scored isn't changed by importing.
        let student = try #require(course.students.first { $0.firstName == "Sarah" })
        let existing = student.makeSubmission(for: lab, round: 1, context: context)
        _ = try existing.setScore(.unsatisfactory, for: dataItem)
        plan = SubmissionImportPlan(download: Self.download(), course: course, lab: lab)
        plan.apply(to: lab, course: course, group: nil, context: context)
        #expect(existing.score(for: dataItem)?.level == .unsatisfactory)
        #expect(existing.score(for: trackerItem)?.level == .unsatisfactory)
        #expect(existing.handIn(.dataFile) == .handedInAsPDF)
    }

    @Test func onlyTheFilesALabExpects() throws {
        let container = try CourseStore.inMemoryContainer()
        let context = container.mainContext
        // A lab with no rubric items for them, like Lab 1's tracker.
        let (course, lab) = makeCourse(context, students: [("Gino", "Ocotpus", "")])
        #expect(lab.expectsDataFile && !lab.expectsResearchTracker)
        var plan = SubmissionImportPlan(download: Self.download(), course: course, lab: lab)
        var gino = try #require(plan.rows.first { $0.submission.studentName == "Gino Ocotpus" })
        #expect(gino.handIns.keys.sorted { $0.rawValue < $1.rawValue } == [.dataFile])
        // The tracker isn't expected, so it's kept as an other file.
        #expect(gino.keptFiles.map(\.parts.originalName) == ["sources.xlsx"])

        // Set by hand for the lab: now both.
        lab.trackerExpectedSetting = true
        plan = SubmissionImportPlan(download: Self.download(), course: course, lab: lab)
        gino = try #require(plan.rows.first { $0.submission.studentName == "Gino Ocotpus" })
        #expect(gino.handIn(.researchTracker) == .handedIn)
        // Turned off: neither is checked.
        lab.dataFileExpectedSetting = false
        lab.trackerExpectedSetting = false
        plan = SubmissionImportPlan(download: Self.download(), course: course, lab: lab)
        #expect(plan.rows.allSatisfy { $0.handIns.isEmpty })
        plan.apply(to: lab, course: course, group: nil, context: context)
        #expect(course.students[0].submission(for: lab)?.handIn(.dataFile) == nil)
    }

    @Test(.enabled(if: SampleFiles.exists(SampleFiles.rubricWorkbook)))
    func realRubricItemsAreFound() throws {
        let workbook = try XLSXWorkbook(url: SampleFiles.rubricWorkbook)
        let container = try CourseStore.inMemoryContainer()
        let context = container.mainContext
        var found: [String: [ExtraFile]] = [:]
        for draft in try RubricWorkbookReader.rubrics(in: workbook) {
            let lab = Lab(name: draft.title)
            context.insert(lab)
            RubricImporter.apply(draft, to: lab, context: context)
            found[draft.sourceName] = ExtraFile.allCases.filter { lab.rubricItem(for: $0) != nil }
            #expect(lab.expectsResearchTracker == (lab.rubricItem(for: .researchTracker) != nil))
        }
        #expect(found["Rubric - Intro"] == [])
        #expect(found["Rubric - Lab 1"] == [.dataFile])
        #expect(found["Rubric - Lab 2"] == [.dataFile, .researchTracker])
        #expect(found["Rubric - Lab 3 full"] == [.dataFile, .researchTracker])
        #expect(found["Rubric - Proposal"] == [.researchTracker])
    }
}
