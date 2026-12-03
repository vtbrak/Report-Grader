import Foundation
import SwiftData
import Testing
@testable import LabGraderKit

@MainActor
@Suite("Exporting the comment list")
struct CommentExportTests {
    let imports = CommentImportTests()

    @Test func joinsLabNamesTheWayTheCommentListDoes() {
        #expect(CommentListWriter.joinedLabNames(["Lab 1", "Lab 2", "Lab 3", "IP"]) == "Lab 1, 2, 3, IP")
        #expect(CommentListWriter.joinedLabNames(["Lab 3", "IP"]) == "Lab 3, IP")
        #expect(CommentListWriter.joinedLabNames(["IP", "Lab 2"]) == "IP, Lab 2")
        #expect(CommentListWriter.joinedLabNames([]) == "")
    }

    @Test func writesTheImportLayoutAndQuotesWhatNeedsIt() throws {
        let (container, course) = try imports.makeCourse()
        defer { withExtendedLifetime(container) {} }
        CommentImporter.apply([
            CommentDraft(row: 2, section: "Methods", title: "speed", text: "Say how fast, in rpm, \"x g\"\nor both", labs: "Lab 2, 3"),
            CommentDraft(row: 3, section: "General", title: "units", text: "Include units", labs: "all"),
        ], to: course)

        let csv = CommentListWriter.csv(for: course)
        #expect(csv.hasPrefix("\u{FEFF}Section,Title,Comment,Lab Report\r\n"))
        #expect(csv.hasSuffix("\r\n"))
        let rows = CSV.parse(csv)
        #expect(rows.count == 3)
        // Sections in bank order: General comes before Methods in a new course.
        let methods = try #require(rows.first { $0.first == "Methods" })
        #expect(methods == ["Methods", "speed", "Say how fast, in rpm, \"x g\"\nor both", "Lab 2, 3"])
        #expect(rows.contains(["General", "units", "Include units", "all"]))
    }

    /// Exporting the real comment list and importing it into a new course
    /// gives the same comment bank.
    @Test(.enabled(if: SampleFiles.exists(SampleFiles.commentList)))
    func exportedListImportsAgain() throws {
        let (container, course) = try imports.makeCourse()
        defer { withExtendedLifetime(container) {} }
        CommentImporter.apply(try CommentListReader.comments(fromCSV: CSV.read(SampleFiles.commentList)), to: course)

        let csv = CommentListWriter.csv(for: course)
        let drafts = try CommentListReader.comments(fromCSV: CSV.parse(csv))
        #expect(drafts.count == course.comments.count)

        let (container2, copy) = try imports.makeCourse()
        defer { withExtendedLifetime(container2) {} }
        let result = CommentImporter.apply(drafts, to: copy)
        #expect(result.added == course.comments.count)
        #expect(result.skipped == 0)

        func bank(_ course: Course) -> [[String]] {
            course.orderedCommentSections.flatMap { section in
                section.orderedComments.map { comment in
                    [section.name, comment.title, comment.text, comment.appliesToAllLabs ? "all"
                        : comment.labs.map(\.shortName).sorted().joined(separator: "|")]
                }
            }
        }
        #expect(bank(copy) == bank(course))
        // Exporting the copy gives the same file.
        #expect(CommentListWriter.csv(for: copy) == csv)
    }

    @Test func aCommentWithNoLabsIsWrittenWithAnEmptyLabColumn() throws {
        let (container, course) = try imports.makeCourse()
        defer { withExtendedLifetime(container) {} }
        CommentImporter.apply([CommentDraft(row: 2, section: "General", title: "t", text: "x", labs: "Lab 1")], to: course)
        course.comments[0].labs = []
        #expect(CSV.parse(CommentListWriter.csv(for: course))[1] == ["General", "t", "x", ""])
    }
}
