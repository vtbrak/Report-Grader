import Foundation
import SwiftData

/// One comment read from a comment list, before it's added to the course.
public struct CommentDraft: Codable, Equatable, Sendable, Identifiable {
    /// The row in the file (the header is row 1), so problems can be found.
    public var row: Int
    public var section: String
    public var title: String
    public var text: String
    /// The "Lab Report" column as written, such as "Lab 1, 2, 3, IP".
    public var labs: String

    public var id: Int { row }

    public init(row: Int, section: String, title: String, text: String, labs: String) {
        self.row = row
        self.section = section
        self.title = title
        self.text = text
        self.labs = labs
    }
}

public enum CommentListError: Error, Equatable, LocalizedError {
    case missingColumns([String])
    case empty

    public var errorDescription: String? {
        switch self {
        case .missingColumns(let names):
            "The comment list needs these columns: \(names.formatted(.list(type: .and)))."
        case .empty:
            "The comment list has no comments in it."
        }
    }
}

/// Reads a comment list CSV with the columns Section, Title, Comment, and
/// Lab Report. Other columns are ignored, and column order doesn't matter.
public enum CommentListReader {
    public static func comments(fromCSV rows: [[String]]) throws -> [CommentDraft] {
        guard let header = rows.first else { throw CommentListError.empty }
        let names = header.map { Text.key($0) }

        func column(_ candidates: [String]) -> Int? {
            candidates.lazy.compactMap { names.firstIndex(of: $0) }.first
        }
        let sectionColumn = column(["section"])
        let titleColumn = column(["title", "name"])
        let textColumn = column(["comment", "text", "comment text", "description"])
        let labsColumn = column(["lab report", "lab reports", "labs", "lab"])

        var missing: [String] = []
        if sectionColumn == nil { missing.append("Section") }
        if textColumn == nil { missing.append("Comment") }
        if labsColumn == nil { missing.append("Lab Report") }
        guard missing.isEmpty, let sectionColumn, let textColumn, let labsColumn else {
            throw CommentListError.missingColumns(missing)
        }

        var drafts: [CommentDraft] = []
        for (index, row) in rows.enumerated().dropFirst() {
            func value(_ column: Int?) -> String {
                guard let column, row.indices.contains(column) else { return "" }
                return row[column].trimmingCharacters(in: .whitespacesAndNewlines)
            }
            let text = value(textColumn)
            guard !text.isEmpty else { continue }
            var title = value(titleColumn)
            if title.isEmpty { title = String(Text.clean(text).prefix(40)) }
            drafts.append(CommentDraft(row: index + 1, section: Text.clean(value(sectionColumn)),
                                       title: Text.clean(title), text: text, labs: value(labsColumn)))
        }
        guard !drafts.isEmpty else { throw CommentListError.empty }
        return drafts
    }
}

// MARK: - The "Lab Report" column

/// Which labs a comment belongs to, worked out from text like
/// "all", "Lab 2", or "Lab 1, 2, 3, IP".
public enum LabAssignment: Equatable, Sendable {
    case allLabs
    case labs([PersistentIdentifier])
    case problem(String)
}

public enum LabListReader {
    /// Splits "Lab 1, 2, 3, IP" into ["Lab 1", "Lab 2", "Lab 3", "IP"].
    /// Returns nil for "all", and throws a message for text that isn't a list
    /// of labs.
    public static func names(in field: String) throws(LabListProblem) -> [String]? {
        let cleaned = Text.clean(field).replacing(/(?i)\s+and\s+/, with: ", ")
        if cleaned.isEmpty { throw LabListProblem(message: "No lab is given.") }
        if ["all", "all labs", "every lab"].contains(cleaned.lowercased()) { return nil }

        var names: [String] = []
        var prefix: String?
        for rawToken in cleaned.split(whereSeparator: { $0 == "," || $0 == ";" || $0 == "&" }) {
            var token = Text.clean(String(rawToken))
            if token.lowercased().hasPrefix("and ") { token = String(token.dropFirst(4)) }
            if token.isEmpty { continue }
            if let match = token.wholeMatch(of: /([A-Za-z][A-Za-z ]*?)\s*(\d+)/) {
                prefix = Text.clean(String(match.1))
                names.append("\(prefix!) \(match.2)")
            } else if token.wholeMatch(of: /\d+/) != nil {
                guard let prefix else {
                    throw LabListProblem(message: "“\(token)” needs a lab name before it, such as “Lab \(token)”.")
                }
                names.append("\(prefix) \(token)")
            } else if token.wholeMatch(of: /[A-Za-z][A-Za-z ]{0,24}/) != nil {
                names.append(token)
            } else {
                throw LabListProblem(message: "“\(cleaned)” isn't a list of labs.")
            }
        }
        if names.isEmpty { throw LabListProblem(message: "No lab is given.") }
        return names
    }

    /// Matches the "Lab Report" text to the course's labs by short name or
    /// full name.
    @MainActor
    public static func assignment(for field: String, in course: Course) -> LabAssignment {
        let names: [String]?
        do { names = try LabListReader.names(in: field) } catch { return .problem(error.message) }
        guard let names else { return .allLabs }

        var ids: [PersistentIdentifier] = []
        var unknown: [String] = []
        for name in names {
            if let lab = lab(named: name, in: course) {
                if !ids.contains(lab.persistentModelID) { ids.append(lab.persistentModelID) }
            } else {
                unknown.append(name)
            }
        }
        if !unknown.isEmpty {
            let list = unknown.map { "“\($0)”" }.formatted(.list(type: .and))
            return .problem("This course has no lab called \(list). Add it in Course Settings ▸ Labs, or change this row.")
        }
        return .labs(ids)
    }

    @MainActor
    public static func lab(named name: String, in course: Course) -> Lab? {
        let key = Text.key(name)
        return course.orderedLabs.first { Text.key($0.shortName) == key }
            ?? course.orderedLabs.first { Text.key($0.name) == key }
    }
}

public struct LabListProblem: Error, Equatable, Sendable {
    public var message: String
}

// MARK: - Adding comments to the bank

public struct CommentImportResult: Equatable, Sendable {
    public var added = 0
    public var updated = 0
    public var unchanged = 0
    public var skipped = 0
    public var sectionsAdded: [String] = []

    public init() {}
}

public enum CommentImporter {
    /// The comment already in the bank that a draft would update: same
    /// section and same wording.
    @MainActor
    public static func existingComment(for draft: CommentDraft, in course: Course) -> BankComment? {
        let section = Text.key(draft.section)
        let text = Text.key(draft.text)
        return course.comments.first {
            Text.key($0.section?.name ?? "") == section && Text.key($0.text) == text
        }
    }

    /// Adds the drafts to the course's comment bank. Rows whose labs can't
    /// be worked out are skipped. A comment already in the bank (same
    /// section and wording) gets its title and labs updated instead of a
    /// second copy.
    @MainActor
    @discardableResult
    public static func apply(_ drafts: [CommentDraft], to course: Course) -> CommentImportResult {
        var result = CommentImportResult()
        for draft in drafts {
            let assignment = LabListReader.assignment(for: draft.labs, in: course)
            if case .problem = assignment {
                result.skipped += 1
                continue
            }
            let allLabs = assignment == .allLabs
            let labs: [Lab] = if case .labs(let ids) = assignment {
                course.orderedLabs.filter { ids.contains($0.persistentModelID) }
            } else {
                []
            }

            if let existing = existingComment(for: draft, in: course) {
                let sameLabs = Set(existing.labs.map(\.persistentModelID)) == Set(labs.map(\.persistentModelID))
                if existing.title == draft.title && existing.appliesToAllLabs == allLabs && sameLabs {
                    result.unchanged += 1
                } else {
                    existing.title = draft.title
                    existing.appliesToAllLabs = allLabs
                    existing.labs = labs
                    result.updated += 1
                }
                continue
            }

            let section = section(named: draft.section.isEmpty ? "General" : draft.section, in: course, result: &result)
            let comment = BankComment(title: draft.title, text: draft.text, appliesToAllLabs: allLabs,
                                      sortOrder: (section.comments.map(\.sortOrder).max() ?? -1) + 1)
            comment.course = course
            comment.section = section
            comment.labs = labs
            course.comments.append(comment)
            result.added += 1
        }
        return result
    }

    @MainActor
    static func section(named name: String, in course: Course, result: inout CommentImportResult) -> CommentSection {
        if let existing = course.commentSections.first(where: { Text.key($0.name) == Text.key(name) }) {
            return existing
        }
        let section = CommentSection(name: name, sortOrder: (course.commentSections.map(\.sortOrder).max() ?? -1) + 1)
        section.course = course
        course.commentSections.append(section)
        result.sectionsAdded.append(name)
        return section
    }
}
