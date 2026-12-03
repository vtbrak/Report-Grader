import LabGraderKit
import SwiftData
import SwiftUI

/// Shows the comments read from a comment list, flags rows whose labs can't
/// be matched, and lets you fix the Labs column before importing.
struct CommentImportSheet: View {
    var course: Course
    var fileName: String
    var onImported: (String) -> Void

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.courseHistory) private var history
    /// The rows as read from the file. The table shows these; typed Labs
    /// changes go in `labEdits` so the table doesn't rebuild a row (and end
    /// the typing) on every keystroke.
    @State private var rows: [CommentDraft]
    @State private var labEdits = LabEdits()
    /// The rows shown while "only rows that need fixing" is on. It's fixed
    /// when the box is checked, so a row doesn't vanish while being fixed.
    @State private var problemFilter: Set<Int>?
    @State private var selection = Set<Int>()

    init(course: Course, drafts: [CommentDraft], fileName: String, onImported: @escaping (String) -> Void) {
        self.course = course
        self.fileName = fileName
        self.onImported = onImported
        _rows = State(initialValue: drafts)
    }

    enum RowStatus: Equatable {
        case new, update, inBank
        case problem(String)

        var isProblem: Bool { if case .problem = self { true } else { false } }
    }

    private func status(for draft: CommentDraft) -> RowStatus {
        let assignment = LabListReader.assignment(for: draft.labs, in: course)
        if case .problem(let message) = assignment { return .problem(message) }
        guard let existing = CommentImporter.existingComment(for: draft, in: course) else { return .new }
        let ids: Set<PersistentIdentifier> = if case .labs(let ids) = assignment { Set(ids) } else { [] }
        let same = existing.title == draft.title
            && existing.appliesToAllLabs == (assignment == .allLabs)
            && Set(existing.labs.map(\.persistentModelID)) == ids
        return same ? .inBank : .update
    }

    /// The rows with any typed Labs changes applied.
    private var editedRows: [CommentDraft] {
        rows.map { row in
            var row = row
            if let labs = labEdits.values[row.id] { row.labs = labs }
            return row
        }
    }

    var body: some View {
        let editedRows = editedRows
        let statuses = Dictionary(uniqueKeysWithValues: editedRows.map { ($0.id, status(for: $0)) })
        let counts = (new: statuses.values.filter { $0 == .new }.count,
                      update: statuses.values.filter { $0 == .update }.count,
                      inBank: statuses.values.filter { $0 == .inBank }.count,
                      problems: statuses.values.filter(\.isProblem).count)
        let visibleRows = problemFilter.map { ids in rows.filter { ids.contains($0.id) } } ?? rows
        let importCount = counts.new + counts.update

        VStack(spacing: 0) {
            SheetHeader(title: "Import Comments",
                        subtitle: "\(rows.count) comments read from “\(fileName)”.")

            HStack(spacing: 16) {
                CountBadge(count: counts.new, label: "new", systemImage: "plus.circle.fill", color: .green)
                if counts.update > 0 {
                    CountBadge(count: counts.update, label: "to update", systemImage: "arrow.triangle.2.circlepath.circle.fill", color: .blue)
                }
                CountBadge(count: counts.inBank, label: "already in the bank", systemImage: "checkmark.circle.fill", color: .secondary)
                CountBadge(count: counts.problems, label: counts.problems == 1 ? "needs fixing" : "need fixing",
                           systemImage: "exclamationmark.triangle.fill", color: counts.problems > 0 ? .orange : .secondary)
                Spacer()
                Toggle("Show only rows that need fixing", isOn: Binding {
                    problemFilter != nil
                } set: { isOn in
                    problemFilter = isOn ? Set(statuses.filter { $0.value.isProblem }.map(\.key)) : nil
                })
                .toggleStyle(.checkbox)
                .disabled(counts.problems == 0 && problemFilter == nil)
            }
            .font(.callout)
            .padding(.horizontal)
            .padding(.bottom, 10)

            Table(visibleRows, selection: $selection) {
                TableColumn("") { row in
                    statusIcon(statuses[row.id] ?? .new)
                }
                .width(18)
                TableColumn("Row") { row in
                    Text("\(row.row)").monospacedDigit().foregroundStyle(.secondary)
                }
                .width(34)
                TableColumn("Section", value: \.section)
                    .width(min: 70, ideal: 90, max: 140)
                TableColumn("Title", value: \.title)
                    .width(min: 90, ideal: 150, max: 260)
                TableColumn("Labs") { row in
                    TextField("Labs", text: labEdits.binding(for: row), prompt: Text("all"))
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)
                }
                .width(min: 100, ideal: 130, max: 200)
                TableColumn("Comment") { row in
                    Text(row.text)
                        .lineLimit(2)
                        .help(row.text)
                }
            }
            .tableStyle(.inset(alternatesRowBackgrounds: true))
            .padding(.horizontal)

            if counts.problems > 0 {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(editedRows.filter { statuses[$0.id]?.isProblem == true }) { row in
                        if case .problem(let message) = statuses[row.id] {
                            Label {
                                Text("\(Text("Row \(row.row), “\(row.title)”:").bold()) \(message)")
                            } icon: {
                                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                            }
                        }
                    }
                    Text("Type labs in the Labs column like “Lab 1, 2, IP” or “all”. Rows that still need fixing are skipped.")
                        .foregroundStyle(.secondary)
                }
                .font(.callout)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal)
                .padding(.top, 10)
            }

            Divider().padding(.top, 10)

            HStack {
                Text(importCount == 0
                     ? "Everything in this file is already in the comment bank."
                     : "Comments already in the bank (same section and wording) aren't copied again.")
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(importCount == 1 ? "Import 1 Comment" : "Import \(importCount) Comments") {
                    importComments()
                }
                .buttonStyle(.borderedProminent)
                .disabled(importCount == 0)
            }
            .font(.callout)
            .padding()
        }
        .frame(width: 960, height: 640)
    }

    @ViewBuilder
    private func statusIcon(_ status: RowStatus) -> some View {
        switch status {
        case .new:
            Image(systemName: "plus.circle.fill").foregroundStyle(.green).help("New comment")
        case .update:
            Image(systemName: "arrow.triangle.2.circlepath.circle.fill").foregroundStyle(.blue)
                .help("Already in the bank; its title or labs will be updated")
        case .inBank:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.secondary).help("Already in the bank")
        case .problem(let message):
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).help(message)
        }
    }

    private func importComments() {
        let result = history.perform("Import Comments") { CommentImporter.apply(editedRows, to: course) }
        try? context.save()
        var parts = ["Added \(result.added) \(result.added == 1 ? "comment" : "comments")."]
        if result.updated > 0 { parts.append("Updated \(result.updated).") }
        if result.unchanged > 0 { parts.append("\(result.unchanged) were already in the bank.") }
        if !result.sectionsAdded.isEmpty {
            parts.append("New report sections: \(result.sectionsAdded.formatted(.list(type: .and))).")
        }
        if result.skipped > 0 {
            parts.append("Skipped \(result.skipped) \(result.skipped == 1 ? "row" : "rows") whose labs couldn't be matched.")
        }
        parts.append("Choose Edit ▸ Undo to take it back.")
        dismiss()
        onImported(parts.joined(separator: " "))
    }
}

struct CountBadge: View {
    var count: Int
    var label: String
    var systemImage: String
    var color: Color

    var body: some View {
        Label {
            Text("\(Text("\(count)").bold().monospacedDigit()) \(label)")
        } icon: {
            Image(systemName: systemImage).foregroundStyle(color)
        }
    }
}

/// Labs values typed in the import table, by row.
@Observable
final class LabEdits {
    var values: [Int: String] = [:]

    func binding(for row: CommentDraft) -> Binding<String> {
        Binding {
            self.values[row.id] ?? row.labs
        } set: {
            self.values[row.id] = $0
        }
    }
}
