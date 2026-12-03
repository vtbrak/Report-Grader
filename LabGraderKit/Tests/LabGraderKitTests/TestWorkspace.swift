import Foundation

/// Folders for tests that write files.
///
/// Test files go in `<project>/.test-runs/` on the project drive (gitignored),
/// never in the system's temporary folder. Each test gets its own folder,
/// which is removed when the test ends, pass or fail. Folders left behind by
/// a run that was killed are removed by the next run.
enum TestWorkspace {
    /// `<project>/.test-runs`, found from this source file's location:
    /// <project>/LabGraderKit/Tests/LabGraderKitTests/TestWorkspace.swift
    static let root: URL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()   // LabGraderKitTests
        .deletingLastPathComponent()   // Tests
        .deletingLastPathComponent()   // LabGraderKit
        .deletingLastPathComponent()   // project
        .appending(path: ".test-runs", directoryHint: .isDirectory)

    private static let prefix = "run-\(ProcessInfo.processInfo.processIdentifier)-"

    /// Runs `body` with a fresh, empty folder and deletes it afterwards.
    static func withFolder<T>(_ body: (URL) throws -> T) throws -> T {
        removeStaleFolders()
        let folder = root.appending(path: prefix + UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        return try body(folder)
    }

    /// Removes folders whose test process is no longer running.
    static func removeStaleFolders() {
        let entries = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        for name in entries where name.hasPrefix("run-") {
            let pidText = name.dropFirst(4).prefix { $0.isNumber }
            guard let pid = Int32(pidText), !isRunning(pid) else { continue }
            try? FileManager.default.removeItem(at: root.appending(path: name))
        }
    }

    static func isRunning(_ pid: Int32) -> Bool {
        kill(pid, 0) == 0 || errno == EPERM
    }
}
