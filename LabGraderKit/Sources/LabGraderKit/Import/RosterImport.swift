import Foundation
import SwiftData

/// A form of a person's name for matching: case, accents, and punctuation
/// don't matter, so "José O'Neil" matches "jose oneil" and "Jose O’Neil".
public enum NameKey {
    public static func key(_ name: String) -> String {
        let folded = name.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        var words: [String] = []
        var word = ""
        for scalar in folded.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) {
                word.unicodeScalars.append(scalar)
            } else if scalar == "'" || scalar == "’" || scalar == "." {
                continue   // O'Neil, St. John: run the letters together
            } else if !word.isEmpty {
                words.append(word)
                word = ""
            }
        }
        if !word.isEmpty { words.append(word) }
        return words.joined(separator: " ")
    }

    /// The key for a student as "First Last".
    public static func key(first: String, last: String) -> String {
        key("\(first) \(last)")
    }
}

/// One student read from a class list, before it's added to the course.
public struct RosterDraft: Equatable, Sendable, Identifiable {
    /// The row in the file (the header is row 1).
    public var row: Int
    public var orgDefinedID: String
    public var lastName: String
    public var firstName: String
    public var group: String

    public var id: Int { row }

    public init(row: Int, orgDefinedID: String, lastName: String, firstName: String, group: String) {
        self.row = row
        self.orgDefinedID = orgDefinedID
        self.lastName = lastName
        self.firstName = firstName
        self.group = group
    }
}

public enum RosterError: Error, Equatable, LocalizedError {
    case missingColumns([String])
    case empty

    public var errorDescription: String? {
        switch self {
        case .missingColumns(let names):
            "The class list needs these columns: \(names.formatted(.list(type: .and))). A D2L gradebook export or classlist has them."
        case .empty:
            "The class list has no students in it."
        }
    }
}

/// Reads the students from a D2L gradebook export or classlist CSV: the
/// `OrgDefinedId`, `Last Name`, and `First Name` columns, and a group column
/// such as `Alternating Lab Groups` if there is one. Grade columns and any
/// other columns are ignored.
public enum RosterReader {
    public static func students(fromCSV rows: [[String]]) throws -> [RosterDraft] {
        guard let header = rows.first else { throw RosterError.empty }
        let names = header.map { Text.key($0) }
        func column(_ candidates: [String]) -> Int? {
            candidates.lazy.compactMap { names.firstIndex(of: $0) }.first
        }
        let idColumn = column(["orgdefinedid", "org defined id", "orgdefined id"])
        let lastColumn = column(["last name", "lastname", "surname"])
        let firstColumn = column(["first name", "firstname", "given name"])
        let groupColumn = column(["alternating lab groups", "lab group", "group"])
            ?? names.firstIndex { $0.contains("group") && !$0.contains("points grade") && !$0.contains("grade <") }

        var missing: [String] = []
        if lastColumn == nil { missing.append("Last Name") }
        if firstColumn == nil { missing.append("First Name") }
        guard missing.isEmpty, let lastColumn, let firstColumn else { throw RosterError.missingColumns(missing) }

        func value(_ row: [String], _ column: Int?) -> String {
            guard let column, column < row.count else { return "" }
            return Text.clean(row[column])
        }
        var drafts: [RosterDraft] = []
        for (offset, row) in rows.dropFirst().enumerated() {
            let last = value(row, lastColumn)
            let first = value(row, firstColumn)
            guard !last.isEmpty || !first.isEmpty else { continue }
            drafts.append(RosterDraft(row: offset + 2, orgDefinedID: value(row, idColumn), lastName: last,
                                      firstName: first, group: value(row, groupColumn)))
        }
        guard !drafts.isEmpty else { throw RosterError.empty }
        return drafts
    }
}

/// What importing a class list would do to each row.
public enum RosterChange: Equatable, Sendable {
    /// A student who isn't in the course yet.
    case add
    /// A student already in the course whose details differ. Lists what
    /// changes, such as "group" or "OrgDefinedId".
    case update([String])
    case unchanged
}

/// A class list matched against a course's students.
@MainActor
public struct RosterPlan {
    public struct Row: Identifiable {
        public var draft: RosterDraft
        public var student: Student?
        public var change: RosterChange
        public var id: Int { draft.row }
    }

    public var rows: [Row]

    /// Students in the course but not in the file. They're left alone.
    public var notInFile: [Student]

    /// Matches each row to a student: by OrgDefinedId when both have one,
    /// otherwise by name.
    public init(drafts: [RosterDraft], course: Course) {
        var unclaimed = course.students
        var rows: [Row] = []
        for draft in drafts {
            let id = draft.orgDefinedID
            let nameKey = NameKey.key(first: draft.firstName, last: draft.lastName)
            let index = unclaimed.firstIndex { !id.isEmpty && $0.orgDefinedID == id }
                ?? unclaimed.firstIndex { NameKey.key(first: $0.firstName, last: $0.lastName) == nameKey }
            guard let index else {
                rows.append(Row(draft: draft, student: nil, change: .add))
                continue
            }
            let student = unclaimed.remove(at: index)
            var changes: [String] = []
            if student.firstName != draft.firstName || student.lastName != draft.lastName { changes.append("name") }
            if !draft.group.isEmpty, student.group != draft.group { changes.append("group") }
            if !id.isEmpty, student.orgDefinedID != id { changes.append("OrgDefinedId") }
            rows.append(Row(draft: draft, student: student, change: changes.isEmpty ? .unchanged : .update(changes)))
        }
        self.rows = rows
        notInFile = unclaimed.sorted(by: Student.displayOrder)
    }

    public struct Result: Equatable, Sendable {
        public var added = 0
        public var updated = 0
        public var unchanged = 0
    }

    /// Adds and updates students. Nobody is removed, and a blank group or
    /// OrgDefinedId in the file doesn't erase one already set.
    @discardableResult
    public func apply(to course: Course, context: ModelContext) -> Result {
        var result = Result()
        for row in rows {
            let draft = row.draft
            switch row.change {
            case .unchanged:
                result.unchanged += 1
            case .add:
                let student = Student(firstName: draft.firstName, lastName: draft.lastName,
                                      orgDefinedID: draft.orgDefinedID, group: draft.group)
                context.insert(student)
                student.course = course
                course.students.append(student)
                result.added += 1
            case .update:
                guard let student = row.student else { continue }
                if student.firstName != draft.firstName { student.firstName = draft.firstName }
                if student.lastName != draft.lastName { student.lastName = draft.lastName }
                if !draft.group.isEmpty, student.group != draft.group { student.group = draft.group }
                if !draft.orgDefinedID.isEmpty, student.orgDefinedID != draft.orgDefinedID {
                    student.orgDefinedID = draft.orgDefinedID
                }
                result.updated += 1
            }
        }
        return result
    }
}
