#if DEBUG
import LabGraderKit
import SwiftData
import SwiftUI

/// Sample data for Xcode's live previews, using the made-up names from the
/// sample D2L file.
@MainActor
enum PreviewData {
    static let container: ModelContainer = {
        let container = try! CourseStore.inMemoryContainer()
        let course = CourseFactory.makeNewCourse(in: container.mainContext, name: "BIO 211 Cell Biology Lab")
        course.term = "Fall 2026"
        for (index, name) in ["Lab 1", "Lab 2", "Lab 3"].enumerated() {
            let lab = Lab(name: name, shortName: name, sortOrder: index)
            lab.course = course
        }
        let lab3 = course.orderedLabs[2]
        let title = RubricSection(title: "Title elements", sortOrder: 0)
        title.lab = lab3
        RubricItem(text: "Title is explanatory", maxPoints: 0.5, sortOrder: 0).section = title
        RubricItem(text: "Author's and partners' names are present", maxPoints: 0.5, sortOrder: 1).section = title
        let methods = RubricSection(title: "Methods elements", sortOrder: 1)
        methods.lab = lab3
        RubricItem(text: "Methods content", isHeading: true, sortOrder: 0).section = methods
        RubricItem(text: "Contains the experimental design", maxPoints: 4, sortOrder: 1).section = methods

        let names = [("Gino", "Ocotpus", "Group A"), ("Steve", "Spider", "Group B"), ("Sarah", "Snake", "Group B"),
                     ("Angela", "Anaconda", "Group A"), ("Bob", "Bobcat", "Group B"), ("Doug", "Dog", "Group B")]
        for (i, (first, last, group)) in names.enumerated() {
            let student = Student(firstName: first, lastName: last, group: group)
            student.course = course
            if i < 4 {
                let submission = Submission(status: [.done, .inProgress, .notStarted, .done][i])
                submission.lab = lab3
                submission.student = student
            }
        }
        return container
    }()
}

#Preview("Course window") {
    CourseWindow()
        .modelContainer(PreviewData.container)
        .frame(width: 1200, height: 760)
}

#Preview("Course settings") {
    let course = try! CourseFactory.course(in: PreviewData.container.mainContext)
    CourseSettingsSheet(course: course, initialTab: .students)
        .modelContainer(PreviewData.container)
}
#endif
