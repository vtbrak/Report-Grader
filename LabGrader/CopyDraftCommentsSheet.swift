import LabGraderKit
import SwiftData
import SwiftUI

/// Copies the comments placed on students' drafts onto their resubmissions,
/// for several students of a lab at once. Opened from Course Settings ▸ Labs.
struct CopyDraftCommentsSheet: View {
    var course: Course
    var lab: Lab
    @Environment(\.courseHistory) private var history
    @Environment(\.dismiss) private var dismiss
    @State private var checked: Set<PersistentIdentifier> = []
    @State private var progress: String?
    @State private var summary: String?
    /// Changes after a copy, so the counts are read again.
    @State private var revision = 0

    struct Row: Identifiable {
        var id: PersistentIdentifier { student.persistentModelID }
        var student: Student
        var draft: Submission?
        var resubmission: Submission?
        var draftComments: Int
        var copied: Int
        /// Both reports are there to compare.
        var canCopy: Bool
        var status: String

        var left: Int { draftComments - copied }
    }

    private var rows: [Row] {
        let _ = revision
        return course.orderedStudents.map { student in
            let draft = student.submission(for: lab, round: 1)
            let resubmission = student.submission(for: lab, round: 2)
            let draftComments = draft?.annotations.count ?? 0
            let copied = resubmission?.copiedDraftCommentCount ?? 0
            let canCopy = resubmission?.canCompareWithDraft == true
            let status: String = if resubmission?.hasReport != true {
                "Didn’t resubmit"
            } else if draft?.hasReport != true {
                "No draft report"
            } else if draftComments == 0 {
                "No draft comments"
            } else if copied >= draftComments {
                "All copied"
            } else {
                copied == 0 ? "Ready" : "\(draftComments - copied) left"
            }
            return Row(student: student, draft: draft, resubmission: resubmission, draftComments: draftComments,
                       copied: copied, canCopy: canCopy, status: status)
        }
    }

    private var copyable: [Row] { rows.filter { $0.canCopy && $0.left > 0 } }
    private var chosen: [Row] { copyable.filter { checked.contains($0.id) } }
    private var groups: [String] {
        Set(copyable.map(\.student.group).filter { !$0.isEmpty }).sorted()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Copy Draft Comments in \(lab.name)").font(.headline)
            Text("Each student’s draft comments are copied onto their resubmission: on the same words if they’re unchanged, on the new wording if the text was revised, or as a pin where the text was removed. Comments already copied aren’t copied again.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Table(rows) {
                TableColumn("") { row in
                    Toggle("", isOn: binding(for: row)).labelsHidden()
                        .disabled(!row.canCopy || row.left == 0 || progress != nil)
                }
                .width(24)
                TableColumn("Student") { Text($0.student.fullName) }
                TableColumn("Group") { Text($0.student.group) }
                    .width(70)
                TableColumn("Draft Comments") { Text($0.draftComments == 0 ? "–" : "\($0.draftComments)") }
                    .width(100)
                TableColumn("Copied") { Text($0.copied == 0 ? "–" : "\($0.copied)") }
                    .width(60)
                TableColumn("Status") { row in
                    Text(row.status).foregroundStyle(row.canCopy && row.left > 0 ? .primary : .secondary)
                }
                .width(110)
            }

            if let progress {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(progress).foregroundStyle(.secondary)
                }
            } else if let summary {
                Label(summary, systemImage: "checkmark.circle")
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Button("Select All") { checked = Set(copyable.map(\.id)) }
                    .disabled(copyable.isEmpty)
                if groups.count > 1 {
                    Menu("Select Group") {
                        ForEach(groups, id: \.self) { group in
                            Button(group) { checked = Set(copyable.filter { $0.student.group == group }.map(\.id)) }
                        }
                    }
                    .fixedSize()
                }
                Button("Select None") { checked = [] }
                    .disabled(checked.isEmpty)
                Spacer()
                Button(chosen.count == 1 ? "Copy for 1 Student" : "Copy for \(chosen.count) Students") {
                    Task { await copyChosen() }
                }
                .disabled(chosen.isEmpty || progress != nil)
                .keyboardShortcut(.defaultAction)
                Button("Done") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(progress != nil)
            }
        }
        .padding()
        .frame(width: 680, height: 500)
        .onAppear { checked = Set(copyable.map(\.id)) }
    }

    private func binding(for row: Row) -> Binding<Bool> {
        Binding(get: { checked.contains(row.id) },
                set: { if $0 { checked.insert(row.id) } else { checked.remove(row.id) } })
    }

    /// Compares each chosen student's reports in the background, then copies
    /// all their comments in one step, so one Undo takes it all back.
    private func copyChosen() async {
        // Each student's two PDFs are read only for their own comparison, so
        // a big class doesn't hold every report in memory at once.
        let work = chosen.filter { $0.draft?.hasReport == true && $0.resubmission?.hasReport == true }
        var comparisons: [(Submission, ResubmissionComparison)] = []
        var problems: [String] = []
        for (number, row) in work.enumerated() {
            guard let draft = row.draft, let resubmission = row.resubmission,
                  let draftData = draft.pdfData, let reportData = resubmission.pdfData else { continue }
            let inputs = draft.commentInputs
            progress = "Comparing \(row.student.fullName)’s reports (\(number + 1) of \(work.count))…"
            let result = await Task.detached(priority: .userInitiated) {
                autoreleasepool {
                    ResubmissionComparison.compare(draft: draftData, resubmission: reportData, comments: inputs)
                }
            }.value
            switch result {
            case .success(let comparison): comparisons.append((row.resubmission!, comparison))
            case .failure: problems.append(row.student.fullName)
            }
        }
        progress = nil

        var total = DraftCopyResult()
        var students = 0
        history.perform(comparisons.count == 1 ? "Copy Draft Comments" : "Copy Draft Comments for \(comparisons.count) Students") {
            for (resubmission, comparison) in comparisons {
                let result = resubmission.copyDraftComments(using: comparison)
                total = total + result
                if result.copied > 0 { students += 1 }
            }
        }
        var text = total.copied == 0
            ? "No comments were copied."
            : "Copied \(total.copied) \(total.copied == 1 ? "comment" : "comments") for \(students) \(students == 1 ? "student" : "students"): \(total.breakdown)."
        if !problems.isEmpty {
            text += " Couldn’t compare \(problems.formatted(.list(type: .and)))’s reports (one may be scanned)."
        }
        summary = text
        checked = []
        revision += 1
    }
}
