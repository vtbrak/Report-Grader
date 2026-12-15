import LabGraderKit
import SwiftData
import SwiftUI

/// The left sidebar: the class list, and the comment bank for the lab being
/// graded.
struct CourseSidebar: View {
    var course: Course
    /// The students to list: everyone, or the lab group chosen in the toolbar.
    var students: [Student]
    var lab: Lab?
    /// 1 for the first round, 2 for the resubmission.
    var round = 1
    @Binding var selection: PersistentIdentifier?
    var openSettings: (CourseSettingsTab) -> Void
    var openCommentBank: () -> Void
    var openStatistics: () -> Void
    var importComments: () -> Void
    /// Adds, replaces, or deletes a student's report or other files.
    var fileAction: (Student, StudentFileAction) -> Void

    @State private var search = ""

    private var progress: (done: Int, total: Int) {
        guard let lab else { return (0, students.count) }
        let done = students.filter { $0.submission(for: lab, round: round)?.status == .done }.count
        return (done, students.count)
    }

    var body: some View {
        // Worked out once here rather than in every row: it searches the rubric.
        let expectedFiles = lab.map { lab in ExtraFile.allCases.filter { lab.expects($0) } } ?? []
        return List(selection: $selection) {
            Section {
                if course.students.isEmpty {
                    SidebarEmptyRow(text: "No students yet", actionTitle: "Add Students…") {
                        openSettings(.students)
                    }
                } else {
                    ForEach(students) { student in
                        StudentRow(student: student, lab: lab, round: round, expectedFiles: expectedFiles,
                                   isSelected: selection == student.persistentModelID,
                                   fileAction: fileAction)
                            .tag(student.persistentModelID)
                            .contextMenu {
                                StudentFileMenuItems(student: student, lab: lab, round: round, perform: fileAction)
                            }
                    }
                }
            } header: {
                HStack {
                    Text("Students")
                    Spacer()
                    if !students.isEmpty, lab != nil {
                        Text("\(progress.done) of \(progress.total) done")
                            .monospacedDigit()
                    }
                }
            }

            SidebarComments(course: course, lab: lab, search: search,
                            openCommentBank: openCommentBank, openStatistics: openStatistics,
                            importComments: importComments)
        }
        .listStyle(.sidebar)
        .searchable(text: $search, placement: .sidebar, prompt: "Search comments")
    }
}

/// One student in the class list, with their grading status for the lab.
struct StudentRow: View {
    var student: Student
    var lab: Lab?
    var round = 1
    /// The data file and tracker the lab expects.
    var expectedFiles: [ExtraFile] = []
    var isSelected = false
    var fileAction: ((Student, StudentFileAction) -> Void)?

    private var submission: Submission? { lab.flatMap { student.submission(for: $0, round: round) } }
    @Environment(\.dataRevision) private var dataRevision
    @State private var isHovering = false

    var body: some View {
        let _ = dataRevision
        return HStack(spacing: 10) {
            InitialsBadge(initials: student.initials, group: student.group)
            VStack(alignment: .leading, spacing: 1) {
                Text(student.fullName.isEmpty ? "Unnamed Student" : student.fullName)
                    .lineLimit(1)
                (Text(detail).foregroundStyle(.secondary) + missingFiles)
                    .font(.caption)
                    .lineLimit(1)
                    .help(missingFilesHelp)
            }
            Spacer(minLength: 4)
            if let fileAction, lab != nil, isHovering || isSelected {
                Menu {
                    StudentFileMenuItems(student: student, lab: lab, round: round, perform: fileAction)
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Add, replace, or delete this student’s report")
                .accessibilityLabel("Report actions")
            }
            StatusIcon(submission: submission)
        }
        .padding(.vertical, 2)
        .onHover { isHovering = $0 }
        .accessibilityElement(children: .contain)
    }

    private var detail: String {
        var parts: [String] = []
        if !student.group.isEmpty { parts.append(student.group) }
        switch submission?.status {
        case nil: parts.append("No report")
        case .notStarted?: parts.append(submission?.hasReport != true ? "No report" : "Not started")
        case .inProgress?: parts.append("In progress")
        case .done?: parts.append("Done")
        }
        if let submission, !submission.scores.isEmpty, let lab {
            parts.append("\(Scoring.format(submission.total))/\(Scoring.format(lab.maxPoints))")
        }
        if submission?.isLate == true { parts.append("Late") }
        return parts.joined(separator: " · ")
    }

    /// The data file and tracker this lab expects, marked missing.
    private var missing: [ExtraFile] {
        guard let submission else { return [] }
        return expectedFiles.filter { submission.handIn($0) == .missing }
    }

    /// "No data", "No tracker", in orange after the detail.
    private var missingFiles: Text {
        let names = missing.map { "No \($0.shortTitle.lowercased())" }
        return names.isEmpty ? Text("") : Text(" · " + names.joined(separator: " · ")).foregroundStyle(.orange)
    }

    private var missingFilesHelp: String {
        guard let submission else { return "" }
        return expectedFiles.compactMap { kind in
            switch submission.handIn(kind) {
            case .missing?: "No \(kind.title.lowercased()) handed in"
            case .handedIn?: "\(kind.title) handed in"
            case .handedInAsPDF?: "\(kind.title) handed in as a PDF"
            case nil: nil
            }
        }.joined(separator: "\n")
    }
}

/// A round badge with the student's initials, tinted by lab group.
struct InitialsBadge: View {
    var initials: String
    var group: String

    var body: some View {
        Text(initials)
            .font(.system(size: 11, weight: .semibold, design: .rounded))
            .foregroundStyle(.white)
            .frame(width: 26, height: 26)
            .background(GroupColor.color(for: group).gradient, in: Circle())
            .accessibilityHidden(true)
    }
}

enum GroupColor {
    /// A steady color for each lab group, so Group A and Group B are easy to
    /// tell apart at a glance.
    static func color(for group: String) -> Color {
        let key = group.trimmingCharacters(in: .whitespaces).lowercased()
        if key.isEmpty { return .gray }
        if key.hasSuffix("a") { return .blue }
        if key.hasSuffix("b") { return .orange }
        let palette: [Color] = [.teal, .purple, .pink, .green, .indigo]
        let index = key.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
        return palette[index % palette.count]
    }
}

/// A dash for no report, a page for a report not started yet, a ring that
/// fills as rubric items are scored, and a check when done.
struct StatusIcon: View {
    var submission: Submission?

    private enum Kind: Equatable {
        case noReport, notStarted, inProgress(Double), done
    }

    private var kind: Kind {
        switch submission?.status {
        case nil: .noReport
        case .notStarted?: submission?.hasReport != true ? .noReport : .notStarted
        case .inProgress?: .inProgress(submission?.gradingProgress ?? 0)
        case .done?: .done
        }
    }

    var body: some View {
        Group {
            switch kind {
            case .noReport:
                Image(systemName: "minus").foregroundStyle(.tertiary)
            case .notStarted:
                Image(systemName: "doc").foregroundStyle(.secondary)
            case .inProgress(let progress):
                ProgressRing(progress: progress)
            case .done:
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            }
        }
        .imageScale(.medium)
        .frame(width: 18)
        .accessibilityLabel(accessibilityText)
    }

    private var accessibilityText: String {
        switch kind {
        case .noReport: "No report"
        case .notStarted: "Not started"
        case .inProgress(let progress): "In progress, \(progress.formatted(.percent.precision(.fractionLength(0)))) scored"
        case .done: "Done"
        }
    }
}

/// A small ring that fills clockwise from the top.
private struct ProgressRing: View {
    var progress: Double

    var body: some View {
        ZStack {
            Circle().stroke(.quaternary, lineWidth: 2.5)
            Circle()
                .trim(from: 0, to: max(progress, 0.04))
                .stroke(.orange, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: 14, height: 14)
        .help("\(progress.formatted(.percent.precision(.fractionLength(0)))) of the rubric scored")
    }
}

/// The comments for the lab being graded, grouped by report section.
struct SidebarComments: View {
    var course: Course
    var lab: Lab?
    var search: String
    var openCommentBank: () -> Void
    var openStatistics: () -> Void
    var importComments: () -> Void

    @State private var collapsed = Set<PersistentIdentifier>()
    @State private var favoritesCollapsed = false
    @Environment(\.dataRevision) private var dataRevision

    private var comments: [BankComment] {
        guard let lab else { return [] }
        let query = search.trimmingCharacters(in: .whitespaces)
        return course.comments.filter { comment in
            comment.isAvailable(in: lab) && (query.isEmpty
                || comment.title.localizedStandardContains(query)
                || comment.text.localizedStandardContains(query))
        }
    }

    var body: some View {
        let _ = dataRevision
        let comments = comments
        return Section {
            if lab == nil {
                SidebarNote(text: "Choose a lab to see its comments.")
            } else if comments.isEmpty && !search.isEmpty {
                SidebarNote(text: "No comments match “\(search)”.")
            } else if comments.isEmpty {
                SidebarEmptyRow(text: "No comments for \(lab!.name) yet", actionTitle: "Import Comment List…",
                                action: importComments)
            } else {
                let favorites = favorites(in: comments)
                if !favorites.isEmpty {
                    DisclosureGroup(isExpanded: Binding(get: { !search.isEmpty || !favoritesCollapsed },
                                                        set: { favoritesCollapsed = !$0 })) {
                        ForEach(favorites) { comment in
                            SidebarCommentRow(comment: comment, showsSection: true)
                        }
                    } label: {
                        HStack {
                            Label("Favorites", systemImage: "star.fill")
                                .labelStyle(FavoritesLabelStyle())
                            Spacer()
                            Text("\(favorites.count)")
                                .font(.caption)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    }
                    .help("Comments you starred. Right-click a comment to add or remove it.")
                    .selectionDisabled()
                }
                ForEach(course.orderedCommentSections) { section in
                    let inSection = comments
                        .filter { $0.section?.persistentModelID == section.persistentModelID }
                        .sorted { $0.sortOrder < $1.sortOrder }
                    if !inSection.isEmpty {
                        DisclosureGroup(isExpanded: expansion(for: section)) {
                            ForEach(inSection) { comment in
                                SidebarCommentRow(comment: comment)
                            }
                        } label: {
                            HStack {
                                Text(section.name)
                                Spacer()
                                Text("\(inSection.count)")
                                    .font(.caption)
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                            }
                        }
                        // Opening or closing a section leaves the student selected.
                        .selectionDisabled()
                    }
                }
                let unsorted = comments.filter { $0.section == nil }
                if !unsorted.isEmpty {
                    DisclosureGroup("Other") {
                        ForEach(unsorted) { SidebarCommentRow(comment: $0) }
                    }
                    .selectionDisabled()
                }
            }
        } header: {
            HStack {
                Text("Comments")
                Spacer()
                Button("Statistics", systemImage: "chart.bar", action: openStatistics)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .font(.caption)
                    .help("How often each comment was used in this lab (⌥⌘U)")
                Button("Edit", action: openCommentBank)
                    .buttonStyle(.borderless)
                    .font(.caption)
                    .help("Edit the comment bank (⌥⌘K)")
            }
        }
    }

    /// Starred comments, in the order of the sections they're filed under.
    private func favorites(in comments: [BankComment]) -> [BankComment] {
        comments.filter(\.isFavorite).sorted {
            ($0.section?.sortOrder ?? .max, $0.sortOrder) < ($1.section?.sortOrder ?? .max, $1.sortOrder)
        }
    }

    /// Sections start open. While searching, every section with a match is open.
    private func expansion(for section: CommentSection) -> Binding<Bool> {
        Binding(
            get: { !search.isEmpty || !collapsed.contains(section.persistentModelID) },
            set: { open in
                if open { collapsed.remove(section.persistentModelID) } else { collapsed.insert(section.persistentModelID) }
            })
    }
}

/// The Favorites group's star, in yellow.
struct FavoritesLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon.foregroundStyle(.yellow)
            configuration.title
        }
    }
}

/// One comment in the sidebar: its short title and the start of its text.
/// Right-click to star it, which also lists it under Favorites.
struct SidebarCommentRow: View {
    var comment: BankComment
    /// In the Favorites group, which mixes sections, say which one.
    var showsSection = false
    @Environment(\.dataRevision) private var dataRevision
    @Environment(\.reportController) private var report
    @Environment(\.courseHistory) private var history

    var body: some View {
        let _ = dataRevision
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Text(comment.title.isEmpty ? "Untitled" : comment.title)
                    .lineLimit(1)
                if comment.isFavorite {
                    Image(systemName: "star.fill")
                        .font(.caption2)
                        .foregroundStyle(.yellow)
                        .accessibilityLabel("Favorite")
                }
                if showsSection, let section = comment.section {
                    Spacer(minLength: 4)
                    Text(section.name)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
            Text(comment.text)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .help("\(comment.text)\n\nDrag onto the report, or select text in the report and click here. Right-click to \(comment.isFavorite ? "remove it from" : "add it to") Favorites.")
        .selectionDisabled()
        .onDrag { CommentDrag.provider(for: comment) }
        .onTapGesture { report?.placeOnSelection(comment) }
        .contextMenu {
            Button(comment.isFavorite ? "Remove from Favorites" : "Add to Favorites",
                   systemImage: comment.isFavorite ? "star.slash" : "star") {
                toggleFavorite(comment, history: history)
            }
        }
    }
}

/// Stars or unstars a comment, as one undo step.
@MainActor
func toggleFavorite(_ comment: BankComment, history: CourseHistory?) {
    let favorite = !comment.isFavorite
    history.perform(favorite ? "Add to Favorites" : "Remove from Favorites") { comment.isFavorite = favorite }
}

struct SidebarNote: View {
    var text: String

    var body: some View {
        Text(text)
            .foregroundStyle(.secondary)
            .padding(.vertical, 4)
            .selectionDisabled()
    }
}

struct SidebarEmptyRow: View {
    var text: String
    var actionTitle: String
    var action: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(text).foregroundStyle(.secondary)
            Button(actionTitle, action: action)
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
        .padding(.vertical, 4)
        .selectionDisabled()
    }
}
