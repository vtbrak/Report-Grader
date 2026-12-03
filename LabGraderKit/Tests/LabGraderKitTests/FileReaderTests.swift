import Foundation
import Testing
@testable import LabGraderKit

@Suite("ZIP and Excel reading")
struct FileReaderTests {
    @Test func rejectsFilesThatArentZips() {
        #expect(throws: ZipError.notAZipFile) { try ZipArchive(data: Data("not a zip at all, just text".utf8)) }
        #expect(throws: XLSXError.self) { try XLSXWorkbook(data: Data("nope".utf8)) }
    }

    @Test func columnLettersBecomeNumbers() {
        #expect(columnNumber(fromCellReference: "A1") == 1)
        #expect(columnNumber(fromCellReference: "F102") == 6)
        #expect(columnNumber(fromCellReference: "AB12") == 28)
        #expect(columnNumber(fromCellReference: "12") == nil)
    }

    @Test(.enabled(if: SampleFiles.exists(SampleFiles.rubricWorkbook)))
    func readsTheRubricWorkbook() throws {
        let zip = try ZipArchive(url: SampleFiles.rubricWorkbook)
        #expect(zip.entry("xl/workbook.xml") != nil)

        let workbook = try XLSXWorkbook(url: SampleFiles.rubricWorkbook)
        #expect(workbook.sheets.map(\.name) == [
            "Grade Breakdown", "Rubric - Intro", "Rubric - Lab 1", "Rubric - Lab 2",
            "Rubric - Lab 3 full", "Rubric - Proposal",
        ])
        let lab3 = try #require(workbook.sheet(named: "Rubric - Lab 3 full"))
        #expect(lab3.value(row: 1, column: 1) == "Lab 3 - Full Report")
        #expect(lab3.value(row: 2, column: 6) == "/68")        // a formula's saved value
        #expect(lab3.value(row: 4, column: 2) == "Possible points")
        #expect(lab3.value(row: 5, column: 2) == "0.5")
    }
}

@Suite("CSV reading")
struct CSVTests {
    @Test func handlesQuotesCommasAndLineBreaks() {
        let text = "\u{FEFF}Section,Title,Comment\r\nMethods,\"stats, tests\",\"Say \"\"which\"\" test\nyou used\"\r\nGeneral,units,Include units\n"
        #expect(CSV.parse(text) == [
            ["Section", "Title", "Comment"],
            ["Methods", "stats, tests", "Say \"which\" test\nyou used"],
            ["General", "units", "Include units"],
        ])
    }

    @Test func skipsBlankLinesAndKeepsEmptyFields() {
        #expect(CSV.parse("a,,c\n\n,b,\n") == [["a", "", "c"], ["", "b", ""]])
    }

    @Test func writesFieldsThatNeedQuotes() {
        #expect(CSV.line(["plain", "a, b", "say \"hi\""]) == "plain,\"a, b\",\"say \"\"hi\"\"\"")
        #expect(CSV.parse(CSV.line(["x,y", "q\"q"])) == [["x,y", "q\"q"]])
    }
}
