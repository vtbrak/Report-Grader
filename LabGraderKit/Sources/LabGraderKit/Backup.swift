import Foundation
import SwiftData

/// A plain, readable copy of a course's data (everything except the PDFs
/// themselves), saved as JSON for backups.
public struct CourseSnapshot: Codable, Equatable, Sendable {
    public static let currentFormatVersion = 1

    public struct RubricItemSnapshot: Codable, Equatable, Sendable {
        public var text: String
        public var maxPoints: Double
        public var isHeading: Bool
    }

    public struct RubricSectionSnapshot: Codable, Equatable, Sendable {
        public var title: String
        public var items: [RubricItemSnapshot]
    }

    public struct LabSnapshot: Codable, Equatable, Sendable {
        public var name: String
        public var shortName: String
        public var rubric: [RubricSectionSnapshot]
    }

    public struct CommentSnapshot: Codable, Equatable, Sendable {
        public var title: String
        public var text: String
        public var section: String?
        public var appliesToAllLabs: Bool
        public var labs: [String]
        /// Nil in backups made before favorites were added.
        public var isFavorite: Bool?
    }

    public struct ScoreSnapshot: Codable, Equatable, Sendable {
        /// Position of the rubric section and item within the lab's rubric.
        public var sectionIndex: Int
        public var itemIndex: Int
        public var itemText: String
        public var level: String
        public var points: Double
    }

    public struct AnnotationSnapshot: Codable, Equatable, Sendable {
        public var pageIndex: Int
        public var highlightRects: [PageRect]
        public var quotedText: String
        public var text: String
        /// What the grader added under the comment, if anything.
        public var note: String?
        public var bankCommentTitle: String?
        /// True for a comment copied forward from the draft.
        public var copiedFromDraft: Bool?
    }

    public struct SubmissionSnapshot: Codable, Equatable, Sendable {
        public var lab: String
        /// 2 for a resubmission; nil for the first round.
        public var round: Int?
        public var d2lPrefix: String
        public var originalFileName: String
        public var submittedAt: Date?
        public var status: String
        /// True when marked late; nil otherwise and in older backups.
        public var isLate: Bool?
        /// Whether the data file and research tracker came in ("missing",
        /// "handedIn", "handedInAsPDF"); nil when not checked and in older
        /// backups.
        public var dataFile: String?
        public var researchTracker: String?
        public var hasPDF: Bool
        public var scores: [ScoreSnapshot]
        public var annotations: [AnnotationSnapshot]
    }

    public struct StudentSnapshot: Codable, Equatable, Sendable {
        public var firstName: String
        public var lastName: String
        public var orgDefinedID: String
        public var group: String
        public var submissions: [SubmissionSnapshot]
    }

    public var formatVersion: Int
    public var savedAt: Date
    public var name: String
    public var term: String
    public var commentSections: [String]
    public var labs: [LabSnapshot]
    public var comments: [CommentSnapshot]
    public var students: [StudentSnapshot]

    public init(course: Course, savedAt: Date = .now) {
        formatVersion = Self.currentFormatVersion
        self.savedAt = savedAt
        name = course.name
        term = course.term
        commentSections = course.orderedCommentSections.map(\.name)

        let labs = course.orderedLabs
        self.labs = labs.map { lab in
            LabSnapshot(name: lab.name, shortName: lab.shortName, rubric: lab.orderedRubricSections.map { section in
                RubricSectionSnapshot(title: section.title, items: section.orderedItems.map {
                    RubricItemSnapshot(text: $0.text, maxPoints: $0.maxPoints, isHeading: $0.isHeading)
                })
            })
        }

        comments = course.comments
            .sorted { ($0.section?.sortOrder ?? .max, $0.sortOrder, $0.title) < ($1.section?.sortOrder ?? .max, $1.sortOrder, $1.title) }
            .map { comment in
                CommentSnapshot(title: comment.title, text: comment.text, section: comment.section?.name,
                                appliesToAllLabs: comment.appliesToAllLabs,
                                labs: labs.filter { lab in comment.labs.contains { $0.persistentModelID == lab.persistentModelID } }
                                    .map(\.name),
                                isFavorite: comment.isFavorite)
            }

        students = course.orderedStudents.map { student in
            StudentSnapshot(
                firstName: student.firstName, lastName: student.lastName,
                orgDefinedID: student.orgDefinedID, group: student.group,
                submissions: labs.flatMap { lab in
                    [1, 2].compactMap { round in
                        guard let submission = student.submission(for: lab, round: round) else { return nil }
                        return SubmissionSnapshot(lab: lab.name, submission: submission)
                    }
                })
        }
    }
}

extension CourseSnapshot.SubmissionSnapshot {
    init(lab: String, submission: Submission) {
        self.lab = lab
        round = submission.round > 1 ? submission.round : nil
        d2lPrefix = submission.d2lPrefix
        originalFileName = submission.originalFileName
        submittedAt = submission.submittedAt
        status = submission.statusRaw
        isLate = submission.isLate ? true : nil
        dataFile = submission.dataFileRaw.isEmpty ? nil : submission.dataFileRaw
        researchTracker = submission.researchTrackerRaw.isEmpty ? nil : submission.researchTrackerRaw
        hasPDF = submission.hasReport

        var scores: [CourseSnapshot.ScoreSnapshot] = []
        for (sectionIndex, section) in (submission.lab?.orderedRubricSections ?? []).enumerated() {
            for (itemIndex, item) in section.orderedItems.enumerated() {
                guard let score = submission.score(for: item) else { continue }
                scores.append(.init(sectionIndex: sectionIndex, itemIndex: itemIndex, itemText: item.text,
                                    level: score.levelRaw, points: score.points))
            }
        }
        self.scores = scores

        annotations = submission.annotations
            .sorted { ($0.pageIndex, $0.createdAt) < ($1.pageIndex, $1.createdAt) }
            .map {
                .init(pageIndex: $0.pageIndex, highlightRects: $0.highlightRects, quotedText: $0.quotedText,
                      text: $0.text, note: $0.note.isEmpty ? nil : $0.note,
                      bankCommentTitle: $0.bankComment?.title,
                      copiedFromDraft: $0.copiedFrom == nil ? nil : true)
            }
    }
}

/// Saves timestamped JSON backups of a course next to its document, in a
/// "Lab Grader Backups" folder, and keeps only the most recent ones.
public struct BackupService: Sendable {
    public static let folderName = "Lab Grader Backups"

    /// How many backups to keep for each course document.
    public var keepCount: Int
    /// Backups closer together than this are skipped unless forced.
    public var minimumInterval: TimeInterval

    public init(keepCount: Int = 20, minimumInterval: TimeInterval = 10 * 60) {
        self.keepCount = max(1, keepCount)
        self.minimumInterval = minimumInterval
    }

    /// `…/Lab Grader Backups/<document name>/`, beside the course document.
    public static func folder(for documentURL: URL) -> URL {
        documentURL.deletingLastPathComponent()
            .appending(path: folderName, directoryHint: .isDirectory)
            .appending(path: documentURL.deletingPathExtension().lastPathComponent, directoryHint: .isDirectory)
    }

    /// Existing backups for a document, newest first.
    public func backups(for documentURL: URL) -> [URL] {
        let folder = Self.folder(for: documentURL)
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files
            .filter { $0.pathExtension == "json" && Self.date(fromBackupName: $0) != nil }
            .sorted { Self.date(fromBackupName: $0)! > Self.date(fromBackupName: $1)! }
    }

    /// Writes a backup and removes the oldest ones beyond `keepCount`.
    /// Returns nil when skipped because the last backup is too recent.
    @MainActor
    @discardableResult
    public func backUp(_ course: Course, documentURL: URL, now: Date = .now, force: Bool = false) throws -> URL? {
        let existing = backups(for: documentURL)
        if !force, let newest = existing.first.flatMap(Self.date(fromBackupName:)),
           now.timeIntervalSince(newest) < minimumInterval {
            return nil
        }

        let folder = Self.folder(for: documentURL)
        // Only the user's account can read backups: they hold grades.
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(CourseSnapshot(course: course, savedAt: now))

        let baseName = documentURL.deletingPathExtension().lastPathComponent
        let url = folder.appending(path: "\(baseName) \(Self.stampFormatter.string(from: now)).json")
        try data.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)

        for old in backups(for: documentURL).dropFirst(keepCount) {
            try? FileManager.default.removeItem(at: old)
        }
        return url
    }

    /// Reads a backup file.
    public static func load(_ url: URL) throws -> CourseSnapshot {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(CourseSnapshot.self, from: Data(contentsOf: url))
    }

    private static let stampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH-mm-ss"
        return formatter
    }()

    /// Reads the timestamp at the end of a backup's file name.
    static func date(fromBackupName url: URL) -> Date? {
        let name = url.deletingPathExtension().lastPathComponent
        guard name.count >= 19 else { return nil }
        return stampFormatter.date(from: String(name.suffix(19)))
    }
}
