import Foundation
import SwiftData

// MARK: - Course

/// A course document holds everything for one class section: its labs,
/// rubrics, comment bank, students, and grading work.
@Model
public final class Course {
    /// Stays the same for the life of the record; Undo uses it to find
    /// records again after they're deleted and remade.
    public var uid: UUID = UUID()
    public var name: String
    public var term: String
    public var createdAt: Date

    @Relationship(deleteRule: .cascade, inverse: \Lab.course)
    public var labs: [Lab] = []

    @Relationship(deleteRule: .cascade, inverse: \Student.course)
    public var students: [Student] = []

    @Relationship(deleteRule: .cascade, inverse: \CommentSection.course)
    public var commentSections: [CommentSection] = []

    @Relationship(deleteRule: .cascade, inverse: \BankComment.course)
    public var comments: [BankComment] = []

    /// A copy of the Excel workbook the rubrics were imported from. Each
    /// student's rubric workbook starts as a copy of it.
    @Attribute(.externalStorage) public var rubricWorkbook: Data?
    /// The workbook's file name, such as "211 - Rubrics 202630.xlsx".
    public var rubricWorkbookName: String = ""
    /// The folder (a path) where each student's rubric workbook is kept.
    /// Chosen at the first export and used again after that.
    public var studentWorkbookFolder: String = ""
    /// The folder (a path) the D2L ZIP and gradebook CSV were last saved to.
    public var exportFolder: String = ""
    /// The column headings of the D2L gradebook export the class list came
    /// from, so the gradebook CSV can use the same columns.
    public var gradebookColumns: [String] = []

    public init(name: String, term: String = "", createdAt: Date = .now) {
        self.name = name
        self.term = term
        self.createdAt = createdAt
    }

    /// Labs in the order the instructor arranged them.
    public var orderedLabs: [Lab] { labs.sorted(by: Lab.displayOrder) }

    /// Students sorted by last name, then first name.
    public var orderedStudents: [Student] {
        // Read each name once: reading a record's property costs far more
        // than comparing two strings, and a sort compares each many times.
        students.map { (student: $0, last: $0.lastName, first: $0.firstName) }
            .sorted { a, b in
                let last = a.last.localizedStandardCompare(b.last)
                if last != .orderedSame { return last == .orderedAscending }
                return a.first.localizedStandardCompare(b.first) == .orderedAscending
            }
            .map(\.student)
    }

    /// Report sections (Introduction, Methods, …) in display order.
    public var orderedCommentSections: [CommentSection] {
        commentSections.sorted { $0.sortOrder < $1.sortOrder }
    }

    /// The next free sort position for a new lab.
    public var nextLabSortOrder: Int { (labs.map(\.sortOrder).max() ?? -1) + 1 }
}

// MARK: - Lab

/// One graded report assignment, such as "Lab 3" or the Independent Project.
@Model
public final class Lab {
    /// Stays the same for the life of the record; Undo uses it to find
    /// records again after they're deleted and remade.
    public var uid: UUID = UUID()
    public var name: String
    /// The short name used in the comment list's "Lab Report" column,
    /// for example "Lab 3" or "IP".
    public var shortName: String
    public var sortOrder: Int
    public var course: Course?
    /// The rubric workbook tab this lab's rubric came from, such as
    /// "Rubric - Lab 3 full". Empty for a rubric made in the app.
    public var rubricSheetName: String = ""
    /// Whether students can resubmit this lab for a second grade (Lab 2).
    /// The resubmission has its own scores and comments.
    public var hasResubmission: Bool = false
    /// Whether reports in this lab come with a data file (an Excel sheet).
    /// Nil means yes. See `expectsDataFile`.
    public var dataFileExpectedSetting: Bool?
    /// Whether reports in this lab come with a research tracker. Nil means
    /// yes when the lab's rubric has an item for it. See
    /// `expectsResearchTracker`.
    public var trackerExpectedSetting: Bool?
    /// The folder export puts this lab's feedback PDFs in, such as "Lab 1"
    /// or "Draft". Empty means the suggested name; see `feedbackFolder(round:)`.
    public var feedbackFolderSetting: String = ""
    /// The same for the resubmission round, such as "Final".
    public var resubmissionFeedbackFolderSetting: String = ""

    @Relationship(deleteRule: .cascade, inverse: \RubricSection.lab)
    public var rubricSections: [RubricSection] = []

    @Relationship(deleteRule: .cascade, inverse: \Submission.lab)
    public var submissions: [Submission] = []

    /// Comments from the bank that this lab uses. A comment can belong to
    /// several labs.
    @Relationship(deleteRule: .nullify, inverse: \BankComment.labs)
    public var comments: [BankComment] = []

    public init(name: String, shortName: String = "", sortOrder: Int = 0) {
        self.name = name
        self.shortName = shortName
        self.sortOrder = sortOrder
    }

    public var orderedRubricSections: [RubricSection] {
        rubricSections.sorted { $0.sortOrder < $1.sortOrder }
    }

    /// The most points a report can earn: the sum of every scored item.
    public var maxPoints: Double { rubricSections.reduce(0) { $0 + $1.maxPoints } }

    /// How many students have something in this lab that deleting it would
    /// lose: a report, a score, or a placed comment.
    public var studentsWithWork: Int {
        Set(submissions.filter(\.hasWork).compactMap { $0.student?.uid }).count
    }

    /// Whether any student's report file is stored in this lab. Undo doesn't
    /// keep report files, so deleting the lab loses them for good.
    public var hasReportFiles: Bool { submissions.contains { $0.hasReport } }

    static func displayOrder(_ a: Lab, _ b: Lab) -> Bool {
        if a.sortOrder != b.sortOrder { return a.sortOrder < b.sortOrder }
        return a.name.localizedStandardCompare(b.name) == .orderedAscending
    }
}

// MARK: - Rubric

/// A block of a rubric, such as "Methods elements", ending in a subtotal.
@Model
public final class RubricSection {
    /// Stays the same for the life of the record; Undo uses it to find
    /// records again after they're deleted and remade.
    public var uid: UUID = UUID()
    public var title: String
    public var sortOrder: Int
    public var lab: Lab?

    @Relationship(deleteRule: .cascade, inverse: \RubricItem.section)
    public var items: [RubricItem] = []

    public init(title: String, sortOrder: Int = 0) {
        self.title = title
        self.sortOrder = sortOrder
    }

    public var orderedItems: [RubricItem] { items.sorted { $0.sortOrder < $1.sortOrder } }

    /// The most points this section can earn.
    public var maxPoints: Double {
        items.filter(\.isScored).reduce(0) { $0 + $1.maxPoints }
    }
}

/// One line of a rubric. A line is either an item you score or a label
/// (such as "Methods content") that groups the items under it.
@Model
public final class RubricItem {
    /// Stays the same for the life of the record; Undo uses it to find
    /// records again after they're deleted and remade.
    public var uid: UUID = UUID()
    public var text: String
    public var maxPoints: Double
    /// True for a label line that isn't scored.
    public var isHeading: Bool
    public var sortOrder: Int
    public var section: RubricSection?

    @Relationship(deleteRule: .cascade, inverse: \ItemScore.item)
    public var scores: [ItemScore] = []

    public init(text: String, maxPoints: Double = 0, isHeading: Bool = false, sortOrder: Int = 0) {
        self.text = text
        self.maxPoints = maxPoints
        self.isHeading = isHeading
        self.sortOrder = sortOrder
    }

    /// Items worth points get the three-level buttons.
    public var isScored: Bool { !isHeading && maxPoints > 0 }

    /// Items worth 0 points (such as the AI statement) are done / not done
    /// checks that never change the score.
    public var isCheckOnly: Bool { !isHeading && maxPoints == 0 }
}

// MARK: - Comment bank

/// A part of a lab report that comments are grouped under, such as
/// "Introduction" or "Methods".
@Model
public final class CommentSection {
    /// Stays the same for the life of the record; Undo uses it to find
    /// records again after they're deleted and remade.
    public var uid: UUID = UUID()
    public var name: String
    public var sortOrder: Int
    public var course: Course?

    @Relationship(deleteRule: .nullify, inverse: \BankComment.section)
    public var comments: [BankComment] = []

    public init(name: String, sortOrder: Int = 0) {
        self.name = name
        self.sortOrder = sortOrder
    }

    /// The section's comments in the order they're shown.
    public var orderedComments: [BankComment] {
        comments.sorted { ($0.sortOrder, $0.createdAt) < ($1.sortOrder, $1.createdAt) }
    }
}

/// A pre-written comment that can be dragged onto a report.
@Model
public final class BankComment {
    /// Stays the same for the life of the record; Undo uses it to find
    /// records again after they're deleted and remade.
    public var uid: UUID = UUID()
    /// A short name shown in the sidebar, such as "Add axis label".
    public var title: String
    /// The full text the student sees.
    public var text: String
    /// When true, every lab shows this comment, including labs added later.
    public var appliesToAllLabs: Bool
    /// Starred comments are listed again in a Favorites group at the top of
    /// the sidebar. Added in version 2 of the layout.
    public var isFavorite: Bool = false
    public var sortOrder: Int
    public var createdAt: Date
    public var course: Course?
    public var section: CommentSection?
    public var labs: [Lab] = []

    @Relationship(deleteRule: .nullify, inverse: \Annotation.bankComment)
    public var annotations: [Annotation] = []

    public init(title: String, text: String, appliesToAllLabs: Bool = false,
                sortOrder: Int = 0, createdAt: Date = .now) {
        self.title = title
        self.text = text
        self.appliesToAllLabs = appliesToAllLabs
        self.sortOrder = sortOrder
        self.createdAt = createdAt
    }

    /// Whether this comment shows up while grading the given lab.
    public func isAvailable(in lab: Lab) -> Bool {
        appliesToAllLabs || labs.contains { $0.persistentModelID == lab.persistentModelID }
    }
}

// MARK: - Students and submissions

@Model
public final class Student {
    /// Stays the same for the life of the record; Undo uses it to find
    /// records again after they're deleted and remade.
    public var uid: UUID = UUID()
    public var firstName: String
    public var lastName: String
    /// The D2L gradebook's `OrgDefinedId`, used for the gradebook export.
    public var orgDefinedID: String
    /// The D2L "Alternating Lab Groups" value, such as "Group A".
    public var group: String
    /// Names D2L used for this student that don't match their name here
    /// (a nickname, say), paired by hand once and remembered.
    public var d2lNames: [String] = []
    public var course: Course?

    @Relationship(deleteRule: .cascade, inverse: \Submission.student)
    public var submissions: [Submission] = []

    public init(firstName: String, lastName: String, orgDefinedID: String = "", group: String = "") {
        self.firstName = firstName
        self.lastName = lastName
        self.orgDefinedID = orgDefinedID
        self.group = group
    }

    public var fullName: String {
        [firstName, lastName].filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// Up to two letters for the sidebar's name badge.
    public var initials: String {
        let letters = [firstName, lastName].compactMap { $0.trimmingCharacters(in: .whitespaces).first }
        return letters.isEmpty ? "?" : String(letters).uppercased()
    }

    /// The student's submission for a lab: the first round (1) or the
    /// resubmission (2).
    public func submission(for lab: Lab, round: Int = 1) -> Submission? {
        submissions.first { $0.lab?.persistentModelID == lab.persistentModelID && $0.round == round }
    }

    static func displayOrder(_ a: Student, _ b: Student) -> Bool {
        let last = a.lastName.localizedStandardCompare(b.lastName)
        if last != .orderedSame { return last == .orderedAscending }
        return a.firstName.localizedStandardCompare(b.firstName) == .orderedAscending
    }
}

public enum GradingStatus: String, Codable, CaseIterable, Sendable {
    case notStarted, inProgress, done
}

/// One student's report for one lab, with the grading done on it.
@Model
public final class Submission {
    /// Stays the same for the life of the record; Undo uses it to find
    /// records again after they're deleted and remade.
    public var uid: UUID = UUID()
    public var lab: Lab?
    public var student: Student?
    /// The leading "number-number" from the D2L file name. Exported files
    /// keep it so D2L can match feedback to the student.
    public var d2lPrefix: String
    public var originalFileName: String
    public var submittedAt: Date?
    /// A copy of the student's PDF, stored inside the course document.
    /// Set it with `setReport(_:fileName:)`, so `reportID` changes with it.
    @Attribute(.externalStorage) public var pdfData: Data?
    /// Changes whenever a different PDF is stored. Undo uses it to tell
    /// reports apart without reading them.
    public var reportID: UUID?
    public var statusRaw: String
    /// 1 for the first submission, 2 for a resubmission.
    public var round: Int = 1
    /// Handed in late: the total loses `Scoring.latePenalty` points.
    public var isLate: Bool = false
    /// Whether the data file came with the report: a `HandIn` raw value, or
    /// "" when it wasn't checked. See `handIn(_:)`.
    public var dataFileRaw: String = ""
    /// The same for the research tracker.
    public var researchTrackerRaw: String = ""

    @Relationship(deleteRule: .cascade, inverse: \ItemScore.submission)
    public var scores: [ItemScore] = []

    @Relationship(deleteRule: .cascade, inverse: \Annotation.submission)
    public var annotations: [Annotation] = []

    /// The other files the student handed in: a second PDF that isn't the
    /// one being graded, and attachments such as data spreadsheets.
    @Relationship(deleteRule: .cascade, inverse: \SubmissionFile.submission)
    public var files: [SubmissionFile] = []

    public init(d2lPrefix: String = "", originalFileName: String = "", submittedAt: Date? = nil,
                pdfData: Data? = nil, status: GradingStatus = .notStarted) {
        self.d2lPrefix = d2lPrefix
        self.originalFileName = originalFileName
        self.submittedAt = submittedAt
        self.pdfData = pdfData
        self.reportID = pdfData == nil ? nil : UUID()
        self.statusRaw = status.rawValue
    }

    /// Stores a student's PDF (or removes it, with nil).
    public func setReport(_ data: Data?, fileName: String) {
        ReportVault.willReplaceReport(of: self)
        pdfData = data
        reportID = data == nil ? nil : UUID()
        originalFileName = fileName
    }

    /// Whether there's anything here to lose: a report, a score, or a
    /// placed comment.
    public var hasWork: Bool { hasReport || !scores.isEmpty || !annotations.isEmpty }

    /// Whether there's a report PDF, without loading it (a report always
    /// has a `reportID`; see `CourseState.giveReportsIDs`).
    public var hasReport: Bool { reportID != nil }

    public var status: GradingStatus {
        get { GradingStatus(rawValue: statusRaw) ?? .notStarted }
        set { statusRaw = newValue.rawValue }
    }

    public func score(for item: RubricItem) -> ItemScore? {
        scores.first { $0.item?.persistentModelID == item.persistentModelID }
    }

    /// Other files, by name.
    public var orderedFiles: [SubmissionFile] {
        files.sorted { $0.fileName.localizedStandardCompare($1.fileName) == .orderedAscending }
    }
}

/// A file a student handed in that isn't the report being graded. It's kept
/// so it can be opened, or (for a PDF) graded instead.
@Model
public final class SubmissionFile {
    /// Stays the same for the life of the record; Undo uses it to find
    /// records again after they're deleted and remade, and to keep the
    /// file's bytes while it's deleted.
    public var uid: UUID = UUID()
    /// The file's name as the student named it, without D2L's prefix.
    public var fileName: String
    @Attribute(.externalStorage) public var data: Data?
    public var submission: Submission?

    public init(fileName: String, data: Data?) {
        self.fileName = fileName
        self.data = data
    }

    public var isPDF: Bool { (fileName as NSString).pathExtension.lowercased() == "pdf" }
}

/// The level and points given to one rubric item for one submission.
@Model
public final class ItemScore {
    /// Stays the same for the life of the record; Undo uses it to find
    /// records again after they're deleted and remade.
    public var uid: UUID = UUID()
    public var item: RubricItem?
    public var submission: Submission?
    public var levelRaw: String
    public var points: Double
    /// Copied from the first submission when the resubmission was started,
    /// and not set again since. Setting the score clears it.
    public var fromFirstRound: Bool = false

    public init(level: RubricLevel, points: Double) {
        self.levelRaw = level.rawValue
        self.points = points
    }

    public var level: RubricLevel? { RubricLevel(rawValue: levelRaw) }
}

/// A rectangle on a PDF page, in PDF page coordinates.
public struct PageRect: Codable, Hashable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

/// A comment placed on a student's report, with the text it highlights.
@Model
public final class Annotation {
    /// Stays the same for the life of the record; Undo uses it to find
    /// records again after they're deleted and remade.
    public var uid: UUID = UUID()
    public var pageIndex: Int
    /// The highlighted areas, one per line of text. Empty for a pinned
    /// comment on blank space.
    public var highlightRects: [PageRect]
    /// The highlighted words, kept so a comment can be found again.
    public var quotedText: String
    /// The text shown to the student. Starts as the bank comment's text and
    /// can be edited for this student only.
    public var text: String
    /// More the grader wrote for this student under the comment, shown
    /// below the comment's text. Empty for none.
    public var note: String = ""
    /// The highlighted characters in the page's text (`PDFPage.string`).
    /// A location of -1 means a pinned comment.
    public var rangeLocation: Int = -1
    public var rangeLength: Int = 0
    /// Where a pinned comment's pin sits, in page coordinates.
    public var pinX: Double = 0
    public var pinY: Double = 0
    public var createdAt: Date
    /// For a comment copied from the draft onto the resubmission: the uid
    /// of the draft comment it came from. Nil for one placed by hand.
    public var copiedFrom: UUID?
    public var submission: Submission?
    public var bankComment: BankComment?

    public init(pageIndex: Int, highlightRects: [PageRect] = [], quotedText: String = "",
                text: String, createdAt: Date = .now) {
        self.pageIndex = pageIndex
        self.highlightRects = highlightRects
        self.quotedText = quotedText
        self.text = text
        self.createdAt = createdAt
    }

    /// The highlighted characters, or nil for a pinned comment.
    public var textRange: NSRange? {
        get { rangeLocation < 0 ? nil : NSRange(location: rangeLocation, length: rangeLength) }
        set {
            rangeLocation = newValue?.location ?? -1
            rangeLength = newValue?.length ?? 0
        }
    }

    public var isPinned: Bool { textRange == nil }

    public var pin: CGPoint {
        get { CGPoint(x: pinX, y: pinY) }
        set {
            pinX = newValue.x
            pinY = newValue.y
        }
    }

    /// Whether the text was changed for this student, so it no longer
    /// matches the bank comment.
    public var isEdited: Bool { bankComment.map { $0.text != text } ?? false }
}
