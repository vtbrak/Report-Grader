import Foundation
import PDFKit

/// The files handed in with a report that the app checks for but doesn't
/// keep: the data file and the research tracker.
public enum ExtraFile: String, CaseIterable, Sendable, Identifiable {
    case dataFile
    case researchTracker

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .dataFile: "Data File"
        case .researchTracker: "Research Tracker"
        }
    }

    public var shortTitle: String {
        switch self {
        case .dataFile: "Data"
        case .researchTracker: "Tracker"
        }
    }
}

/// Whether one of those files was handed in.
public enum HandIn: String, Codable, Sendable {
    case missing
    case handedIn
    /// Handed in, but as a PDF instead of an Excel file.
    case handedInAsPDF

    public var isHandedIn: Bool { self != .missing }
}

extension Lab {
    /// Reports in this lab come with a data file, unless set otherwise.
    public var expectsDataFile: Bool { dataFileExpectedSetting ?? true }

    /// Reports in this lab come with a research tracker when its rubric has
    /// an item for one, unless set otherwise.
    public var expectsResearchTracker: Bool { trackerExpectedSetting ?? (rubricItem(for: .researchTracker) != nil) }

    public func expects(_ file: ExtraFile) -> Bool {
        switch file {
        case .dataFile: expectsDataFile
        case .researchTracker: expectsResearchTracker
        }
    }

    /// The rubric item scored by whether the file came in, found by its
    /// wording: "Excel File is submitted…" or "Research Tracker is
    /// submitted…".
    public func rubricItem(for file: ExtraFile) -> RubricItem? {
        orderedRubricSections.lazy.flatMap(\.orderedItems).first { item in
            guard item.isScored else { return false }
            let text = item.text.lowercased()
            switch file {
            case .dataFile: return text.contains("excel") && text.contains("submitted")
            case .researchTracker: return text.contains("research tracker") && text.contains("submitted")
            }
        }
    }
}

extension Submission {
    /// Whether the file came in, or nil when it wasn't checked.
    public func handIn(_ file: ExtraFile) -> HandIn? {
        HandIn(rawValue: file == .dataFile ? dataFileRaw : researchTrackerRaw)
    }

    public func setHandIn(_ value: HandIn?, for file: ExtraFile) {
        let raw = value?.rawValue ?? ""
        switch file {
        case .dataFile: dataFileRaw = raw
        case .researchTracker: researchTrackerRaw = raw
        }
    }

    /// Scores the lab's rubric item for the file, Proficient when it came in
    /// and Unsatisfactory when it didn't, unless the item is already scored.
    /// Returns whether it scored the item.
    @discardableResult
    public func scoreRubricItem(for file: ExtraFile) -> Bool {
        guard let handIn = handIn(file), let item = lab?.rubricItem(for: file),
              score(for: item) == nil else { return false }
        return (try? setScore(handIn.isHandedIn ? .proficient : .unsatisfactory, for: item)) != nil
    }
}

/// Works out whether a handed-in file is the data file, the research
/// tracker, or neither.
public enum ExtraFileDetector {
    static let spreadsheetExtensions: Set<String> = ["xlsx", "xlsm", "xls", "csv", "numbers", "ods"]

    /// - The research tracker: "tracker" in the file name, or a first
    ///   column headed "Article link".
    /// - The data file: a spreadsheet (other than the tracker) with numbers
    ///   in it, or a PDF that's mostly numbers.
    /// A spreadsheet that can't be read (an old .xls) goes by its name: the
    /// tracker if it says so, otherwise the data file.
    public static func kind(fileName: String, data: Data) -> ExtraFile? {
        let name = fileName.lowercased()
        let ext = (name as NSString).pathExtension
        let namedTracker = name.contains("tracker")
        if spreadsheetExtensions.contains(ext) {
            if namedTracker { return .researchTracker }
            guard let rows = spreadsheetRows(data: data, extension: ext) else { return .dataFile }
            if hasArticleLinkColumn(rows) { return .researchTracker }
            let numbers = rows.joined().filter(isNumber).count
            return numbers >= 4 ? .dataFile : nil
        }
        if ext == "pdf" {
            if namedTracker { return .researchTracker }
            guard let text = PDFDocument(data: data)?.string, !text.isEmpty else { return nil }
            if text.prefix(600).lowercased().contains("article link") { return .researchTracker }
            let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
            let numbers = words.filter(isNumber).count
            return numbers >= 20 && Double(numbers) >= Double(words.count) * 0.3 ? .dataFile : nil
        }
        return nil
    }

    /// Every sheet's rows, one after another, or nil if the file can't be
    /// read.
    static func spreadsheetRows(data: Data, extension ext: String) -> [[String]]? {
        switch ext {
        case "csv":
            guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1252) else { return nil }
            return CSV.parse(text)
        case "xlsx", "xlsm":
            guard let workbook = try? XLSXWorkbook(data: data) else { return nil }
            return workbook.sheets.flatMap { sheet in
                sheet.rowNumbers.map { row in
                    let columns = sheet.lastColumn(inRow: row)
                    return columns > 0 ? sheet.row(row, columns: columns).map { $0 ?? "" } : []
                }
            }
        default:
            return nil
        }
    }

    /// A column headed "Article link" (or "Article links") in the first few
    /// rows: the research tracker's first column.
    static func hasArticleLinkColumn(_ rows: [[String]]) -> Bool {
        rows.prefix(8).contains { row in
            guard let first = row.first(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) else { return false }
            return Text.clean(first).lowercased().hasPrefix("article link")
        }
    }

    static func isNumber(_ text: String) -> Bool {
        var value = text.trimmingCharacters(in: .whitespaces)
        if value.hasSuffix("%") { value.removeLast() }
        value = value.replacingOccurrences(of: ",", with: "")
        return !value.isEmpty && Double(value) != nil
    }
}
