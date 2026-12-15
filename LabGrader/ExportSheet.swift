import AppKit
import LabGraderKit
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// Exports a lab: each student's feedback PDF to upload to D2L, the
/// gradebook CSV, and each student's rubric workbook.
struct ExportSheet: View {
    @Bindable var course: Course
    var onExported: (ExportSummary) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(\.courseHistory) private var history
    @AppStorage(AppSettingsKeys.colorsBySection) private var colorsBySection = true

    @State private var labID: PersistentIdentifier?
    @State private var round: Int
    @State private var onlyDone = true
    @State private var makePDFs = true
    @State private var makeCSV = true
    @State private var allLabsInCSV = false
    @State private var makeWorkbooks = true
    /// In the resubmission round: students who didn't resubmit get their
    /// first-round grade.
    @State private var carryForward = true
    /// Columns picked by hand, by group, for the lab being exported.
    @State private var chosenColumns: [GradebookExport.Target: String] = [:]
    @State private var progress: String?
    @State private var problem: String?

    init(course: Course, lab: Lab?, round: Int, onExported: @escaping (ExportSummary) -> Void) {
        self.course = course
        self.onExported = onExported
        _labID = State(initialValue: (lab ?? course.orderedLabs.first)?.persistentModelID)
        _round = State(initialValue: round)
        // The gradebook CSV is optional: off until the course has its
        // gradebook's columns, which are kept once chosen.
        _makeCSV = State(initialValue: !course.gradebookColumns.isEmpty)
    }

    private var lab: Lab? { course.labs.first { $0.persistentModelID == labID } }
    private var exportRound: Int { lab?.hasResubmission == true ? round : 1 }
    private var groups: [String] { GradebookExport.groups(in: course) }

    /// Every submission in the round with anything graded.
    private var graded: [Submission] {
        guard let lab else { return [] }
        return course.orderedStudents.compactMap { student in
            guard let submission = student.submission(for: lab, round: exportRound),
                  !submission.scores.isEmpty || !submission.annotations.isEmpty else { return nil }
            return submission
        }
    }

    private var chosen: [Submission] { onlyDone ? graded.filter { $0.status == .done } : graded }

    /// First submissions of students who didn't resubmit, when exporting
    /// the resubmission round, picked the same way (done, or graded).
    private var notResubmitted: [Submission] {
        guard exportRound == 2, let lab else { return [] }
        let firsts = lab.firstSubmissionsWithoutResubmission()
        return onlyDone ? firsts.filter { $0.status == .done } : firsts
    }
    private var carried: [Submission] { carryForward ? notResubmitted : [] }
    private var exportCount: Int { chosen.count + carried.count }

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(title: "Export for D2L",
                        subtitle: "Feedback PDFs, gradebook scores, and each student's rubric workbook.")
            Form {
                Section {
                    Picker("Lab", selection: $labID) {
                        ForEach(course.orderedLabs) { Text($0.name).tag(Optional($0.persistentModelID)) }
                    }
                    if lab?.hasResubmission == true {
                        Picker("Round", selection: $round) {
                            Text("First Round").tag(1)
                            Text("Resubmission").tag(2)
                        }
                        .pickerStyle(.segmented)
                    }
                    Picker("Students", selection: $onlyDone) {
                        Text("Reports marked done (\(graded.filter { $0.status == .done }.count))").tag(true)
                        Text("Every graded report (\(graded.count))").tag(false)
                    }
                    if exportRound == 2 && !notResubmitted.isEmpty {
                        Toggle(isOn: $carryForward) {
                            Text("Students who didn't resubmit (\(notResubmitted.count))")
                            Text("They keep their first-round grade: the same rubric scores, with no report attached, in their feedback PDF, the gradebook's Resubmit column, and their workbook's resubmission tab.")
                        }
                    }
                    let unfinished = chosen.filter { !$0.summary.isComplete }.count
                    if unfinished > 0 {
                        Label("\(unfinished) of these reports \(unfinished == 1 ? "has" : "have") items not scored yet.",
                              systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                }

                Section {
                    Toggle(isOn: $makePDFs) {
                        Text("Feedback PDFs")
                        Text("One PDF for each student: their filled rubric, then their report with your comments. Saved in a folder for the lab, ready to upload to D2L.")
                    }
                }

                Section {
                    Toggle(isOn: $makeCSV) {
                        Text("Gradebook CSV")
                        Text("Scores in your gradebook's own columns, to import into D2L's grades.")
                    }
                    if makeCSV { gradebookOptions }
                }

                Section {
                    Toggle(isOn: $makeWorkbooks) {
                        Text("Student rubric workbooks")
                        Text("Fills in this lab's tab in each student's “\(ExportNames.workbookFileNamePattern(workbookName: course.rubricWorkbookName))”, made from your rubric workbook. Other tabs and your own changes are kept.")
                    }
                    if makeWorkbooks { workbookOptions }
                }
            }
            .formStyle(.grouped)

            Divider()
            HStack {
                if let progress {
                    ProgressView().controlSize(.small)
                    Text(progress).foregroundStyle(.secondary).lineLimit(1)
                } else if let problem {
                    Label(problem, systemImage: "exclamationmark.octagon.fill")
                        .foregroundStyle(.red)
                        .lineLimit(2)
                } else {
                    folderLine("Save the PDFs and CSV in", path: course.exportFolder) {
                        chooseFolder(prompt: "Save Here", message: "Choose where to save the feedback PDFs and gradebook CSV.") { path in
                            history.perform("Choose Export Folder") { course.exportFolder = path }
                        }
                    }
                }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(exportCount == 1 ? "Export 1 Student" : "Export \(exportCount) Students") {
                    Task { await export() }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!canExport)
            }
            .font(.callout)
            .padding()
        }
        .frame(width: 640, height: 700)
        .disabled(progress != nil)
        .onChange(of: labID, initial: true) { suggestColumns() }
        .onChange(of: round) { suggestColumns() }
    }

    private var canExport: Bool {
        guard lab != nil, exportCount > 0, makePDFs || makeCSV || makeWorkbooks else { return false }
        if makeCSV && columnsForExport.isEmpty { return false }
        if makeWorkbooks && course.rubricWorkbook == nil { return false }
        return true
    }

    // MARK: Gradebook

    @ViewBuilder
    private var gradebookOptions: some View {
        if course.gradebookColumns.isEmpty {
            HStack {
                Text("To make the CSV, choose a grades export from D2L once (the CSV your class list came from). The course keeps its columns for every export after.")
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Choose…", action: chooseGradebook)
            }
        } else if let lab {
            let reportColumns = GradebookExport.reportColumns(in: course.gradebookColumns)
            ForEach(groups.isEmpty ? [""] : groups, id: \.self) { group in
                let target = GradebookExport.Target(lab: lab.uid, round: exportRound, group: group)
                Picker(group.isEmpty ? "Column" : "\(group) column", selection: columnBinding(target)) {
                    Text("Don't export").tag(String?.none)
                    ForEach(reportColumns, id: \.self) { Text(Self.shortColumn($0)).tag(Optional($0)) }
                }
            }
            Picker("Include", selection: $allLabsInCSV) {
                Text("This lab only").tag(false)
                Text("Every lab").tag(true)
            }
            .pickerStyle(.segmented)
            .help("Every lab puts all your labs' scores in one CSV, each in its matched column.")
            HStack {
                Text("Columns from your gradebook export.").foregroundStyle(.secondary)
                Spacer()
                Button("Use a Different Export…", action: chooseGradebook)
            }
        }
    }

    /// "SDH - Lab 3 Report - Group A" without D2L's "Points Grade <…>".
    static func shortColumn(_ header: String) -> String {
        header.replacing(/\s*Points Grade.*$/, with: "")
    }

    private func columnBinding(_ target: GradebookExport.Target) -> Binding<String?> {
        Binding { chosenColumns[target] } set: { chosenColumns[target] = $0 }
    }

    private func suggestColumns() {
        guard let lab else { return }
        chosenColumns = GradebookExport.suggestedColumns(for: lab, round: exportRound, course: course)
    }

    /// The columns to export: the ones picked for this lab, and with
    /// "Every lab", the suggested columns of the others.
    private var columnsForExport: [GradebookExport.Target: String] {
        var columns: [GradebookExport.Target: String] = [:]
        if allLabsInCSV {
            for (other, otherRound) in csvTargets {
                columns.merge(GradebookExport.suggestedColumns(for: other, round: otherRound, course: course)) { $1 }
            }
        }
        columns.merge(chosenColumns.compactMapValues { $0 }) { $1 }
        // Drop the current lab's columns that were set to "Don't export".
        if let lab {
            for group in groups + [""] {
                let target = GradebookExport.Target(lab: lab.uid, round: exportRound, group: group)
                if chosenColumns.keys.contains(target), chosenColumns[target] == nil { columns[target] = nil }
            }
        }
        return columns
    }

    private var csvTargets: [(lab: Lab, round: Int)] {
        guard let lab else { return [] }
        guard allLabsInCSV else { return [(lab, exportRound)] }
        return course.orderedLabs.flatMap { other in
            other.hasResubmission ? [(other, 1), (other, 2)] : [(other, 1)]
        }
    }

    private func chooseGradebook() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.commaSeparatedText, .plainText]
        panel.message = "Choose a grades export from D2L, to read your gradebook's columns."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let headers = try CSV.read(url).first ?? []
            guard !GradebookExport.reportColumns(in: headers).isEmpty else {
                problem = "“\(url.lastPathComponent)” has no lab report grade columns. Choose a grades export from D2L."
                return
            }
            history.perform("Choose Gradebook") { GradebookExport.remember(headers: headers, in: course) }
            problem = nil
            makeCSV = true
            suggestColumns()
        } catch {
            problem = error.localizedDescription
        }
    }

    // MARK: Workbooks

    @ViewBuilder
    private var workbookOptions: some View {
        folderLine("Folder", path: course.studentWorkbookFolder) {
            chooseFolder(prompt: "Use This Folder", message: "Choose the folder for your students' rubric workbooks. Lab Grader uses it for every export.") { path in
                history.perform("Choose Workbook Folder") { course.studentWorkbookFolder = path }
            }
        }
        HStack {
            if course.rubricWorkbook == nil {
                Label("Choose the rubric workbook the rubrics came from. Each student's file starts as a copy of it.",
                      systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            } else {
                Text("Made from “\(course.rubricWorkbookName)”").foregroundStyle(.secondary)
            }
            Spacer()
            Button(course.rubricWorkbook == nil ? "Choose…" : "Change…", action: chooseTemplate)
        }
    }

    private func chooseTemplate() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType("org.openxmlformats.spreadsheetml.sheet") ?? .spreadsheet]
        panel.message = "Choose the rubric workbook your rubrics came from."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try Data(contentsOf: url)
            guard !RubricWorkbookReader.rubrics(in: try XLSXWorkbook(data: data)).isEmpty else {
                problem = "“\(url.lastPathComponent)” has no rubric tabs."
                return
            }
            history.perform("Choose Rubric Workbook") {
                course.rubricWorkbook = data
                course.rubricWorkbookName = url.lastPathComponent
            }
            problem = nil
        } catch {
            problem = error.localizedDescription
        }
    }

    // MARK: Folders

    private func folderLine(_ title: String, path: String, choose: @escaping () -> Void) -> some View {
        HStack {
            Text(title)
            if path.isEmpty {
                Text("Not chosen yet").foregroundStyle(.secondary)
            } else {
                Text((path as NSString).abbreviatingWithTildeInPath)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.head)
                    .help(path)
            }
            Button(path.isEmpty ? "Choose…" : "Change…", action: choose)
        }
    }

    private func chooseFolder(prompt: String, message: String, _ set: (String) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = prompt
        panel.message = message
        guard panel.runModal() == .OK, let url = panel.url else { return }
        set(url.path)
    }

    /// The folder for a kind of file, asking for it the first time.
    private func folder(_ path: String, prompt: String, message: String, set: (String) -> Void) -> URL? {
        if !path.isEmpty, FileManager.default.fileExists(atPath: path) { return URL(fileURLWithPath: path) }
        var chosen: String?
        chooseFolder(prompt: prompt, message: message) { chosen = $0 }
        guard let chosen else { return nil }
        set(chosen)
        return URL(fileURLWithPath: chosen)
    }

    // MARK: Exporting

    private func export() async {
        guard let lab else { return }
        problem = nil
        // Saved first, so nothing is lost if a damaged report stops the export.
        try? context.save()
        var submissions = chosen
        var summary = ExportSummary(labName: lab.name + (exportRound > 1 ? " (resubmission)" : ""))

        var exportFolder: URL?
        if makePDFs || makeCSV {
            exportFolder = folder(course.exportFolder, prompt: "Save Here",
                                  message: "Choose where to save the feedback PDFs and gradebook CSV.") { path in
                history.perform("Choose Export Folder") { course.exportFolder = path }
            }
            guard exportFolder != nil else { return }
        }
        var workbookFolder: URL?
        if makeWorkbooks {
            workbookFolder = folder(course.studentWorkbookFolder, prompt: "Use This Folder",
                                    message: "Choose the folder for your students' rubric workbooks. Lab Grader uses it for every export.") { path in
                history.perform("Choose Workbook Folder") { course.studentWorkbookFolder = path }
            }
            guard workbookFolder != nil else { return }
        }

        // Students who didn't resubmit get a resubmission with their first
        // grade, so it's kept and exported like the others.
        let carrying = carried
        if !carrying.isEmpty {
            let made = history.perform("Give First-Round Grades") {
                carrying.map { $0.carryForwardToResubmission(context: context) }
            }
            submissions += made
            summary.carriedForward = made.count
        }

        do {
            if makePDFs, let exportFolder {
                let pdfFolder = exportFolder.appending(path: ExportNames.feedbackFolderName(for: lab, round: exportRound))
                try FileManager.default.createDirectory(at: pdfFolder, withIntermediateDirectories: true)
                // A folder per lab group when each group has its own D2L assignment.
                let byGroup = GradebookExport.hasGroupAssignments(for: lab, round: exportRound, course: course)
                for (index, submission) in submissions.enumerated() {
                    progress = "Making feedback PDFs (\(index + 1) of \(submissions.count))…"
                    await Task.yield()
                    let pdf = submission.feedbackPDF(colorsBySection: colorsBySection)
                    let url = try ExportNames.feedbackURL(for: submission, in: pdfFolder, byGroup: byGroup)
                    try pdf.data.write(to: url, options: .atomic)
                    if !pdf.textKept { summary.textNotSelectable.append(submission.student?.fullName ?? "A student") }
                }
                summary.feedbackFolder = pdfFolder
                if byGroup {
                    summary.feedbackGroups = Set(submissions.compactMap { $0.student?.group }.filter { !$0.isEmpty }).sorted()
                }
                summary.feedbackCount = submissions.count
            }

            if makeCSV, let exportFolder {
                progress = "Writing the gradebook CSV…"
                await Task.yield()
                let included = Set(submissions.map(\.persistentModelID))
                let onlyDone = self.onlyDone
                let csv = GradebookExport.csv(course: course, targets: csvTargets, columns: columnsForExport) { submission in
                    // The lab being exported uses the students chosen here;
                    // other labs follow the same done-or-graded choice.
                    if submission.lab?.persistentModelID == lab.persistentModelID && submission.round == exportRound {
                        return included.contains(submission.persistentModelID)
                    }
                    return onlyDone ? submission.status == .done : !submission.scores.isEmpty
                }
                let name = allLabsInCSV ? "All Labs - Grades for D2L.csv"
                    : ExportNames.safe("\(lab.name)\(exportRound > 1 ? " Resubmission" : "") - Grades for D2L.csv")
                let url = exportFolder.appending(path: name)
                try Data(csv.text.utf8).write(to: url, options: .atomic)
                summary.files.append(url)
                summary.gradebookCount = csv.studentCount
            }

            if makeWorkbooks, let workbookFolder, let template = course.rubricWorkbook {
                for (index, submission) in submissions.enumerated() {
                    guard let student = submission.student else { continue }
                    progress = "Filling in rubric workbooks (\(index + 1) of \(submissions.count))…"
                    await Task.yield()
                    do {
                        let url = try ExportNames.workbookURL(for: student, workbookName: course.rubricWorkbookName,
                                                              in: workbookFolder)
                        let existing = try? Data(contentsOf: url)
                        let (data, result) = try StudentWorkbook.update(existing: existing, template: template,
                                                                        submission: submission)
                        try data.write(to: url, options: .atomic)
                        summary.workbookCount += 1
                        if existing == nil { summary.workbooksCreated += 1 }
                        summary.workbookTab = result.tabName
                        if result.addedTab { summary.tabsAdded += 1 }
                        summary.unmatchedItems.formUnion(result.unmatchedItems)
                    } catch {
                        summary.workbookErrors.append("\(student.fullName): \(error.localizedDescription)")
                    }
                }
                summary.workbookFolder = workbookFolder
            }
        } catch {
            progress = nil
            problem = error.localizedDescription
            return
        }
        try? context.save()
        progress = nil
        dismiss()
        onExported(summary)
    }
}

/// What an export made, for the message afterwards.
struct ExportSummary {
    var labName: String
    var files: [URL] = []
    var feedbackCount = 0
    /// Students who didn't resubmit and were given their first grade.
    var carriedForward = 0
    var feedbackFolder: URL?
    /// The lab group folders inside it, such as ["Group A", "Group B"].
    var feedbackGroups: [String] = []
    var gradebookCount = 0
    var workbookCount = 0
    var workbooksCreated = 0
    var workbookTab = ""
    var tabsAdded = 0
    var workbookFolder: URL?
    var textNotSelectable: [String] = []
    var unmatchedItems = Set<String>()
    var workbookErrors: [String] = []

    var message: String {
        var parts: [String] = []
        if carriedForward > 0 {
            parts.append("\(carriedForward) \(carriedForward == 1 ? "student who didn't resubmit keeps" : "students who didn't resubmit keep") their first-round grade.")
        }
        if feedbackCount > 0 {
            let groups = feedbackGroups.isEmpty ? ""
                : ", in a folder for each lab group (\(ListFormatter.localizedString(byJoining: feedbackGroups)))"
            parts.append("\(feedbackCount) feedback \(feedbackCount == 1 ? "PDF" : "PDFs") in the “\(feedbackFolder?.lastPathComponent ?? "")” folder\(groups).")
        }
        if let csv = files.first(where: { $0.pathExtension == "csv" }) {
            parts.append("Scores for \(gradebookCount) \(gradebookCount == 1 ? "student" : "students") in “\(csv.lastPathComponent)”.")
        }
        if workbookCount > 0 {
            var text = "Filled in “\(workbookTab)” in \(workbookCount) student \(workbookCount == 1 ? "workbook" : "workbooks")"
            if workbooksCreated > 0 { text += " (\(workbooksCreated) new)" }
            text += "."
            if tabsAdded > 0 { text += " Added the “\(workbookTab)” tab to \(tabsAdded)." }
            parts.append(text)
        }
        if !textNotSelectable.isEmpty {
            parts.append("In the feedback for \(textNotSelectable.formatted(.list(type: .and))), the report looks right but its text can't be selected or searched.")
        }
        if !unmatchedItems.isEmpty {
            parts.append("\(unmatchedItems.count) rubric \(unmatchedItems.count == 1 ? "item wasn't" : "items weren't") found on the workbook tab and left blank: \(unmatchedItems.sorted().joined(separator: "; ")).")
        }
        if !workbookErrors.isEmpty {
            parts.append("Couldn't update: \(workbookErrors.joined(separator: " "))")
        }
        return parts.joined(separator: "\n\n")
    }

    /// What Show in Finder selects: the PDF folder and the CSV, or else
    /// the workbook folder.
    var selectedInFinder: [URL] {
        let made = [feedbackFolder].compactMap { $0 } + files
        return made.isEmpty ? folders : made
    }

    /// The folders the export saved to.
    var folders: [URL] {
        var result: [URL] = []
        for url in [feedbackFolder].compactMap({ $0 }) + files.map({ $0.deletingLastPathComponent() })
            + [workbookFolder].compactMap({ $0 })
            where !result.contains(url) {
            result.append(url)
        }
        return result
    }
}
