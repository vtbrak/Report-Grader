import AppKit
import LabGraderKit
import UniformTypeIdentifiers

/// Saves the course's comment bank as a comment list CSV, in the same
/// layout Import Comment List reads.
enum CommentListExport {
    /// Asks where to save, then writes the file. Returns a message to show
    /// when it couldn't be saved, or nil.
    @MainActor
    static func save(_ course: Course) -> AppMessage? {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        let name = course.name.trimmingCharacters(in: .whitespaces)
        panel.nameFieldStringValue = (name.isEmpty ? "Comment List" : "\(name) Comments") + ".csv"
        panel.message = "Section, title, comment, and labs for every comment in the bank. Open it in Excel, or import it into another course."
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        do {
            try CommentListWriter.data(for: course).write(to: url, options: .atomic)
            return nil
        } catch {
            return AppMessage(title: "Couldn't Export the Comment List", detail: error.localizedDescription)
        }
    }
}
