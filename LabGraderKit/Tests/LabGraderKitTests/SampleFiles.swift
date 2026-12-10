import Foundation

/// The Sample Course: an invented BIO 211 section in "Testing/Sample Course",
/// made by Tools/SampleCourse/make_sample_course.py. It has no real student
/// work, so tests can check names and text. Tests read the files in place and
/// never change them, and are skipped when a file isn't there.
enum SampleFiles {
    static let projectFolder = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
    static let sampleCourse = projectFolder.appending(path: "Testing/Sample Course")
    static let downloads = sampleCourse.appending(path: "D2L Downloads")

    /// The instructor's rubric workbook and comment list (copies).
    static let rubricWorkbook = sampleCourse.appending(path: "Rubrics and Comments/211 - Rubrics 202630.xlsx")
    static let commentList = sampleCourse.appending(path: "Rubrics and Comments/211 - Hill QuickMarks.csv")

    /// The gradebook export: 7 students, Group A (3) and Group B (4).
    static let gradebook = sampleCourse.appending(
        path: "Gradebook/Sample BIO211L-00 Cell Biology Lab_GradesExport_2026-12-10-12-00.csv")

    /// Steve Spider's Lab 2 draft: 8 pages, 12 pt Georgia, double spaced,
    /// 1-inch margins, figures pasted in as pictures.
    static let practiceReport = downloads.appending(
        path: "Lab 2 Draft/Photosynthesis - Lab 2 Report - Group A Download Sep 29, 2026 902 AM/"
            + "3304417-4017944 - Steve Spider - Sep 28, 2026 914 PM - Lab 2 Photosynthesis Report - Spider.pdf")
    /// Steve Spider's Lab 3 report: 9 pages, with two-panel figures.
    static let practiceReportA = downloads.appending(
        path: "Lab 3/SDH - Lab 3 Report - Group A Download Nov 19, 2026 830 AM/"
            + "3304417-4017958 - Steve Spider - Nov 16, 2026 847 PM - Spider Lab 3 SDH Final.pdf")
    /// One page in a Word PDF's fonts whose text is lost when PDFKit redraws
    /// it, the way some students' Word PDFs are.
    static let textLosingReport = sampleCourse.appending(path: "For Tests/Word PDF that loses text when redrawn.pdf")

    /// Lab 3, Group B: Gino uploaded a draft with his final, and Doug's
    /// research tracker is a PDF.
    static let d2lFolder = downloads.appending(path: "Lab 3/SDH - Lab 3 Report - Group B Download Nov 19, 2026 830 AM")
    static let d2lZip = downloads.appending(path: "Lab 3/SDH - Lab 3 Report - Group B Download Nov 19, 2026 830 AM.zip")

    static func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }
}
