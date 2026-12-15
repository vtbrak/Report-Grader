import AppKit
import LabGraderKit
import SwiftUI
import UniformTypeIdentifiers

/// The middle of the window, where the student's report is shown.
struct ReportArea: View {
    var course: Course
    var lab: Lab?
    var student: Student?
    var submission: Submission?
    var report: ReportController
    var openSettings: (CourseSettingsTab) -> Void
    /// Imports the rubric workbook, which makes the course's labs.
    var importRubrics: () -> Void
    /// Adds a report for the selected student: a dropped PDF, or nil to
    /// choose one.
    var addReport: (URL?) -> Void

    @State private var isDropTargeted = false

    var body: some View {
        Group {
            if course.labs.isEmpty || course.students.isEmpty {
                ContentUnavailableView {
                    Label("Set Up \(course.name)", systemImage: "graduationcap")
                } description: {
                    Text(course.labs.isEmpty && course.students.isEmpty
                         ? "Import this course's rubrics and add its students to start grading. Each rubric in the Excel workbook becomes a lab."
                         : course.labs.isEmpty ? "Import this course's rubrics to start grading. Each rubric in the Excel workbook becomes a lab."
                         : "Add this course's students to start grading.")
                } actions: {
                    HStack {
                        if course.labs.isEmpty {
                            Button("Import Rubrics…", action: importRubrics)
                                .buttonStyle(.borderedProminent)
                        }
                        if course.students.isEmpty { Button("Add Students…") { openSettings(.students) } }
                    }
                    .controlSize(.large)
                    .fixedSize()
                }
            } else if let student, let lab {
                if submission?.hasReport == true {
                    VStack(spacing: 0) {
                        if report.isFinding {
                            FindBar(report: report)
                            Divider()
                        }
                        ReportViewer(controller: report)
                            .overlay(alignment: .top) { HintBanner(text: report.hint) }
                            .animation(.easeOut(duration: 0.2), value: report.hint)
                        Divider()
                        ReportStatusBar(report: report, submission: submission)
                    }
                } else {
                    ContentUnavailableView {
                        Label("No Report Yet", systemImage: "doc.badge.plus")
                    } description: {
                        Text("\(student.fullName) doesn't have a report for \(lab.name) yet. Drop their PDF here, or choose it.")
                    } actions: {
                        VStack(spacing: 8) {
                            Button("Choose Report…") { addReport(nil) }
                            if let submission, !submission.files.isEmpty {
                                SubmissionFilesMenu(submission: submission, title: "Their Files")
                                    .fixedSize()
                            }
                        }
                        .controlSize(.large)
                    }
                    .background {
                        RoundedRectangle(cornerRadius: 14)
                            .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [8, 5]))
                            .padding(24)
                            .opacity(isDropTargeted ? 1 : 0)
                    }
                    .dropDestination(for: URL.self) { urls, _ in
                        guard let url = urls.first(where: { $0.pathExtension.lowercased() == "pdf" }) else { return false }
                        addReport(url)
                        return true
                    } isTargeted: { isDropTargeted = $0 }
                }
            } else {
                ContentUnavailableView("Select a Student",
                                       systemImage: "person.crop.rectangle.stack",
                                       description: Text("Choose a student in the sidebar to open their report."))
            }
        }
        .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
        .background(.background)
    }
}

/// The bar under the report: which page is showing, how many comments are
/// placed, and zoom.
struct ReportStatusBar: View {
    var report: ReportController
    var submission: Submission?
    /// Undo can add or remove comments without SwiftData saying so.
    @Environment(\.dataRevision) private var dataRevision

    var body: some View {
        let _ = dataRevision
        return HStack(spacing: 12) {
            Text(report.pageCount == 0 ? "" : "Page \(report.pageIndex + 1) of \(report.pageCount)")
                .monospacedDigit()
            Text(commentCount)
                .foregroundStyle(.secondary)
            if let submission, submission.round > 1, submission.lab?.hasResubmission == true {
                ComparisonToggles(report: report)
                if report.canCompare, report.showsChanges || report.showsDraftComments {
                    ComparisonStatus(report: report)
                }
            }
            Spacer()
            if let submission, !submission.files.isEmpty {
                SubmissionFilesMenu(submission: submission,
                                    title: submission.files.count == 1 ? "1 Other File" : "\(submission.files.count) Other Files")
                    .fixedSize()
            }
            ControlGroup {
                Button("Zoom Out", systemImage: "minus.magnifyingglass", action: report.zoomOut)
                    .help("Zoom out (⌘−)")
                Button("Zoom to Fit", systemImage: "arrow.up.left.and.down.right.magnifyingglass", action: report.zoomToFit)
                    .help("Fit the page to the window (⌘0)")
                Button("Zoom In", systemImage: "plus.magnifyingglass", action: report.zoomIn)
                    .help("Zoom in (⌘+)")
            }
            .controlGroupStyle(.navigation)
            .labelStyle(.iconOnly)
            .fixedSize()
        }
        .font(.callout)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.bar)
    }

    private var commentCount: String {
        let count = report.annotations.count
        return count == 1 ? "1 comment" : "\(count) comments"
    }
}

/// Finds text in the report showing, like Preview's find bar.
struct FindBar: View {
    var report: ReportController
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Find in report", text: Binding(get: { report.findText },
                                                      set: { report.findTextChanged($0) }))
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .onSubmit { report.findNext(1) }
                .onExitCommand { report.closeFind() }
                .frame(maxWidth: 320)
            Text(report.findStatus)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
            ControlGroup {
                Button("Previous", systemImage: "chevron.left") { report.findNext(-1) }
                    .help("Previous match (⇧⌘G)")
                Button("Next", systemImage: "chevron.right") { report.findNext(1) }
                    .help("Next match (⌘G or Return)")
            }
            .controlGroupStyle(.navigation)
            .labelStyle(.iconOnly)
            .fixedSize()
            .disabled(report.findMatches.isEmpty)
            Spacer()
            Button("Done") { report.closeFind() }
        }
        .controlSize(.small)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.bar)
        .onAppear { focused = true }
        .onChange(of: report.findFocusRequest) { focused = true }
    }
}

/// On a resubmission: mark what changed since the draft, and outline where
/// the draft's comments were.
struct ComparisonToggles: View {
    var report: ReportController

    var body: some View {
        let note = report.canCompare ? "" : " Needs both the draft and the resubmission report."
        HStack(spacing: 4) {
            Toggle(isOn: Binding(get: { report.showsChanges }, set: { report.showsChanges = $0 })) {
                Label("Changes", systemImage: "text.badge.plus")
            }
            .help("Mark what changed since the draft (⌥⌘J)." + note)
            Toggle(isOn: Binding(get: { report.showsDraftComments }, set: { report.showsDraftComments = $0 })) {
                Label("Draft Comments", systemImage: "square.dashed")
            }
            .help("Outline where the draft's comments were (⌥⌘D)." + note)
        }
        .toggleStyle(.button)
        .controlSize(.small)
        .fixedSize()
        .disabled(!report.canCompare)
    }
}

/// How the comparison with the draft is going, and the buttons for
/// stepping through the changes.
struct ComparisonStatus: View {
    var report: ReportController

    var body: some View {
        if report.isComparing {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Comparing with the draft…").foregroundStyle(.secondary)
            }
        } else if let problem = report.comparisonProblem {
            Label(problem, systemImage: "exclamationmark.triangle")
                .foregroundStyle(.secondary)
                .lineLimit(1)
        } else if report.showsChanges, report.comparison != nil {
            HStack(spacing: 6) {
                ControlGroup {
                    Button("Previous Change", systemImage: "chevron.up") { report.goToChange(-1) }
                        .help("Previous change (⌥⌘↑)")
                    Button("Next Change", systemImage: "chevron.down") { report.goToChange(1) }
                        .help("Next change (⌥⌘↓)")
                }
                .controlGroupStyle(.navigation)
                .labelStyle(.iconOnly)
                .fixedSize()
                .disabled(report.changeCount == 0)
                Text(changeText)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var changeText: String {
        let count = report.changeCount
        if count == 0 { return "No changes since the draft" }
        if let index = report.changeIndex { return "Change \(index + 1) of \(count)" }
        return count == 1 ? "1 change" : "\(count) changes"
    }
}

/// A tip that appears briefly over the top of the report.
struct HintBanner: View {
    var text: String?

    var body: some View {
        if let text {
            Label(text, systemImage: "info.circle")
                .font(.callout)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.regularMaterial, in: Capsule())
                .shadow(radius: 4, y: 2)
                .padding(.top, 12)
                .transition(.move(edge: .top).combined(with: .opacity))
        }
    }
}

/// The other files a student handed in: open one, or grade another PDF
/// instead of the current report.
struct SubmissionFilesMenu: View {
    var submission: Submission
    var title: String

    @Environment(\.modelContext) private var context
    @Environment(\.courseHistory) private var history
    @Environment(\.dataRevision) private var dataRevision
    @State private var pendingSwitch: SubmissionFile?
    @State private var problem: String?

    var body: some View {
        let _ = dataRevision
        Menu {
            ForEach(submission.orderedFiles) { file in
                Menu(StudentFileCopy.cleanName(file.fileName)) {
                    if StudentFileCopy.isDocument(file.fileName) {
                        Button("Open") { open(file) }
                    } else {
                        // Not an ordinary document: it could be a program
                        // or a link, so it's only shown in Finder.
                        Button("Show in Finder") { open(file, inFinder: true) }
                    }
                    if file.isPDF {
                        Button("Grade This PDF Instead") { switchTo(file) }
                    }
                }
            }
        } label: {
            Label(title, systemImage: "paperclip")
        }
        .help("Other files this student handed in, such as data spreadsheets or a second PDF")
        .confirmationDialog("Grade “\(StudentFileCopy.cleanName(pendingSwitch?.fileName ?? ""))” instead?",
                            isPresented: Binding(get: { pendingSwitch != nil }, set: { if !$0 { pendingSwitch = nil } }),
                            presenting: pendingSwitch) { file in
            Button("Grade This PDF Instead", role: .destructive) { gradeInstead(file) }
        } message: { _ in
            Text("The \(submission.annotations.count) comments placed on the current report will be removed. The current report is kept with the other files. You can undo this.")
        }
        .alert("Couldn't Open the File", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
        } message: {
            Text(problem ?? "")
        }
    }

    private func switchTo(_ file: SubmissionFile) {
        if submission.annotations.isEmpty {
            gradeInstead(file)
        } else {
            pendingSwitch = file
        }
    }

    private func gradeInstead(_ file: SubmissionFile) {
        history.perform("Grade Other PDF", scope: .report(of: submission)) { submission.gradeInstead(file, context: context) }
    }

    /// Opens a copy in the app that normally opens that kind of file, or
    /// shows it in Finder. The copy goes in a temporary folder, marked as
    /// downloaded; the stored file is never changed.
    private func open(_ file: SubmissionFile, inFinder: Bool = false) {
        guard let data = file.data else {
            problem = "“\(StudentFileCopy.cleanName(file.fileName))” is empty."
            return
        }
        do {
            let url = try StudentFileCopy.write(data, named: file.fileName, id: file.uid)
            if inFinder || !StudentFileCopy.isDocument(file.fileName) {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            } else {
                NSWorkspace.shared.open(url)
            }
        } catch {
            problem = error.localizedDescription
        }
    }
}
