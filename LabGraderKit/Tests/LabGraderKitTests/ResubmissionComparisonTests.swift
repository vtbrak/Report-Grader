import Foundation
import PDFKit
import SwiftData
import Testing
@testable import LabGraderKit

/// A draft comment on the first place `text` appears in a report.
private func comment(on document: PDFDocument, _ text: String, id: UUID = UUID()) throws -> ResubmissionComparison.DraftCommentInput {
    for index in 0..<document.pageCount {
        // Lines wrap anywhere, so any run of spaces or line breaks matches a space.
        let string = (document.page(at: index)?.string ?? "") as NSString
        let pattern = text.split(separator: " ").map { NSRegularExpression.escapedPattern(for: String($0)) }
            .joined(separator: "\\s+")
        let range = try NSRegularExpression(pattern: pattern).firstMatch(in: string as String, range: NSRange(location: 0, length: string.length))?.range
            ?? NSRange(location: NSNotFound, length: 0)
        if range.location != NSNotFound {
            return .init(id: id, page: index, range: range, pin: .zero)
        }
    }
    Issue.record("“\(text)” isn't in the report")
    throw CancellationError()
}

private func document(_ text: String?) throws -> PDFDocument {
    try #require(PDFDocument(data: makePDF(text)))
}

private func compare(_ draft: PDFDocument, _ final: PDFDocument,
                     _ comments: [ResubmissionComparison.DraftCommentInput] = []) throws -> ResubmissionComparison {
    try ResubmissionComparison.compare(draft: draft, resubmission: final, comments: comments).get()
}

/// Three paragraphs about different things, so each word run is distinct.
private let intro = "Photosynthesis turns light into chemical energy inside chloroplasts. Leaves absorb red and blue light most strongly."
private let methods = "Spinach chloroplasts were isolated by centrifugation at four degrees. Reactions were read at six hundred nanometers every minute."
private let results = "Rates rose with light intensity until a plateau appeared. Green light gave the slowest rate of all colors tested."

@Suite("Comparing a resubmission with its draft")
struct ResubmissionComparisonTests {
    // MARK: Words

    @Test func wordsIgnoreSpacingLineEndHyphensAndQuoteStyles() {
        let keys = ReportWords.words(in: "The  photo-\nsynthesis rate was \u{201C}high\u{201D}  and it\u{2019}s ﬁne", page: 0).map(\.key)
        #expect(keys == ["The", "photosynthesis", "rate", "was", "\"high\"", "and", "it's", "fine"])
        // A hyphen inside a line stays, and so does one before a capital.
        #expect(ReportWords.words(in: "well-known DCIP-\nPhotosystem", page: 0).map(\.key) == ["well-known", "DCIP-", "Photosystem"])
    }

    @Test func aWordSplitAcrossLinesMatchesTheWholeWord() throws {
        let words = ReportWords.words(in: "light-de-\npendent reactions", page: 0)
        #expect(words.map(\.key) == ["light-dependent", "reactions"])
        // Its characters run over both lines.
        #expect(words[0].range == NSRange(location: 0, length: 17))
    }

    // MARK: Changes

    @Test func unchangedReportHasNoChanges() throws {
        let text = [intro, methods, results].joined(separator: "\n\n")
        let result = try compare(try document(text), try document(text))
        #expect(!result.hasChanges)
        #expect(result.addedWords == 0 && result.deletedWords == 0)
    }

    @Test func addedAndDeletedWordsAreMarked() throws {
        let draft = try document("Rates rose with light intensity. Green light was slow.")
        let final = try document("Rates rose sharply with light intensity. Green light was slow.")
        let result = try compare(draft, final)
        #expect(result.addedWords == 1)
        #expect(result.deletedWords == 0)
        let marks = try #require(result.pages[0])
        #expect(marks.added.count == 1)
        #expect(marks.deletions.isEmpty)
        #expect(marks.changedLines.count == 1)
        #expect(result.stops.count == 1)

        let back = try compare(final, draft)
        #expect(back.deletedWords == 1)
        let deletion = try #require(back.pages[0]?.deletions.first)
        #expect(deletion.text == "sharply")
        // The marker sits just before "with".
        #expect(deletion.marker.width <= 3)
    }

    // MARK: Draft comments

    @Test func commentOnUnchangedWordsStaysOnThem() throws {
        let draft = try document([intro, methods].joined(separator: "\n\n"))
        let final = try document(["New opening sentence about the study.", intro, methods].joined(separator: "\n\n"))
        let input = try comment(on: draft, "Leaves absorb red and blue light most strongly.")
        let placed = try #require(try compare(draft, final, [input]).draftComments[input.id])
        #expect(placed.fate == .unchanged)
        #expect(placed.quoted == "Leaves absorb red and blue light most strongly.")
        #expect(!placed.highlight.isEmpty)
    }

    @Test func commentOnRevisedWordsMovesToTheNewWording() throws {
        let draft = try document([intro, methods].joined(separator: "\n\n"))
        let final = try document([intro, "Spinach chloroplasts were isolated by gentle centrifugation at 4 °C in sucrose buffer. Reactions were read at six hundred nanometers every minute."].joined(separator: "\n\n"))
        let input = try comment(on: draft, "Spinach chloroplasts were isolated by centrifugation at four degrees.")
        let placed = try #require(try compare(draft, final, [input]).draftComments[input.id])
        #expect(placed.fate == .revised)
        #expect(placed.quoted.hasPrefix("Spinach chloroplasts were isolated by gentle centrifugation"))
    }

    @Test func commentOnRewrittenSentenceGoesOnTheReplacement() throws {
        let draft = try document([intro, methods, results].joined(separator: "\n\n"))
        let final = try document([intro, "Chloroplasts came from fresh leaves homogenized in cold sucrose buffer.", results].joined(separator: "\n\n"))
        let input = try comment(on: draft, methods)
        let placed = try #require(try compare(draft, final, [input]).draftComments[input.id])
        #expect(placed.fate == .revised)
        #expect(placed.quoted.contains("homogenized"))
        #expect(!placed.quoted.contains("Rates rose"))
    }

    @Test func commentOnRemovedTextBecomesAPinAtTheDeletion() throws {
        let draft = try document([intro, methods, results].joined(separator: "\n\n"))
        let final = try document([intro, results].joined(separator: "\n\n"))
        let input = try comment(on: draft, "Reactions were read at six hundred nanometers every minute.")
        let result = try compare(draft, final, [input])
        let placed = try #require(result.draftComments[input.id])
        #expect(placed.fate == .removed)
        #expect(placed.range == nil)
        let pin = try #require(placed.pin)
        let marker = try #require(result.pages[0]?.deletions.first?.marker)
        #expect(abs(pin.x - (marker.x + marker.width / 2)) < 0.01)
        #expect(placed.outline.count == 1)
    }

    @Test func commentOnAMovedParagraphFollowsIt() throws {
        let draft = try document([intro, methods, results].joined(separator: "\n\n"))
        let final = try document([intro, results, methods].joined(separator: "\n\n"))
        let input = try comment(on: draft, "Spinach chloroplasts were isolated by centrifugation at four degrees.")
        let result = try compare(draft, final, [input])
        let placed = try #require(result.draftComments[input.id])
        #expect(placed.fate == .unchanged)
        // It's on the moved copy, after the Results paragraph now.
        let page = try #require(final.page(at: 0)?.string as NSString?)
        let range = try #require(placed.range)
        #expect(range.location > page.range(of: "Green light gave").location)
        #expect(result.hasChanges)
    }

    @Test func commentPinnedOnTheDraftStaysByTheSameWords() throws {
        let draft = try document([intro, methods].joined(separator: "\n\n"))
        let final = try document(["A new first paragraph that pushes everything down the page a little.", intro, methods].joined(separator: "\n\n"))
        let page = try #require(draft.page(at: 0))
        let word = try #require(page.selection(for: (page.string! as NSString).range(of: "Spinach"))?.bounds(for: page))
        let input = ResubmissionComparison.DraftCommentInput(id: UUID(), page: 0, range: nil,
                                                             pin: CGPoint(x: word.minX - 10, y: word.midY))
        let placed = try #require(try compare(draft, final, [input]).draftComments[input.id])
        #expect(placed.fate == .unchanged)
        let finalPage = try #require(final.page(at: 0))
        let moved = try #require(finalPage.selection(for: (finalPage.string! as NSString).range(of: "Spinach"))?.bounds(for: finalPage))
        let pin = try #require(placed.pin)
        #expect(abs(pin.y - moved.midY) < 1)
        #expect(abs(pin.x - (moved.minX - 10)) < 1)
    }

    @Test func fullyRewrittenReportIsAllChanged() throws {
        let draft = try document([intro, methods].joined(separator: "\n\n"))
        let final = try document("Everything here was written again from scratch, with no sentence kept from before.")
        let input = try comment(on: draft, "Leaves absorb red and blue light most strongly.")
        let result = try compare(draft, final, [input])
        #expect(result.deletedWords == ReportWords(document: draft).words.count)
        #expect(result.addedWords == ReportWords(document: final).words.count)
        #expect(result.draftComments[input.id]?.fate != .unchanged)
    }

    @Test func scannedReportsCantBeCompared() throws {
        let text = try document(intro)
        let scanned = try document(nil)
        #expect(throws: ResubmissionComparison.Problem.resubmissionHasNoText) { try compare(text, scanned) }
        #expect(throws: ResubmissionComparison.Problem.draftHasNoText) { try compare(scanned, text) }
    }

    // MARK: The Sample Course

    func sampleReport(_ name: String, final: Bool) throws -> PDFDocument {
        let folder = SampleFiles.downloads.appending(path: final ? "Lab 2 Final" : "Lab 2 Draft")
        let url = try #require(FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }
            .first { $0.pathExtension == "pdf" && $0.lastPathComponent.contains(name) })
        return try #require(PDFDocument(url: url))
    }

    @Test(.enabled(if: SampleFiles.exists(SampleFiles.practiceReport)))
    func stevesFinalAddsTheMissingNAndHisAIPrompts() throws {
        let draft = try sampleReport("Steve Spider", final: false)
        let final = try sampleReport("Steve Spider", final: true)
        let noAI = try comment(on: draft, "did not use generative AI")
        let result = try compare(draft, final, [noAI])
        #expect(result.hasChanges)
        // Figure 1's legend now gives n.
        let new = ReportWords(document: final)
        let match = WordMatch(old: ReportWords(document: draft).words.map(\.key), new: new.words.map(\.key))
        let added = new.words.indices.filter { !match.isMatched[$0] }.map { new.words[$0].key }
        #expect(added.joined(separator: " ").contains("n = 3."))
        // His AI statement was rewritten.
        #expect(result.draftComments[noAI.id]?.fate != .unchanged)
    }

    @Test(.enabled(if: SampleFiles.exists(SampleFiles.practiceReport)))
    func carolsRewrittenMethodsAreRevisedAndHerResultsAreNot() throws {
        let draft = try sampleReport("Carol Cake", final: false)
        let final = try sampleReport("Carol Cake", final: true)
        let steps = try comment(on: draft, "First we got spinach leaves and took out the stems.")
        // A sentence from her Results that she kept.
        let words = ReportWords(document: draft)
        let match = WordMatch(old: words.words.map(\.key), new: ReportWords(document: final).words.map(\.key))
        let keptRun = try #require((0..<(words.words.count - 12)).first { start in
            (start..<(start + 12)).allSatisfy { match.newIndex[$0] != nil }
                && words.words[start].page == words.words[start + 11].page
                && words.words[start].page > 2
        })
        let keptRange = NSUnionRange(words.words[keptRun].range, words.words[keptRun + 11].range)
        let kept = ResubmissionComparison.DraftCommentInput(id: UUID(), page: words.words[keptRun].page,
                                                            range: keptRange, pin: .zero)
        let result = try compare(draft, final, [steps, kept])
        #expect(result.draftComments[steps.id]?.fate == .revised)
        #expect(result.draftComments[kept.id]?.fate == .unchanged)
    }

    @Test(.enabled(if: SampleFiles.exists(SampleFiles.practiceReport) && SampleFiles.exists(SampleFiles.practiceReportA)))
    func comparingTenPageReportsIsQuick() throws {
        // Steve's draft and final, each with his Lab 3 report after it:
        // 17 and 18 pages.
        let lab3 = try #require(PDFDocument(url: SampleFiles.practiceReportA))
        let draft = try sampleReport("Steve Spider", final: false)
        let final = try sampleReport("Steve Spider", final: true)
        for report in [draft, final] {
            for index in 0..<lab3.pageCount {
                report.insert(try #require(lab3.page(at: index)?.copy() as? PDFPage), at: report.pageCount)
            }
        }
        #expect(draft.pageCount >= 10)
        let comments = try ["did not use generative AI", "Knowing how"].map { try comment(on: draft, $0) }
        let start = Date.now
        let result = try compare(draft, final, comments)
        let seconds = Date.now.timeIntervalSince(start)
        #expect(result.hasChanges)
        #expect(seconds < 1.5, "took \(seconds) s")
    }
}

// MARK: - Copying draft comments forward

@MainActor
@Suite("Copying draft comments onto the resubmission")
struct DraftCommentCopyTests {
    @MainActor
    struct Fixture {
        let container: ModelContainer
        let context: ModelContext
        let undo = UndoManager()
        let history: CourseHistory
        let course: Course
        let lab: Lab
        let bank: BankComment
        let draft, resubmission: Submission
        let same, revised, removed, pinned: Annotation

        init(folder: URL) throws {
            container = try CourseStore.container(at: folder.appending(path: "course.store"))
            context = container.mainContext
            undo.groupsByEvent = false
            history = CourseHistory(context: context, undoManager: undo)
            course = CourseFactory.makeNewCourse(in: context, name: "BIO 211")
            lab = Lab(name: "Lab 2", shortName: "Lab 2")
            lab.hasResubmission = true
            lab.course = course
            course.labs.append(lab)
            bank = BankComment(title: "Explain more", text: "Explain this more clearly.")
            context.insert(bank)
            bank.course = course
            let student = Student(firstName: "Steve", lastName: "Spider", group: "Group A")
            student.course = course
            course.students.append(student)

            let draft = student.makeSubmission(for: lab, round: 1, context: context)
            let draftText = [intro, methods, results].joined(separator: "\n\n")
            draft.setReport(makePDF(draftText), fileName: "draft.pdf")
            let draftPDF = try #require(PDFDocument(data: draft.pdfData!))
            let context = context
            func place(_ text: String, _ remark: String) throws -> Annotation {
                let input = try comment(on: draftPDF, text)
                let page = try #require(draftPDF.page(at: input.page))
                let highlight = try #require(ReportText.highlight(on: page, range: input.range!))
                let annotation = Annotation(pageIndex: input.page, highlightRects: highlight.rects,
                                            quotedText: highlight.quoted, text: remark)
                annotation.textRange = input.range
                context.insert(annotation)
                annotation.submission = draft
                draft.annotations.append(annotation)
                return annotation
            }
            let same = try place("Leaves absorb red and blue light most strongly.", "Explain this more clearly.")
            same.bankComment = bank
            same.note = "Which wavelengths?"
            revised = try place("Spinach chloroplasts were isolated by centrifugation at four degrees.", "Give the speed.")
            removed = try place("Reactions were read at six hundred nanometers every minute.", "How often?")
            let pinned = Annotation(pageIndex: 0, text: "Add a figure here.")
            pinned.pin = CGPoint(x: 300, y: 100)
            context.insert(pinned)
            pinned.submission = draft
            draft.annotations.append(pinned)
            (self.same, self.pinned, self.draft) = (same, pinned, draft)

            resubmission = draft.makeResubmission()
            let finalText = [intro, "Spinach chloroplasts were isolated by gentle centrifugation at 4 °C in sucrose buffer.", results]
                .joined(separator: "\n\n")
            resubmission.setReport(makePDF(finalText), fileName: "final.pdf")
            try context.save()
        }

        func comparison() throws -> ResubmissionComparison {
            try ResubmissionComparison.compare(draft: draft.pdfData!, resubmission: resubmission.pdfData!,
                                               comments: draft.commentInputs).get()
        }

        func copied(from original: Annotation) -> Annotation? {
            resubmission.annotations.first { $0.copiedFrom == original.uid }
        }
    }

    @Test func eachKindOfCommentIsCopiedToItsPlace() throws {
        try TestWorkspace.withFolder { folder in
            let f = try Fixture(folder: folder)
            #expect(f.resubmission.draft === f.draft)
            #expect(f.resubmission.canCompareWithDraft)
            let result = f.resubmission.copyDraftComments(using: try f.comparison())
            #expect(result.sameWords == 1)
            #expect(result.revised == 1)
            #expect(result.removedAsPins == 1)
            #expect(result.copied == 4)
            #expect(result.breakdown.hasPrefix("1 on the same words, 1 on revised text, 1 as a pin where the text was removed"))

            let same = try #require(f.copied(from: f.same))
            #expect(same.quotedText == "Leaves absorb red and blue light most strongly.")
            #expect(same.text == "Explain this more clearly.")
            #expect(same.note == "Which wavelengths?")
            #expect(same.bankComment === f.bank)
            let revised = try #require(f.copied(from: f.revised))
            #expect(revised.quotedText.contains("gentle centrifugation"))
            let removed = try #require(f.copied(from: f.removed))
            #expect(removed.isPinned)
            let pinned = try #require(f.copied(from: f.pinned))
            #expect(pinned.isPinned)

            // The draft keeps its own comments.
            #expect(f.draft.annotations.count == 4)
            #expect(f.draft.annotations.allSatisfy { $0.copiedFrom == nil })
            #expect(f.resubmission.status == .inProgress)
            #expect(f.resubmission.copiedDraftCommentCount == 4)
            #expect(f.resubmission.draftCommentsToCopy.isEmpty)
        }
    }

    @Test func copyingTwiceDoesntCopyAgain() throws {
        try TestWorkspace.withFolder { folder in
            let f = try Fixture(folder: folder)
            let comparison = try f.comparison()
            f.resubmission.copyDraftComments(using: comparison)
            let again = f.resubmission.copyDraftComments(using: comparison)
            #expect(again.copied == 0)
            #expect(f.resubmission.annotations.count == 4)

            // A comment added to the draft later is copied on the next run.
            let late = Annotation(pageIndex: 0, text: "One more.")
            late.pin = CGPoint(x: 200, y: 200)
            f.context.insert(late)
            late.submission = f.draft
            f.draft.annotations.append(late)
            let third = f.resubmission.copyDraftComments(using: try f.comparison())
            #expect(third.copied == 1)
            #expect(f.resubmission.annotations.count == 5)
        }
    }

    @Test func undoTakesTheCopyBack() throws {
        try TestWorkspace.withFolder { folder in
            let f = try Fixture(folder: folder)
            let comparison = try f.comparison()
            f.undo.beginUndoGrouping()
            f.history.perform("Copy Draft Comments", scope: .init(student: f.resubmission.student!, lab: f.lab)) {
                f.resubmission.copyDraftComments(using: comparison)
            }
            f.undo.endUndoGrouping()
            #expect(f.resubmission.annotations.count == 4)
            f.undo.undo()
            #expect(f.resubmission.annotations.isEmpty)
            #expect(f.draft.annotations.count == 4)
            f.undo.redo()
            #expect(f.resubmission.annotations.count == 4)
            #expect(f.resubmission.annotations.allSatisfy { $0.copiedFrom != nil })
        }
    }

    @Test func statisticsCountCopiesInBothNumbers() throws {
        try TestWorkspace.withFolder { folder in
            let f = try Fixture(folder: folder)
            f.resubmission.copyDraftComments(using: try f.comparison())
            let stats = CommentStatistics(lab: f.lab)
            let row = try #require(stats.rows.first { $0.id == f.bank.uid })
            #expect(row.uses == 2)
            #expect(row.copied == 1)
            #expect(stats.placedCount == 8)
            #expect(stats.copiedCount == 4)
            #expect(stats.ownCount == 6)
            #expect(stats.ownCopiedCount == 3)
            let resubmissionOnly = CommentStatistics(lab: f.lab, round: 2)
            #expect(resubmissionOnly.rows.first { $0.id == f.bank.uid }?.copied == 1)
        }
    }
}
