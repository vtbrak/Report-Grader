import Foundation

/// Reads the parts of a D2L submission file name:
/// `2207450-4017958 - Gino Ocotpus - Nov 17, 2026 849 PM - LAB 3 - Final Report.pdf`
/// is the prefix, the student's name, when it was handed in, and the
/// student's own file name.
public enum D2LFileName {
    public struct Parts: Equatable, Sendable {
        /// The leading "number-number". D2L uses it to match feedback to
        /// the student, so exported files keep it.
        public var prefix: String
        public var studentName: String
        public var submittedAt: Date?
        /// The file's name as the student named it, with its extension.
        public var originalName: String
    }

    /// The leading "number-number", or "" if the name doesn't have one.
    public static func prefix(of fileName: String) -> String {
        guard let match = fileName.firstMatch(of: #/^(\d+-\d+) - /#) else { return "" }
        return String(match.1)
    }

    /// The parts of a D2L file name, or nil for a name D2L didn't make.
    public static func parse(_ fileName: String) -> Parts? {
        let pattern = #/^(\d+-\d+) - (.+?) - ([A-Z][a-z]{2} \d{1,2}, \d{4} \d{3,4} [AP]M) - (.+)$/#
        guard let match = fileName.firstMatch(of: pattern) else { return nil }
        return Parts(prefix: String(match.1), studentName: String(match.2),
                     submittedAt: date(String(match.3)), originalName: String(match.4))
    }

    /// Reads D2L's "Nov 17, 2026 849 PM" (the time has no colon).
    static func date(_ text: String) -> Date? {
        guard let match = text.firstMatch(of: #/^(.+ \d{4}) (\d{1,2})(\d{2}) ([AP]M)$/#) else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "MMM d, yyyy h:mm a"
        return formatter.date(from: "\(match.1) \(match.2):\(match.3) \(match.4)")
    }
}

/// One file from a D2L submissions download.
public struct D2LFile: Sendable, Identifiable {
    public var parts: D2LFileName.Parts
    /// The whole file name, as D2L named it.
    public var fileName: String
    public var data: Data

    public var id: String { fileName }
    public var isPDF: Bool { (parts.originalName as NSString).pathExtension.lowercased() == "pdf" }
}

/// One student's files from a D2L download: everything with the same prefix.
public struct D2LSubmission: Sendable, Identifiable {
    public var prefix: String
    /// The student's name as D2L has it.
    public var studentName: String
    public var submittedAt: Date?
    public var files: [D2LFile]

    public var id: String { prefix }
    public var pdfs: [D2LFile] { files.filter(\.isPDF) }
}

/// A D2L submissions download: the folder D2L's ZIP unpacks to, or the ZIP
/// itself.
public struct D2LDownload: Sendable {
    /// The assignment's name, from the download's name, such as
    /// "A SDH - Lab 3 Report Final".
    public var assignmentName: String
    public var submissions: [D2LSubmission]
    /// Files whose names D2L didn't make (D2L's own `index.html` is left out).
    public var otherFiles: [String]

    public init(url: URL) throws {
        let isFolder = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
        var entries: [(name: String, data: Data)] = []
        if isFolder {
            let names = try FileManager.default.contentsOfDirectory(atPath: url.path)
            for name in names.sorted() where !name.hasPrefix(".") {
                let file = url.appending(path: name)
                guard (try? file.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { continue }
                entries.append((name, try Data(contentsOf: file)))
            }
        } else {
            let zip = try ZipArchive(url: url)
            for entry in zip.entries where !entry.isDirectory {
                let name = (entry.path as NSString).lastPathComponent
                guard !name.hasPrefix("."), !entry.path.hasPrefix("__MACOSX") else { continue }
                entries.append((name, try zip.contents(of: entry)))
            }
        }
        self.init(name: url.deletingPathExtension().lastPathComponent, entries: entries)
    }

    public init(name: String, entries: [(name: String, data: Data)]) {
        assignmentName = Self.assignmentName(fromDownloadName: name)
        var byPrefix: [String: D2LSubmission] = [:]
        var order: [String] = []
        var others: [String] = []
        for entry in entries {
            guard let parts = D2LFileName.parse(entry.name) else {
                if entry.name.lowercased() != "index.html" { others.append(entry.name) }
                continue
            }
            let file = D2LFile(parts: parts, fileName: entry.name, data: entry.data)
            if byPrefix[parts.prefix] == nil {
                order.append(parts.prefix)
                byPrefix[parts.prefix] = D2LSubmission(prefix: parts.prefix, studentName: parts.studentName,
                                                       submittedAt: parts.submittedAt, files: [])
            }
            byPrefix[parts.prefix]!.files.append(file)
            if let date = parts.submittedAt, date > (byPrefix[parts.prefix]!.submittedAt ?? .distantPast) {
                byPrefix[parts.prefix]!.submittedAt = date
            }
        }
        submissions = order.compactMap { byPrefix[$0] }
            .sorted { $0.studentName.localizedStandardCompare($1.studentName) == .orderedAscending }
        otherFiles = others
    }

    /// "A SDH - Lab 3 Report Final Download Dec 2, 2026 717 PM" becomes
    /// "A SDH - Lab 3 Report Final".
    static func assignmentName(fromDownloadName name: String) -> String {
        let suffix = #/ Download [A-Z][a-z]{2} \d{1,2}, \d{4} \d{3,4} [AP]M$/#
        guard let match = name.firstMatch(of: suffix) else { return name }
        return String(name[..<match.range.lowerBound])
    }

    /// The lab group the assignment is for, if its name says: "… Group A"
    /// or a leading "A " gives "Group A".
    public var groupGuess: String? {
        if let match = assignmentName.firstMatch(of: #/(?i)\bgroup ([A-Z])\b/#) {
            return "Group \(match.1.uppercased())"
        }
        if let match = assignmentName.firstMatch(of: #/^([A-Z]) /#) {
            return "Group \(match.1)"
        }
        return nil
    }

    /// The lab whose short name (such as "Lab 3") appears in the
    /// assignment's name. The longest match wins, so "Lab 10" beats "Lab 1".
    @MainActor
    public func labGuess(in labs: [Lab]) -> Lab? {
        let name = " \(NameKey.key(assignmentName)) "
        return labs
            .filter { !$0.shortName.isEmpty && name.contains(" \(NameKey.key($0.shortName)) ") }
            .max { $0.shortName.count < $1.shortName.count }
    }
}
