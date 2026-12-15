import Foundation
import SwiftData

/// Everything in a course document at one moment. Students' PDFs are kept
/// by ID only; their bytes live once in a `ReportVault`. Undo keeps one of
/// these from before each change and puts it back with `restore(in:)`.
///
/// SwiftData's own undo isn't used: after an autosave, it puts old values
/// back on screen without marking them as changed, so they're never saved,
/// and relationship lists can come back empty. Restoring a state instead
/// makes ordinary changes, which save like any other edit.
public struct CourseState: Equatable, Sendable {
    struct CourseRecord: Equatable, Sendable {
        var name, term: String
    }
    struct LabRecord: Equatable, Sendable {
        var name, shortName: String
        var sortOrder: Int
        var rubricSheetName = ""
        var hasResubmission = false
        var dataFileExpected: Bool?
        var trackerExpected: Bool?
        var feedbackFolder = ""
        var resubmissionFeedbackFolder = ""
        var course: UUID?
    }
    struct SectionRecord: Equatable, Sendable {
        var title: String
        var sortOrder: Int
        var lab: UUID?
    }
    struct ItemRecord: Equatable, Sendable {
        var text: String
        var maxPoints: Double
        var isHeading: Bool
        var sortOrder: Int
        var section: UUID?
    }
    struct CommentSectionRecord: Equatable, Sendable {
        var name: String
        var sortOrder: Int
        var course: UUID?
    }
    struct CommentRecord: Equatable, Sendable {
        var title, text: String
        var appliesToAllLabs: Bool
        var isFavorite: Bool
        var sortOrder: Int
        var createdAt: Date
        var course, section: UUID?
        var labs: Set<UUID>
    }
    struct StudentRecord: Equatable, Sendable {
        var firstName, lastName, orgDefinedID, group: String
        var d2lNames: [String]
        var course: UUID?
    }
    /// The PDF is kept by `reportID`; its bytes are in the `ReportVault`.
    struct SubmissionRecord: Equatable, Sendable {
        var d2lPrefix, originalFileName, statusRaw: String
        var round = 1
        var isLate = false
        var dataFileRaw = ""
        var researchTrackerRaw = ""
        var submittedAt: Date?
        var reportID: UUID?
        var lab, student: UUID?
    }
    struct ScoreRecord: Equatable, Sendable {
        var levelRaw: String
        var points: Double
        var fromFirstRound = false
        var item, submission: UUID?
    }
    /// The file's bytes are in the `ReportVault`, under the file's uid.
    struct FileRecord: Equatable, Sendable {
        var fileName: String
        var submission: UUID?
    }
    struct AnnotationRecord: Equatable, Sendable {
        var pageIndex: Int
        var highlightRects: [PageRect]
        var quotedText, text, note: String
        var rangeLocation, rangeLength: Int
        var pinX, pinY: Double
        var createdAt: Date
        var copiedFrom: UUID?
        var submission, bankComment: UUID?
    }

    /// One student's work on one lab (both rounds, when the lab has a
    /// resubmission): their submissions, with the scores, comments, and
    /// files in them. Scoring and commenting change only this, so Undo
    /// keeps just this part, which stays quick in a large class.
    public struct ReportScope: Hashable, Sendable {
        public var student: UUID
        public var lab: UUID

        public init(student: UUID, lab: UUID) {
            self.student = student
            self.lab = lab
        }

        @MainActor
        public init(student: Student, lab: Lab) {
            self.init(student: student.uid, lab: lab.uid)
        }
    }

    /// The part of the course this state covers, or nil for all of it.
    var scope: ReportScope?

    var courses: [UUID: CourseRecord] = [:]
    var labs: [UUID: LabRecord] = [:]
    var sections: [UUID: SectionRecord] = [:]
    var items: [UUID: ItemRecord] = [:]
    var commentSections: [UUID: CommentSectionRecord] = [:]
    var comments: [UUID: CommentRecord] = [:]
    var students: [UUID: StudentRecord] = [:]
    var submissions: [UUID: SubmissionRecord] = [:]
    var scores: [UUID: ScoreRecord] = [:]
    var annotations: [UUID: AnnotationRecord] = [:]
    var files: [UUID: FileRecord] = [:]

    // MARK: Taking a snapshot

    /// The state of every record in the context, including unsaved changes.
    /// `reports` starts watching each report, so its bytes are kept if a
    /// later change deletes or replaces it.
    @MainActor
    public static func capture(in context: ModelContext, reports: ReportVault? = nil) throws -> CourseState {
        var state = CourseState()
        let all = try AllRecords(context: context)
        for course in all.courses {
            state.courses[course.uid] = CourseRecord(name: course.name, term: course.term)
        }
        for lab in all.labs {
            state.labs[lab.uid] = LabRecord(name: lab.name, shortName: lab.shortName,
                                            sortOrder: lab.sortOrder, rubricSheetName: lab.rubricSheetName,
                                            hasResubmission: lab.hasResubmission,
                                            dataFileExpected: lab.dataFileExpectedSetting,
                                            trackerExpected: lab.trackerExpectedSetting,
                                            feedbackFolder: lab.feedbackFolderSetting,
                                            resubmissionFeedbackFolder: lab.resubmissionFeedbackFolderSetting,
                                            course: lab.course?.uid)
        }
        for section in all.sections {
            state.sections[section.uid] = SectionRecord(title: section.title, sortOrder: section.sortOrder,
                                                        lab: section.lab?.uid)
        }
        for item in all.items {
            state.items[item.uid] = ItemRecord(text: item.text, maxPoints: item.maxPoints, isHeading: item.isHeading,
                                               sortOrder: item.sortOrder, section: item.section?.uid)
        }
        for section in all.commentSections {
            state.commentSections[section.uid] = CommentSectionRecord(name: section.name, sortOrder: section.sortOrder,
                                                                      course: section.course?.uid)
        }
        for comment in all.comments {
            state.comments[comment.uid] = CommentRecord(
                title: comment.title, text: comment.text, appliesToAllLabs: comment.appliesToAllLabs,
                isFavorite: comment.isFavorite, sortOrder: comment.sortOrder, createdAt: comment.createdAt,
                course: comment.course?.uid, section: comment.section?.uid, labs: Set(comment.labs.map(\.uid)))
        }
        for student in all.students {
            state.students[student.uid] = StudentRecord(firstName: student.firstName, lastName: student.lastName,
                                                        orgDefinedID: student.orgDefinedID, group: student.group,
                                                        d2lNames: student.d2lNames, course: student.course?.uid)
        }
        for submission in all.submissions {
            state.add(submission, reports: reports)
        }
        for score in all.scores {
            state.add(score)
        }
        for annotation in all.annotations {
            state.add(annotation)
        }
        for file in all.files {
            state.add(file, reports: reports)
        }
        return state
    }

    /// The state of one student's work on one lab: their submissions for
    /// it, with the scores, comments, and files in them.
    @MainActor
    public static func capture(_ scope: ReportScope, in context: ModelContext,
                               reports: ReportVault? = nil) throws -> CourseState {
        var state = CourseState()
        state.scope = scope
        for submission in try scopedSubmissions(scope, in: context) {
            state.add(submission, reports: reports)
            submission.scores.forEach { state.add($0) }
            submission.annotations.forEach { state.add($0) }
            submission.files.forEach { state.add($0, reports: reports) }
        }
        return state
    }

    @MainActor
    private mutating func add(_ submission: Submission, reports: ReportVault?) {
        submissions[submission.uid] = SubmissionRecord(
            d2lPrefix: submission.d2lPrefix, originalFileName: submission.originalFileName,
            statusRaw: submission.statusRaw, round: submission.round, isLate: submission.isLate,
            dataFileRaw: submission.dataFileRaw, researchTrackerRaw: submission.researchTrackerRaw,
            submittedAt: submission.submittedAt,
            reportID: submission.reportID, lab: submission.lab?.uid, student: submission.student?.uid)
        reports?.watch(submission)
    }

    @MainActor
    private mutating func add(_ score: ItemScore) {
        scores[score.uid] = ScoreRecord(levelRaw: score.levelRaw, points: score.points,
                                        fromFirstRound: score.fromFirstRound,
                                        item: score.item?.uid, submission: score.submission?.uid)
    }

    @MainActor
    private mutating func add(_ annotation: Annotation) {
        annotations[annotation.uid] = AnnotationRecord(
            pageIndex: annotation.pageIndex, highlightRects: annotation.highlightRects,
            quotedText: annotation.quotedText, text: annotation.text, note: annotation.note,
            rangeLocation: annotation.rangeLocation, rangeLength: annotation.rangeLength,
            pinX: annotation.pinX, pinY: annotation.pinY, createdAt: annotation.createdAt,
            copiedFrom: annotation.copiedFrom, submission: annotation.submission?.uid, bankComment: annotation.bankComment?.uid)
    }

    @MainActor
    private mutating func add(_ file: SubmissionFile, reports: ReportVault?) {
        files[file.uid] = FileRecord(fileName: file.fileName, submission: file.submission?.uid)
        reports?.watch(file)
    }

    /// The student's submissions for the lab, found by uid.
    @MainActor
    private static func scopedSubmissions(_ scope: ReportScope, in context: ModelContext) throws -> [Submission] {
        guard let student = try student(scope.student, in: context) else { return [] }
        return student.submissions.filter { $0.lab?.uid == scope.lab }
    }

    // Lookups by uid. A #Predicate needs the model type itself, not the
    // HasUID protocol, so each type gets its own.
    @MainActor
    fileprivate static func student(_ uid: UUID, in context: ModelContext) throws -> Student? {
        var descriptor = FetchDescriptor<Student>(predicate: #Predicate { $0.uid == uid })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    @MainActor
    fileprivate static func lab(_ uid: UUID, in context: ModelContext) throws -> Lab? {
        var descriptor = FetchDescriptor<Lab>(predicate: #Predicate { $0.uid == uid })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    // MARK: Putting a snapshot back

    /// Changes the records in the context to match this state: records that
    /// weren't there are deleted, missing ones are made again with the same
    /// `uid`, and every value and link is set back. Only values that differ
    /// are written. Reports come back from `reports` when it has them.
    @MainActor
    public func restore(in context: ModelContext, reports: ReportVault? = nil) throws {
        var live = try Live(context: context, scope: scope)
        // A state for one student's report covers only their submissions and
        // what's in them; the rest of the course is left as it is.
        let whole = scope == nil

        // 1. Delete records this state doesn't have, children first, after
        //    unlinking them so the lists they're in update right away.
        for (uid, annotation) in live.annotations where annotations[uid] == nil {
            annotation.submission = nil
            annotation.bankComment = nil
            context.delete(annotation)
            live.annotations[uid] = nil
        }
        for (uid, file) in live.files where files[uid] == nil {
            file.submission = nil
            context.delete(file)
            live.files[uid] = nil
        }
        for (uid, score) in live.scores where scores[uid] == nil {
            score.item = nil
            score.submission = nil
            context.delete(score)
            live.scores[uid] = nil
        }
        for (uid, submission) in live.submissions where submissions[uid] == nil {
            submission.lab = nil
            submission.student = nil
            context.delete(submission)
            live.submissions[uid] = nil
        }
        for (uid, item) in live.items where whole && items[uid] == nil {
            item.section = nil
            context.delete(item)
            live.items[uid] = nil
        }
        for (uid, section) in live.sections where whole && sections[uid] == nil {
            section.lab = nil
            context.delete(section)
            live.sections[uid] = nil
        }
        for (uid, comment) in live.comments where whole && comments[uid] == nil {
            comment.labs = []
            comment.section = nil
            comment.course = nil
            context.delete(comment)
            live.comments[uid] = nil
        }
        for (uid, section) in live.commentSections where whole && commentSections[uid] == nil {
            section.course = nil
            context.delete(section)
            live.commentSections[uid] = nil
        }
        for (uid, student) in live.students where whole && students[uid] == nil {
            student.course = nil
            context.delete(student)
            live.students[uid] = nil
        }
        for (uid, lab) in live.labs where whole && labs[uid] == nil {
            lab.course = nil
            context.delete(lab)
            live.labs[uid] = nil
        }

        // 2. Make records that are missing, with their plain values.
        for (uid, record) in courses where live.courses[uid] == nil {
            live.courses[uid] = insert(Course(name: record.name, term: record.term), uid, context)
        }
        for (uid, record) in labs where live.labs[uid] == nil {
            live.labs[uid] = insert(Lab(name: record.name, shortName: record.shortName, sortOrder: record.sortOrder),
                                    uid, context)
        }
        for (uid, record) in sections where live.sections[uid] == nil {
            live.sections[uid] = insert(RubricSection(title: record.title, sortOrder: record.sortOrder), uid, context)
        }
        for (uid, record) in items where live.items[uid] == nil {
            live.items[uid] = insert(RubricItem(text: record.text, maxPoints: record.maxPoints,
                                                isHeading: record.isHeading, sortOrder: record.sortOrder), uid, context)
        }
        for (uid, record) in commentSections where live.commentSections[uid] == nil {
            live.commentSections[uid] = insert(CommentSection(name: record.name, sortOrder: record.sortOrder),
                                               uid, context)
        }
        for (uid, record) in comments where live.comments[uid] == nil {
            live.comments[uid] = insert(BankComment(title: record.title, text: record.text,
                                                    appliesToAllLabs: record.appliesToAllLabs,
                                                    sortOrder: record.sortOrder, createdAt: record.createdAt),
                                        uid, context)
        }
        for (uid, record) in students where live.students[uid] == nil {
            live.students[uid] = insert(Student(firstName: record.firstName, lastName: record.lastName,
                                                orgDefinedID: record.orgDefinedID, group: record.group), uid, context)
        }
        for (uid, record) in submissions where live.submissions[uid] == nil {
            let submission = Submission(d2lPrefix: record.d2lPrefix, originalFileName: record.originalFileName,
                                        submittedAt: record.submittedAt)
            submission.statusRaw = record.statusRaw
            live.submissions[uid] = insert(submission, uid, context)
        }
        for (uid, record) in scores where live.scores[uid] == nil {
            let score = ItemScore(level: .proficient, points: record.points)
            score.levelRaw = record.levelRaw
            live.scores[uid] = insert(score, uid, context)
        }
        for (uid, record) in files where live.files[uid] == nil {
            live.files[uid] = insert(SubmissionFile(fileName: record.fileName, data: reports?.bytes(for: uid)), uid, context)
        }
        for (uid, record) in annotations where live.annotations[uid] == nil {
            live.annotations[uid] = insert(Annotation(pageIndex: record.pageIndex, highlightRects: record.highlightRects,
                                                      quotedText: record.quotedText, text: record.text,
                                                      createdAt: record.createdAt), uid, context)
        }

        // 3. Set values and links back.
        for (uid, record) in courses {
            let course = live.courses[uid]!
            set(course, \.name, record.name)
            set(course, \.term, record.term)
        }
        for (uid, record) in labs {
            let lab = live.labs[uid]!
            set(lab, \.name, record.name)
            set(lab, \.shortName, record.shortName)
            set(lab, \.sortOrder, record.sortOrder)
            set(lab, \.rubricSheetName, record.rubricSheetName)
            set(lab, \.hasResubmission, record.hasResubmission)
            set(lab, \.dataFileExpectedSetting, record.dataFileExpected)
            set(lab, \.trackerExpectedSetting, record.trackerExpected)
            set(lab, \.feedbackFolderSetting, record.feedbackFolder)
            set(lab, \.resubmissionFeedbackFolderSetting, record.resubmissionFeedbackFolder)
            link(lab, \.course, to: record.course.flatMap { live.courses[$0] }, in: \Course.labs)
        }
        for (uid, record) in sections {
            let section = live.sections[uid]!
            set(section, \.title, record.title)
            set(section, \.sortOrder, record.sortOrder)
            link(section, \.lab, to: record.lab.flatMap { live.labs[$0] }, in: \Lab.rubricSections)
        }
        for (uid, record) in items {
            let item = live.items[uid]!
            set(item, \.text, record.text)
            set(item, \.maxPoints, record.maxPoints)
            set(item, \.isHeading, record.isHeading)
            set(item, \.sortOrder, record.sortOrder)
            link(item, \.section, to: record.section.flatMap { live.sections[$0] }, in: \RubricSection.items)
        }
        for (uid, record) in commentSections {
            let section = live.commentSections[uid]!
            set(section, \.name, record.name)
            set(section, \.sortOrder, record.sortOrder)
            link(section, \.course, to: record.course.flatMap { live.courses[$0] }, in: \Course.commentSections)
        }
        for (uid, record) in comments {
            let comment = live.comments[uid]!
            set(comment, \.title, record.title)
            set(comment, \.text, record.text)
            set(comment, \.appliesToAllLabs, record.appliesToAllLabs)
            set(comment, \.isFavorite, record.isFavorite)
            set(comment, \.sortOrder, record.sortOrder)
            set(comment, \.createdAt, record.createdAt)
            link(comment, \.course, to: record.course.flatMap { live.courses[$0] }, in: \Course.comments)
            link(comment, \.section, to: record.section.flatMap { live.commentSections[$0] }, in: \CommentSection.comments)
            if Set(comment.labs.map(\.uid)) != record.labs {
                comment.labs = record.labs.compactMap { live.labs[$0] }
            }
        }
        for (uid, record) in students {
            let student = live.students[uid]!
            set(student, \.firstName, record.firstName)
            set(student, \.lastName, record.lastName)
            set(student, \.orgDefinedID, record.orgDefinedID)
            set(student, \.group, record.group)
            set(student, \.d2lNames, record.d2lNames)
            link(student, \.course, to: record.course.flatMap { live.courses[$0] }, in: \Course.students)
        }
        for (uid, record) in submissions {
            let submission = live.submissions[uid]!
            set(submission, \.d2lPrefix, record.d2lPrefix)
            set(submission, \.originalFileName, record.originalFileName)
            set(submission, \.statusRaw, record.statusRaw)
            set(submission, \.round, record.round)
            set(submission, \.isLate, record.isLate)
            set(submission, \.dataFileRaw, record.dataFileRaw)
            set(submission, \.researchTrackerRaw, record.researchTrackerRaw)
            set(submission, \.submittedAt, record.submittedAt)
            if submission.reportID != record.reportID {
                if let id = record.reportID {
                    if let data = reports?.bytes(for: id) {
                        ReportVault.willReplaceReport(of: submission)
                        submission.pdfData = data
                        submission.reportID = id
                    }
                } else {
                    ReportVault.willReplaceReport(of: submission)
                    submission.pdfData = nil
                    submission.reportID = nil
                }
            }
            link(submission, \.lab, to: record.lab.flatMap { live.labs[$0] }, in: \Lab.submissions)
            link(submission, \.student, to: record.student.flatMap { live.students[$0] }, in: \Student.submissions)
        }
        for (uid, record) in scores {
            let score = live.scores[uid]!
            set(score, \.levelRaw, record.levelRaw)
            set(score, \.points, record.points)
            set(score, \.fromFirstRound, record.fromFirstRound)
            link(score, \.item, to: record.item.flatMap { live.items[$0] }, in: \RubricItem.scores)
            link(score, \.submission, to: record.submission.flatMap { live.submissions[$0] }, in: \Submission.scores)
        }
        for (uid, record) in annotations {
            let annotation = live.annotations[uid]!
            set(annotation, \.pageIndex, record.pageIndex)
            set(annotation, \.highlightRects, record.highlightRects)
            set(annotation, \.quotedText, record.quotedText)
            set(annotation, \.text, record.text)
            set(annotation, \.note, record.note)
            set(annotation, \.rangeLocation, record.rangeLocation)
            set(annotation, \.rangeLength, record.rangeLength)
            set(annotation, \.pinX, record.pinX)
            set(annotation, \.pinY, record.pinY)
            set(annotation, \.createdAt, record.createdAt)
            set(annotation, \.copiedFrom, record.copiedFrom)
            link(annotation, \.submission, to: record.submission.flatMap { live.submissions[$0] }, in: \Submission.annotations)
            link(annotation, \.bankComment, to: record.bankComment.flatMap { live.comments[$0] }, in: \BankComment.annotations)
        }
        for (uid, record) in files {
            let file = live.files[uid]!
            set(file, \.fileName, record.fileName)
            link(file, \.submission, to: record.submission.flatMap { live.submissions[$0] }, in: \Submission.files)
        }
    }

    /// Gives every record its own uid. A file saved before records had
    /// uids gets the same uid on all of them when it's opened, and Undo
    /// needs them to differ. Returns how many were changed.
    @MainActor @discardableResult
    public static func makeIDsUnique(in context: ModelContext) throws -> Int {
        var seen = Set<UUID>()
        var changed = 0
        func check<T: PersistentModel & HasUID>(_ type: T.Type) throws {
            for record in try context.fetch(FetchDescriptor<T>()) where !seen.insert(record.uid).inserted {
                record.uid = UUID()
                seen.insert(record.uid)
                changed += 1
            }
        }
        try check(Course.self)
        try check(Lab.self)
        try check(RubricSection.self)
        try check(RubricItem.self)
        try check(CommentSection.self)
        try check(BankComment.self)
        try check(Student.self)
        try check(Submission.self)
        try check(ItemScore.self)
        try check(Annotation.self)
        try check(SubmissionFile.self)
        return changed
    }

    /// Gives a `reportID` to any report without one (from course files made
    /// before IDs), so `hasReport` can be checked without loading the PDF.
    @MainActor
    @discardableResult
    public static func giveReportsIDs(in context: ModelContext) throws -> Int {
        let missing = try context.fetch(FetchDescriptor<Submission>(predicate: #Predicate { $0.reportID == nil }))
        var given = 0
        for submission in missing where submission.pdfData != nil {
            submission.reportID = UUID()
            given += 1
        }
        return given
    }

    /// Every record in the context, by `uid`.
    @MainActor
    private struct Live {
        var courses: [UUID: Course]
        var labs: [UUID: Lab]
        var sections: [UUID: RubricSection]
        var items: [UUID: RubricItem]
        var commentSections: [UUID: CommentSection]
        var comments: [UUID: BankComment]
        var students: [UUID: Student]
        var submissions: [UUID: Submission]
        var scores: [UUID: ItemScore]
        var annotations: [UUID: Annotation]
        var files: [UUID: SubmissionFile]

        init(context: ModelContext, scope: ReportScope?) throws {
            func fetchAll<T: PersistentModel & HasUID>(_ type: T.Type) throws -> [UUID: T] {
                Dictionary(try context.fetch(FetchDescriptor<T>()).map { ($0.uid, $0) },
                           uniquingKeysWith: { first, _ in first })
            }
            func byUID<T: HasUID>(_ records: [T]) -> [UUID: T] {
                Dictionary(records.map { ($0.uid, $0) }, uniquingKeysWith: { first, _ in first })
            }
            if let scope {
                // Only the student's submissions for the lab, and the records
                // they link to: the student, the lab and its rubric items, and
                // the comment bank.
                let student = try CourseState.student(scope.student, in: context)
                let lab = try CourseState.lab(scope.lab, in: context)
                let submissions = student?.submissions.filter { $0.lab?.uid == scope.lab } ?? []
                courses = [:]
                labs = lab.map { [$0.uid: $0] } ?? [:]
                sections = [:]
                items = byUID(lab?.rubricSections.flatMap(\.items) ?? [])
                commentSections = [:]
                comments = try fetchAll(BankComment.self)
                students = student.map { [$0.uid: $0] } ?? [:]
                self.submissions = byUID(submissions)
                scores = byUID(submissions.flatMap(\.scores))
                annotations = byUID(submissions.flatMap(\.annotations))
                files = byUID(submissions.flatMap(\.files))
                return
            }
            let all = try AllRecords(context: context)
            courses = byUID(all.courses)
            labs = byUID(all.labs)
            sections = byUID(all.sections)
            items = byUID(all.items)
            commentSections = byUID(all.commentSections)
            comments = byUID(all.comments)
            students = byUID(all.students)
            submissions = byUID(all.submissions)
            scores = byUID(all.scores)
            annotations = byUID(all.annotations)
            files = byUID(all.files)
        }
    }
}

/// Every record in the document, found by following links down from the
/// course instead of asking the store for each kind. The records are
/// already in memory while the course is open, so this is many times
/// quicker in a big class.
@MainActor
struct AllRecords {
    var courses: [Course]
    var labs: [Lab] = []
    var sections: [RubricSection] = []
    var items: [RubricItem] = []
    var commentSections: [CommentSection] = []
    var comments: [BankComment] = []
    var students: [Student] = []
    var submissions: [Submission] = []
    var scores: [ItemScore] = []
    var annotations: [Annotation] = []
    var files: [SubmissionFile] = []

    init(context: ModelContext) throws {
        courses = try context.fetch(FetchDescriptor<Course>())
        for course in courses {
            labs += course.labs
            commentSections += course.commentSections
            comments += course.comments
            students += course.students
        }
        for lab in labs { sections += lab.rubricSections }
        for section in sections { items += section.items }
        for student in students { submissions += student.submissions }
        for submission in submissions {
            scores += submission.scores
            annotations += submission.annotations
            files += submission.files
        }
    }
}

extension CourseState {
    /// Reads every record once, a student at a time with pauses between,
    /// so the first whole-course Undo step after a course opens doesn't
    /// stop to load them all from disk at once. Call when a course opens.
    @MainActor
    public static func preload(in context: ModelContext, pause: Duration = .milliseconds(5)) async {
        guard let courses = try? context.fetch(FetchDescriptor<Course>()) else { return }
        for course in courses {
            _ = course.labs.flatMap(\.rubricSections).flatMap(\.items).map(\.uid)
            _ = course.commentSections.map(\.uid)
            _ = course.comments.map { ($0.uid, $0.labs.count) }
            for student in course.students {
                for lab in Set(student.submissions.compactMap { $0.lab?.uid }) {
                    _ = try? capture(ReportScope(student: student.uid, lab: lab), in: context)
                }
                try? await Task.sleep(for: pause)
                if Task.isCancelled { return }
            }
        }
    }
}

// MARK: - Helpers for restoring

/// A record with a lasting `uid`. Every model type has one.
protocol HasUID: AnyObject {
    var uid: UUID { get set }
}

extension Course: HasUID {}
extension Lab: HasUID {}
extension RubricSection: HasUID {}
extension RubricItem: HasUID {}
extension CommentSection: HasUID {}
extension BankComment: HasUID {}
extension Student: HasUID {}
extension Submission: HasUID {}
extension ItemScore: HasUID {}
extension Annotation: HasUID {}
extension SubmissionFile: HasUID {}

@MainActor
private func insert<T: PersistentModel & HasUID>(_ model: T, _ uid: UUID, _ context: ModelContext) -> T {
    context.insert(model)
    model.uid = uid
    return model
}

/// Sets a value only when it differs, so unchanged records aren't marked
/// as edited.
@MainActor
private func set<T: AnyObject, V: Equatable>(_ object: T, _ path: ReferenceWritableKeyPath<T, V>, _ value: V) {
    if object[keyPath: path] != value { object[keyPath: path] = value }
}

/// Points a record at its parent (or at none), and makes sure the parent's
/// list includes it.
@MainActor
private func link<Child: PersistentModel, Parent: PersistentModel>(
    _ child: Child, _ path: ReferenceWritableKeyPath<Child, Parent?>, to parent: Parent?,
    in list: ReferenceWritableKeyPath<Parent, [Child]>
) {
    let current = child[keyPath: path]
    if current?.persistentModelID != parent?.persistentModelID {
        child[keyPath: path] = parent
    }
    if let parent, !parent[keyPath: list].contains(where: { $0.persistentModelID == child.persistentModelID }) {
        parent[keyPath: list].append(child)
    }
}

/// Student reports' PDFs (by `reportID`) and other handed-in files (by
/// uid) that Undo may need to bring back. Snapshots hold only IDs.
///
/// While a report is still in the course, the vault only watches it; its
/// bytes are copied in only when it's replaced (`willReplaceReport`) or
/// deleted (`keepDeleted`, right after the change, before the course is
/// saved). Copying every report up front would load every PDF in the
/// course into memory on the first change to the whole course.
@MainActor
public final class ReportVault {
    /// Bytes of reports and files that have left the course.
    var data: [UUID: Data] = [:]
    private enum Watched {
        case report(Submission)
        case file(SubmissionFile)
    }
    private var watched: [UUID: Watched] = [:]
    private static let all = NSHashTable<ReportVault>.weakObjects()

    public init() { Self.all.add(self) }

    func watch(_ submission: Submission) {
        guard let id = submission.reportID, data[id] == nil else { return }
        watched[id] = .report(submission)
    }

    func watch(_ file: SubmissionFile) {
        guard data[file.uid] == nil else { return }
        watched[file.uid] = .file(file)
    }

    /// The bytes for a report or file: kept, or still in the course.
    func bytes(for id: UUID) -> Data? {
        if let kept = data[id] { return kept }
        switch watched[id] {
        case .report(let submission)?:
            return submission.reportID == id && submission.modelContext != nil ? submission.pdfData : nil
        case .file(let file)?:
            return file.modelContext != nil ? file.data : nil
        case nil:
            return nil
        }
    }

    /// Call before a submission's report is replaced or removed, so every
    /// vault watching it keeps the old bytes.
    /// Undo runs on the main thread only, so elsewhere there's nothing to keep.
    nonisolated static func willReplaceReport(of submission: Submission) {
        guard Thread.isMainThread else { return }
        nonisolated(unsafe) let submission = submission
        MainActor.assumeIsolated { keepReplaced(submission) }
    }

    private static func keepReplaced(_ submission: Submission) {
        guard let id = submission.reportID else { return }
        for vault in all.allObjects {
            guard case .report(let watchedOne)? = vault.watched[id], watchedOne === submission else { continue }
            vault.data[id] = submission.pdfData
            vault.watched[id] = nil
        }
    }

    /// Keeps the bytes of watched reports and files that were just deleted.
    /// Call right after a change: once the course is saved, a deleted
    /// record's bytes can't be read.
    func keepDeleted() {
        for (id, entry) in watched {
            switch entry {
            case .report(let submission):
                if submission.isDeleted {
                    if submission.modelContext != nil, submission.reportID == id { data[id] = submission.pdfData }
                    watched[id] = nil
                } else if submission.reportID != id {
                    watched[id] = nil      // replaced outside Undo's view
                }
            case .file(let file):
                if file.isDeleted {
                    if file.modelContext != nil { data[id] = file.data }
                    watched[id] = nil
                }
            }
        }
    }
}
