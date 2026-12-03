import Foundation
import SwiftData
import Testing
@testable import LabGraderKit

@Suite("Reading rubrics from the workbook")
struct RubricWorkbookTests {
    @Test(.enabled(if: SampleFiles.exists(SampleFiles.rubricWorkbook)))
    func findsEveryRubricAndTheirTotals() throws {
        let rubrics = RubricWorkbookReader.rubrics(in: try XLSXWorkbook(url: SampleFiles.rubricWorkbook))
        #expect(rubrics.map(\.sourceName) == [
            "Rubric - Intro", "Rubric - Lab 1", "Rubric - Lab 2", "Rubric - Lab 3 full", "Rubric - Proposal",
        ])
        #expect(rubrics.map(\.computedTotal) == [15, 36, 64, 68, 52])
        #expect(rubrics.map(\.statedTotal) == [15, 36, 64, 68, 52])
        #expect(rubrics.allSatisfy { $0.problems.isEmpty })
        #expect(rubrics.map(\.suggestedShortName) == ["Intro", "Lab 1", "Lab 2", "Lab 3", "IP"])
    }

    @Test(.enabled(if: SampleFiles.exists(SampleFiles.rubricWorkbook)))
    func readsLab3SectionBySection() throws {
        let rubric = try #require(RubricWorkbookReader.rubrics(in: try XLSXWorkbook(url: SampleFiles.rubricWorkbook))
            .first { $0.sourceName == "Rubric - Lab 3 full" })
        #expect(rubric.title == "Lab 3 - Full Report")
        #expect(rubric.sections.map(\.title) == [
            "Title elements", "AI Statement", "Introduction elements", "Methods elements",
            "Results section elements", "Discussion elements", "Citation elements", "Figure Elements",
            "Supplemental Information", "Style",
        ])
        #expect(rubric.sections.map(\.computedTotal) == [1, 0, 9, 10, 8, 9, 6, 10, 6, 9])

        let ai = rubric.sections[1]
        #expect(ai.items.count == 2)
        #expect(ai.items.allSatisfy { !$0.isHeading && $0.maxPoints == 0 })

        let methods = rubric.sections[3]
        #expect(methods.items.first?.isHeading == true)       // "Contains all information needed…"
        #expect(methods.items[1] == .init(text: "Methods content", isHeading: true))
        #expect(methods.items[2].text.hasPrefix("Contains the experimental design"))
        #expect(methods.items[2].maxPoints == 4)
        #expect(!methods.items.contains { $0.text.contains("  ") })  // double spaces cleaned up
    }

    @Test func reportsSectionsThatDontAddUp() {
        let sheet = XLSXWorkbook.Sheet(name: "Rubric - Lab 9", cells: [
            1: [1: "Lab 9 - Test"],
            2: [1: "Final Paper Grade", 6: "/10"],
            4: [1: "Methods elements", 2: "Possible points"],
            5: [1: "Item one", 2: "2"],
            6: [1: "Item two", 2: "3"],
            7: [1: "Methods Grade", 5: "0", 6: "/6"],
        ])
        let rubric = RubricWorkbookReader.rubric(in: sheet)
        #expect(rubric?.computedTotal == 5)
        #expect(rubric?.problems.count == 2)
        #expect(rubric?.suggestedShortName == "Lab 9")
        #expect(RubricWorkbookReader.rubric(in: XLSXWorkbook.Sheet(name: "Notes", cells: [1: [1: "Hello"]])) == nil)
    }
}

@MainActor
@Suite("Adding a rubric to a lab")
struct RubricImporterTests {
    let draft = RubricDraft(sourceName: "Rubric - Lab 3", title: "Lab 3", sections: [
        .init(title: "Title elements", items: [.init(text: "Title is explanatory", maxPoints: 0.5),
                                               .init(text: "Names are present", maxPoints: 0.5)]),
        .init(title: "Methods elements", items: [.init(text: "Methods content", isHeading: true),
                                                 .init(text: "Experimental design", maxPoints: 4),
                                                 .init(text: "Reagents", maxPoints: 1)]),
    ])

    func makeLab() throws -> (ModelContainer, Lab) {
        let container = try CourseStore.inMemoryContainer()
        let course = CourseFactory.makeNewCourse(in: container.mainContext)
        let lab = Lab(name: "Lab 3", shortName: "Lab 3")
        lab.course = course
        return (container, lab)
    }

    @Test func addsARubricToAnEmptyLab() throws {
        let (container, lab) = try makeLab()
        defer { withExtendedLifetime(container) {} }
        #expect(RubricImporter.preview(draft, into: lab).added == 5)
        let changes = RubricImporter.apply(draft, to: lab, context: container.mainContext)
        #expect(changes.added == 5)
        #expect(changes.isNewRubric)
        #expect(lab.maxPoints == 6)
        #expect(lab.orderedRubricSections.map(\.title) == ["Title elements", "Methods elements"])
        #expect(lab.orderedRubricSections[1].orderedItems.map(\.text) == ["Methods content", "Experimental design", "Reagents"])
    }

    @Test func reimportingKeepsScoresOnItemsThatStay() throws {
        let (container, lab) = try makeLab()
        defer { withExtendedLifetime(container) {} }
        RubricImporter.apply(draft, to: lab, context: container.mainContext)
        let student = Student(firstName: "Doug", lastName: "Dog")
        student.course = lab.course
        let submission = Submission()
        submission.lab = lab
        submission.student = student
        let design = lab.orderedRubricSections[1].orderedItems[1]
        let reagents = lab.orderedRubricSections[1].orderedItems[2]
        try submission.setScore(.needsImprovement, for: design, entered: 3)
        try submission.setScore(.proficient, for: reagents)
        try container.mainContext.save()

        // The updated workbook: design is worth 5 now, reagents was removed,
        // and a new item was added.
        var updated = draft
        updated.sections[1].items = [.init(text: "Methods content", isHeading: true),
                                     .init(text: "Experimental  design", maxPoints: 5),
                                     .init(text: "Statistics", maxPoints: 1)]

        let preview = RubricImporter.preview(updated, into: lab)
        let changes = RubricImporter.apply(updated, to: lab, context: container.mainContext)
        #expect(preview == changes)
        #expect(changes.added == 1)
        #expect(changes.changed == 1)       // design's points (and spacing)
        #expect(changes.removed == 1)
        #expect(changes.removedWithScores == 1)
        #expect(changes.unchanged == 3)
        try container.mainContext.save()

        #expect(submission.score(for: design)?.points == 3)   // kept
        #expect(submission.scores.count == 1)                   // reagents' score went with it
        #expect(lab.maxPoints == 7)
    }

    @Test func removesSectionsNoLongerInTheWorkbook() throws {
        let (container, lab) = try makeLab()
        defer { withExtendedLifetime(container) {} }
        RubricImporter.apply(draft, to: lab, context: container.mainContext)
        var smaller = draft
        smaller.sections.removeFirst()
        let changes = RubricImporter.apply(smaller, to: lab, context: container.mainContext)
        #expect(changes.removed == 2)
        #expect(lab.rubricSections.count == 1)
        #expect(lab.maxPoints == 5)
    }
}
