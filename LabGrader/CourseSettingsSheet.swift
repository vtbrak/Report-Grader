import LabGraderKit
import SwiftData
import SwiftUI

enum CourseSettingsTab: String, Identifiable, CaseIterable {
    case general, labs, students
    var id: String { rawValue }
}

/// Edits the course name and term, its labs, and its students.
struct CourseSettingsSheet: View {
    @Bindable var course: Course
    @State var initialTab: CourseSettingsTab
    /// Closes this sheet and asks for a class list to import.
    var importClassList: () -> Void = {}
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            TabView(selection: $initialTab) {
                Tab("General", systemImage: "graduationcap", value: .general) {
                    GeneralCourseSettings(course: course)
                }
                Tab("Labs", systemImage: "list.bullet.rectangle", value: .labs) {
                    LabsSettings(course: course)
                }
                Tab("Students", systemImage: "person.2", value: .students) {
                    StudentsSettings(course: course, importClassList: importClassList)
                }
            }
            .padding([.horizontal, .top])

            HStack {
                Spacer()
                // Return is left to the text fields; Esc closes.
                Button("Done") { dismiss() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.cancelAction)
            }
            .padding()
        }
        .frame(width: 760, height: 500)
    }
}

// MARK: - General

struct GeneralCourseSettings: View {
    @Bindable var course: Course
    @Environment(\.courseHistory) private var history

    var body: some View {
        Form {
            Section {
                TextField("Course name", text: $course.name.undoable(history, "Rename Course", key: FieldKey(course, "name")), prompt: Text("BIO 211 Cell Biology Lab"))
                TextField("Term", text: $course.term.undoable(history, "Change Term", key: FieldKey(course, "term")), prompt: Text("Fall 2026"))
            } footer: {
                Text("Shown under the window title. The course file's name is set when you save it.")
                    .foregroundStyle(.secondary)
            }

            Section("Report Sections") {
                Text(course.orderedCommentSections.map(\.name).formatted(.list(type: .and)))
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Labs

struct LabsSettings: View {
    var course: Course
    @Environment(\.modelContext) private var context
    @Environment(\.courseHistory) private var history
    @State private var selection: PersistentIdentifier?
    /// A lab with student work, waiting for a confirmation to delete.
    @State private var pendingDelete: Lab?
    /// The lab whose reports are being managed.
    @State private var managing: Lab?
    /// The lab whose scores are being imported from the student workbooks.
    @State private var importingScores: Lab?
    @State private var copyingDraftComments: Lab?

    private var labs: [Lab] { course.orderedLabs }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            List(selection: $selection) {
                ForEach(labs) { lab in
                    LabRow(lab: lab).tag(lab.persistentModelID)
                }
                .onMove(perform: move)
            }
            .listStyle(.bordered)
            .alternatingRowBackgrounds()
            .overlay {
                if labs.isEmpty {
                    ContentUnavailableView("No Labs", systemImage: "list.bullet.rectangle",
                                           description: Text("Add a lab for each graded report, such as Lab 1 or the Independent Project."))
                }
            }

            HStack {
                AddRemoveBar(canRemove: selection != nil, add: addLab, remove: removeSelected,
                             duplicate: duplicateSelected)
                Button("Manage Reports…") { managing = labs.first { $0.persistentModelID == selection } }
                    .disabled(selection == nil)
                    .help("Delete several students' reports, or all of a lab's, with their scores and comments.")
                Button("Import Scores…") { importingScores = labs.first { $0.persistentModelID == selection } }
                    .disabled(selection == nil)
                    .help("Put the lab's rubric scores back from the students' rubric workbooks, if scores were lost.")
                Button("Copy Draft Comments…") { copyingDraftComments = labs.first { $0.persistentModelID == selection } }
                    .disabled(labs.first { $0.persistentModelID == selection }?.hasResubmission != true)
                    .help("Copy the comments on students' drafts onto their resubmissions, for several students at once. For labs with a resubmission.")
            }

            Text("“Short name” is how the comment list refers to the lab, such as “Lab 3” or “IP”. The last box names the folder export puts the lab's feedback PDFs in (two for a lab with a resubmission, such as “Draft” and “Final”). Drag labs to reorder them. Duplicate copies a lab's rubric and comments, but not its grades.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.top, 8)
            let shared = course.sharedFeedbackFolders
            if !shared.isEmpty {
                Label("Two labs use the folder name \(shared.map { "“\($0)”" }.formatted(.list(type: .and))). Export adds the lab's short name to keep them apart; give each a different name to avoid that.",
                      systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .sheet(item: $managing) { lab in
            ManageReportsSheet(lab: lab)
        }
        .sheet(item: $importingScores) { lab in
            ImportScoresSheet(course: course, lab: lab)
        }
        .sheet(item: $copyingDraftComments) { lab in
            CopyDraftCommentsSheet(course: course, lab: lab)
        }
        .confirmationDialog("Delete “\(pendingDelete?.name ?? "")” and its grades?",
                            isPresented: Binding(get: { pendingDelete != nil },
                                                 set: { if !$0 { pendingDelete = nil } }),
                            presenting: pendingDelete) { lab in
            Button("Delete Lab", role: .destructive) { delete(lab) }
            Button("Cancel", role: .cancel) {}
        } message: { lab in
            Text(Self.deleteMessage(for: lab))
        }
    }

    /// What deleting a lab with student work would lose.
    static func deleteMessage(for lab: Lab) -> String {
        let count = lab.studentsWithWork
        let who = count == 1 ? "1 student" : "\(count) students"
        let undo = lab.hasReportFiles
            ? "Edit ▸ Undo brings back the rubric and grades, but not the reports, which you'd need to import again."
            : "You can choose Edit ▸ Undo afterward."
        return "This lab has grades, comments, or reports for \(who). Deleting the lab deletes them too. \(undo)"
    }

    private func addLab() {
        history.perform("Add Lab") {
            let number = labs.count + 1
            let lab = Lab(name: "Lab \(number)", shortName: "Lab \(number)", sortOrder: course.nextLabSortOrder)
            lab.course = course
            course.labs.append(lab)
            selection = lab.persistentModelID
        }
    }

    private func removeSelected() {
        guard let lab = labs.first(where: { $0.persistentModelID == selection }) else { return }
        if lab.studentsWithWork == 0 {
            delete(lab)
        } else {
            pendingDelete = lab
        }
    }

    private func delete(_ lab: Lab) {
        history.perform("Delete Lab") {
            course.labs.removeAll { $0.persistentModelID == lab.persistentModelID }
            context.delete(lab)
        }
        selection = nil
        pendingDelete = nil
    }

    private func duplicateSelected() {
        guard let lab = labs.first(where: { $0.persistentModelID == selection }) else { return }
        selection = history.perform("Duplicate Lab") {
            LabCopier.duplicate(lab, in: course, context: context).persistentModelID
        }
    }

    private func move(from source: IndexSet, to destination: Int) {
        history.perform("Reorder Labs") {
            var reordered = labs
            reordered.move(fromOffsets: source, toOffset: destination)
            for (index, lab) in reordered.enumerated() { lab.sortOrder = index }
        }
    }
}

struct LabRow: View {
    @Bindable var lab: Lab
    @Environment(\.courseHistory) private var history

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "line.3.horizontal")
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
            TextField("Name", text: $lab.name.undoable(history, "Rename Lab", key: FieldKey(lab, "name")),
                      prompt: Text("Lab name"))
                .textFieldStyle(.plain)
            TextField("Short name", text: $lab.shortName.undoable(history, "Change Short Name", key: FieldKey(lab, "shortName")),
                      prompt: Text("Short name"))
                .textFieldStyle(.roundedBorder)
                .frame(width: 80)
            Toggle("Resubmission", isOn: $lab.hasResubmission.undoable(history, "Change Resubmission", key: FieldKey(lab, "hasResubmission")))
                .toggleStyle(.checkbox)
                .fixedSize()
                .help("Students can resubmit this lab. The resubmission is graded separately and goes to the gradebook's Resubmit column.")
            Toggle("Data file", isOn: expectation(.dataFile))
                .toggleStyle(.checkbox)
                .fixedSize()
                .help("Reports come with a data file (an Excel sheet). Imports check for it, and score the rubric's “Excel File is submitted” item if there is one.")
            Toggle("Tracker", isOn: expectation(.researchTracker))
                .toggleStyle(.checkbox)
                .fixedSize()
                .help("Reports come with a research tracker. Imports check for it, and score the rubric's “Research Tracker is submitted” item if there is one.")
            folderField(round: 1)
            // Keeps the first-round boxes lined up under each other.
            if lab.hasResubmission { folderField(round: 2) } else { Color.clear.frame(width: 80, height: 1) }
        }
        .padding(.vertical, 3)
    }

    /// The folder export puts this round's feedback PDFs in. Left empty, it
    /// shows (and uses) the suggested name.
    private func folderField(round: Int) -> some View {
        let path: ReferenceWritableKeyPath<Lab, String> = round > 1 ? \.resubmissionFeedbackFolderSetting : \.feedbackFolderSetting
        let label = lab.hasResubmission ? (round > 1 ? "Resubmission folder" : "First submission folder") : "Folder"
        return TextField(label, text: Binding(get: { lab[keyPath: path] }, set: { lab[keyPath: path] = $0 })
                            .undoable(history, "Change Folder Name", key: FieldKey(lab, round > 1 ? "folder2" : "folder1")),
                         prompt: Text(lab.suggestedFeedbackFolder(round: round)))
            .textFieldStyle(.roundedBorder)
            .frame(width: 80)
            .help("\(label) for this lab's feedback PDFs when you export. Leave it empty to use “\(lab.suggestedFeedbackFolder(round: round))”.")
    }

    private func expectation(_ kind: ExtraFile) -> Binding<Bool> {
        Binding {
            lab.expects(kind)
        } set: { expected in
            history.perform(expected ? "Check for \(kind.title)" : "Don't Check for \(kind.title)") {
                switch kind {
                case .dataFile: lab.dataFileExpectedSetting = expected
                case .researchTracker: lab.trackerExpectedSetting = expected
                }
            }
        }
    }
}

// MARK: - Students

struct StudentsSettings: View {
    var course: Course
    var importClassList: () -> Void
    @Environment(\.modelContext) private var context
    @Environment(\.courseHistory) private var history
    @State private var selection = Set<PersistentIdentifier>()
    /// Row order while the sheet is open. It's fixed when the sheet opens
    /// (sorted by name) so a row doesn't jump while its name is being typed.
    @State private var rowOrder: [PersistentIdentifier] = []

    private var students: [Student] {
        let byID = Dictionary(course.students.map { ($0.persistentModelID, $0) }, uniquingKeysWith: { a, _ in a })
        let ordered = rowOrder.compactMap { byID[$0] }
        let unlisted = course.orderedStudents.filter { !rowOrder.contains($0.persistentModelID) }
        return ordered + unlisted
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Table(students, selection: $selection) {
                TableColumn("Last Name") { student in
                    TextField("Last Name", text: Bindable(student).lastName
                        .undoable(history, "Edit Student", key: FieldKey(student, "lastName")), prompt: Text("Last name"))
                        .labelsHidden()
                }
                TableColumn("First Name") { student in
                    TextField("First Name", text: Bindable(student).firstName
                        .undoable(history, "Edit Student", key: FieldKey(student, "firstName")), prompt: Text("First name"))
                        .labelsHidden()
                }
                TableColumn("Group") { student in
                    TextField("Group", text: Bindable(student).group
                        .undoable(history, "Edit Student", key: FieldKey(student, "group")), prompt: Text("Group A")).labelsHidden()
                }
                .width(min: 70, ideal: 90)
                TableColumn("OrgDefinedId") { student in
                    TextField("OrgDefinedId", text: Bindable(student).orgDefinedID
                        .undoable(history, "Edit Student", key: FieldKey(student, "orgDefinedID"))).labelsHidden()
                        .monospacedDigit()
                }
                .width(min: 90, ideal: 110)
            }
            .overlay {
                if students.isEmpty {
                    ContentUnavailableView {
                        Label("No Students", systemImage: "person.2")
                    } description: {
                        Text("Import them from a D2L gradebook export or classlist, or add them with +.")
                    } actions: {
                        Button("Import Class List…", action: importClassList)
                    }
                }
            }

            .onAppear { rowOrder = course.orderedStudents.map(\.persistentModelID) }

            HStack(alignment: .top) {
                AddRemoveBar(canRemove: !selection.isEmpty, add: addStudent, remove: removeSelected)
                Spacer()
                Button("Import Class List…", action: importClassList)
                    .controlSize(.small)
                    .help("Add or update students from a D2L gradebook export or classlist (CSV)")
                    .padding(.top, 4)
            }

            Text("Students are listed by last name. The group decides which D2L grade column a score goes into.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.top, 8)
        }
    }

    private func addStudent() {
        history.perform("Add Student") {
            let student = Student(firstName: "", lastName: "")
            student.course = course
            course.students.append(student)
            rowOrder.append(student.persistentModelID)
            selection = [student.persistentModelID]
        }
    }

    private func removeSelected() {
        let doomed = students.filter { selection.contains($0.persistentModelID) }
        history.perform(doomed.count == 1 ? "Delete Student" : "Delete Students") {
            for student in doomed {
                course.students.removeAll { $0.persistentModelID == student.persistentModelID }
                context.delete(student)
            }
        }
        selection = []
    }
}

/// The small + / − buttons under a list, as in System Settings.
struct AddRemoveBar: View {
    var canRemove: Bool
    var add: () -> Void
    var remove: () -> Void
    /// Shows a Duplicate button, enabled whenever Remove is.
    var duplicate: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: 0) {
            Button(action: add) {
                Image(systemName: "plus").frame(width: 24, height: 20)
            }
            .help("Add")
            Divider().frame(height: 14)
            Button(action: remove) {
                Image(systemName: "minus").frame(width: 24, height: 20)
            }
            .disabled(!canRemove)
            .help("Remove the selection")
            if let duplicate {
                Divider().frame(height: 14)
                Button(action: duplicate) {
                    Image(systemName: "plus.square.on.square").frame(width: 24, height: 20)
                }
                .disabled(!canRemove)
                .help("Duplicate the selection")
            }
            Spacer()
        }
        .buttonStyle(.borderless)
        .padding(4)
        .background(.quaternary.opacity(0.5))
        .clipShape(.rect(bottomLeadingRadius: 6, bottomTrailingRadius: 6))
    }
}
