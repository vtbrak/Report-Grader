import LabGraderKit
import PDFKit
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// The window for one course document.
struct CourseWindow: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Course.createdAt) private var courses: [Course]

    var body: some View {
        if let course = courses.first {
            CourseEditor(course: course)
        } else {
            // A document with no course yet (should only happen for a file
            // made outside the app). Create one so the window is usable.
            ProgressView()
                .task { _ = try? CourseFactory.course(in: context) }
        }
    }
}

/// The sheets a course window can show.
enum CourseSheet: Identifiable {
    case settings(CourseSettingsTab)
    case commentBank
    case commentStatistics
    case rubricEditor(PersistentIdentifier)
    case rubricImport([RubricDraft], fileName: String, workbook: Data)
    case commentImport([CommentDraft], fileName: String)
    case rosterImport([RosterDraft], fileName: String, headers: [String])
    case submissionImport(D2LDownload, fileName: String)
    case export

    var id: String {
        switch self {
        case .settings(let tab): "settings-\(tab.rawValue)"
        case .commentBank: "comment-bank"
        case .commentStatistics: "comment-statistics"
        case .rubricEditor(let id): "rubric-\(id.hashValue)"
        case .rubricImport(_, let name, _): "rubric-import-\(name)"
        case .commentImport(_, let name): "comment-import-\(name)"
        case .rosterImport(_, let name, _): "roster-import-\(name)"
        case .submissionImport(_, let name): "submission-import-\(name)"
        case .export: "export"
        }
    }
}

/// The kinds of file the course window can import.
enum CourseFileImport {
    case rubrics, comments, setup, report, roster, submissions

    var contentTypes: [UTType] {
        switch self {
        case .report: [.pdf]
        case .roster: [.commaSeparatedText, .plainText]
        case .submissions: [.folder, .zip]
        case .rubrics: [UTType("org.openxmlformats.spreadsheetml.sheet") ?? .spreadsheet]
        case .comments: [.commaSeparatedText, .plainText]
        case .setup: [.json]
        }
    }
}

/// The three-area layout: students and comments on the left, the report in
/// the middle, and the rubric in the inspector on the right.
struct CourseEditor: View {
    @Bindable var course: Course

    @Environment(\.modelContext) private var context
    @Environment(\.documentConfiguration) private var documentConfiguration
    @Environment(\.undoManager) private var undoManager
    @State private var history: CourseHistory?
    @State private var report = ReportController()
    @AppStorage(AppSettingsKeys.colorsBySection) private var colorsBySection = true
    @AppStorage(AppSettingsKeys.backupsEnabled) private var backupsEnabled = true
    @AppStorage(AppSettingsKeys.backupKeepCount) private var backupKeepCount = 20

    @State private var selectedLabID: PersistentIdentifier?
    @State private var selectedStudentID: PersistentIdentifier?
    /// For a lab with a resubmission round: 1 for the first round, 2 for
    /// the resubmission.
    @State private var selectedRound = 1
    @State private var showsRubric = true
    @State private var sheet: CourseSheet?
    /// The kind of file the open panel is choosing. It stays set after the
    /// panel closes so the completion handler can read it.
    @State private var fileImport: CourseFileImport = .rubrics
    @State private var showsFileImporter = false
    /// A report change from a student's right-click or "…" menu, waiting to
    /// be confirmed.
    @State private var pendingFileChange: PendingFileChange?
    @State private var setupExport: SetupFile?
    @State private var message: AppMessage?
    @State private var exportSummary: ExportSummary?
    @AppStorage(AppSettingsKeys.colorsBySection) private var colorsForExport = true
    /// Goes up after every Undo and Redo; see `EnvironmentValues.dataRevision`.
    @State private var dataRevision = 0
    /// The lab group shown in the sidebar, or "" for everyone.
    @State private var groupFilter = ""

    private var labs: [Lab] { course.orderedLabs }
    /// The students shown, in order: everyone, or one lab group.
    private var students: [Student] {
        course.orderedStudents.filter { groupFilter.isEmpty || $0.group == groupFilter }
    }
    private var groups: [String] {
        Set(course.students.map(\.group).filter { !$0.isEmpty }).sorted()
    }

    private var selectedLab: Lab? {
        labs.first { $0.persistentModelID == selectedLabID } ?? labs.first
    }

    private var selectedStudent: Student? {
        students.first { $0.persistentModelID == selectedStudentID }
    }

    /// The round being graded: always the first for a lab without a
    /// resubmission round.
    private var round: Int { selectedLab?.hasResubmission == true ? selectedRound : 1 }

    private var selectedSubmission: Submission? {
        guard let lab = selectedLab else { return nil }
        return selectedStudent?.submission(for: lab, round: round)
    }

    var body: some View {
        NavigationSplitView {
            CourseSidebar(course: course, students: students, lab: selectedLab, round: round, selection: $selectedStudentID,
                          openSettings: { sheet = .settings($0) },
                          openCommentBank: { sheet = .commentBank },
                          openStatistics: { sheet = .commentStatistics },
                          importComments: { startImport(.comments) },
                          fileAction: handleFileAction)
                .navigationSplitViewColumnWidth(min: 250, ideal: 300, max: 400)
        } detail: {
            ReportArea(course: course, lab: selectedLab, student: selectedStudent,
                       submission: selectedSubmission, report: report,
                       openSettings: { sheet = .settings($0) }, importRubrics: { startImport(.rubrics) },
                       addReport: addReport(from:))
                .inspector(isPresented: $showsRubric) {
                    RubricInspector(lab: selectedLab, student: selectedStudent, submission: selectedSubmission, round: round,
                                    editRubric: editRubric, importRubrics: { startImport(.rubrics) })
                        .inspectorColumnWidth(min: 280, ideal: 340, max: 480)
                }
        }
        .onAppear(perform: connectHistory)
        .onChange(of: undoManager) { connectHistory() }
        .onReceive(NotificationCenter.default.publisher(for: .NSUndoManagerDidUndoChange)) { _ in dataRevision += 1 }
        .onReceive(NotificationCenter.default.publisher(for: .NSUndoManagerDidRedoChange)) { _ in dataRevision += 1 }
        .onChange(of: reportKey, initial: true) {
            report.show(selectedSubmission)
            report.prepare(neighborSubmissions)
        }
        .onChange(of: dataRevision) { report.show(selectedSubmission) }
        .onChange(of: colorsBySection, initial: true) { report.colorsBySection = colorsBySection }
        .navigationSubtitle(subtitle)
        .toolbar { toolbarContent }
        .focusedSceneValue(\.courseActions, courseActions)
        .sheet(item: $sheet) { sheet in
            sheetContent(sheet)
        }
        .fileImporter(isPresented: $showsFileImporter, allowedContentTypes: fileImport.contentTypes) { result in
            handleImport(result, kind: fileImport)
        }
        .fileExporter(isPresented: Binding(get: { setupExport != nil }, set: { if !$0 { setupExport = nil } }),
                      document: setupExport, contentType: .json,
                      defaultFilename: "\(course.name) Setup") { result in
            if case .failure(let error) = result {
                message = AppMessage(title: "Couldn't Export the Setup", detail: error.localizedDescription)
            }
        }
        .modifier(FileChangeConfirmation(change: $pendingFileChange, apply: apply))
        .alert(item: $message) { message in
            Alert(title: Text(message.title), message: Text(message.detail))
        }
        .modifier(ExportFinishedAlert(summary: $exportSummary))
        .onChange(of: labs.map(\.persistentModelID)) { _, ids in
            if let selectedLabID, !ids.contains(selectedLabID) { self.selectedLabID = nil }
        }
        .task(id: documentConfiguration?.fileURL) { await runAutomaticBackups() }
        // Load the course's records a little at a time after it opens, so
        // the first Undo step for a course-wide change doesn't wait for them.
        .task {
            // Reports in older course files get an ID, saved once, so the
            // app can tell a report is there without loading it.
            if let given = try? CourseState.giveReportsIDs(in: context), given > 0 { try? context.save() }
            await CourseState.preload(in: context)
        }
        .studentArrowKeys(previous: canMoveStudent(by: -1) ? { moveStudent(by: -1) } : nil,
                          next: canMoveStudent(by: 1) ? { moveStudent(by: 1) } : nil)
        // Last, so the sheets get these too: a sheet only sees environment
        // values set outside its `.sheet` modifier.
        .environment(\.dataRevision, dataRevision)
        .environment(\.courseHistory, history)
        .environment(\.reportController, report)
    }

    /// The reports of the students just before and after the one shown.
    private var neighborSubmissions: [Submission] {
        guard let lab = selectedLab, let index = students.firstIndex(where: { $0.persistentModelID == selectedStudentID })
        else { return [] }
        return [index + 1, index - 1].filter(students.indices.contains)
            .compactMap { students[$0].submission(for: lab, round: round) }
    }

    /// Changes when a different report should show.
    private var reportKey: String {
        let submission = selectedSubmission
        return [submission?.uid.uuidString, submission?.reportID?.uuidString,
                selectedStudent?.uid.uuidString, selectedLab?.uid.uuidString, String(round)]
            .map { $0 ?? "-" }.joined(separator: " ")
    }

    /// The course's name and term from Course Settings, under the file
    /// name. A course that hasn't been named shows nothing there.
    private var subtitle: String {
        let name = course.name == CourseFactory.placeholderName ? "" : course.name
        return [name, course.term].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    @ViewBuilder
    private func sheetContent(_ sheet: CourseSheet) -> some View {
        switch sheet {
        case .settings(let tab):
            CourseSettingsSheet(course: course, initialTab: tab, importClassList: {
                self.sheet = nil
                Task {
                    try? await Task.sleep(for: .milliseconds(350))
                    startImport(.roster)
                }
            })
        case .commentBank:
            CommentBankSheet(course: course, initialLab: selectedLab, importComments: {
                self.sheet = nil
                // Let the sheet close before the open panel appears.
                Task {
                    try? await Task.sleep(for: .milliseconds(350))
                    startImport(.comments)
                }
            })
        case .commentStatistics:
            CommentStatisticsSheet(course: course, lab: selectedLab, round: round)
        case .rubricEditor(let labID):
            if let lab = labs.first(where: { $0.persistentModelID == labID }) {
                RubricEditorSheet(lab: lab)
            }
        case .rubricImport(let drafts, let fileName, let workbook):
            RubricImportSheet(course: course, drafts: drafts, fileName: fileName, workbook: workbook) { summary in
                message = AppMessage(title: "Rubrics Imported", detail: summary)
            }
        case .commentImport(let drafts, let fileName):
            CommentImportSheet(course: course, drafts: drafts, fileName: fileName) { summary in
                message = AppMessage(title: "Comments Imported", detail: summary)
            }
        case .rosterImport(let drafts, let fileName, let headers):
            RosterImportSheet(course: course, drafts: drafts, fileName: fileName, headers: headers) { summary in
                message = AppMessage(title: "Class List Imported", detail: summary)
            }
        case .submissionImport(let download, let fileName):
            SubmissionImportSheet(course: course, download: download, fileName: fileName, lab: selectedLab) { summary, lab, round in
                selectedLabID = lab.persistentModelID
                selectedRound = round
                message = AppMessage(title: "Submissions Imported", detail: summary)
            }
        case .export:
            ExportSheet(course: course, lab: selectedLab, round: round) { summary in
                exportSummary = summary
            }
        }
    }

    // MARK: Toolbar

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            if labs.isEmpty {
                Button("Import Rubrics", systemImage: "tablecells") { startImport(.rubrics) }
                    .help("Import the rubrics workbook. Each rubric becomes one of this course's labs.")
            } else {
                Picker("Lab", selection: labSelection) {
                    ForEach(labs) { lab in
                        Text(lab.name).tag(Optional(lab.persistentModelID))
                    }
                }
                .pickerStyle(.menu)
                .help("Choose which lab you're grading")
            }
        }

        if selectedLab?.hasResubmission == true {
            ToolbarItem(placement: .navigation) {
                Picker("Round", selection: $selectedRound) {
                    Text("First Round").tag(1)
                    Text("Resubmission").tag(2)
                }
                .pickerStyle(.segmented)
                .help("Grade the first submission or the resubmission. A resubmission starts from the first round's scores.")
            }
        }

        if !groups.isEmpty {
            ToolbarItem(placement: .navigation) {
                Picker("Group", selection: $groupFilter) {
                    Text("All Groups").tag("")
                    ForEach(groups, id: \.self) { Text($0).tag($0) }
                }
                .pickerStyle(.menu)
                .help("Show one lab group's students")
            }
        }

        ToolbarItemGroup(placement: .navigation) {
            ControlGroup {
                Button("Previous Student", systemImage: "chevron.up") { moveStudent(by: -1) }
                    .disabled(!canMoveStudent(by: -1))
                    .help("Previous student (← or ⌘[)")
                Button("Next Student", systemImage: "chevron.down") { moveStudent(by: 1) }
                    .disabled(!canMoveStudent(by: 1))
                    .help("Next student (→ or ⌘])")
            }
        }

        ToolbarItem(placement: .primaryAction) {
            Menu {
                Button("Submissions from D2L…", systemImage: "tray.and.arrow.down") { startImport(.submissions) }
                Button("Class List (CSV)…", systemImage: "person.2") { startImport(.roster) }
                Divider()
                Button("Rubrics from Excel…", systemImage: "tablecells") { startImport(.rubrics) }
                Button("Comment List (CSV)…", systemImage: "text.bubble") { startImport(.comments) }
                Divider()
                Button("Course Setup…", systemImage: "shippingbox") { startImport(.setup) }
            } label: {
                Label("Import", systemImage: "square.and.arrow.down")
            }
            .help("Import D2L submissions, a class list, rubrics, comments, or a course setup")
        }

        ToolbarItem(placement: .primaryAction) {
            Button("Export", systemImage: "square.and.arrow.up") { sheet = .export }
                .help("Export feedback PDFs, gradebook scores, and student workbooks for D2L (⇧⌘E)")
                .disabled(labs.isEmpty)
        }

        ToolbarItem(placement: .primaryAction) {
            Button("Comment Bank", systemImage: "text.bubble") { sheet = .commentBank }
                .help("Edit the comment bank (⌥⌘K)")
        }

        ToolbarItem(placement: .primaryAction) {
            Button("Course Settings", systemImage: "slider.horizontal.3") { sheet = .settings(.general) }
                .help("Edit the course name, labs, and students")
        }

        ToolbarItem(placement: .primaryAction) {
            Button("Rubric", systemImage: "sidebar.trailing") {
                withAnimation { showsRubric.toggle() }
            }
            .help(showsRubric ? "Hide the rubric" : "Show the rubric")
        }
    }

    private var labSelection: Binding<PersistentIdentifier?> {
        Binding(get: { selectedLab?.persistentModelID }, set: { selectedLabID = $0 })
    }

    /// Undo goes through the window's undo manager (Edit ▸ Undo), using
    /// `CourseHistory` instead of SwiftData's built-in undo.
    private func connectHistory() {
        report.context = context
        guard let undoManager, history?.undoManager !== undoManager else { return }
        history = CourseHistory(context: context, undoManager: undoManager)
        report.history = history
    }

    private func startImport(_ kind: CourseFileImport) {
        fileImport = kind
        showsFileImporter = true
    }

    private func editRubric() {
        guard let lab = selectedLab else { return }
        if lab.rubricSections.isEmpty {
            history.perform("Create Rubric") {
                let section = RubricSection(title: "Section 1", sortOrder: 0)
                section.lab = lab
                lab.rubricSections.append(section)
            }
        }
        sheet = .rubricEditor(lab.persistentModelID)
    }

    // MARK: Importing and exporting files

    private func handleImport(_ result: Result<URL, Error>, kind: CourseFileImport) {
        guard case .success(let url) = result else {
            if case .failure(let error) = result {
                message = AppMessage(title: "Couldn't Open the File", detail: error.localizedDescription)
            }
            return
        }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }

        do {
            switch kind {
            case .rubrics:
                let workbookData = try Data(contentsOf: url)
                let rubrics = RubricWorkbookReader.rubrics(in: try XLSXWorkbook(data: workbookData))
                guard !rubrics.isEmpty else {
                    message = AppMessage(title: "No Rubrics Found",
                                         detail: "Lab Grader looks for sheets with a row whose second column says “Possible points”, like your rubric workbook. None were found in “\(url.lastPathComponent)”.")
                    return
                }
                sheet = .rubricImport(rubrics, fileName: url.lastPathComponent, workbook: workbookData)
            case .comments:
                let drafts = try CommentListReader.comments(fromCSV: CSV.read(url))
                sheet = .commentImport(drafts, fileName: url.lastPathComponent)
            case .report:
                addReport(from: url)
            case .roster:
                let rows = try CSV.read(url)
                let drafts = try RosterReader.students(fromCSV: rows)
                sheet = .rosterImport(drafts, fileName: url.lastPathComponent, headers: rows.first ?? [])
            case .submissions:
                let download = try D2LDownload(url: url)
                guard !download.submissions.isEmpty else {
                    message = AppMessage(title: "No D2L Submissions Found",
                                         detail: "Lab Grader looks for files named the way D2L names them, like “2207450-4017958 - Name - Nov 17, 2026 849 PM - Report.pdf”. None were found in “\(url.lastPathComponent)”. Choose the folder or ZIP that D2L's Download button saved.")
                    return
                }
                sheet = .submissionImport(download, fileName: url.lastPathComponent)
            case .setup:
                let setup = try CourseSetup.decode(Data(contentsOf: url))
                let result = history.perform("Import Course Setup") { setup.apply(to: course, context: context) }
                message = AppMessage(title: "Course Setup Imported", detail: describe(result))
            }
        } catch {
            message = AppMessage(title: "Couldn't Import “\(url.lastPathComponent)”", detail: error.localizedDescription)
        }
    }

    /// Adds a student's report from a PDF file, or asks for one when `url`
    /// is nil. Scanned PDFs (with no text to highlight) aren't accepted.
    private func addReport(from url: URL?) {
        guard let url else {
            startImport(.report)
            return
        }
        guard let student = selectedStudent, let lab = selectedLab else { return }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let name = url.lastPathComponent
        do {
            let data = try Data(contentsOf: url)
            guard let document = PDFDocument(data: data) else {
                message = AppMessage(title: "“\(name)” Isn't a PDF Lab Grader Can Open",
                                     detail: "Save the report as a PDF and try again.")
                return
            }
            guard ReportText.hasText(document) else {
                message = AppMessage(title: "“\(name)” Has No Text to Comment On",
                                     detail: "It looks like a scanned or image-only PDF. Lab Grader needs a typed PDF whose text can be selected.")
                return
            }
            // A report that's already there is replaced only after asking.
            if let existing = student.submission(for: lab, round: round), existing.hasReport {
                pendingFileChange = .replaceReport(existing, data: data, fileName: name)
                return
            }
            history.perform("Add Report", scope: .init(student: student, lab: lab)) {
                let submission = student.makeSubmission(for: lab, round: round, prefix: D2LFileName.prefix(of: name),
                                                        context: context)
                if submission.d2lPrefix.isEmpty { submission.d2lPrefix = D2LFileName.prefix(of: name) }
                submission.setReport(data, fileName: name)
            }
        } catch {
            message = AppMessage(title: "Couldn't Open “\(name)”", detail: error.localizedDescription)
        }
    }

    /// A choice from a student's right-click or "…" menu. The student is
    /// selected first, so the report being changed is the one on screen.
    private func handleFileAction(_ student: Student, _ action: StudentFileAction) {
        selectedStudentID = student.persistentModelID
        guard let lab = selectedLab else { return }
        let submission = student.submission(for: lab, round: round)
        switch action {
        case .addReport, .replaceReport:
            addReport(from: nil)
        case .deleteReport:
            if let submission, submission.hasReport { pendingFileChange = .deleteReport(submission) }
        case .deleteFile(let file):
            if let submission { pendingFileChange = .deleteFile(submission, file) }
        case .copyDraftComments:
            if let submission { report.copyDraftComments(to: submission) }
        case .resetScores:
            if let submission, submission.canResetScores { pendingFileChange = .resetScores(submission) }
        case .setHandIn(let kind, let handedIn):
            // Only the mark: the rubric item is scored by hand.
            history.perform(handedIn ? "Mark \(kind.title) Handed In" : "Mark \(kind.title) Missing",
                            scope: .init(student: student, lab: lab)) {
                let submission = student.makeSubmission(for: lab, round: round, context: context)
                let current = submission.handIn(kind)
                if handedIn != (current?.isHandedIn ?? false) {
                    submission.setHandIn(handedIn ? .handedIn : .missing, for: kind)
                }
            }
        }
    }

    private func apply(_ change: PendingFileChange) {
        let submission = change.submission
        history.perform(change.undoName, scope: .report(of: submission)) {
            switch change {
            case .deleteReport:
                submission.removeReport(context: context)
            case .replaceReport(_, let data, let fileName):
                submission.replaceReport(with: data, fileName: fileName, context: context)
            case .deleteFile(_, let file):
                submission.deleteFile(file, context: context)
            case .resetScores:
                submission.resetScores()
            }
        }
    }

    private func describe(_ result: CourseSetup.ApplyResult) -> String {
        var parts: [String] = []
        if !result.labsAdded.isEmpty { parts.append("Added \(result.labsAdded.formatted(.list(type: .and))).") }
        if !result.rubricsUpdated.isEmpty { parts.append("Updated the rubrics for \(result.rubricsUpdated.formatted(.list(type: .and))).") }
        parts.append("Comments: \(result.comments.added) added, \(result.comments.updated) updated, \(result.comments.unchanged) already in the bank.")
        if result.comments.skipped > 0 { parts.append("\(result.comments.skipped) couldn't be matched to a lab and were skipped.") }
        parts.append("Choose Edit ▸ Undo to take it back.")
        return parts.joined(separator: " ")
    }

    /// Saves the selected student's feedback PDF where you choose.
    private func saveFeedbackPDF(for submission: Submission) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = ExportNames.feedbackFileName(for: submission)
        panel.message = "The filled rubric, then the report with your comments."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let pdf = submission.feedbackPDF(colorsBySection: colorsForExport)
        do {
            try pdf.data.write(to: url, options: .atomic)
            if !pdf.textKept {
                message = AppMessage(title: "Feedback PDF Saved",
                                     detail: "The report looks right, but its text can't be selected or searched in this copy.")
            }
        } catch {
            message = AppMessage(title: "Couldn't Save the Feedback PDF", detail: error.localizedDescription)
        }
    }

    private func exportSetup() {
        do {
            setupExport = SetupFile(data: try CourseSetup(course: course).encoded())
        } catch {
            message = AppMessage(title: "Couldn't Export the Setup", detail: error.localizedDescription)
        }
    }

    // MARK: Moving between students

    private func canMoveStudent(by offset: Int) -> Bool {
        guard !students.isEmpty else { return false }
        guard let index = students.firstIndex(where: { $0.persistentModelID == selectedStudentID }) else {
            return true
        }
        return students.indices.contains(index + offset)
    }

    private func moveStudent(by offset: Int) {
        guard canMoveStudent(by: offset) else { return }
        if let index = students.firstIndex(where: { $0.persistentModelID == selectedStudentID }) {
            selectedStudentID = students[index + offset].persistentModelID
        } else {
            selectedStudentID = (offset > 0 ? students.first : students.last)?.persistentModelID
        }
    }

    private var courseActions: CourseActions {
        let previous: (() -> Void)? = canMoveStudent(by: -1) ? { moveStudent(by: -1) } : nil
        let next: (() -> Void)? = canMoveStudent(by: 1) ? { moveStudent(by: 1) } : nil
        let edit: (() -> Void)? = selectedLab == nil ? nil : { editRubric() }
        let hasReport = report.document != nil && selectedSubmission?.hasReport == true
        let report = self.report
        let canAddReport = selectedStudent != nil && selectedLab != nil && selectedSubmission?.hasReport != true
        let submission = selectedSubmission
        let canCompare = hasReport && submission?.canCompareWithDraft == true
        let history = self.history
        let toggleDone: (() -> Void)? = submission.flatMap { submission in
            guard submission.status == .done || submission.canMarkDone else { return nil }
            return {
                let done = submission.status != .done
                history.perform(done ? "Mark as Done" : "Mark as Not Done", scope: .report(of: submission)) {
                    submission.setDone(done)
                }
            }
        }
        return CourseActions(
            previousStudent: previous,
            nextStudent: next,
            toggleRubric: { withAnimation { showsRubric.toggle() } },
            openCourseSettings: { sheet = .settings(.general) },
            openCommentBank: { sheet = .commentBank },
            openCommentStatistics: { sheet = .commentStatistics },
            editRubric: edit,
            importRubrics: { startImport(.rubrics) },
            importComments: { startImport(.comments) },
            importSetup: { startImport(.setup) },
            exportSetup: { exportSetup() },
            exportComments: { message = CommentListExport.save(course) },
            exportForD2L: { if !labs.isEmpty { sheet = .export } },
            saveFeedbackPDF: submission.flatMap { submission in
                guard !submission.scores.isEmpty || submission.hasReport else { return nil }
                return { saveFeedbackPDF(for: submission) }
            },
            backUpNow: { backUp(force: true) },
            zoomIn: hasReport ? { report.zoomIn() } : nil,
            zoomOut: hasReport ? { report.zoomOut() } : nil,
            zoomToFit: hasReport ? { report.zoomToFit() } : nil,
            addOwnComment: hasReport ? { report.startOwnComment() } : nil,
            addReport: canAddReport ? { addReport(from: nil) } : nil,
            importRoster: { startImport(.roster) },
            importSubmissions: { startImport(.submissions) },
            toggleDone: toggleDone,
            isDone: submission?.status == .done,
            toggleChanges: canCompare ? { report.showsChanges.toggle() } : nil,
            showsChanges: report.showsChanges,
            toggleDraftComments: canCompare ? { report.showsDraftComments.toggle() } : nil,
            showsDraftComments: report.showsDraftComments,
            nextChange: canCompare && report.showsChanges && report.changeCount > 0 ? { report.goToChange(1) } : nil,
            previousChange: canCompare && report.showsChanges && report.changeCount > 0 ? { report.goToChange(-1) } : nil,
            copyDraftComments: canCompare && submission?.draftCommentsToCopy.isEmpty == false
                ? { report.copyDraftComments() } : nil,
            resetScores: submission?.canResetScores == true
                ? { if let submission { pendingFileChange = .resetScores(submission) } } : nil,
            findInReport: hasReport ? { report.showFind() } : nil,
            findNext: hasReport && !report.findMatches.isEmpty ? { report.findNext(1) } : nil,
            findPrevious: hasReport && !report.findMatches.isEmpty ? { report.findNext(-1) } : nil)
    }

    // MARK: Backups

    private var backupService: BackupService { BackupService(keepCount: backupKeepCount) }

    /// Backs up when the course opens and every 10 minutes while it's open.
    /// Backups closer together than 10 minutes are skipped.
    private func runAutomaticBackups() async {
        while !Task.isCancelled {
            if backupsEnabled { backUp(force: false) }
            try? await Task.sleep(for: .seconds(10 * 60))
        }
    }

    private func backUp(force: Bool) {
        guard let url = documentConfiguration?.fileURL else {
            if force {
                message = AppMessage(title: "Save the Course First",
                                     detail: "Backups are kept next to the course file, so save the course before backing it up.")
            }
            return
        }
        do {
            try? context.save()
            let saved = try backupService.backUp(course, documentURL: url, force: force)
            if force, let saved {
                message = AppMessage(title: "Backup Saved",
                                     detail: "Saved in “\(BackupService.folderName)” next to the course file as “\(saved.lastPathComponent)”.")
            }
        } catch {
            if force {
                message = AppMessage(title: "Couldn't Back Up the Course", detail: error.localizedDescription)
            }
        }
    }
}

extension EnvironmentValues {
    /// Changes after Undo and Redo. SwiftData doesn't always tell views that
    /// an undo changed a value, so views showing course data read this to be
    /// redrawn when it changes.
    @Entry var dataRevision = 0
}

/// Says what an export made, with a button to show the files.
struct ExportFinishedAlert: ViewModifier {
    @Binding var summary: ExportSummary?

    func body(content: Content) -> some View {
        content.alert("Export Finished", isPresented: Binding(get: { summary != nil }, set: { if !$0 { summary = nil } }),
                      presenting: summary) { summary in
            Button("Show in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting(summary.selectedInFinder)
            }
            Button("OK", role: .cancel) {}
        } message: { summary in
            Text(summary.message)
        }
    }
}

struct AppMessage: Identifiable {
    let id = UUID()
    var title: String
    var detail: String
}

/// A course setup, as a JSON file for the Export command.
struct SetupFile: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data

    init(data: Data) { self.data = data }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
