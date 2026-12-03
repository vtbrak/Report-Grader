import Foundation

/// Writes the comment bank as a comment list CSV, in the same layout the
/// comment list import reads (Section, Title, Comment, Lab Report), so an
/// exported list can be imported again or edited in Excel.
public enum CommentListWriter {
    public static let header = ["Section", "Title", "Comment", "Lab Report"]

    /// The CSV text: sections and comments in bank order, Windows line
    /// endings, and a byte-order mark so Excel reads it as UTF-8.
    @MainActor
    public static func csv(for course: Course) -> String {
        var lines = [CSV.line(header)]
        for section in course.orderedCommentSections {
            for comment in section.orderedComments {
                lines.append(CSV.line([section.name, comment.title, comment.text, labsText(for: comment, in: course)]))
            }
        }
        // A comment with no section (shouldn't happen) still gets written.
        for comment in course.comments where comment.section == nil {
            lines.append(CSV.line(["", comment.title, comment.text, labsText(for: comment, in: course)]))
        }
        return "\u{FEFF}" + lines.joined(separator: "\r\n") + "\r\n"
    }

    @MainActor
    public static func data(for course: Course) -> Data {
        Data(csv(for: course).utf8)
    }

    /// "all", or the comment's labs in course order written the way the
    /// comment list writes them: "Lab 1, 2, 3, IP".
    @MainActor
    static func labsText(for comment: BankComment, in course: Course) -> String {
        if comment.appliesToAllLabs { return "all" }
        let ids = Set(comment.labs.map(\.persistentModelID))
        let names = course.orderedLabs.filter { ids.contains($0.persistentModelID) }.map {
            $0.shortName.isEmpty ? $0.name : $0.shortName
        }
        return joinedLabNames(names)
    }

    /// Joins lab names, leaving out a repeated prefix: ["Lab 1", "Lab 2",
    /// "IP"] becomes "Lab 1, 2, IP".
    static func joinedLabNames(_ names: [String]) -> String {
        var parts: [String] = []
        var previousPrefix: String?
        for name in names {
            let cleaned = Text.clean(name)
            if let match = cleaned.wholeMatch(of: /([A-Za-z][A-Za-z ]*?)\s*(\d+)/) {
                let prefix = Text.clean(String(match.1))
                parts.append(prefix == previousPrefix ? String(match.2) : cleaned)
                previousPrefix = prefix
            } else {
                parts.append(cleaned)
                previousPrefix = nil
            }
        }
        return parts.joined(separator: ", ")
    }
}
