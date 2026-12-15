import Foundation

// MARK: - File names

public enum ExportNames {
    /// Removes characters a file name can't have.
    public static func safe(_ name: String) -> String {
        name.replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A feedback PDF's file name. It keeps the D2L prefix and the name D2L
    /// used for the student:
    /// `2207450-4017958 - Gino Ocotpus - Lab 3 Report - Feedback.pdf`.
    @MainActor
    public static func feedbackFileName(for submission: Submission) -> String {
        let d2lName = D2LFileName.parse(submission.originalFileName)?.studentName
        let studentName = d2lName ?? submission.student?.fullName ?? "Student"
        var labName = submission.lab?.name ?? "Lab"
        if submission.round > 1 { labName += " Resubmission" }
        let parts = [submission.d2lPrefix, studentName, labName, "Feedback.pdf"].filter { !$0.isEmpty }
        return safe(parts.joined(separator: " - "))
    }

    /// A student's rubric workbook: their name, then the name of the rubric
    /// workbook the course was set up from, such as
    /// "Bobcat, Bob 211 - Rubrics 202630.xlsx". Without a workbook name it's
    /// just "Bobcat, Bob.xlsx", the name used before.
    @MainActor
    public static func workbookFileName(for student: Student, workbookName: String) -> String {
        workbookFileName(stem: studentWorkbookStem(student), workbookName: workbookName)
    }

    /// The pattern student workbooks are named by, for describing it:
    /// "Last, First 211 - Rubrics 202630.xlsx".
    public static func workbookFileNamePattern(workbookName: String) -> String {
        workbookFileName(stem: "Last, First", workbookName: workbookName)
    }

    static func workbookFileName(stem: String, workbookName: String) -> String {
        let suffix = Text.clean(((workbookName as NSString).deletingPathExtension))
        return safe(suffix.isEmpty ? stem : "\(stem) \(suffix)") + ".xlsx"
    }

    /// The name student workbooks had before they carried the rubric
    /// workbook's name: "Bobcat, Bob.xlsx".
    @MainActor
    public static func olderWorkbookFileName(for student: Student) -> String {
        safe(studentWorkbookStem(student)) + ".xlsx"
    }

    /// Where a student's workbook is in `folder`. A workbook saved under the
    /// older name is renamed first, so its filled-in tabs carry over instead
    /// of a second copy being started.
    @MainActor
    public static func workbookURL(for student: Student, workbookName: String, in folder: URL) throws -> URL {
        let url = folder.appending(path: workbookFileName(for: student, workbookName: workbookName))
        let older = folder.appending(path: olderWorkbookFileName(for: student))
        let files = FileManager.default
        if older != url, !files.fileExists(atPath: url.path), files.fileExists(atPath: older.path) {
            try files.moveItem(at: older, to: url)
        }
        return url
    }

    /// A student's workbook in `folder`, under its name or the older name,
    /// or nil if there's none. Nothing is renamed.
    @MainActor
    public static func existingWorkbookURL(for student: Student, workbookName: String, in folder: URL) -> URL? {
        [workbookFileName(for: student, workbookName: workbookName), olderWorkbookFileName(for: student)]
            .map { folder.appending(path: $0) }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }

    @MainActor
    private static func studentWorkbookStem(_ student: Student) -> String {
        let name = [student.lastName, student.firstName].filter { !$0.isEmpty }.joined(separator: ", ")
        return name.isEmpty ? "Student" : name
    }

    /// The folder for one lab's feedback PDFs, such as "Lab 1" or "Final":
    /// the lab's folder name for the round. If another lab uses the same
    /// name, the lab's short name is added so their files stay apart.
    @MainActor
    public static func feedbackFolderName(for lab: Lab, round: Int) -> String {
        let name = lab.feedbackFolder(round: round)
        let clashes = (lab.course?.labs ?? []).contains { other in
            other.persistentModelID != lab.persistentModelID
                && other.feedbackFolderNames.contains { $0.localizedCaseInsensitiveCompare(name) == .orderedSame }
        }
        let label = lab.shortName.isEmpty ? lab.name : lab.shortName
        if clashes { return safe("\(name) (\(label)\(round > 1 ? " resubmission" : ""))") }
        // Both rounds of one lab set to the same name.
        if round > 1, lab.feedbackFolder(round: 1).localizedCaseInsensitiveCompare(name) == .orderedSame {
            return safe("\(name) (resubmission)")
        }
        return safe(name)
    }

    /// Where a feedback PDF goes in a lab's feedback folder: in its lab
    /// group's folder ("Group A") when `byGroup`, so each group's files can
    /// be uploaded to that group's D2L assignment. Students without a group
    /// stay in the main folder. A copy left from an earlier export in the
    /// main folder or another group's folder is removed, so no student is
    /// uploaded twice.
    @MainActor
    public static func feedbackURL(for submission: Submission, in folder: URL, byGroup: Bool) throws -> URL {
        let files = FileManager.default
        let name = feedbackFileName(for: submission)
        let group = byGroup ? safe(submission.student?.group ?? "") : ""
        let destination = group.isEmpty ? folder : folder.appending(path: group)
        try files.createDirectory(at: destination, withIntermediateDirectories: true)

        var others = [folder]
        if let contents = try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey]) {
            others += contents.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
        }
        for other in others where other.standardizedFileURL != destination.standardizedFileURL {
            let old = other.appending(path: name)
            if files.fileExists(atPath: old.path) { try files.removeItem(at: old) }
        }
        return destination.appending(path: name)
    }

    /// Numbers the way D2L and Excel read them: "52", "12.5", never "12,5".
    public static func number(_ value: Double) -> String {
        var text = String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), value)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text
    }
}

// MARK: - Gradebook columns

/// Chooses D2L gradebook columns and writes the gradebook CSV.
///
/// D2L's export has one "… Points Grade" column per assignment, such as
/// `SDH - Lab 3 Report - Group A Points Grade <Numeric MaxPoints:68 Category:Lab 3>`.
/// Each lab group has its own column, and Lab 2 has Report and Resubmit
/// columns. Importing a CSV with the same headings puts the scores in.
public enum GradebookExport {
    /// Which column a group's scores go to, for one lab and round.
    public struct Target: Hashable, Sendable {
        public var lab: UUID
        public var round: Int
        /// The lab group, such as "Group A", or "" for students without one.
        public var group: String

        public init(lab: UUID, round: Int, group: String) {
            self.lab = lab
            self.round = round
            self.group = group
        }
    }

    /// Columns that take a numeric grade.
    public static func gradeColumns(in headers: [String]) -> [String] {
        headers.filter { $0.localizedCaseInsensitiveContains("Points Grade") }
    }

    /// The grade columns for written lab reports, such as "SDH - Lab 3
    /// Report - Group A" or "Proposal: Final Report": a column whose name
    /// says Report or Resubmit. Prelab questions, drafts, reflections, peer
    /// reviews, and the other proposal steps are left out.
    public static func reportColumns(in headers: [String]) -> [String] {
        gradeColumns(in: headers).filter { isReportColumn($0) }
    }

    static func isReportColumn(_ header: String) -> Bool {
        let name = header.replacing(/(?i)\s*Points Grade.*$/, with: "").lowercased()
        guard name.contains("report") || name.contains("resubmit") else { return false }
        return !["prelab", "draft", "reflect", "peer review", "subtotal", "formula"].contains { name.contains($0) }
    }

    /// The "MaxPoints:68" in a heading.
    static func maxPoints(in header: String) -> Double? {
        guard let match = header.firstMatch(of: /MaxPoints:\s*(\d+(?:\.\d+)?)/) else { return nil }
        return Double(match.1)
    }

    static func contains(_ header: String, word: String) -> Bool {
        guard !word.isEmpty else { return false }
        let escaped = NSRegularExpression.escapedPattern(for: word)
        return header.range(of: "(?i)(?<![A-Za-z0-9])\(escaped)(?![A-Za-z0-9])", options: .regularExpression) != nil
    }

    /// How well a column fits a lab, or nil if it can't be the lab's column.
    static func fit(_ header: String, shortName: String, maxPoints: Double, round: Int,
                    group: String, groups: [String]) -> Int? {
        let lower = header.lowercased()
        guard lower.contains("points grade"), isReportColumn(header) else { return nil }
        let isResubmit = lower.contains("resubmit")
        if (round > 1) != isResubmit { return nil }
        // A column named for a lab group is only for that group.
        let named = groups.filter { contains(header, word: $0) }
        if !named.isEmpty, !named.contains(group) { return nil }

        var score = 0
        if let max = Self.maxPoints(in: header), maxPoints > 0, abs(max - maxPoints) < 0.001 { score += 4 }
        if contains(header, word: shortName) { score += 3 }
        if named.contains(group) { score += 1 }
        // It must match the lab's points or its short name.
        return score >= 3 ? score : nil
    }

    /// The best column for a lab, round, and group, or nil if none fits.
    public static func suggestedColumn(in headers: [String], shortName: String, maxPoints: Double,
                                       round: Int, group: String, groups: [String]) -> String? {
        var best: (header: String, score: Int)?
        for header in headers {
            guard let score = fit(header, shortName: shortName, maxPoints: maxPoints, round: round,
                                  group: group, groups: groups) else { continue }
            if best == nil || score > best!.score { best = (header, score) }
        }
        return best?.header
    }

    /// Suggested columns for each lab group's students.
    @MainActor
    public static func suggestedColumns(for lab: Lab, round: Int, course: Course) -> [Target: String] {
        let groups = groups(in: course)
        var result: [Target: String] = [:]
        for group in groups + [""] {
            if let header = suggestedColumn(in: course.gradebookColumns, shortName: lab.shortName,
                                            maxPoints: lab.maxPoints, round: round, group: group, groups: groups) {
                result[Target(lab: lab.uid, round: round, group: group)] = header
            }
        }
        return result
    }

    /// The course's lab groups, such as ["Group A", "Group B"].
    @MainActor
    public static func groups(in course: Course) -> [String] {
        Set(course.students.map(\.group).filter { !$0.isEmpty }).sorted()
    }

    /// Whether D2L has a separate assignment for each lab group in this lab
    /// and round, as for Labs 1–3 ("SDH - Lab 3 Report - Group A"), rather
    /// than one for everyone, as for the Independent Project. Goes by the
    /// gradebook's columns: a column named for a group. A course without a
    /// gradebook goes by the lab's name ("Lab 1", "Lab 2", …). Always false
    /// when the students aren't in more than one group.
    @MainActor
    public static func hasGroupAssignments(for lab: Lab, round: Int, course: Course) -> Bool {
        let groups = groups(in: course)
        guard groups.count > 1 else { return false }
        if gradeColumns(in: course.gradebookColumns).isEmpty {
            return [lab.shortName, lab.name].contains { $0.contains(/(?i)\blab\s*\d/) }
        }
        return suggestedColumns(for: lab, round: round, course: course).contains { target, header in
            !target.group.isEmpty && contains(header, word: target.group)
        }
    }

    /// Keeps a gradebook export's grade columns in the course, for the
    /// gradebook CSV, and marks labs that have a Resubmit column as having a
    /// resubmission round. Does nothing for a classlist without grades.
    @MainActor
    public static func remember(headers: [String], in course: Course) {
        let columns = gradeColumns(in: headers)
        guard !columns.isEmpty else { return }
        course.gradebookColumns = headers
        for lab in course.labs where !lab.hasResubmission && hasResubmitColumn(in: columns, shortName: lab.shortName) {
            lab.hasResubmission = true
        }
    }

    /// Whether the gradebook has a Resubmit column for the lab.
    public static func hasResubmitColumn(in headers: [String], shortName: String) -> Bool {
        gradeColumns(in: headers).contains {
            $0.localizedCaseInsensitiveContains("resubmit") && contains($0, word: shortName)
        }
    }

    // MARK: Writing the CSV

    /// One student's line in the CSV.
    public struct Row: Equatable, Sendable {
        public var orgDefinedID: String
        public var lastName: String
        public var firstName: String
        /// Column heading → score.
        public var scores: [String: Double]

        public init(orgDefinedID: String, lastName: String, firstName: String, scores: [String: Double]) {
            self.orgDefinedID = orgDefinedID
            self.lastName = lastName
            self.firstName = firstName
            self.scores = scores
        }
    }

    /// The CSV D2L imports: the student columns, the grade columns in the
    /// order given, and D2L's end-of-line marker. A student's cell in
    /// another group's column is blank, as in D2L's own export.
    public static func csv(columns: [String], rows: [Row]) -> String {
        var lines = [CSV.line(["OrgDefinedId", "Last Name", "First Name"] + columns + ["End-of-Line Indicator"])]
        for row in rows {
            let grades = columns.map { column in row.scores[column].map(ExportNames.number) ?? "" }
            lines.append(CSV.line([row.orgDefinedID, CSV.inert(row.lastName), CSV.inert(row.firstName)] + grades + ["#"]))
        }
        return lines.joined(separator: "\r\n") + "\r\n"
    }

    /// The gradebook CSV for some labs and rounds. `columns` says where each
    /// group's scores go; `include` picks which submissions count (for
    /// example, only reports marked done). Students with nothing to report
    /// are left out.
    @MainActor
    public static func csv(course: Course, targets: [(lab: Lab, round: Int)], columns: [Target: String],
                           include: (Submission) -> Bool) -> (text: String, studentCount: Int) {
        var order: [String] = []
        for (lab, round) in targets {
            for group in groups(in: course) + [""] {
                if let column = columns[Target(lab: lab.uid, round: round, group: group)], !order.contains(column) {
                    order.append(column)
                }
            }
        }
        var rows: [Row] = []
        for student in course.orderedStudents {
            var scores: [String: Double] = [:]
            for (lab, round) in targets {
                guard let submission = student.submission(for: lab, round: round), include(submission),
                      let column = columns[Target(lab: lab.uid, round: round, group: student.group)] else { continue }
                scores[column] = submission.total
            }
            guard !scores.isEmpty else { continue }
            rows.append(Row(orgDefinedID: student.orgDefinedID, lastName: student.lastName,
                            firstName: student.firstName, scores: scores))
        }
        return (csv(columns: order, rows: rows), rows.count)
    }
}

// MARK: - Feedback folder names

extension Lab {
    /// The folder name for a round's feedback PDFs: the one set in Course
    /// Settings ▸ Labs, or the suggested one.
    public func feedbackFolder(round: Int) -> String {
        let setting = (round > 1 ? resubmissionFeedbackFolderSetting : feedbackFolderSetting)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return setting.isEmpty ? suggestedFeedbackFolder(round: round) : setting
    }

    /// "Draft" and "Final" for a lab with a resubmission; otherwise the
    /// short name, with "Proposal" for the independent project proposal.
    public func suggestedFeedbackFolder(round: Int) -> String {
        if round > 1 { return "Final" }
        if hasResubmission { return "Draft" }
        let short = shortName.trimmingCharacters(in: .whitespaces)
        let source = "\(name) \(rubricSheetName)".lowercased()
        if short.caseInsensitiveCompare("IP") == .orderedSame, source.contains("proposal") { return "Proposal" }
        return short.isEmpty ? name : short
    }

    /// The folder names this lab uses: one per round.
    public var feedbackFolderNames: [String] {
        hasResubmission ? [feedbackFolder(round: 1), feedbackFolder(round: 2)] : [feedbackFolder(round: 1)]
    }
}

extension Course {
    /// Folder names used by more than one lab (or by both rounds of one),
    /// to warn about in Course Settings.
    public var sharedFeedbackFolders: [String] {
        var seen: [String: Int] = [:]
        var shown: [String: String] = [:]
        for lab in orderedLabs {
            for name in lab.feedbackFolderNames {
                let key = name.lowercased()
                seen[key, default: 0] += 1
                shown[key] = shown[key] ?? name
            }
        }
        return seen.filter { $0.value > 1 }.keys.compactMap { shown[$0] }.sorted()
    }
}
