import LabGraderKit
import SwiftData
import SwiftUI

/// Lists one lab's reports so several, or all, can be deleted at once, for
/// example after importing the wrong download. Deleting clears the rubric
/// scores and comments too, so those students start over. Opened from
/// Course Settings ▸ Labs.
struct ManageReportsSheet: View {
    var lab: Lab
    @Environment(\.modelContext) private var context
    @Environment(\.courseHistory) private var history
    @Environment(\.dismiss) private var dismiss
    @State private var round = 1
    @State private var checked: Set<PersistentIdentifier> = []
    @State private var confirming = false

    private var rows: [Submission] { lab.submissionsWithWork(round: round) }
    private var chosen: [Submission] { rows.filter { checked.contains($0.persistentModelID) } }
    private var groups: [String] {
        Set(rows.compactMap { $0.student?.group }.filter { !$0.isEmpty }).sorted()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Reports in \(lab.name)").font(.headline)
                Spacer()
                if lab.hasResubmission {
                    Picker("Round", selection: $round) {
                        Text("First Submission").tag(1)
                        Text("Resubmission").tag(2)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
            }

            Table(rows) {
                TableColumn("") { submission in
                    Toggle("", isOn: binding(for: submission)).labelsHidden()
                }
                .width(24)
                TableColumn("Student") { Text($0.student?.fullName ?? "Unknown student") }
                TableColumn("Group") { Text($0.student?.group ?? "") }
                    .width(70)
                TableColumn("Status") { Text(Self.status(of: $0)) }
                    .width(90)
                TableColumn("Score") { submission in
                    Text(submission.scores.isEmpty ? "—"
                         : "\(Scoring.format(submission.total))/\(Scoring.format(lab.maxPoints))")
                }
                .width(70)
                TableColumn("Comments") { Text("\($0.annotations.count)") }
                    .width(70)
            }
            .overlay {
                if rows.isEmpty {
                    ContentUnavailableView("No Reports", systemImage: "doc",
                                           description: Text(round > 1 ? "No resubmissions have been imported or graded."
                                                             : "No reports have been imported or graded in this lab."))
                }
            }

            HStack {
                Button("Select All") { checked = Set(rows.map(\.persistentModelID)) }
                    .disabled(rows.isEmpty)
                if groups.count > 1 {
                    Menu("Select Group") {
                        ForEach(groups, id: \.self) { group in
                            Button(group) {
                                checked = Set(rows.filter { $0.student?.group == group }.map(\.persistentModelID))
                            }
                        }
                    }
                    .fixedSize()
                }
                Button("Select None") { checked = [] }
                    .disabled(checked.isEmpty)
                Spacer()
                Button(chosen.count == 1 ? "Delete 1 Report…" : "Delete \(chosen.count) Reports…", role: .destructive) {
                    confirming = true
                }
                .disabled(chosen.isEmpty)
                Button("Done") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding()
        .frame(width: 640, height: 460)
        .onChange(of: round) { checked = [] }
        .confirmationDialog(Self.title(for: chosen.count, lab: lab, round: round), isPresented: $confirming) {
            Button(chosen.count == 1 ? "Delete Report" : "Delete Reports", role: .destructive, action: deleteChosen)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(Self.message(for: ReportDeletionSummary(chosen)))
        }
    }

    private func binding(for submission: Submission) -> Binding<Bool> {
        let id = submission.persistentModelID
        return Binding(get: { checked.contains(id) },
                       set: { if $0 { checked.insert(id) } else { checked.remove(id) } })
    }

    private func deleteChosen() {
        let doomed = chosen
        history.perform(doomed.count == 1 ? "Delete Report" : "Delete Reports") {
            lab.deleteSubmissions(doomed, context: context)
        }
        try? context.save()
        checked = []
    }

    static func status(of submission: Submission) -> String {
        switch submission.status {
        case .notStarted: submission.pdfData == nil ? "No report" : "Not started"
        case .inProgress: "In progress"
        case .done: "Done"
        }
    }

    static func title(for count: Int, lab: Lab, round: Int) -> String {
        let reports = count == 1 ? "1 student's report" : "\(count) students' reports"
        return "Delete \(reports) in \(lab.name)\(round > 1 ? " (resubmission)" : "")?"
    }

    /// What will go, so it's clear grades go too.
    static func message(for summary: ReportDeletionSummary) -> String {
        var parts = ["Each report is deleted with its rubric scores, placed comments, other files, and data file and tracker marks, so these students start over."]
        var graded: [String] = []
        if summary.withScores > 0 { graded.append("\(summary.withScores) \(summary.withScores == 1 ? "has" : "have") scores") }
        if summary.withComments > 0 { graded.append("\(summary.withComments) \(summary.withComments == 1 ? "has" : "have") comments") }
        if summary.done > 0 { graded.append("\(summary.done) \(summary.done == 1 ? "is" : "are") marked done") }
        if !graded.isEmpty { parts.append("Of these, " + graded.formatted(.list(type: .and)) + ".") }
        parts.append("You can choose Edit ▸ Undo afterward.")
        return parts.joined(separator: " ")
    }
}
