import Foundation

/// The instructor's real sample files in the project folder. Tests read
/// them in place and never change them. Tests that need them are skipped
/// when a file isn't there.
enum SampleFiles {
    static let projectFolder = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    static let rubricWorkbook = projectFolder.appending(path: "211 - Rubrics 202630.xlsx")
    static let commentList = projectFolder.appending(path: "211 - Hill QuickMarks.csv")
    /// A practice report: 4 pages, US Letter, typed text.
    static let practiceReport = projectFolder.appending(path: "Lab 3b.pdf")
    /// Another practice report (19 pages). Unlike Lab 3b, its text stays
    /// readable when PDFKit redraws or saves it.
    static let practiceReportA = projectFolder.appending(path: "Lab 3a.pdf")

    /// The gradebook export, with the anonymized roster (7 students).
    static let gradebook = projectFolder.appending(path: "Fall 2026 BIO211L-51 Cell Biology Lab_GradesExport_2026-12-02-21-20.csv")
    /// A real D2L download. It has real student names, so tests check
    /// counts and prefixes only, never names.
    static let d2lFolder = projectFolder.appending(path: "A SDH - Lab 3 Report Final Download Dec 2, 2026 717 PM")
    static let d2lZip = projectFolder.appending(path: "A SDH - Lab 3 Report Final Download Dec 2, 2026 717 PM.zip")

    static func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }
}
