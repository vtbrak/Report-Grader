import LabGraderKit
import SwiftUI

/// What can be done to a student's files for the lab being graded.
enum StudentFileAction {
    case addReport
    case replaceReport
    case deleteReport
    case deleteFile(SubmissionFile)
    /// Marks the data file or tracker as handed in or missing.
    case setHandIn(ExtraFile, Bool)
    /// Copies the draft's comments onto the resubmission.
    case copyDraftComments
    /// Starts the rubric over for this report.
    case resetScores
}

/// The items in a student's right-click menu and "…" menu: add, replace,
/// or delete the report for the lab being graded, or delete one of the
/// other files they handed in. Each one asks first.
struct StudentFileMenuItems: View {
    var student: Student
    var lab: Lab?
    var round: Int
    var perform: (Student, StudentFileAction) -> Void

    var body: some View {
        if let lab {
            let submission = student.submission(for: lab, round: round)
            if submission?.hasReport == true {
                Button("Replace Report…") { perform(student, .replaceReport) }
                Button("Delete Report…", role: .destructive) { perform(student, .deleteReport) }
            } else {
                Button("Add Report…") { perform(student, .addReport) }
            }
            if let submission, submission.canCompareWithDraft, submission.draft?.annotations.isEmpty == false {
                Divider()
                let left = submission.draftCommentsToCopy.count
                Button(left == 0 ? "Draft Comments Copied" : "Copy \(left) Draft \(left == 1 ? "Comment" : "Comments")") {
                    perform(student, .copyDraftComments)
                }
                .disabled(left == 0)
            }
            if let submission, submission.canResetScores {
                Divider()
                Button("Reset Scores…", role: .destructive) { perform(student, .resetScores) }
            }
            if let files = submission?.orderedFiles, !files.isEmpty {
                Divider()
                Menu("Delete Other File") {
                    ForEach(files) { file in
                        Button("\(StudentFileCopy.cleanName(file.fileName))…") { perform(student, .deleteFile(file)) }
                    }
                }
            }
            let expected = ExtraFile.allCases.filter { lab.expects($0) }
            if !expected.isEmpty {
                Divider()
                ForEach(expected) { kind in
                    Toggle("\(kind.title) Handed In", isOn: Binding(
                        get: { submission?.handIn(kind)?.isHandedIn ?? false },
                        set: { perform(student, .setHandIn(kind, $0)) }))
                }
            }
        } else {
            Text("Choose a lab to manage reports")
        }
    }
}

/// A report change that's waiting for the go-ahead.
enum PendingFileChange: Identifiable {
    case deleteReport(Submission)
    case replaceReport(Submission, data: Data, fileName: String)
    case deleteFile(Submission, SubmissionFile)
    case resetScores(Submission)

    var id: String {
        switch self {
        case .deleteReport(let submission): "delete-\(submission.uid)"
        case .replaceReport(let submission, _, let name): "replace-\(submission.uid)-\(name)"
        case .deleteFile(_, let file): "file-\(file.uid)"
        case .resetScores(let submission): "reset-\(submission.uid)"
        }
    }

    var submission: Submission {
        switch self {
        case .deleteReport(let submission), .replaceReport(let submission, _, _), .deleteFile(let submission, _),
             .resetScores(let submission):
            submission
        }
    }

    private var whose: String {
        let name = submission.student?.fullName ?? ""
        let owner = name.isEmpty ? "this student’s" : "\(name)’s"
        guard let lab = submission.lab else { return owner }
        let labName = lab.shortName.isEmpty ? lab.name : lab.shortName
        return "\(owner) \(labName)\(lab.hasResubmission && submission.round == 2 ? " resubmission" : "")"
    }

    var title: String {
        switch self {
        case .deleteReport: "Delete \(whose) report?"
        case .replaceReport(_, _, let name): "Replace \(whose) report with “\(name)”?"
        case .deleteFile(_, let file): "Delete “\(StudentFileCopy.cleanName(file.fileName))”?"
        case .resetScores: "Reset \(whose) scores?"
        }
    }

    var actionTitle: String {
        switch self {
        case .deleteReport: "Delete Report"
        case .replaceReport: "Replace Report"
        case .deleteFile: "Delete File"
        case .resetScores: "Reset Scores"
        }
    }

    var undoName: String { actionTitle }

    var message: String {
        let undo = "You can undo this with Edit ▸ Undo."
        let count = submission.annotations.count
        let comments = count == 0 ? "" : " and the \(count == 1 ? "comment" : "\(count) comments") placed on it"
        let scores = submission.scores.isEmpty ? "" : " Rubric scores are kept."
        switch self {
        case .deleteReport:
            return "The report PDF\(comments) will be deleted.\(scores) \(undo)"
        case .replaceReport:
            return "The current report PDF\(comments) will be deleted.\(scores) \(undo)"
        case .deleteFile:
            let name = submission.student?.fullName ?? ""
            return "It will be removed from \(name.isEmpty ? "this student’s" : "\(name)’s") other files. \(undo)"
        case .resetScores:
            let start = submission.round > 1 ? " The rubric goes back to the first round’s scores." : ""
            let kept = count == 0 ? "" : " The \(count == 1 ? "comment" : "\(count) comments") on the report stay."
            return "Every rubric score and check is cleared, along with the late and done marks.\(start)\(kept) \(undo)"
        }
    }
}

/// Asks before a pending report change is made.
struct FileChangeConfirmation: ViewModifier {
    @Binding var change: PendingFileChange?
    var apply: (PendingFileChange) -> Void

    func body(content: Content) -> some View {
        content.confirmationDialog(change?.title ?? "",
                                   isPresented: Binding(get: { change != nil }, set: { if !$0 { change = nil } }),
                                   titleVisibility: .visible, presenting: change) { change in
            Button(change.actionTitle, role: .destructive) { apply(change) }
            Button("Cancel", role: .cancel) {}
        } message: { change in
            Text(change.message)
        }
    }
}
