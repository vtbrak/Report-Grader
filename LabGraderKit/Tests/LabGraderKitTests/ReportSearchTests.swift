import Foundation
import PDFKit
import Testing
@testable import LabGraderKit

@Suite("Finding text in a report")
struct ReportSearchTests {
    @Test func caseLineBreaksAndSpacesDontMatter() {
        let text = "The rate of\nPhotosynthesis   was measured.\nThe RATE of photosynthesis rose."
        let ranges = ReportSearch.matches(of: "rate of photosynthesis", inPageText: text)
        #expect(ranges.count == 2)
        let page = text as NSString
        #expect(page.substring(with: ranges[0]) == "rate of\nPhotosynthesis")
        #expect(page.substring(with: ranges[1]) == "RATE of photosynthesis")
    }

    @Test func aWordSplitAtALineEndIsFoundWhole() {
        let text = "Chloroplasts drive photo-\nsynthesis in light-dependent steps."
        let ranges = ReportSearch.matches(of: "photosynthesis", inPageText: text)
        #expect(ranges.count == 1)
        #expect((text as NSString).substring(with: ranges[0]) == "photo-\nsynthesis")
        // A hyphen inside a line is part of the word.
        #expect(ReportSearch.matches(of: "light-dependent", inPageText: text).count == 1)
        #expect(ReportSearch.matches(of: "lightdependent", inPageText: text).isEmpty)
    }

    @Test func quotesAccentsAndLigaturesDontMatter() {
        let text = "It\u{2019}s a ﬁne “café” result."
        #expect(ReportSearch.matches(of: "it's a fine \"cafe\"", inPageText: text).count == 1)
    }

    @Test func emptyOrBlankQueriesFindNothing() throws {
        let document = try #require(PDFDocument(data: makePDF("Some report text")))
        #expect(ReportSearch.matches(of: "", in: document).isEmpty)
        #expect(ReportSearch.matches(of: "   ", in: document).isEmpty)
    }

    @Test func findsMatchesOnEachPageOfAReport() throws {
        let document = try #require(PDFDocument(data: makePDF("The DCIP was reduced. More DCIP was added.")))
        let matches = ReportSearch.matches(of: "dcip", in: document)
        #expect(matches.count == 2)
        #expect(matches.allSatisfy { $0.page == 0 })
        let page = try #require(document.page(at: 0))
        #expect(page.selection(for: matches[0].range)?.string == "DCIP")
    }
}
