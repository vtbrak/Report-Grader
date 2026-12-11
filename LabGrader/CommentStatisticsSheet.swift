import LabGraderKit
import SwiftData
import SwiftUI

/// How often each comment was placed on one lab's reports, most used first.
/// The most used comments show the most common mistakes.
struct CommentStatisticsSheet: View {
    var course: Course
    @State private var labID: PersistentIdentifier?
    /// 0 for both rounds together, 1 for the first round, 2 for the resubmission.
    @State private var round: Int
    @State private var showsUnused = false
    @State private var sortOrder = [KeyPathComparator(\CommentStatistics.Row.uses, order: .reverse)]
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dataRevision) private var dataRevision

    init(course: Course, lab: Lab?, round: Int) {
        self.course = course
        _labID = State(initialValue: lab?.persistentModelID)
        _round = State(initialValue: lab?.hasResubmission == true ? round : 0)
    }

    private var lab: Lab? {
        course.orderedLabs.first { $0.persistentModelID == labID } ?? course.orderedLabs.first
    }

    var body: some View {
        let _ = dataRevision
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Comment Use")
                    .font(.title2.weight(.semibold))
                Spacer()
                if !course.labs.isEmpty {
                    Picker("Lab", selection: Binding(get: { lab?.persistentModelID }, set: { labID = $0 })) {
                        ForEach(course.orderedLabs) { lab in
                            Text(lab.name).tag(Optional(lab.persistentModelID))
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                if lab?.hasResubmission == true {
                    Picker("Round", selection: $round) {
                        Text("Both Rounds").tag(0)
                        Text("First Round").tag(1)
                        Text("Resubmission").tag(2)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
            }

            if let lab {
                let stats = CommentStatistics(lab: lab, round: lab.hasResubmission && round > 0 ? round : nil)
                Text(summary(stats))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                table(stats)
            } else {
                ContentUnavailableView("No Labs Yet", systemImage: "chart.bar",
                                       description: Text("Import rubrics to add labs, then place comments on reports."))
            }

            HStack {
                Toggle("Show comments not used yet", isOn: $showsUnused)
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(minWidth: 820, minHeight: 540)
    }

    private func table(_ stats: CommentStatistics) -> some View {
        let rows = stats.rows.filter { showsUnused || $0.uses > 0 }.sorted(using: sortOrder)
        return Table(rows, sortOrder: $sortOrder) {
            TableColumn("Comment", value: \.title) { row in
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Text(row.title.isEmpty ? "Untitled" : row.title)
                            .fontWeight(.medium)
                        if row.isFavorite {
                            Image(systemName: "star.fill")
                                .font(.caption2)
                                .foregroundStyle(.yellow)
                                .accessibilityLabel("Favorite")
                        }
                    }
                    Text(row.text)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                .padding(.vertical, 2)
                .help(row.text)
            }
            TableColumn("Section", value: \.section) { row in
                Text(row.section).foregroundStyle(.secondary)
            }
            .width(min: 70, ideal: 100, max: 140)
            TableColumn("Times Used", value: \.uses) { row in
                Text(row.uses == 0 ? "–" : "\(row.uses)")
                    .monospacedDigit()
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .width(min: 70, ideal: 80, max: 90)
            TableColumn("Copied Forward", value: \.copied) { row in
                Text(row.copied == 0 ? "–" : "\(row.copied)")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .help("Of the times used, how many were copied from a draft onto a resubmission")
            }
            .width(min: 90, ideal: 100, max: 110)
            TableColumn("Reports", value: \.reports) { row in
                ShareBar(reports: row.reports, share: stats.share(of: row))
            }
            .width(min: 130, ideal: 150, max: 200)
        }
        .overlay {
            if rows.isEmpty {
                ContentUnavailableView("No Comments Placed Yet", systemImage: "text.bubble",
                                       description: Text(stats.rows.isEmpty
                                                         ? "This lab has no comments in the comment bank."
                                                         : "Comments you place on this lab's reports are counted here."))
            }
        }
    }

    private func summary(_ stats: CommentStatistics) -> String {
        guard stats.placedCount > 0 else {
            return stats.reportCount == 0 ? "No reports for this lab yet." : "No comments placed on this lab's \(reportsText(stats.reportCount)) yet."
        }
        var text = "\(stats.placedCount) \(stats.placedCount == 1 ? "comment" : "comments") placed on \(reportsText(stats.reportCount))"
        if stats.ownCount > 0 {
            text += ", including \(stats.ownCount) you wrote yourself (not counted below)"
        }
        if stats.copiedCount > 0 {
            let byHand = stats.placedCount - stats.copiedCount
            text += byHand == 0 ? ". All were copied forward from drafts"
                : ". \(byHand) placed by hand and \(stats.copiedCount) copied forward from drafts"
            if stats.ownCopiedCount > 0 {
                text += " (\(stats.ownCopiedCount) of the copies are comments you wrote yourself)"
            }
        }
        return text + ". “Times Used” includes copies; “Reports” is how many reports got the comment at least once."
    }

    private func reportsText(_ count: Int) -> String { "\(count) \(count == 1 ? "report" : "reports")" }
}

/// How many reports got a comment, with a bar for the share of the lab's
/// reports.
private struct ShareBar: View {
    var reports: Int
    var share: Double

    var body: some View {
        HStack(spacing: 8) {
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary)
                    Capsule().fill(.tint)
                        .frame(width: max(share > 0 ? 3 : 0, geometry.size.width * share))
                }
            }
            .frame(width: 60, height: 6)
            Text(reports == 0 ? "–" : "\(reports) · \(share.formatted(.percent.precision(.fractionLength(0))))")
                .monospacedDigit()
                .foregroundStyle(reports == 0 ? .secondary : .primary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(reports == 0 ? "No reports" : "\(reports) reports, \(share.formatted(.percent.precision(.fractionLength(0))))")
    }
}
