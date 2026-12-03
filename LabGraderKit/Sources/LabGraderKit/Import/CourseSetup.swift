import Foundation
import SwiftData

/// A course's labs, rubrics, and comment bank, without any students or
/// grades. Saved as a JSON file so another instructor (or next semester's
/// course) can start from it.
public struct CourseSetup: Codable, Equatable, Sendable {
    public static let currentFormatVersion = 1

    public struct LabSetup: Codable, Equatable, Sendable {
        public var name: String
        public var shortName: String
        public var rubric: [RubricDraft.Section]
    }

    public struct CommentSetup: Codable, Equatable, Sendable {
        public var section: String
        public var title: String
        public var text: String
        /// "all", or the labs' short names (or names) separated by commas.
        public var labs: String
    }

    public var formatVersion: Int
    public var courseName: String
    public var term: String
    public var sections: [String]
    public var labs: [LabSetup]
    public var comments: [CommentSetup]

    @MainActor
    public init(course: Course) {
        formatVersion = Self.currentFormatVersion
        courseName = course.name
        term = course.term
        sections = course.orderedCommentSections.map(\.name)
        let labs = course.orderedLabs
        self.labs = labs.map { lab in
            LabSetup(name: lab.name, shortName: lab.shortName, rubric: lab.orderedRubricSections.map { section in
                RubricDraft.Section(title: section.title, statedTotal: section.maxPoints, items: section.orderedItems.map {
                    RubricDraft.Item(text: $0.text, maxPoints: $0.maxPoints, isHeading: $0.isHeading)
                })
            })
        }
        comments = course.comments
            .sorted { ($0.section?.sortOrder ?? .max, $0.sortOrder) < ($1.section?.sortOrder ?? .max, $1.sortOrder) }
            .map { comment in
                let labNames = labs.filter { lab in comment.labs.contains { $0.persistentModelID == lab.persistentModelID } }
                    .map { $0.shortName.isEmpty ? $0.name : $0.shortName }
                return CommentSetup(section: comment.section?.name ?? "General", title: comment.title, text: comment.text,
                                    labs: comment.appliesToAllLabs ? "all" : labNames.joined(separator: ", "))
            }
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }

    public static func decode(_ data: Data) throws -> CourseSetup {
        try JSONDecoder().decode(CourseSetup.self, from: data)
    }

    public struct ApplyResult: Equatable, Sendable {
        public var labsAdded: [String] = []
        public var rubricsUpdated: [String] = []
        public var comments = CommentImportResult()
    }

    /// Adds this setup to a course: missing labs are created, rubrics are
    /// merged into labs with the same short name (or name), and comments are
    /// added to the bank. Students and grades are left alone.
    @MainActor
    @discardableResult
    public func apply(to course: Course, context: ModelContext) -> ApplyResult {
        var result = ApplyResult()
        for name in sections where !course.commentSections.contains(where: { Text.key($0.name) == Text.key(name) }) {
            _ = CommentImporter.section(named: name, in: course, result: &result.comments)
        }

        for labSetup in labs {
            let key = labSetup.shortName.isEmpty ? labSetup.name : labSetup.shortName
            let lab: Lab
            if let existing = LabListReader.lab(named: key, in: course) ?? LabListReader.lab(named: labSetup.name, in: course) {
                lab = existing
                if !labSetup.rubric.isEmpty { result.rubricsUpdated.append(lab.name) }
            } else {
                lab = Lab(name: labSetup.name, shortName: labSetup.shortName, sortOrder: course.nextLabSortOrder)
                lab.course = course
                course.labs.append(lab)
                result.labsAdded.append(lab.name)
            }
            if !labSetup.rubric.isEmpty {
                RubricImporter.apply(RubricDraft(sourceName: labSetup.name, title: labSetup.name, sections: labSetup.rubric),
                                     to: lab, context: context)
            }
        }

        let drafts = comments.enumerated().map { index, comment in
            CommentDraft(row: index + 2, section: comment.section, title: comment.title, text: comment.text, labs: comment.labs)
        }
        let sectionsBefore = result.comments.sectionsAdded
        result.comments = CommentImporter.apply(drafts, to: course)
        result.comments.sectionsAdded = sectionsBefore + result.comments.sectionsAdded
        return result
    }
}

// MARK: - Copying a lab

public enum LabCopier {
    /// Makes a new lab with a copy of the lab's rubric, using the same
    /// comments. Grades aren't copied.
    @MainActor
    @discardableResult
    public static func duplicate(_ lab: Lab, in course: Course, context: ModelContext) -> Lab {
        let copy = Lab(name: "\(lab.name) copy", shortName: "", sortOrder: course.nextLabSortOrder)
        copy.course = course
        course.labs.append(copy)
        for section in lab.orderedRubricSections {
            let newSection = RubricSection(title: section.title, sortOrder: section.sortOrder)
            newSection.lab = copy
            copy.rubricSections.append(newSection)
            for item in section.orderedItems {
                let newItem = RubricItem(text: item.text, maxPoints: item.maxPoints,
                                         isHeading: item.isHeading, sortOrder: item.sortOrder)
                newItem.section = newSection
                newSection.items.append(newItem)
            }
        }
        for comment in lab.comments where !comment.appliesToAllLabs {
            comment.labs.append(copy)
        }
        return copy
    }
}
