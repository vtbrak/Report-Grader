import LabGraderKit
import SwiftData
import SwiftUI

/// One rubric from the workbook and where it will go.
struct RubricImportRow: Identifiable {
    var draft: RubricDraft
    var include = true
    /// The lab it replaces the rubric of, or nil to make a new lab.
    var targetID: PersistentIdentifier?
    var newName: String
    var newShortName: String

    var id: String { draft.id }
}

/// Shows the rubrics found in a workbook and lets you choose which lab each
/// one goes to before anything changes.
struct RubricImportSheet: View {
    var course: Course
    var fileName: String
    /// The workbook itself. The course keeps a copy, to make each
    /// student's rubric workbook from.
    var workbook: Data?
    var onImported: (String) -> Void

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.courseHistory) private var history
    @State private var rows: [RubricImportRow]

    init(course: Course, drafts: [RubricDraft], fileName: String, workbook: Data? = nil,
         onImported: @escaping (String) -> Void) {
        self.course = course
        self.fileName = fileName
        self.workbook = workbook
        self.onImported = onImported

        // Match each rubric to a lab with the same short name, such as
        // "Lab 3". A lab only gets one rubric; later matches make new labs.
        var taken = Set<PersistentIdentifier>()
        let rows = drafts.map { draft in
            var row = RubricImportRow(draft: draft, newName: draft.suggestedLabName,
                                      newShortName: draft.suggestedShortName)
            if let lab = LabListReader.lab(named: draft.suggestedShortName, in: course),
               !taken.contains(lab.persistentModelID) {
                row.targetID = lab.persistentModelID
                taken.insert(lab.persistentModelID)
            }
            return row
        }
        _rows = State(initialValue: rows)
    }

    private var includedRows: [RubricImportRow] { rows.filter(\.include) }
    private var problems: [String] { includedRows.compactMap(problem(for:)) }

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(title: "Import Rubrics",
                        subtitle: "\(rows.count) \(rows.count == 1 ? "rubric" : "rubrics") found in “\(fileName)”. Choose which lab each one goes to.")

            Divider()

            ScrollView {
                VStack(spacing: 12) {
                    ForEach($rows) { $row in
                        RubricImportCard(row: $row, course: course, problem: problem(for: row))
                    }
                }
                .padding()
            }

            Divider()

            HStack {
                if let first = problems.first {
                    Label(first, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .lineLimit(2)
                } else {
                    Text("Scores already given are kept for items whose wording hasn't changed.")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(includedRows.count == 1 ? "Import 1 Rubric" : "Import \(includedRows.count) Rubrics",
                       action: importRubrics)
                    .buttonStyle(.borderedProminent)
                    .disabled(includedRows.isEmpty || !problems.isEmpty)
            }
            .font(.callout)
            .padding()
        }
        .frame(width: 700, height: 620)
    }

    /// Why a row can't be imported as set up, if it can't.
    private func problem(for row: RubricImportRow) -> String? {
        guard row.include else { return nil }
        if let target = row.targetID {
            let sharing = includedRows.filter { $0.targetID == target }
            if sharing.count > 1, sharing.first?.id != row.id {
                let name = course.labs.first { $0.persistentModelID == target }?.name ?? "that lab"
                return "Two rubrics are set to go into “\(name)”. Choose a different lab for one of them."
            }
            return nil
        }
        let name = row.newName.trimmingCharacters(in: .whitespacesAndNewlines)
        let short = row.newShortName.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty {
            return "Give the new lab for “\(row.draft.sheetLabel)” a name."
        }
        if !short.isEmpty {
            if let lab = course.labs.first(where: { $0.shortName.localizedCaseInsensitiveCompare(short) == .orderedSame }) {
                return "“\(lab.name)” already has the short name “\(short)”. Add “\(row.draft.sheetLabel)” to that lab, or use a different short name."
            }
            let sameShort = includedRows.filter {
                $0.targetID == nil && $0.newShortName.trimmingCharacters(in: .whitespaces)
                    .localizedCaseInsensitiveCompare(short) == .orderedSame
            }
            if sameShort.count > 1, sameShort.first?.id != row.id {
                return "Two new labs have the short name “\(short)”. Give one of them a different short name."
            }
        }
        return nil
    }

    private func importRubrics() {
        history?.record(includedRows.count == 1 ? "Import Rubric" : "Import Rubrics")
        var lines: [String] = []
        for row in includedRows {
            let lab: Lab
            if let target = row.targetID, let existing = course.labs.first(where: { $0.persistentModelID == target }) {
                lab = existing
            } else {
                lab = Lab(name: row.newName.trimmingCharacters(in: .whitespacesAndNewlines),
                          shortName: row.newShortName.trimmingCharacters(in: .whitespacesAndNewlines),
                          sortOrder: course.nextLabSortOrder)
                lab.course = course
                course.labs.append(lab)
            }
            let changes = RubricImporter.apply(row.draft, to: lab, context: context)
            lab.rubricSheetName = row.draft.sourceName
            lines.append("\(lab.name) (\(Scoring.format(lab.maxPoints)) pts): \(RubricImportCard.describe(changes))")
        }
        if let workbook {
            course.rubricWorkbook = workbook
            course.rubricWorkbookName = fileName
        }
        try? context.save()
        dismiss()
        onImported(lines.joined(separator: "\n") + "\n\nChoose Edit ▸ Undo to take it back.")
    }
}

/// One rubric in the import sheet.
struct RubricImportCard: View {
    @Binding var row: RubricImportRow
    var course: Course
    var problem: String?

    private var targetLab: Lab? {
        course.labs.first { $0.persistentModelID == row.targetID }
    }

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Toggle(isOn: $row.include) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.draft.suggestedLabName).font(.headline)
                            Text("Sheet “\(row.draft.sourceName)” · \(row.draft.sections.count) sections · \(row.draft.scoredItemCount) items")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .toggleStyle(.checkbox)
                    Spacer()
                    Text("\(Scoring.format(row.draft.computedTotal)) pts")
                        .font(.headline)
                        .monospacedDigit()
                }

                if row.include {
                    Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 8, verticalSpacing: 8) {
                        GridRow {
                            Text("Add to")
                                .foregroundStyle(.secondary)
                                .gridColumnAlignment(.trailing)
                            Picker("Add to", selection: $row.targetID) {
                                Text("New Lab").tag(PersistentIdentifier?.none)
                                if !course.labs.isEmpty {
                                    Divider()
                                    ForEach(course.orderedLabs) { lab in
                                        Text(lab.name).tag(Optional(lab.persistentModelID))
                                    }
                                }
                            }
                            .labelsHidden()
                            .fixedSize()
                        }
                        if row.targetID == nil {
                            GridRow {
                                Text("Name").foregroundStyle(.secondary)
                                HStack {
                                    TextField("Name", text: $row.newName, prompt: Text("Lab name"))
                                        .frame(maxWidth: 260)
                                    Text("Short name").foregroundStyle(.secondary)
                                    TextField("Short name", text: $row.newShortName, prompt: Text("Lab 3"))
                                        .frame(width: 90)
                                        .help("How the comment list refers to this lab, such as “Lab 3” or “IP”")
                                }
                                .labelsHidden()
                            }
                        }
                    }

                    changeSummary

                    ForEach(row.draft.problems, id: \.self) { text in
                        Label(text, systemImage: "exclamationmark.triangle")
                            .font(.callout)
                            .foregroundStyle(.orange)
                    }
                    if let problem {
                        Label(problem, systemImage: "exclamationmark.octagon.fill")
                            .font(.callout)
                            .foregroundStyle(.red)
                    }

                    DisclosureGroup("Sections") {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(Array(row.draft.sections.enumerated()), id: \.offset) { _, section in
                                HStack {
                                    Text(section.title)
                                    Spacer()
                                    Text("\(section.items.filter { !$0.isHeading }.count) items")
                                        .foregroundStyle(.secondary)
                                    Text("/\(Scoring.format(section.computedTotal))")
                                        .monospacedDigit()
                                        .frame(width: 40, alignment: .trailing)
                                }
                            }
                        }
                        .font(.callout)
                        .padding(.top, 4)
                    }
                    .font(.callout)
                }
            }
            .padding(6)
        }
        .opacity(row.include ? 1 : 0.6)
    }

    @ViewBuilder
    private var changeSummary: some View {
        let changes = RubricImporter.preview(row.draft, into: targetLab)
        if let targetLab {
            if targetLab.rubricSections.isEmpty || changes.isNewRubric {
                Label("Gives \(targetLab.name) its rubric.", systemImage: "checkmark.circle")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                Label("Replaces \(targetLab.name)'s rubric: \(Self.describe(changes))", systemImage: "arrow.triangle.2.circlepath")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                if changes.removedWithScores > 0 {
                    Label("\(changes.removedWithScores) removed \(changes.removedWithScores == 1 ? "item has" : "items have") scores. Those scores will be deleted.",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(.orange)
                }
            }
        } else {
            Label("Makes a new lab with this rubric.", systemImage: "plus.circle")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    static func describe(_ changes: RubricChanges) -> String {
        if changes.isNewRubric {
            return "\(changes.added) \(changes.added == 1 ? "line" : "lines") added."
        }
        var parts: [String] = []
        if changes.added > 0 { parts.append("\(changes.added) added") }
        if changes.changed > 0 { parts.append("\(changes.changed) changed") }
        if changes.removed > 0 { parts.append("\(changes.removed) removed") }
        if changes.unchanged > 0 { parts.append("\(changes.unchanged) unchanged") }
        return parts.joined(separator: ", ") + "."
    }
}

/// The title area at the top of a sheet.
struct SheetHeader: View {
    var title: String
    var subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.title2.bold())
            Text(subtitle).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
    }
}
