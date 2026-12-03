import LabGraderKit
import SwiftData
import SwiftUI

/// Edits one lab's rubric: its sections and the items in each.
struct RubricEditorSheet: View {
    @Bindable var lab: Lab

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.courseHistory) private var history
    @State private var pendingDelete: PendingDelete?

    /// Something with scores that's waiting for a confirmation to delete.
    enum PendingDelete: Identifiable {
        case item(RubricItem)
        case section(RubricSection)

        var id: PersistentIdentifier {
            switch self {
            case .item(let item): item.persistentModelID
            case .section(let section): section.persistentModelID
            }
        }

        var scoreCount: Int {
            switch self {
            case .item(let item): item.scores.count
            case .section(let section): section.items.reduce(0) { $0 + $1.scores.count }
            }
        }
    }

    private var sections: [RubricSection] { lab.orderedRubricSections }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Edit Rubric").font(.title2.bold())
                    Text(lab.name).foregroundStyle(.secondary)
                }
                Spacer()
                Text("\(Scoring.format(lab.maxPoints)) pts")
                    .font(.title3.weight(.semibold))
                    .monospacedDigit()
            }
            .padding()

            Divider()

            List {
                ForEach(Array(sections.enumerated()), id: \.element.persistentModelID) { index, section in
                    Section {
                        ForEach(section.orderedItems) { item in
                            RubricItemEditorRow(item: item) { requestDelete(.item(item)) }
                        }
                        .onMove { move(in: section, from: $0, to: $1) }

                        HStack(spacing: 16) {
                            Button("Add Item", systemImage: "plus") {
                                history.perform("Add Item") { addItem(to: section, heading: false) }
                            }
                            Button("Add Label", systemImage: "textformat") {
                                history.perform("Add Label") { addItem(to: section, heading: true) }
                            }
                                .help("A label groups the items under it and has no points")
                        }
                        .buttonStyle(.borderless)
                        .controlSize(.small)
                        .padding(.vertical, 2)
                    } header: {
                        RubricSectionHeaderEditor(
                            section: section,
                            moveUp: index > 0 ? { moveSection(section, by: -1) } : nil,
                            moveDown: index < sections.count - 1 ? { moveSection(section, by: 1) } : nil,
                            delete: { requestDelete(.section(section)) })
                    }
                }
            }
            .listStyle(.inset)
            .overlay {
                if sections.isEmpty {
                    ContentUnavailableView("No Sections", systemImage: "checklist",
                                           description: Text("Click Add Section to start the rubric."))
                }
            }

            Divider()

            HStack {
                Button("Add Section", systemImage: "plus", action: addSection)
                Text("Scored items: Unsatisfactory is 0, Needs Improvement is typed in, Proficient is full points. 0 points makes a check-only item.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                Spacer()
                // Return is left to the text fields; Esc closes.
                Button("Done") { dismiss() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.cancelAction)
            }
            .padding()
        }
        .frame(width: 780, height: 660)
        .confirmationDialog(deleteTitle, isPresented: Binding(get: { pendingDelete != nil },
                                                             set: { if !$0 { pendingDelete = nil } }),
                            presenting: pendingDelete) { pending in
            Button("Delete", role: .destructive) { delete(pending) }
            Button("Cancel", role: .cancel) {}
        } message: { pending in
            Text("\(pending.scoreCount) \(pending.scoreCount == 1 ? "score has" : "scores have") already been given for this. Deleting it deletes those scores too. You can choose Edit ▸ Undo afterward.")
        }
        .onDisappear(perform: removeEmptySections)
    }

    private var deleteTitle: String {
        switch pendingDelete {
        case .section(let section): "Delete “\(section.title)” and its scores?"
        case .item: "Delete this item and its scores?"
        case nil: ""
        }
    }

    // MARK: Changes

    private func addSection() {
        history?.record("Add Section")
        let section = RubricSection(title: "Section \(sections.count + 1)",
                                    sortOrder: (sections.map(\.sortOrder).max() ?? -1) + 1)
        section.lab = lab
        lab.rubricSections.append(section)
        addItem(to: section, heading: false)
    }

    private func addItem(to section: RubricSection, heading: Bool) {
        let item = RubricItem(text: "", maxPoints: heading ? 0 : 1, isHeading: heading,
                              sortOrder: (section.items.map(\.sortOrder).max() ?? -1) + 1)
        item.section = section
        section.items.append(item)
    }

    private func requestDelete(_ pending: PendingDelete) {
        if pending.scoreCount > 0 {
            pendingDelete = pending
        } else {
            delete(pending)
        }
    }

    private func delete(_ pending: PendingDelete) {
        if case .section = pending { history?.record("Delete Section") } else { history?.record("Delete Item") }
        switch pending {
        case .item(let item):
            item.section?.items.removeAll { $0.persistentModelID == item.persistentModelID }
            context.delete(item)
        case .section(let section):
            lab.rubricSections.removeAll { $0.persistentModelID == section.persistentModelID }
            context.delete(section)
            renumberSections()
        }
        pendingDelete = nil
    }

    private func move(in section: RubricSection, from source: IndexSet, to destination: Int) {
        history?.record("Reorder Items")
        var items = section.orderedItems
        items.move(fromOffsets: source, toOffset: destination)
        for (index, item) in items.enumerated() where item.sortOrder != index { item.sortOrder = index }
    }

    private func moveSection(_ section: RubricSection, by offset: Int) {
        var ordered = sections
        guard let index = ordered.firstIndex(where: { $0.persistentModelID == section.persistentModelID }),
              ordered.indices.contains(index + offset) else { return }
        history?.record("Move Section")
        ordered.swapAt(index, index + offset)
        for (index, section) in ordered.enumerated() where section.sortOrder != index { section.sortOrder = index }
    }

    /// Numbers the sections 0, 1, 2… in their current order, changing only
    /// the ones that are off (so closing the editor changes nothing when
    /// nothing needs it).
    private func renumberSections() {
        for (index, section) in lab.orderedRubricSections.enumerated() where section.sortOrder != index {
            section.sortOrder = index
        }
    }

    /// Sections left with no items (such as one made by Create Rubric and
    /// never filled in) are removed when the editor closes, and so are items
    /// with no wording and no scores.
    private func removeEmptySections() {
        // Not an undo step of its own: undoing the change before it brings
        // back the state from before that change anyway.
        for section in lab.rubricSections {
            for item in section.items where item.text.trimmingCharacters(in: .whitespaces).isEmpty && item.scores.isEmpty {
                section.items.removeAll { $0.persistentModelID == item.persistentModelID }
                context.delete(item)
            }
        }
        for section in lab.rubricSections where section.items.isEmpty {
            lab.rubricSections.removeAll { $0.persistentModelID == section.persistentModelID }
            context.delete(section)
        }
        renumberSections()
    }
}

struct RubricSectionHeaderEditor: View {
    @Bindable var section: RubricSection
    @Environment(\.courseHistory) private var history
    var moveUp: (() -> Void)?
    var moveDown: (() -> Void)?
    var delete: () -> Void

    var body: some View {
        HStack {
            TextField("Section title",
                      text: $section.title.undoable(history, "Rename Section", key: FieldKey(section, "title")),
                      prompt: Text("Section title"))
                .textFieldStyle(.plain)
                .font(.headline)
            Spacer()
            Text("/\(Scoring.format(section.maxPoints))")
                .font(.headline)
                .monospacedDigit()
                .foregroundStyle(.secondary)
            Menu {
                Button("Move Up", systemImage: "arrow.up") { moveUp?() }
                    .disabled(moveUp == nil)
                Button("Move Down", systemImage: "arrow.down") { moveDown?() }
                    .disabled(moveDown == nil)
                Divider()
                Button("Delete Section", systemImage: "trash", role: .destructive, action: delete)
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Move or delete this section")
        }
        .padding(.vertical, 4)
    }
}

/// A points box that saves each valid number as it's typed, so nothing is
/// lost if the sheet closes while the box is still being edited.
struct PointsField: View {
    @Binding var points: Double
    @State private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField("Points", text: $text)
            .multilineTextAlignment(.trailing)
            .textFieldStyle(.roundedBorder)
            .frame(width: 56)
            .focused($isFocused)
            .foregroundStyle(isValid ? .primary : Color.red)
            .onAppear { text = Scoring.format(points) }
            .onChange(of: text) { _, newText in
                if let value = Self.number(newText), value != points { points = value }
            }
            .onChange(of: points) { _, newPoints in
                if !isFocused { text = Scoring.format(newPoints) }
            }
            .onChange(of: isFocused) { _, focused in
                if !focused { text = Scoring.format(points) }
            }
    }

    private var isValid: Bool { Self.number(text) != nil }

    static func number(_ text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard let value = Double(trimmed), value >= 0, value.isFinite else { return nil }
        return value
    }
}

struct RubricItemEditorRow: View {
    @Bindable var item: RubricItem
    @Environment(\.courseHistory) private var history
    var delete: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "line.3.horizontal")
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
            TextField("Item", text: $item.text.undoable(history, "Edit Item", key: FieldKey(item, "text")),
                      prompt: Text(item.isHeading ? "Label, such as “Methods content”" : "What's graded"),
                      axis: .vertical)
                .textFieldStyle(.plain)
                .fontWeight(item.isHeading ? .semibold : .regular)
                .foregroundStyle(item.isHeading ? .secondary : .primary)
            Toggle("Label", isOn: headingBinding)
                .toggleStyle(.checkbox)
                .controlSize(.small)
                .help("A label groups the items under it and has no points")
            PointsField(points: pointsBinding)
                .disabled(item.isHeading)
                .opacity(item.isHeading ? 0 : 1)
                .help("The most points this item can earn (Proficient)")
            Button("Delete Item", systemImage: "minus.circle", action: delete)
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help("Delete this line")
        }
        .padding(.vertical, 2)
    }

    private var headingBinding: Binding<Bool> {
        Binding {
            item.isHeading
        } set: { isHeading in
            guard isHeading != item.isHeading else { return }
            history?.record(isHeading ? "Make Label" : "Make Scored Item")
            item.isHeading = isHeading
            if isHeading { item.maxPoints = 0 }
        }
    }

    private var pointsBinding: Binding<Double> {
        Binding {
            item.maxPoints
        } set: { value in
            guard max(0, value) != item.maxPoints else { return }
            history?.record("Change Points", coalescing: FieldKey(item, "maxPoints"))
            item.maxPoints = max(0, value)
        }
    }
}
