import CoreServices
import Foundation

/// Copies of files students handed in, written so they can be opened in
/// another app. Students control these files, so:
///
/// - Only ordinary documents are opened directly; anything else (an app
///   inside a zip, a link file, a script) is only shown in Finder.
/// - Each copy is marked as downloaded, as a browser would mark it, so
///   macOS checks it before anything in it can run.
/// - Invisible characters that can disguise a name's real extension, such
///   as a right-to-left mark, are removed from the name shown and written.
/// - Copies older than a day are removed, so they don't fill the disk.
public enum StudentFileCopy {
    /// Kinds of files opened directly: documents, spreadsheets, slides,
    /// text and pictures.
    public static let documentExtensions: Set<String> = [
        "pdf", "doc", "docx", "rtf", "txt", "odt", "pages",
        "xls", "xlsx", "csv", "tsv", "ods", "numbers",
        "ppt", "pptx", "key",
        "png", "jpg", "jpeg", "heic", "gif", "tif", "tiff", "bmp",
    ]

    /// Whether a file of this name is opened directly.
    public static func isDocument(_ fileName: String) -> Bool {
        documentExtensions.contains((cleanName(fileName) as NSString).pathExtension.lowercased())
    }

    /// The name without invisible formatting characters (direction marks,
    /// zero-width characters), with "/" and ":" replaced, and without
    /// leading dots, so the copy is neither hidden nor misleading.
    public static func cleanName(_ fileName: String) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in fileName.unicodeScalars {
            if scalar.properties.generalCategory == .format || scalar.properties.generalCategory == .control { continue }
            scalars.append(scalar == "/" || scalar == ":" ? "-" : scalar)
        }
        var name = String(scalars).trimmingCharacters(in: .whitespaces)
        while name.hasPrefix(".") { name.removeFirst() }
        return name.isEmpty ? "File" : name
    }

    /// The folder the copies go in.
    public static var folder: URL {
        FileManager.default.temporaryDirectory.appending(path: "Lab Grader Files", directoryHint: .isDirectory)
    }

    /// Writes a copy of a student's file and marks it as downloaded.
    /// Copies older than a day are removed first.
    public static func write(_ data: Data, named fileName: String, id: UUID,
                             in root: URL = folder, now: Date = .now) throws -> URL {
        removeOld(in: root, now: now)
        let directory = root.appending(path: id.uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var url = directory.appending(path: cleanName(fileName))
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        var values = URLResourceValues()
        values.quarantineProperties = [
            kLSQuarantineAgentNameKey as String: "Lab Grader",
            kLSQuarantineTypeKey as String: kLSQuarantineTypeOtherDownload as String,
        ]
        try url.setResourceValues(values)
        return url
    }

    /// Removes copies written more than `age` ago.
    public static func removeOld(in root: URL = folder, olderThan age: TimeInterval = 24 * 60 * 60, now: Date = .now) {
        let manager = FileManager.default
        guard let folders = try? manager.contentsOfDirectory(at: root, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        for folder in folders {
            let modified = (try? folder.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            if let modified, now.timeIntervalSince(modified) > age {
                try? manager.removeItem(at: folder)
            }
        }
    }
}
