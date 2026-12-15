import Foundation
import SwiftData
import Testing
@testable import LabGraderKit

/// Undo keeps reports without loading them all, and files students hand in
/// can't crash the app, use up its memory, or run when opened.
@MainActor
@Suite("Memory and safety")
struct SafetyTests {
    typealias Fixture = ResubmissionReviewTests.Fixture

    // MARK: Undo and memory

    @Test func aWholeCourseStepDoesNotLoadReports() throws {
        try TestWorkspace.withFolder { folder in
            let f = try Fixture(folder: folder)
            defer { withExtendedLifetime(f.container) {} }
            #expect(f.undo.levelsOfUndo == CourseHistory.undoLimit)
            f.undo.beginUndoGrouping()
            f.history.perform("Rename Course") { f.course.name = "BIO 212" }
            f.undo.endUndoGrouping()
            #expect(f.history.reports.data.isEmpty)       // watched, not copied
            try f.context.save()
            f.undo.undo()
            #expect(f.course.name == "BIO 211")
            #expect(f.first.hasReport && f.first.pdfData != nil)
        }
    }

    @Test func aReplacedReportComesBackAfterSaving() throws {
        try TestWorkspace.withFolder { folder in
            let f = try Fixture(folder: folder)
            defer { withExtendedLifetime(f.container) {} }
            let original = try #require(f.first.pdfData)
            let second = makePDF("Bob's second try.")
            f.undo.beginUndoGrouping()
            f.history.perform("Replace Report", scope: .init(student: f.bob, lab: f.lab)) {
                f.first.setReport(second, fileName: "second.pdf")
            }
            f.undo.endUndoGrouping()
            #expect(f.history.reports.data.count == 1)    // just the replaced one
            try f.context.save()
            f.undo.undo()
            try f.context.save()
            #expect(f.first.pdfData == original)
            f.undo.redo()
            #expect(f.first.pdfData == second)
        }
    }

    @Test func deletedStudentsReportsComeBackAfterSaving() throws {
        try TestWorkspace.withFolder { folder in
            let f = try Fixture(folder: folder)
            defer { withExtendedLifetime(f.container) {} }
            let original = try #require(f.first.pdfData)
            f.undo.beginUndoGrouping()
            f.history.record("Delete Student")         // as the app's direct-record steps do
            f.course.students.removeAll { $0.uid == f.bob.uid }
            f.context.delete(f.bob)
            f.undo.endUndoGrouping()
            try f.context.save()                       // the deleted bytes are kept as it saves
            #expect(f.history.reports.data.count == 2)  // the report and the other file
            f.undo.undo()
            try f.context.save()
            let saved = try ModelContext(f.container).fetch(FetchDescriptor<Submission>())
            #expect(saved.first?.pdfData == original)
            #expect(saved.first?.files.first?.data == Data("x".utf8))
        }
    }

    @Test func olderReportsGetAnIDSoNoneHasToBeLoaded() throws {
        try TestWorkspace.withFolder { folder in
            let f = try Fixture(folder: folder)
            defer { withExtendedLifetime(f.container) {} }
            f.first.reportID = nil                     // as in a course file from before IDs
            #expect(!f.first.hasReport)
            #expect(try CourseState.giveReportsIDs(in: f.context) == 1)
            #expect(f.first.hasReport)
            #expect(try CourseState.giveReportsIDs(in: f.context) == 0)
        }
    }

    // MARK: Spreadsheets and zips

    @Test func hugeCellReferencesAreIgnored() {
        #expect(columnNumber(fromCellReference: "XFD1") == 16_384)
        #expect(columnNumber(fromCellReference: "XFE1") == nil)
        #expect(columnNumber(fromCellReference: "ZZZZZZZZZZZZZZ1") == nil)     // once overflowed
        let sheet = """
        <worksheet><sheetData>
        <row r="9223372036854775807"><c r="A9223372036854775807" t="inlineStr"><is><t>far</t></is></c></row>
        <row><c r="ZZZZZZZ2" t="inlineStr"><is><t>wide</t></is></c><c t="inlineStr"><is><t>next</t></is></c></row>
        <row r="3"><c r="B3"><v>4</v></c></row>
        </sheetData></worksheet>
        """
        let cells = SheetParser.parse(Data(sheet.utf8), sharedStrings: [])
        #expect(cells.keys.allSatisfy { $0 <= 1_048_576 })
        #expect(cells.values.allSatisfy { $0.keys.allSatisfy { $0 <= 16_384 } })
        #expect(cells[3]?[2] == "4")
        let workbookSheet = XLSXWorkbook.Sheet(name: "S", cells: [1: [2: "x"]])
        #expect(workbookSheet.row(1, columns: Int.max).count == 16_384)
        #expect(workbookSheet.row(1, columns: 0).isEmpty)
    }

    @Test func zipBombsAreRefused() throws {
        var writer = ZipWriter()
        writer.add("xl/worksheets/sheet1.xml", data: Data(count: 40 << 20))   // 40 MB of zeros packs very small
        writer.add("ok.txt", data: Data(String(repeating: "cells ", count: 5000).utf8))
        let archive = try ZipArchive(data: writer.finish())
        #expect(throws: ZipError.self) { try archive.contents(of: "xl/worksheets/sheet1.xml") }
        #expect(try archive.contents(of: "ok.txt").count == 30_000)
    }

    // MARK: PDFs

    func pdf(_ body: String) -> Data { Data(body.utf8) }

    @Test func damagedPDFsGiveErrorsNotCrashes() {
        let cases: [(String, String)] = [
            ("negative table count", "%PDF-1.4\nxref\n0 -1\ntrailer\n<< /Root 1 0 R >>\nstartxref\n9\n%%EOF"),
            ("huge table count", "%PDF-1.4\nxref\n0 99999999999\ntrailer\n<< >>\nstartxref\n9\n%%EOF"),
            ("offset past the end", "%PDF-1.4\nxref\n0 2\n0000000000 65535 f \n9999999999 00000 n \ntrailer\n<< /Root 1 0 R /Size 2 >>\nstartxref\n9\n%%EOF"),
            ("startxref past the end", "%PDF-1.4\nstartxref\n99999999\n%%EOF"),
            ("startxref negative", "%PDF-1.4\nstartxref\n-5\n%%EOF"),
            ("huge stream length", "%PDF-1.4\n1 0 obj\n<< /Type /XRef /Length 9223372036854775807 /W [1 2 1] >>\nstream\nabc\nendstream\nendobj\nstartxref\n9\n%%EOF"),
            ("bad xref widths", "%PDF-1.4\n1 0 obj\n<< /Type /XRef /Length 3 /W [-1 2 1] >>\nstream\nabc\nendstream\nendobj\nstartxref\n9\n%%EOF"),
            ("bad xref index", "%PDF-1.4\n1 0 obj\n<< /Type /XRef /Length 3 /W [1 1 1] /Index [5 -3] >>\nstream\nabc\nendstream\nendobj\nstartxref\n9\n%%EOF"),
            ("deep nesting", "%PDF-1.4\nxref\n0 1\n0000000000 65535 f \ntrailer\n<< /Root " + String(repeating: "[", count: 100_000) + " >>\nstartxref\n9\n%%EOF"),
            ("dictionary at the very end", "%PDF-1.4\nxref\n0 1\n0000000000 65535 f \ntrailer\n<< /Root 1 0 R >"),
        ]
        for (name, body) in cases {
            #expect(throws: (any Error).self, "\(name)") { _ = try PDFReader(data: pdf(body)).pages() }
        }
        #expect(throws: (any Error).self) { _ = try PDFReader.unpredict([1, 2, 3], columns: -4, colors: 1, bitsPerComponent: 8) }
        #expect(throws: (any Error).self) { _ = try PDFReader.unpredict([1, 2, 3], columns: Int.max, colors: 3, bitsPerComponent: 8) }
    }

    @Test func pdfStreamBombsAreRefused() throws {
        var writer = ZipWriter()
        writer.add("x", data: Data(count: 300 << 20))          // packs 300 MB of zeros with deflate
        let packed = try ZipArchive(data: writer.finish())
        let entry = try #require(packed.entry("x"))
        let finished = writer.finish()
        // The raw deflate bytes of the entry, as a PDF stream would hold them.
        let start = 30 + entry.path.utf8.count
        let raw = [UInt8](finished[start..<(start + entry.compressedSize)])
        #expect(throws: (any Error).self) { _ = try PDFReader.inflate(raw) }
    }

    // MARK: Opening students' files

    @Test func studentFilesOpenOnlyAsDocuments() {
        #expect(StudentFileCopy.isDocument("Data.xlsx"))
        #expect(StudentFileCopy.isDocument("Report.PDF"))
        #expect(!StudentFileCopy.isDocument("Data.xlsx.app"))
        #expect(!StudentFileCopy.isDocument("run.command"))
        #expect(!StudentFileCopy.isDocument("link.webloc"))
        #expect(!StudentFileCopy.isDocument("Settings.terminal"))
        // A right-to-left mark makes "Datappa.xlsx" read as "Dataxslx.app".
        let disguised = "Data\u{202E}xslx.app"
        #expect(StudentFileCopy.cleanName(disguised) == "Dataxslx.app")
        #expect(!StudentFileCopy.isDocument(disguised))
        #expect(StudentFileCopy.cleanName("../.hidden/x:y") == "-.hidden-x-y")
        #expect(StudentFileCopy.cleanName("\u{200B}") == "File")
    }

    @Test func copiesAreMarkedPrivateAndCleanedUp() throws {
        try TestWorkspace.withFolder { folder in
            let now = Date()
            let old = try StudentFileCopy.write(Data("old".utf8), named: "old.csv", id: UUID(), in: folder,
                                                now: now.addingTimeInterval(-3 * 24 * 3600))
            try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-3 * 24 * 3600)],
                                                  ofItemAtPath: old.deletingLastPathComponent().path)
            let url = try StudentFileCopy.write(Data("cells".utf8), named: "Data\u{202E}.csv", id: UUID(), in: folder, now: now)
            #expect(url.lastPathComponent == "Data.csv")
            #expect(try Data(contentsOf: url) == Data("cells".utf8))
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            #expect((attributes[.posixPermissions] as? Int) == 0o600)
            let quarantine = try url.resourceValues(forKeys: [.quarantinePropertiesKey]).quarantineProperties
            #expect(quarantine != nil)
            #expect(!FileManager.default.fileExists(atPath: old.path))       // a day old: removed
        }
    }

    // MARK: Exports and backups

    @Test func namesInTheGradebookCSVAreNotFormulas() {
        #expect(CSV.inert("=HYPERLINK(\"x\")") == "'=HYPERLINK(\"x\")")
        #expect(CSV.inert("+1") == "'+1")
        #expect(CSV.inert("@SUM") == "'@SUM")
        #expect(CSV.inert("O'Brien") == "O'Brien")
        let csv = GradebookExport.csv(columns: ["Lab 2 Points Grade"],
                                      rows: [.init(orgDefinedID: "1", lastName: "=cmd", firstName: "Bob", scores: [:])])
        #expect(csv.contains("1,'=cmd,Bob"))
    }

    @Test func backupsAreReadableOnlyByTheUser() throws {
        try TestWorkspace.withFolder { folder in
            let f = try Fixture(folder: folder)
            defer { withExtendedLifetime(f.container) {} }
            let doc = folder.appending(path: "Course.labgrader")
            let url = try #require(try BackupService().backUp(f.course, documentURL: doc, now: .now))
            let file = try FileManager.default.attributesOfItem(atPath: url.path)
            let directory = try FileManager.default.attributesOfItem(atPath: url.deletingLastPathComponent().path)
            #expect((file[.posixPermissions] as? Int) == 0o600)
            #expect((directory[.posixPermissions] as? Int) == 0o700)
        }
    }
}
