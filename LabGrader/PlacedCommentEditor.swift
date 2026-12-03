import SwiftUI

/// The text being edited in a placed comment's editor.
@Observable
final class CommentDraftText {
    var text: String
    /// The note under a bank comment.
    var note = ""
    /// Set when the edit shouldn't be saved (deleted, or a new comment that
    /// wasn't added).
    var isDiscarded = false
    init(text: String) { self.text = text }
}

/// Edits the text of one comment on one student's report. Changes apply to
/// this student only; the comment bank stays the same.
struct PlacedCommentEditor: View {
    var title: String
    var quoted: String
    var bankText: String?
    /// Whether to show the note field (bank comments only: a comment you
    /// write yourself can just say it all).
    var showsNote = false
    var isNew: Bool
    @Bindable var draft: CommentDraftText
    var done: () -> Void
    var delete: (() -> Void)?

    private var isEmpty: Bool { draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            if !quoted.isEmpty {
                Text("“\(quoted)”")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .truncationMode(.tail)
            }
            CommentTextEditor(text: $draft.text, focusOnAppear: true)
                .commentFieldStyle()
                .frame(width: 320, height: 110)
            if showsNote {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Your note under the comment")
                        .font(.callout.weight(.medium))
                    CommentTextEditor(text: $draft.note, placeholder: "Optional: more for this student")
                        .commentFieldStyle()
                        .frame(width: 320, height: 54)
                }
            }
            Text(isNew ? "Only this student sees this comment. It isn't added to the comment bank."
                       : "Changes apply to this student's report only. The comment bank stays the same.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                if let delete {
                    Button("Delete", role: .destructive, action: delete)
                }
                if let bankText, draft.text != bankText {
                    Button("Use the Bank's Wording") { draft.text = bankText }
                        .help(bankText)
                }
                Spacer()
                Button(isNew ? "Add Comment" : "Done", action: done)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(isEmpty)
                    .help(isNew ? "Add the comment (⌘Return)" : "Close (⌘Return)")
            }
        }
        .padding(14)
        .frame(width: 348)
    }
}

/// Edits the note shown under a placed bank comment: more for this student,
/// in their own words, without changing the comment itself.
struct CommentNoteEditor: View {
    var commentText: String
    @Bindable var draft: CommentDraftText
    var done: () -> Void
    /// Removes the note; nil when there isn't one yet.
    var remove: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(remove == nil ? "Add a Note" : "Edit Note").font(.headline)
            Text(commentText)
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(3)
                .truncationMode(.tail)
            CommentTextEditor(text: $draft.note, focusOnAppear: true)
                .commentFieldStyle()
                .frame(width: 300, height: 80)
            Text("Shown in italics under the comment, on this student's report only.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                if let remove {
                    Button("Remove Note", role: .destructive, action: remove)
                }
                Spacer()
                Button("Done", action: done)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.return, modifiers: .command)
                    .help("Close (⌘Return)")
            }
        }
        .padding(14)
        .frame(width: 328)
    }
}

extension View {
    /// A white, outlined box around a comment text area.
    func commentFieldStyle() -> some View {
        padding(4)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.separator))
    }
}
