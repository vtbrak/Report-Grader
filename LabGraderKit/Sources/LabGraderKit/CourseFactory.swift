import Foundation
import SwiftData

public enum CourseFactory {
    /// Report sections every new course starts with. They can be renamed,
    /// reordered, or removed later.
    public static let defaultSectionNames = [
        "General", "Title", "Introduction", "Methods", "Results",
        "Discussion", "Figures", "Citations",
    ]

    /// The name a new course has until it's named in Course Settings.
    public static let placeholderName = "Untitled Course"

    /// Sets up a new, empty course document.
    @discardableResult
    public static func makeNewCourse(in context: ModelContext, name: String = placeholderName) -> Course {
        let course = Course(name: name)
        context.insert(course)
        for (index, sectionName) in defaultSectionNames.enumerated() {
            let section = CommentSection(name: sectionName, sortOrder: index)
            section.course = course
            course.commentSections.append(section)
        }
        return course
    }

    /// Returns the document's course, creating one if the document is empty.
    @discardableResult
    public static func course(in context: ModelContext) throws -> Course {
        var descriptor = FetchDescriptor<Course>(sortBy: [SortDescriptor(\.createdAt)])
        descriptor.fetchLimit = 1
        if let existing = try context.fetch(descriptor).first { return existing }
        return makeNewCourse(in: context)
    }
}
