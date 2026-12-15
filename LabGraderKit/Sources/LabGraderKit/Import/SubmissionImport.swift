import Foundation
import PDFKit
import SwiftData

/// A D2L download matched against a course's students, ready to import into
/// one lab. Each row can be changed before importing: who the files belong
/// to, which PDF is graded, and whether to replace a report that's already
/// there.
@MainActor
public struct SubmissionImportPlan {
    /// Who a row's files go to.
    public enum Owner: Hashable {
        case student(PersistentIdentifier)
        /// A new student, named as in D2L.
        case newStudent
        /// Not imported.
        case skip
    }

    /// What a row records for the data file or the research tracker.
    public enum HandInChoice: Hashable, Sendable {
        case missing
        /// This file (its D2L file name) is it. It's checked and then left
        /// out of the course.
        case file(String)
        /// Handed in, though not in this download.
        case elsewhere
        /// A resubmission without it: the one handed in with the first
        /// submission still counts.
        case withDraft
    }

    public struct Row: Identifiable {
        public var submission: D2LSubmission
        public var owner: Owner
        /// Whether `owner` was found by name (or a remembered pairing), as
        /// opposed to chosen by hand.
        public var matchedAutomatically: Bool
        /// The PDF to grade (its D2L file name), or nil when there's no
        /// PDF with text.
        public var reportFile: String?
        /// PDFs with no text to highlight, such as scans.
        public var pdfsWithoutText: Set<String>
        /// Whether the student already has a report in this lab, and how
        /// many comments are placed on it.
        public var existingReport: Bool
        public var existingComments: Int
        /// For a student who already has a report: use this one instead.
        public var replaceExisting: Bool
        /// The data file and research tracker, for the files this lab
        /// expects. A lab that doesn't expect one has no entry for it.
        public var handIns: [ExtraFile: HandInChoice] = [:]
        /// For a resubmission: the files the student's first submission
        /// handed in, as marked there.
        public var draftHandIns: [ExtraFile: HandIn] = [:]

        public var id: String { submission.prefix }

        /// More than one PDF could be the report, so the choice should be
        /// checked.
        public var hasReportChoice: Bool { reportCandidates.count > 1 }

        /// PDFs that could be graded: ones with text that aren't the data
        /// file or the tracker.
        public var reportCandidates: [D2LFile] {
            submission.pdfs.filter { !pdfsWithoutText.contains($0.fileName) && !extraFileNames.contains($0.fileName) }
        }

        /// Files marked as the data file or the tracker.
        public var extraFileNames: Set<String> {
            Set(handIns.values.compactMap { if case .file(let name) = $0 { name } else { nil } })
        }

        /// Files kept with the student's other files: everything but the
        /// report, the data file, and the tracker.
        public var keptFiles: [D2LFile] {
            submission.files.filter { $0.fileName != reportFile && !extraFileNames.contains($0.fileName) }
        }

        /// Files that could be marked as the data file or tracker.
        public var extraFileOptions: [D2LFile] {
            submission.files.filter { $0.fileName != reportFile }
        }

        /// What the mark records once imported.
        public func handIn(_ file: ExtraFile) -> HandIn? {
            switch handIns[file] {
            case nil: nil
            case .missing?: .missing
            case .elsewhere?: .handedIn
            case .withDraft?: draftHandIns[file] ?? .handedIn
            case .file(let name)?:
                (name as NSString).pathExtension.lowercased() == "pdf" ? .handedInAsPDF : .handedIn
            }
        }
        public var hasNoReport: Bool { reportFile == nil }
        /// Whether importing this row changes anything.
        public var willImport: Bool { owner != .skip && (!existingReport || replaceExisting) }
    }

    public var rows: [Row]
    /// 1 for first submissions, 2 for resubmissions.
    public var round: Int

    public init(download: D2LDownload, course: Course, lab: Lab, round: Int = 1) {
        self.round = round
        let students = course.students
        let expected = ExtraFile.allCases.filter { lab.expects($0) }
        rows = download.submissions.map { submission in
            let match = Self.student(named: submission.studentName, in: students)
            let withoutText = Set(submission.pdfs.filter { !Self.hasText($0.data) }.map(\.fileName))

            // The data file and tracker. An Excel file wins over a PDF of
            // the same thing.
            var handIns: [ExtraFile: HandInChoice] = [:]
            for kind in expected { handIns[kind] = .missing }
            let found = submission.files
                .sorted { !$0.isPDF && $1.isPDF }
                .compactMap { file in ExtraFileDetector.kind(fileName: file.parts.originalName, data: file.data).map { (file, $0) } }
            for (file, kind) in found where handIns[kind] == .missing {
                handIns[kind] = .file(file.fileName)
            }

            var row = Row(submission: submission,
                          owner: match.map { .student($0.persistentModelID) } ?? .newStudent,
                          matchedAutomatically: match != nil,
                          reportFile: nil,
                          pdfsWithoutText: withoutText,
                          existingReport: false, existingComments: 0,
                          replaceExisting: false,
                          handIns: handIns)
            row.reportFile = Self.biggest(row.reportCandidates)?.fileName
            let existing = match?.submission(for: lab, round: round)
            row.existingReport = existing?.hasReport == true
            row.existingComments = existing?.annotations.count ?? 0
            Self.useDraftHandIns(of: match, in: &row, lab: lab, round: round)
            return row
        }
    }

    /// A resubmission often has only the revised report. A data file or
    /// tracker handed in with the first submission still counts, so one
    /// missing from this download is marked as handed in with the draft.
    static func useDraftHandIns(of student: Student?, in row: inout Row, lab: Lab, round: Int) {
        row.draftHandIns = [:]
        if round > 1, let draft = student?.submission(for: lab, round: 1) {
            for kind in ExtraFile.allCases {
                if let handIn = draft.handIn(kind), handIn.isHandedIn { row.draftHandIns[kind] = handIn }
            }
        }
        for (kind, choice) in row.handIns {
            if choice == .missing, row.draftHandIns[kind] != nil {
                row.handIns[kind] = .withDraft
            } else if choice == .withDraft, row.draftHandIns[kind] == nil {
                row.handIns[kind] = .missing
            }
        }
    }

    /// With several PDFs, start with the biggest: usually the full report
    /// rather than a draft or a figure.
    static func biggest(_ files: [D2LFile]) -> D2LFile? {
        files.max { $0.data.count < $1.data.count }
    }

    /// Marks a row's data file or tracker by hand. A file can be only one of
    /// them, and the report is picked again if it's taken or there wasn't
    /// one.
    public mutating func setHandIn(_ choice: HandInChoice, for file: ExtraFile, ofRow id: String) {
        guard let index = rows.firstIndex(where: { $0.id == id }), rows[index].handIns[file] != nil else { return }
        rows[index].handIns[file] = choice
        if case .file(let name) = choice {
            for other in ExtraFile.allCases where other != file && rows[index].handIns[other] == choice {
                rows[index].handIns[other] = .missing
            }
            if rows[index].reportFile == name { rows[index].reportFile = nil }
        }
        if rows[index].reportFile == nil {
            rows[index].reportFile = Self.biggest(rows[index].reportCandidates)?.fileName
        }
    }

    /// The student a D2L name belongs to: the one whose name matches, or
    /// who was paired with that name before. Nil if none, or if several do.
    public static func student(named name: String, in students: [Student]) -> Student? {
        let key = NameKey.key(name)
        let matches = students.filter { student in
            NameKey.key(first: student.firstName, last: student.lastName) == key
                || student.d2lNames.contains { NameKey.key($0) == key }
        }
        return matches.count == 1 ? matches[0] : nil
    }

    static func hasText(_ data: Data) -> Bool {
        guard let document = PDFDocument(data: data) else { return false }
        return ReportText.hasText(document)
    }

    /// Points a row at a student (or a new student, or none), and updates
    /// what it knows about that student's existing report.
    public mutating func setOwner(_ owner: Owner, ofRow id: String, course: Course, lab: Lab) {
        guard let index = rows.firstIndex(where: { $0.id == id }) else { return }
        rows[index].owner = owner
        rows[index].matchedAutomatically = false
        let existing = student(for: owner, in: course)?.submission(for: lab, round: round)
        rows[index].existingReport = existing?.hasReport == true
        rows[index].existingComments = existing?.annotations.count ?? 0
        rows[index].replaceExisting = false
        Self.useDraftHandIns(of: student(for: owner, in: course), in: &rows[index], lab: lab, round: round)
    }

    public func student(for owner: Owner, in course: Course) -> Student? {
        guard case .student(let id) = owner else { return nil }
        return course.students.first { $0.persistentModelID == id }
    }

    /// Whether a row's student is in a different group from the
    /// assignment's, such as a Group B student in the Group A download.
    public func isInOtherGroup(_ row: Row, group: String?, course: Course) -> Bool {
        guard let group, !group.isEmpty, let student = student(for: row.owner, in: course),
              !student.group.isEmpty else { return false }
        return NameKey.key(student.group) != NameKey.key(group)
    }

    public struct Result: Equatable, Sendable {
        public var imported = 0
        public var replaced = 0
        public var newStudents = 0
        public var skipped = 0
        /// D2L names of students who handed in no PDF with text. Their
        /// files are kept so the report can be converted and added.
        public var withoutReport: [String] = []
        /// D2L names remembered for students paired by hand.
        public var namesRemembered = 0
        /// Students with no data file or no tracker.
        public var missing: [ExtraFile: Int] = [:]
        /// Rubric items scored from the data file and tracker marks.
        public var itemsScored = 0
    }

    /// Imports the rows into the lab. New students get the assignment's
    /// group. Students paired by hand remember their D2L name, so the next
    /// download matches them automatically.
    @discardableResult
    public func apply(to lab: Lab, course: Course, group: String?, context: ModelContext) -> Result {
        var result = Result()
        for row in rows {
            guard row.willImport else {
                result.skipped += 1
                continue
            }
            let student: Student
            switch row.owner {
            case .skip:
                continue
            case .newStudent:
                let name = Self.splitName(row.submission.studentName)
                student = Student(firstName: name.first, lastName: name.last, group: group ?? "")
                context.insert(student)
                student.course = course
                course.students.append(student)
                result.newStudents += 1
            case .student:
                guard let found = self.student(for: row.owner, in: course) else { continue }
                student = found
                let key = NameKey.key(row.submission.studentName)
                if NameKey.key(first: student.firstName, last: student.lastName) != key,
                   !student.d2lNames.contains(where: { NameKey.key($0) == key }) {
                    student.d2lNames.append(row.submission.studentName)
                    result.namesRemembered += 1
                }
            }

            // A new resubmission starts with the first round's scores.
            let submission = student.makeSubmission(for: lab, round: round, context: context)
            if row.existingReport { result.replaced += 1 } else { result.imported += 1 }

            // Comments on a replaced report point at its text, so they go.
            for annotation in submission.annotations {
                context.delete(annotation)
            }
            submission.annotations = []
            for file in submission.files {
                context.delete(file)
            }
            submission.files = []

            submission.d2lPrefix = row.submission.prefix
            submission.submittedAt = row.submission.submittedAt
            let report = row.submission.files.first { $0.fileName == row.reportFile }
            submission.setReport(report?.data, fileName: report?.fileName ?? "")
            if report == nil { result.withoutReport.append(row.submission.studentName) }
            for file in row.keptFiles {
                let kept = SubmissionFile(fileName: file.parts.originalName, data: file.data)
                context.insert(kept)
                kept.submission = submission
                submission.files.append(kept)
            }

            // The data file and tracker are only marked, and their rubric
            // items scored if they aren't yet. Those scores don't count as
            // starting to grade.
            for kind in ExtraFile.allCases {
                guard let handIn = row.handIn(kind) else { continue }
                submission.setHandIn(handIn, for: kind)
                if handIn == .missing { result.missing[kind, default: 0] += 1 }
                if submission.scoreRubricItem(for: kind) { result.itemsScored += 1 }
            }
        }
        return result
    }

    /// "Mary Ann Smith" becomes first "Mary Ann", last "Smith".
    static func splitName(_ name: String) -> (first: String, last: String) {
        let words = name.split(separator: " ").map(String.init)
        guard words.count > 1 else { return (name, "") }
        return (words.dropLast().joined(separator: " "), words.last!)
    }
}

extension Submission {
    /// Grades one of the student's other PDFs instead of the current report.
    /// The current report joins their other files, and comments placed on
    /// it are removed, since they point at its text.
    public func gradeInstead(_ file: SubmissionFile, context: ModelContext) {
        guard file.isPDF, let data = file.data,
              files.contains(where: { $0.persistentModelID == file.persistentModelID }) else { return }
        if let current = pdfData {
            let name = D2LFileName.parse(originalFileName)?.originalName
                ?? (originalFileName.isEmpty ? "Previous report.pdf" : originalFileName)
            let kept = SubmissionFile(fileName: name, data: current)
            context.insert(kept)
            kept.submission = self
            files.append(kept)
        }
        for annotation in annotations { context.delete(annotation) }
        annotations = []
        setReport(data, fileName: file.fileName)
        files.removeAll { $0.persistentModelID == file.persistentModelID }
        context.delete(file)
    }

    /// Takes the report PDF away, with the comments placed on it (they point
    /// at its text). Rubric scores and other files are kept.
    public func removeReport(context: ModelContext) {
        removePlacedComments(context: context)
        setReport(nil, fileName: "")
        if scores.isEmpty { status = .notStarted }
    }

    /// Puts a different PDF in place of the report. Comments placed on the
    /// old one are removed; rubric scores are kept.
    public func replaceReport(with data: Data, fileName: String, context: ModelContext) {
        removePlacedComments(context: context)
        setReport(data, fileName: fileName)
        if d2lPrefix.isEmpty { d2lPrefix = D2LFileName.prefix(of: fileName) }
        if scores.isEmpty { status = .notStarted }
    }

    /// Deletes one of the student's other files.
    public func deleteFile(_ file: SubmissionFile, context: ModelContext) {
        guard files.contains(where: { $0.persistentModelID == file.persistentModelID }) else { return }
        files.removeAll { $0.persistentModelID == file.persistentModelID }
        file.submission = nil
        context.delete(file)
    }

    private func removePlacedComments(context: ModelContext) {
        let placed = annotations
        annotations = []
        for annotation in placed {
            annotation.submission = nil
            context.delete(annotation)
        }
    }
}
