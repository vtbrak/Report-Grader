import LabGraderKit
import SwiftData
import SwiftUI

/// Shows what's in a D2L submissions download, matched to the class list,
/// and imports the reports into a lab. Anything that needs a decision is
/// flagged: a name that didn't match, two PDFs from one student, a student
/// in the other group, a report that's already there, or no PDF at all.
struct SubmissionImportSheet: View {
    var course: Course
    var download: D2LDownload
    var fileName: String
    /// Called with a summary of the import, the lab imported into, and the
    /// round (2 for resubmissions).
    var onImported: (String, Lab, Int) -> Void

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.courseHistory) private var history

    @State private var labID: PersistentIdentifier?
    @State private var group: String
    @State private var plan: SubmissionImportPlan?
    @State private var round: Int

    init(course: Course, download: D2LDownload, fileName: String, lab: Lab?,
         onImported: @escaping (String, Lab, Int) -> Void) {
        self.course = course
        self.download = download
        self.fileName = fileName
        self.onImported = onImported
        let guess = download.labGuess(in: course.orderedLabs) ?? lab ?? course.orderedLabs.first
        _labID = State(initialValue: guess?.persistentModelID)
        _group = State(initialValue: download.groupGuess ?? "")
        // D2L names the resubmission folder "… Resubmit …".
        let isResubmit = (download.assignmentName + " " + fileName).localizedCaseInsensitiveContains("resubmi")
        _round = State(initialValue: isResubmit && guess?.hasResubmission == true ? 2 : 1)
    }

    /// The round imported into: always the first for a lab without a
    /// resubmission round.
    private var importRound: Int { lab?.hasResubmission == true ? round : 1 }

    private var lab: Lab? { course.labs.first { $0.persistentModelID == labID } }

    private var groups: [String] {
        var names = Set(course.students.map(\.group).filter { !$0.isEmpty })
        if let guess = download.groupGuess { names.insert(guess) }
        return names.sorted()
    }

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(title: "Import Submissions from D2L",
                        subtitle: "\(download.submissions.count) students’ files in “\(fileName)”.")

            HStack(spacing: 20) {
                Picker("Lab:", selection: $labID) {
                    ForEach(course.orderedLabs) { lab in
                        Text(lab.name).tag(Optional(lab.persistentModelID))
                    }
                }
                .fixedSize()
                Picker("Group:", selection: $group) {
                    Text("Any group").tag("")
                    ForEach(groups, id: \.self) { Text($0).tag($0) }
                }
                .fixedSize()
                .help("The group this D2L assignment is for. Students in another group are flagged.")
                if lab?.hasResubmission == true {
                    Picker("Round:", selection: $round) {
                        Text("First submission").tag(1)
                        Text("Resubmission").tag(2)
                    }
                    .fixedSize()
                    .help("Resubmissions are graded separately, starting from each student's first-round scores.")
                }
                Spacer()
            }
            .padding(.horizontal)
            .padding(.bottom, 10)

            if let plan, let lab {
                table(plan, lab: lab)
                notes(plan)
            } else {
                ContentUnavailableView("Choose a Lab", systemImage: "list.bullet.rectangle",
                                       description: Text("Choose the lab these reports are for."))
            }

            Divider().padding(.top, 10)

            HStack {
                Text("Students paired by hand are remembered for the next download.")
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                let count = plan?.rows.filter(\.willImport).count ?? 0
                Button(count == 1 ? "Import 1 Student" : "Import \(count) Students") { importSubmissions() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(count == 0)
            }
            .font(.callout)
            .padding()
        }
        .frame(width: 1240, height: 620)
        .onChange(of: labID, initial: true) { makePlan() }
        .onChange(of: round) { makePlan() }
    }

    private func makePlan() {
        // Saved first: the plan reads every file in the download, which a
        // damaged file could stop.
        try? context.save()
        plan = lab.map { SubmissionImportPlan(download: download, course: course, lab: $0, round: importRound) }
    }

    // MARK: Table

    private func table(_ plan: SubmissionImportPlan, lab: Lab) -> some View {
        Table(plan.rows) {
            TableColumn("") { row in statusIcon(row, plan: plan) }
                .width(18)
            TableColumn("Name in D2L") { row in
                VStack(alignment: .leading, spacing: 1) {
                    Text(row.submission.studentName)
                    if let date = row.submission.submittedAt {
                        Text(date.formatted(date: .abbreviated, time: .shortened))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .width(min: 120, ideal: 150)
            TableColumn("Student") { row in
                Picker("Student", selection: ownerBinding(row, lab: lab)) {
                    ForEach(course.orderedStudents) { student in
                        Text(student.fullName.isEmpty ? "Unnamed Student" : student.fullName)
                            .tag(SubmissionImportPlan.Owner.student(student.persistentModelID))
                    }
                    Divider()
                    Text("Add as New Student").tag(SubmissionImportPlan.Owner.newStudent)
                    Text("Don't Import").tag(SubmissionImportPlan.Owner.skip)
                }
                .labelsHidden()
            }
            .width(min: 140, ideal: 165)
            TableColumn("Report to Grade") { row in
                reportCell(row)
            }
            .width(min: 150, ideal: 190)
            TableColumn("Data File") { row in
                handInCell(row, .dataFile, lab: lab)
            }
            .width(min: 90, ideal: 120)
            TableColumn("Research Tracker") { row in
                handInCell(row, .researchTracker, lab: lab)
            }
            .width(min: 90, ideal: 120)
            TableColumn("Other Files") { row in
                let others = row.keptFiles
                Text(others.isEmpty ? "—" : others.map(\.parts.originalName).joined(separator: ", "))
                    .lineLimit(2)
                    .foregroundStyle(.secondary)
                    .help(others.map(\.parts.originalName).joined(separator: "\n"))
            }
            .width(min: 100, ideal: 140)
            TableColumn("Notes") { row in
                notesCell(row, plan: plan)
            }
            .width(min: 160, ideal: 210)
        }
        .tableStyle(.inset(alternatesRowBackgrounds: true))
        .padding(.horizontal)
    }

    /// The data file or tracker: what the app found, as a menu to change it.
    /// Files marked here are checked off and left out of the course.
    @ViewBuilder
    private func handInCell(_ row: SubmissionImportPlan.Row, _ kind: ExtraFile, lab: Lab) -> some View {
        if let choice = row.handIns[kind] {
            let handIn = row.handIn(kind) ?? .missing
            Menu {
                Picker(kind.title, selection: handInBinding(row, kind)) {
                    Text("Not Handed In").tag(SubmissionImportPlan.HandInChoice.missing)
                    if !row.extraFileOptions.isEmpty {
                        Divider()
                        ForEach(row.extraFileOptions) { file in
                            Text(file.parts.originalName).tag(SubmissionImportPlan.HandInChoice.file(file.fileName))
                        }
                    }
                    Divider()
                    if row.draftHandIns[kind] != nil {
                        Text("Handed In with the First Submission").tag(SubmissionImportPlan.HandInChoice.withDraft)
                    }
                    Text("Handed In Some Other Way").tag(SubmissionImportPlan.HandInChoice.elsewhere)
                }
                .pickerStyle(.inline)
            } label: {
                switch choice {
                case .missing: Label("Missing", systemImage: "minus.circle")
                case .elsewhere: Label("Handed in", systemImage: "checkmark.circle")
                case .withDraft: Label("With draft", systemImage: "checkmark.circle")
                case .file: Label(handIn == .handedInAsPDF ? "PDF" : "Excel", systemImage: "checkmark.circle.fill")
                }
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .foregroundStyle(handIn.isHandedIn ? Color.green : Color.orange)
            .help(handInHelp(row, kind, choice: choice))
        } else {
            Text("—")
                .foregroundStyle(.tertiary)
                .help("\(lab.name) doesn't ask for a \(kind.title.lowercased()). Change this in Course Settings ▸ Labs.")
        }
    }

    private func handInHelp(_ row: SubmissionImportPlan.Row, _ kind: ExtraFile, choice: SubmissionImportPlan.HandInChoice) -> String {
        switch choice {
        case .missing:
            "No \(kind.title.lowercased()) found. If one of the files is it, choose it here."
        case .elsewhere:
            "Marked as handed in, though it isn't in this download."
        case .withDraft:
            "Not in this download, but handed in with the first submission\(row.handIn(kind) == .handedInAsPDF ? " (as a PDF)" : ""), so it still counts."
        case .file(let name):
            "\(row.submission.files.first { $0.fileName == name }?.parts.originalName ?? name)\n\nChecked off and not kept. Choose another file or Not Handed In if this is wrong."
        }
    }

    @ViewBuilder
    private func reportCell(_ row: SubmissionImportPlan.Row) -> some View {
        let usable = row.reportCandidates
        if usable.count > 1 {
            Picker("Report", selection: reportBinding(row)) {
                ForEach(usable) { file in
                    Text("\(file.parts.originalName) (\(file.data.count.formatted(.byteCount(style: .file))))")
                        .tag(Optional(file.fileName))
                }
            }
            .labelsHidden()
            .help("This student handed in more than one PDF. Choose the one to grade; the other is kept with their files.")
        } else if let file = usable.first {
            Text(file.parts.originalName).lineLimit(1).help(file.parts.originalName)
        } else {
            Label(row.submission.pdfs.isEmpty ? "No PDF" : "No PDF with text", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
        }
    }

    @ViewBuilder
    private func notesCell(_ row: SubmissionImportPlan.Row, plan: SubmissionImportPlan) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if row.existingReport, row.owner != .skip {
                Toggle(isOn: replaceBinding(row)) {
                    Text(row.existingComments > 0
                         ? "Replace their report (removes \(row.existingComments) comments)"
                         : "Replace their report")
                }
                .toggleStyle(.checkbox)
                .help("This student already has a report in this lab. It's kept unless you check this.")
            }
            if plan.isInOtherGroup(row, group: group.isEmpty ? nil : group, course: course),
               let student = plan.student(for: row.owner, in: course) {
                Text("\(student.fullName) is in \(student.group)")
                    .foregroundStyle(.orange)
            }
            if !row.pdfsWithoutText.isEmpty {
                Text(row.pdfsWithoutText.count == 1 ? "1 PDF is a scan (no text)" : "\(row.pdfsWithoutText.count) PDFs are scans (no text)")
                    .foregroundStyle(.secondary)
            }
            if row.owner == .newStudent {
                Text(course.students.isEmpty ? "New student" : "Not matched to the class list")
                    .foregroundStyle(.orange)
            }
        }
        .font(.callout)
    }

    @ViewBuilder
    private func statusIcon(_ row: SubmissionImportPlan.Row, plan: SubmissionImportPlan) -> some View {
        if !row.willImport {
            Image(systemName: "minus.circle").foregroundStyle(.secondary).help("Won't be imported")
        } else if needsAttention(row, plan: plan) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).help("Check this row")
        } else {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).help("Ready to import")
        }
    }

    private func needsAttention(_ row: SubmissionImportPlan.Row, plan: SubmissionImportPlan) -> Bool {
        row.owner == .newStudent && !course.students.isEmpty
            || row.hasReportChoice || row.hasNoReport
            || plan.isInOtherGroup(row, group: group.isEmpty ? nil : group, course: course)
    }

    private func notes(_ plan: SubmissionImportPlan) -> some View {
        let attention = plan.rows.filter { $0.willImport && needsAttention($0, plan: plan) }.count
        let others = download.otherFiles
        return VStack(alignment: .leading, spacing: 4) {
            if attention > 0 {
                Label("\(attention) \(attention == 1 ? "row needs" : "rows need") checking (marked ⚠︎). Students with no PDF are imported with their other files, so you can convert the report and add it later.",
                      systemImage: "exclamationmark.triangle.fill")
            }
            if !others.isEmpty {
                Label("Not from D2L, and left out: \(others.joined(separator: ", "))", systemImage: "info.circle")
                    .foregroundStyle(.secondary)
            }
        }
        .font(.callout)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal)
        .padding(.top, 8)
    }

    // MARK: Bindings into the plan

    private func ownerBinding(_ row: SubmissionImportPlan.Row, lab: Lab) -> Binding<SubmissionImportPlan.Owner> {
        Binding {
            plan?.rows.first { $0.id == row.id }?.owner ?? .skip
        } set: { owner in
            plan?.setOwner(owner, ofRow: row.id, course: course, lab: lab)
        }
    }

    private func reportBinding(_ row: SubmissionImportPlan.Row) -> Binding<String?> {
        Binding {
            plan?.rows.first { $0.id == row.id }?.reportFile
        } set: { file in
            guard let index = plan?.rows.firstIndex(where: { $0.id == row.id }) else { return }
            plan?.rows[index].reportFile = file
        }
    }

    private func handInBinding(_ row: SubmissionImportPlan.Row, _ kind: ExtraFile) -> Binding<SubmissionImportPlan.HandInChoice> {
        Binding {
            plan?.rows.first { $0.id == row.id }?.handIns[kind] ?? .missing
        } set: { choice in
            plan?.setHandIn(choice, for: kind, ofRow: row.id)
        }
    }

    private func replaceBinding(_ row: SubmissionImportPlan.Row) -> Binding<Bool> {
        Binding {
            plan?.rows.first { $0.id == row.id }?.replaceExisting ?? false
        } set: { replace in
            guard let index = plan?.rows.firstIndex(where: { $0.id == row.id }) else { return }
            plan?.rows[index].replaceExisting = replace
        }
    }

    // MARK: Importing

    private func importSubmissions() {
        guard let plan, let lab else { return }
        let chosenGroup = group.isEmpty ? nil : group
        let result = history.perform("Import Submissions") {
            plan.apply(to: lab, course: course, group: chosenGroup, context: context)
        }
        try? context.save()
        var parts: [String] = []
        let reports = result.imported + result.replaced - result.withoutReport.count
        let into = importRound > 1 ? "\(lab.name) (resubmissions)" : lab.name
        parts.append("Imported \(reports) \(reports == 1 ? "report" : "reports") into \(into).")
        if result.replaced > 0 { parts.append("\(result.replaced) replaced a report that was already there.") }
        if result.newStudents > 0 {
            parts.append("Added \(result.newStudents) new \(result.newStudents == 1 ? "student" : "students").")
        }
        if result.namesRemembered > 0 {
            parts.append("Remembered \(result.namesRemembered) D2L \(result.namesRemembered == 1 ? "name" : "names") for next time.")
        }
        let missing = ExtraFile.allCases.compactMap { kind -> String? in
            guard let count = result.missing[kind], count > 0 else { return nil }
            return "\(count) without a \(kind.title.lowercased())"
        }
        if !missing.isEmpty {
            parts.append("\(missing.formatted(.list(type: .and)).prefix(1).uppercased() + missing.formatted(.list(type: .and)).dropFirst()).")
        }
        if result.itemsScored > 0 {
            parts.append("Scored \(result.itemsScored) rubric \(result.itemsScored == 1 ? "item" : "items") for the data file and tracker; change them like any score.")
        }
        if !result.withoutReport.isEmpty {
            parts.append("No PDF to grade from \(result.withoutReport.formatted(.list(type: .and))). Their files are kept; convert the report to PDF and add it with Grading ▸ Add Report for This Student.")
        }
        parts.append("Choose Edit ▸ Undo to take it back.")
        dismiss()
        onImported(parts.joined(separator: " "), lab, importRound)
    }
}
