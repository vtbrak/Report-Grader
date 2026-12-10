import LabGraderKit
import SwiftData
import SwiftUI

/// Puts a lab's rubric scores back from the students' rubric workbooks
/// ("Last, First 211 - Rubrics 202630.xlsx"), the ones Export for D2L fills
/// in. For when the course file has lost scores. Opened from Course
/// Settings ▸ Labs.
struct ImportScoresSheet: View {
    var course: Course
    var lab: Lab
    @Environment(\.modelContext) private var context
    @Environment(\.courseHistory) private var history
    @Environment(\.dismiss) private var dismiss
    @State private var round = 1
    @State private var rows: [Row] = []
    @State private var checked: Set<UUID> = []
    @State private var done: String?

    /// One student and what their workbook has for this lab.
    struct Row: Identifiable {
        var student: Student
        var file: String?
        var read: StudentWorkbook.ReadScores?
        var problem: String?
        var inApp: Double?
        var id: UUID { student.uid }

        var canImport: Bool { (read?.scoredCount ?? 0) > 0 }
        var workbookText: String {
            if file == nil { return "No workbook" }
            if let problem { return problem }
            guard let read, read.scoredCount > 0 else { return "Not scored" }
            return "\(read.scoredCount) items"
        }
    }

    private var folder: URL? {
        course.studentWorkbookFolder.isEmpty ? nil : URL(fileURLWithPath: course.studentWorkbookFolder)
    }
    private var chosen: [Row] { rows.filter { checked.contains($0.id) && $0.canImport } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Import Scores for \(lab.name)").font(.headline)
                Spacer()
                if lab.hasResubmission {
                    Picker("Round", selection: $round) {
                        Text("First Submission").tag(1)
                        Text("Resubmission").tag(2)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
            }
            Text("Reads each student's rubric workbook, the ones Export for D2L fills in, and puts its scores for this lab back in the app. Use it if scores were lost. The late penalty and comments aren't in the workbooks, so they aren't brought back.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Text("Folder:")
                Text(folder?.path ?? "None chosen")
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Button("Change…", action: chooseFolder)
            }

            if course.rubricWorkbook == nil {
                Label("The course has no copy of the rubric workbook, which is needed to find each item's row. Choose it in Export for D2L first.",
                      systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }

            Table(rows) {
                TableColumn("") { row in
                    Toggle("", isOn: binding(for: row)).labelsHidden().disabled(!row.canImport)
                }
                .width(24)
                TableColumn("Student") { Text($0.student.fullName) }
                TableColumn("Workbook") { row in
                    Text(row.workbookText).foregroundStyle(row.canImport ? .primary : .secondary)
                }
                .width(110)
                TableColumn("Workbook Total") { row in
                    Text(row.canImport ? Scoring.format(row.read!.total) : "—")
                }
                .width(100)
                TableColumn("In App Now") { row in
                    Text(row.inApp.map(Scoring.format) ?? "—")
                }
                .width(80)
            }

            HStack {
                Button("Select All") { checked = Set(rows.filter(\.canImport).map(\.id)) }
                Button("Select None") { checked = [] }
                if let done { Text(done).foregroundStyle(.secondary).lineLimit(2) }
                Spacer()
                Button(chosen.count == 1 ? "Import 1 Student's Scores" : "Import \(chosen.count) Students' Scores",
                       action: importChosen)
                    .buttonStyle(.borderedProminent)
                    .disabled(chosen.isEmpty)
                Button("Done") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding()
        .frame(width: 680, height: 520)
        .onAppear(perform: load)
        .onChange(of: round) { load() }
    }

    private func binding(for row: Row) -> Binding<Bool> {
        Binding(get: { checked.contains(row.id) },
                set: { if $0 { checked.insert(row.id) } else { checked.remove(row.id) } })
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Use This Folder"
        panel.message = "Choose the folder with your students' rubric workbooks."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        history.perform("Choose Workbook Folder") { course.studentWorkbookFolder = url.path }
        load()
    }

    /// Reads every student's workbook. Students whose workbook has scores
    /// that differ from the app's start checked.
    private func load() {
        done = nil
        let template = course.rubricWorkbook
        rows = course.orderedStudents.map { student in
            let submission = student.submission(for: lab, round: round)
            var row = Row(student: student,
                          inApp: (submission?.scores.isEmpty ?? true) ? nil : submission?.summary.earned)
            guard let folder, let template,
                  let url = ExportNames.existingWorkbookURL(for: student, workbookName: course.rubricWorkbookName, in: folder)
            else { return row }
            row.file = url.lastPathComponent
            do {
                row.read = try StudentWorkbook.readScores(workbook: try Data(contentsOf: url), template: template,
                                                          lab: lab, round: round)
            } catch StudentWorkbookError.missingTab {
                row.problem = "No tab for this round"
            } catch {
                row.problem = "Can't read it"
            }
            return row
        }
        checked = Set(rows.filter { row in
            guard row.canImport, let read = row.read else { return false }
            return row.inApp.map { abs($0 - read.total) > 0.001 } ?? true
        }.map(\.id))
    }

    private func importChosen() {
        let picked = chosen
        var items = 0
        history.perform(picked.count == 1 ? "Import Scores" : "Import Scores for \(picked.count) Students") {
            for row in picked {
                guard let read = row.read else { continue }
                let submission = row.student.makeSubmission(for: lab, round: round, context: context)
                items += StudentWorkbook.apply(read, to: submission)
            }
        }
        try? context.save()
        load()
        done = "Imported \(items) scores for \(picked.count) \(picked.count == 1 ? "student" : "students"). Edit ▸ Undo takes it back."
    }
}
