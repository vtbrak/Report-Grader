import SwiftUI

/// Actions the menu bar can send to the course window in front.
struct CourseActions {
    var previousStudent: (() -> Void)?
    var nextStudent: (() -> Void)?
    var toggleRubric: () -> Void
    var openCourseSettings: () -> Void
    var openCommentBank: () -> Void
    var openCommentStatistics: () -> Void
    var editRubric: (() -> Void)?
    var importRubrics: () -> Void
    var importComments: () -> Void
    var importSetup: () -> Void
    var exportSetup: () -> Void
    var exportComments: () -> Void
    var exportForD2L: () -> Void
    /// Saves the selected student's feedback PDF.
    var saveFeedbackPDF: (() -> Void)?
    var backUpNow: () -> Void
    var zoomIn: (() -> Void)?
    var zoomOut: (() -> Void)?
    var zoomToFit: (() -> Void)?
    var addOwnComment: (() -> Void)?
    var addReport: (() -> Void)?
    var importRoster: () -> Void
    var importSubmissions: () -> Void
    /// Marks the selected student's report done, or not done.
    var toggleDone: (() -> Void)?
    var isDone: Bool
    /// On a resubmission: mark what changed since the draft, outline the
    /// draft's comments, step through the changes, and copy the draft's
    /// comments over.
    var toggleChanges: (() -> Void)?
    var showsChanges = false
    var toggleDraftComments: (() -> Void)?
    var showsDraftComments = false
    var nextChange: (() -> Void)?
    var previousChange: (() -> Void)?
    var copyDraftComments: (() -> Void)?
    /// Starts the selected student's rubric over, after asking.
    var resetScores: (() -> Void)?
    /// The find bar over the report.
    var findInReport: (() -> Void)?
    var findNext: (() -> Void)?
    var findPrevious: (() -> Void)?
}

extension FocusedValues {
    @Entry var courseActions: CourseActions?
}

struct LabGraderCommands: Commands {
    @FocusedValue(\.courseActions) private var actions

    var body: some Commands {
        SidebarCommands()

        CommandGroup(replacing: .importExport) {
            Menu("Import") {
                Button("Submissions from D2L (Folder or ZIP)…") { actions?.importSubmissions() }
                    .keyboardShortcut("i", modifiers: [.command, .option])
                Button("Class List (CSV)…") { actions?.importRoster() }
                Divider()
                Button("Rubrics from Excel…") { actions?.importRubrics() }
                    .keyboardShortcut("i", modifiers: [.command, .shift])
                Button("Comment List (CSV)…") { actions?.importComments() }
                Divider()
                Button("Course Setup…") { actions?.importSetup() }
            }
            .disabled(actions == nil)
            Button("Export for D2L…") { actions?.exportForD2L() }
                .keyboardShortcut("e", modifiers: [.command, .shift])
                .disabled(actions == nil)
            Button("Save Feedback PDF for This Student…") { actions?.saveFeedbackPDF?() }
                .disabled(actions?.saveFeedbackPDF == nil)
            Button("Export Comment List (CSV)…") { actions?.exportComments() }
                .disabled(actions == nil)
            Divider()
            Button("Export Course Setup…") { actions?.exportSetup() }
                .disabled(actions == nil)
        }

        CommandGroup(after: .textEditing) {
            Divider()
            Button("Find in Report…") { actions?.findInReport?() }
                .keyboardShortcut("f")
                .disabled(actions?.findInReport == nil)
            Button("Find Next") { actions?.findNext?() }
                .keyboardShortcut("g")
                .disabled(actions?.findNext == nil)
            Button("Find Previous") { actions?.findPrevious?() }
                .keyboardShortcut("g", modifiers: [.command, .shift])
                .disabled(actions?.findPrevious == nil)
        }

        CommandGroup(after: .saveItem) {
            Button("Back Up Now") { actions?.backUpNow() }
                .keyboardShortcut("b", modifiers: [.command, .option])
                .disabled(actions == nil)
        }

        CommandGroup(after: .sidebar) {
            Button("Show or Hide Rubric") { actions?.toggleRubric() }
                .keyboardShortcut("r", modifiers: [.command, .option])
                .disabled(actions == nil)
            Divider()
            Button(actions?.showsChanges == true ? "Hide Changes Since Draft" : "Show Changes Since Draft") {
                actions?.toggleChanges?()
            }
            .keyboardShortcut("j", modifiers: [.command, .option])
            .disabled(actions?.toggleChanges == nil)
            Button(actions?.showsDraftComments == true ? "Hide Draft Comments" : "Show Draft Comments") {
                actions?.toggleDraftComments?()
            }
            .keyboardShortcut("d", modifiers: [.command, .option])
            .disabled(actions?.toggleDraftComments == nil)
            Button("Next Change") { actions?.nextChange?() }
                .keyboardShortcut(.downArrow, modifiers: [.command, .option])
                .disabled(actions?.nextChange == nil)
            Button("Previous Change") { actions?.previousChange?() }
                .keyboardShortcut(.upArrow, modifiers: [.command, .option])
                .disabled(actions?.previousChange == nil)
            Divider()
            Button("Zoom In") { actions?.zoomIn?() }
                .keyboardShortcut("+", modifiers: .command)
                .disabled(actions?.zoomIn == nil)
            Button("Zoom Out") { actions?.zoomOut?() }
                .keyboardShortcut("-", modifiers: .command)
                .disabled(actions?.zoomOut == nil)
            Button("Zoom to Fit") { actions?.zoomToFit?() }
                .keyboardShortcut("0", modifiers: .command)
                .disabled(actions?.zoomToFit == nil)
        }

        CommandMenu("Grading") {
            Button("Previous Student") { actions?.previousStudent?() }
                .keyboardShortcut("[", modifiers: .command)
                .disabled(actions?.previousStudent == nil)
            Button("Next Student") { actions?.nextStudent?() }
                .keyboardShortcut("]", modifiers: .command)
                .disabled(actions?.nextStudent == nil)
            Divider()
            Button("Add Your Own Comment…") { actions?.addOwnComment?() }
                .keyboardShortcut("m", modifiers: [.command, .option])
                .disabled(actions?.addOwnComment == nil)
            Button("Add Report for This Student…") { actions?.addReport?() }
                .disabled(actions?.addReport == nil)
            Button("Copy Draft Comments to Resubmission") { actions?.copyDraftComments?() }
                .disabled(actions?.copyDraftComments == nil)
            Button("Reset Scores…") { actions?.resetScores?() }
                .disabled(actions?.resetScores == nil)
            Button(actions?.isDone == true ? "Mark as Not Done" : "Mark as Done") { actions?.toggleDone?() }
                .keyboardShortcut("d", modifiers: [.command, .shift])
                .disabled(actions?.toggleDone == nil)
            Divider()
            Button("Comment Bank…") { actions?.openCommentBank() }
                .keyboardShortcut("k", modifiers: [.command, .option])
                .disabled(actions == nil)
            Button("Comment Statistics…") { actions?.openCommentStatistics() }
                .keyboardShortcut("u", modifiers: [.command, .option])
                .disabled(actions == nil)
            Button("Edit Rubric…") { actions?.editRubric?() }
                .keyboardShortcut("e", modifiers: [.command, .option])
                .disabled(actions?.editRubric == nil)
            Button("Course Settings…") { actions?.openCourseSettings() }
                .keyboardShortcut(",", modifiers: [.command, .option])
                .disabled(actions == nil)
        }
    }
}
