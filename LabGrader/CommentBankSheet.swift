import LabGraderKit
import SwiftData
import SwiftUI

/// Edits the course's comment bank: report sections on the left, the
/// section's comments in the middle, and the selected comment on the right.
struct CommentBankSheet: View {
    var course: Course
    var importComments: () -> Void

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.courseHistory) private var history
    @Environment(\.dataRevision) private var dataRevision
    @State private var sectionID: PersistentIdentifier?
    @State private var commentID: PersistentIdentifier?
    /// Shows only the comments used in this lab; nil shows every comment.
    @State private var labFilterID: PersistentIdentifier?
    @State private var search = ""
    /// A comment to scroll to after it's added.
    @State private var scrollTarget: PersistentIdentifier?
    @State private var exportProblem: AppMessage?

    init(course: Course, initialLab: Lab?, importComments: @escaping () -> Void) {
        self.course = course
        self.importComments = importComments
        _labFilterID = State(initialValue: initialLab?.persistentModelID)
        _sectionID = State(initialValue: course.orderedCommentSections.first?.persistentModelID)
    }

    private var sections: [CommentSection] { course.orderedCommentSections }
    private var selectedSection: CommentSection? { sections.first { $0.persistentModelID == sectionID } }
    private var selectedComment: BankComment? { course.comments.first { $0.persistentModelID == commentID } }
    private var labFilter: Lab? { course.labs.first { $0.persistentModelID == labFilterID } }
    private var isSearching: Bool { !search.trimmingCharacters(in: .whitespaces).isEmpty }

    private func matchesFilter(_ comment: BankComment) -> Bool {
        if let labFilter, !comment.isAvailable(in: labFilter) { return false }
        guard isSearching else { return true }
        let term = search.trimmingCharacters(in: .whitespaces)
        return comment.title.localizedCaseInsensitiveContains(term) || comment.text.localizedCaseInsensitiveContains(term)
    }

    /// The comments in the middle column. A search looks in every section.
    private var visibleComments: [BankComment] {
        if isSearching {
            return sections.flatMap(\.orderedComments).filter(matchesFilter)
        }
        return selectedSection?.orderedComments.filter(matchesFilter) ?? []
    }

    private func count(in section: CommentSection) -> Int {
        section.comments.filter(matchesFilter).count
    }

    var body: some View {
        // Redraw after Undo and Redo, which swap records underneath.
        let _ = dataRevision
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                sectionsColumn
                    .frame(width: 210)
                Divider()
                commentsColumn
                    .frame(width: 330)
                Divider()
                editorColumn
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Divider()
            HStack {
                Button("Import Comment List…", systemImage: "square.and.arrow.down", action: importComments)
                Button("Export Comment List…", systemImage: "square.and.arrow.up") {
                    exportProblem = CommentListExport.save(course)
                }
                .disabled(course.comments.isEmpty)
                Text("\(course.comments.count) comments in \(sections.count) sections")
                    .foregroundStyle(.secondary)
                    .padding(.leading, 8)
                Spacer()
                // Return is left to the text fields; Esc closes.
                Button("Done") { dismiss() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.cancelAction)
            }
            .padding()
        }
        .frame(width: 1000, height: 640)
        .alert(item: $exportProblem) { problem in
            Alert(title: Text(problem.title), message: Text(problem.detail))
        }
        .onChange(of: selectedComment?.section?.persistentModelID) { _, newSection in
            // Follow a comment that was moved to another section.
            if !isSearching, let newSection, newSection != sectionID { sectionID = newSection }
        }
        .onChange(of: sectionID) { _, newSection in
            if !isSearching, selectedComment?.section?.persistentModelID != newSection { commentID = nil }
        }
    }

    // MARK: Sections

    private var sectionsColumn: some View {
        VStack(alignment: .leading, spacing: 0) {
            ColumnTitle("Report Sections")
            List(selection: $sectionID) {
                ForEach(sections) { section in
                    CommentSectionRow(section: section, count: count(in: section))
                        .tag(section.persistentModelID)
                }
                .onMove(perform: moveSections)
            }
            .listStyle(.bordered)
            AddRemoveBar(canRemove: selectedSection?.comments.isEmpty == true,
                         add: addSection, remove: removeSection)
            Text("Only an empty section can be removed.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.top, 6)
        }
        .padding()
    }

    private func addSection() {
        history?.record("Add Section")
        let section = CommentSection(name: "New Section", sortOrder: (sections.map(\.sortOrder).max() ?? -1) + 1)
        section.course = course
        course.commentSections.append(section)
        sectionID = section.persistentModelID
    }

    private func removeSection() {
        guard let section = selectedSection, section.comments.isEmpty else { return }
        history?.record("Delete Section")
        let index = sections.firstIndex { $0.persistentModelID == section.persistentModelID } ?? 0
        course.commentSections.removeAll { $0.persistentModelID == section.persistentModelID }
        section.course = nil
        context.delete(section)
        let remaining = sections
        sectionID = remaining.isEmpty ? nil : remaining[min(index, remaining.count - 1)].persistentModelID
    }

    private func moveSections(from source: IndexSet, to destination: Int) {
        history?.record("Reorder Sections")
        var reordered = sections
        reordered.move(fromOffsets: source, toOffset: destination)
        for (index, section) in reordered.enumerated() where section.sortOrder != index { section.sortOrder = index }
    }

    // MARK: Comments

    private var commentsColumn: some View {
        VStack(alignment: .leading, spacing: 8) {
            ColumnTitle(isSearching ? "Search Results" : (selectedSection?.name ?? "Comments"))
            Picker("Show", selection: $labFilterID) {
                    Text("All Labs").tag(PersistentIdentifier?.none)
                    if !course.labs.isEmpty {
                        Divider()
                        ForEach(course.orderedLabs) { lab in
                            Text(lab.name).tag(Optional(lab.persistentModelID))
                        }
                    }
            }
            .help("Show only the comments used in one lab")
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search", text: $search, prompt: Text("Search all comments"))
                    .textFieldStyle(.plain)
                if isSearching {
                    Button("Clear", systemImage: "xmark.circle.fill") { search = "" }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(6)
            .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 6))

            VStack(spacing: 0) {
                ScrollViewReader { proxy in
                    List(selection: $commentID) {
                        ForEach(visibleComments) { comment in
                            CommentBankRow(comment: comment, showsSection: isSearching)
                                .tag(comment.persistentModelID)
                                .id(comment.persistentModelID)
                        }
                        .onMove(perform: reorder)
                    }
                    .listStyle(.bordered)
                    .onChange(of: scrollTarget) { _, target in
                        guard let target else { return }
                        withAnimation { proxy.scrollTo(target) }
                        scrollTarget = nil
                    }
                }
                .overlay {
                    if visibleComments.isEmpty {
                        ContentUnavailableView {
                            Label(isSearching ? "No Matches" : "No Comments", systemImage: "text.bubble")
                        } description: {
                            Text(emptyMessage)
                        }
                    }
                }
                AddRemoveBar(canRemove: selectedComment != nil, add: addComment, remove: removeComment,
                             duplicate: duplicateComment)
            }
        }
        .padding([.vertical, .trailing])
        .padding(.leading, 12)
    }

    /// Reordering is off while searching, since results mix sections.
    private var reorder: ((IndexSet, Int) -> Void)? {
        if isSearching { return nil }
        return { moveComments(from: $0, to: $1) }
    }

    private var emptyMessage: String {
        if isSearching { return "No comment matches “\(search)”." }
        if let labFilter, selectedSection != nil {
            return "No \(selectedSection!.name) comments are used in \(labFilter.name). Click + to add one, or choose All Labs."
        }
        return selectedSection == nil ? "Choose a section." : "Click + to add a comment to this section."
    }

    private func addComment() {
        guard let section = selectedSection ?? sections.first else { return }
        history?.record("Add Comment")
        let comment = BankComment(title: "", text: "", appliesToAllLabs: labFilter == nil,
                                  sortOrder: (section.comments.map(\.sortOrder).max() ?? -1) + 1)
        comment.course = course
        comment.section = section
        if let labFilter { comment.labs = [labFilter] }
        course.comments.append(comment)
        search = ""
        sectionID = section.persistentModelID
        commentID = comment.persistentModelID
        scrollTarget = comment.persistentModelID
    }

    private func duplicateComment() {
        guard let original = selectedComment else { return }
        history?.record("Duplicate Comment")
        let copy = BankComment(title: "\(original.title) copy", text: original.text,
                               appliesToAllLabs: original.appliesToAllLabs, sortOrder: original.sortOrder)
        copy.course = course
        copy.section = original.section
        copy.labs = original.labs
        // Put the copy right after the original.
        if let section = original.section {
            for comment in section.comments where comment.sortOrder > original.sortOrder {
                comment.sortOrder += 1
            }
            copy.sortOrder = original.sortOrder + 1
        }
        course.comments.append(copy)
        commentID = copy.persistentModelID
        scrollTarget = copy.persistentModelID
    }

    private func removeComment() {
        guard let comment = selectedComment else { return }
        history?.record("Delete Comment")
        let list = visibleComments
        let index = list.firstIndex { $0.persistentModelID == comment.persistentModelID } ?? 0
        // Unlink it everywhere before deleting: the middle column lists the
        // section's comments, which would otherwise keep showing it until
        // the next save.
        comment.section?.comments.removeAll { $0.persistentModelID == comment.persistentModelID }
        course.comments.removeAll { $0.persistentModelID == comment.persistentModelID }
        comment.section = nil
        comment.labs = []
        comment.course = nil
        context.delete(comment)
        let remaining = list.filter { $0.persistentModelID != comment.persistentModelID }
        commentID = remaining.isEmpty ? nil : remaining[min(index, remaining.count - 1)].persistentModelID
    }

    /// Reorders the visible comments. Comments hidden by the lab filter keep
    /// their places.
    private func moveComments(from source: IndexSet, to destination: Int) {
        guard let section = selectedSection else { return }
        history?.record("Reorder Comments")
        var visible = visibleComments
        visible.move(fromOffsets: source, toOffset: destination)
        let visibleIDs = Set(visible.map(\.persistentModelID))
        var all = section.orderedComments
        let slots = all.indices.filter { visibleIDs.contains(all[$0].persistentModelID) }
        for (slot, comment) in zip(slots, visible) { all[slot] = comment }
        for (index, comment) in all.enumerated() where comment.sortOrder != index { comment.sortOrder = index }
    }

    // MARK: Editor

    @ViewBuilder
    private var editorColumn: some View {
        if let comment = selectedComment {
            BankCommentEditor(comment: comment, course: course)
        } else {
            ContentUnavailableView("No Comment Selected", systemImage: "text.bubble",
                                   description: Text("Choose a comment to edit it, or click + to add one."))
        }
    }
}

struct ColumnTitle: View {
    var text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.headline)
            .lineLimit(1)
            .padding(.bottom, 6)
    }
}

struct CommentSectionRow: View {
    @Bindable var section: CommentSection
    @Environment(\.courseHistory) private var history
    var count: Int

    var body: some View {
        HStack {
            TextField("Section name",
                      text: $section.name.undoable(history, "Rename Section", key: FieldKey(section, "name")))
                .textFieldStyle(.plain)
            Spacer()
            Text("\(count)")
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
    }
}

struct CommentBankRow: View {
    var comment: BankComment
    var showsSection: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Text(comment.title.isEmpty ? "Untitled" : comment.title)
                    .fontWeight(.medium)
                    .lineLimit(1)
                if comment.isFavorite {
                    Image(systemName: "star.fill")
                        .font(.caption2)
                        .foregroundStyle(.yellow)
                        .accessibilityLabel("Favorite")
                }
            }
            Text(comment.text.isEmpty ? "No text yet" : comment.text)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
            Text(caption)
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
        .padding(.vertical, 2)
    }

    private var caption: String {
        let labs = comment.appliesToAllLabs
            ? "All labs"
            : (comment.labs.isEmpty ? "No labs" : comment.labs.sorted { $0.sortOrder < $1.sortOrder }
                .map { $0.shortName.isEmpty ? $0.name : $0.shortName }.joined(separator: ", "))
        if showsSection, let section = comment.section { return "\(section.name) · \(labs)" }
        return labs
    }
}

/// The right-hand editor for one comment.
struct BankCommentEditor: View {
    @Bindable var comment: BankComment
    var course: Course
    @Environment(\.courseHistory) private var history
    @FocusState private var titleIsFocused: Bool

    var body: some View {
        Form {
            Section {
                TextField("Title", text: $comment.title.undoable(history, "Edit Title", key: FieldKey(comment, "title")), prompt: Text("Short name for the sidebar"))
                    .focused($titleIsFocused)
                Picker("Section", selection: sectionBinding) {
                    ForEach(course.orderedCommentSections) { section in
                        Text(section.name).tag(Optional(section.persistentModelID))
                    }
                }
                Toggle(isOn: Binding(get: { comment.isFavorite }, set: { _ in toggleFavorite(comment, history: history) })) {
                    Text("Favorite")
                    Text("Also listed under Favorites at the top of the sidebar.")
                }
            }

            Section {
                CommentTextEditor(text: $comment.text.undoable(history, "Edit Comment", key: FieldKey(comment, "text")))
                    .frame(minHeight: 150)
            } header: {
                Text("Comment")
            } footer: {
                Text("This is the text students see in the margin of their report.")
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle("Every lab", isOn: $comment.appliesToAllLabs
                    .undoable(history, "Change Labs", key: FieldKey(comment, "appliesToAllLabs")))
                ForEach(course.orderedLabs) { lab in
                    Toggle(lab.name, isOn: labBinding(lab))
                        .disabled(comment.appliesToAllLabs)
                }
            } header: {
                Text("Use In")
            } footer: {
                if course.labs.isEmpty {
                    Text("Add labs in Course Settings to choose which labs use this comment.")
                        .foregroundStyle(.secondary)
                } else if !comment.appliesToAllLabs && comment.labs.isEmpty {
                    Label("This comment isn't used in any lab, so it won't appear in the sidebar.",
                          systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
            }

            if !comment.annotations.isEmpty {
                Section {
                    Text("Placed on \(comment.annotations.count) \(comment.annotations.count == 1 ? "report" : "reports"). Editing it here doesn't change comments already placed.")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .task(id: comment.persistentModelID) {
            // A new comment starts with its title ready for typing.
            if comment.title.isEmpty { titleIsFocused = true }
        }
    }

    private var sectionBinding: Binding<PersistentIdentifier?> {
        Binding {
            comment.section?.persistentModelID
        } set: { id in
            guard let section = course.commentSections.first(where: { $0.persistentModelID == id }),
                  section.persistentModelID != comment.section?.persistentModelID else { return }
            history?.record("Move to Section")
            comment.sortOrder = (section.comments.map(\.sortOrder).max() ?? -1) + 1
            comment.section = section
        }
    }

    private func labBinding(_ lab: Lab) -> Binding<Bool> {
        Binding {
            comment.labs.contains { $0.persistentModelID == lab.persistentModelID }
        } set: { isOn in
            history?.record(isOn ? "Use in \(lab.shortName)" : "Stop Using in \(lab.shortName)")
            if isOn {
                if !comment.labs.contains(where: { $0.persistentModelID == lab.persistentModelID }) {
                    comment.labs.append(lab)
                }
            } else {
                comment.labs.removeAll { $0.persistentModelID == lab.persistentModelID }
            }
        }
    }
}
