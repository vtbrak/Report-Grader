import LabGraderKit
import SwiftData
import SwiftUI

/// Shows the students read from a class list (a D2L gradebook export or
/// classlist), and what importing would add or change.
struct RosterImportSheet: View {
    var course: Course
    var drafts: [RosterDraft]
    var fileName: String
    /// The file's column headings. A gradebook export's grade columns are
    /// kept for the gradebook CSV.
    var headers: [String] = []
    var onImported: (String) -> Void

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.courseHistory) private var history

    var body: some View {
        let plan = RosterPlan(drafts: drafts, course: course)
        let added = plan.rows.filter { $0.change == .add }.count
        let updated = plan.rows.filter { if case .update = $0.change { true } else { false } }.count
        let unchanged = plan.rows.count - added - updated

        VStack(spacing: 0) {
            SheetHeader(title: "Import Class List",
                        subtitle: "\(drafts.count) students read from “\(fileName)”.")

            HStack(spacing: 16) {
                CountBadge(count: added, label: "new", systemImage: "plus.circle.fill", color: .green)
                CountBadge(count: updated, label: "to update", systemImage: "arrow.triangle.2.circlepath.circle.fill",
                           color: updated > 0 ? .blue : .secondary)
                CountBadge(count: unchanged, label: "already here", systemImage: "checkmark.circle.fill", color: .secondary)
                Spacer()
            }
            .font(.callout)
            .padding(.horizontal)
            .padding(.bottom, 10)

            Table(plan.rows) {
                TableColumn("") { row in statusIcon(row.change) }
                    .width(18)
                TableColumn("Last Name") { row in Text(row.draft.lastName) }
                TableColumn("First Name") { row in Text(row.draft.firstName) }
                TableColumn("Group") { row in Text(row.draft.group) }
                    .width(min: 70, ideal: 90)
                TableColumn("OrgDefinedId") { row in
                    Text(row.draft.orgDefinedID).monospacedDigit()
                }
                .width(min: 90, ideal: 110)
                TableColumn("Change") { row in
                    Text(describe(row))
                        .foregroundStyle(.secondary)
                }
                .width(min: 120, ideal: 200)
            }
            .tableStyle(.inset(alternatesRowBackgrounds: true))
            .padding(.horizontal)

            if !plan.notInFile.isEmpty {
                Label {
                    Text("Not in this file, and left as they are: \(plan.notInFile.map { $0.fullName.isEmpty ? "Unnamed Student" : $0.fullName }.formatted(.list(type: .and))).")
                } icon: {
                    Image(systemName: "info.circle").foregroundStyle(.secondary)
                }
                .font(.callout)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal)
                .padding(.top, 10)
            }

            Divider().padding(.top, 10)

            HStack {
                Text("Students are matched by OrgDefinedId, or by name. Grades in the file aren't imported.")
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(added + updated == 0 ? "Nothing to Import" : "Import") { importStudents(plan) }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(added + updated == 0)
            }
            .font(.callout)
            .padding()
        }
        .frame(width: 780, height: 540)
    }

    private func describe(_ row: RosterPlan.Row) -> String {
        switch row.change {
        case .add: "New student"
        case .unchanged: "Already here"
        case .update(let fields): "Update \(fields.formatted(.list(type: .and)))"
        }
    }

    @ViewBuilder
    private func statusIcon(_ change: RosterChange) -> some View {
        switch change {
        case .add:
            Image(systemName: "plus.circle.fill").foregroundStyle(.green).help("New student")
        case .update:
            Image(systemName: "arrow.triangle.2.circlepath.circle.fill").foregroundStyle(.blue).help("Will be updated")
        case .unchanged:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.secondary).help("Already in the course")
        }
    }

    private func importStudents(_ plan: RosterPlan) {
        let result = history.perform("Import Class List") {
            GradebookExport.remember(headers: headers, in: course)
            return plan.apply(to: course, context: context)
        }
        try? context.save()
        var parts = ["Added \(result.added) \(result.added == 1 ? "student" : "students")."]
        if result.updated > 0 { parts.append("Updated \(result.updated).") }
        if result.unchanged > 0 { parts.append("\(result.unchanged) were already in the course.") }
        parts.append("Choose Edit ▸ Undo to take it back.")
        dismiss()
        onImported(parts.joined(separator: " "))
    }
}
