import Foundation
import SwiftData

/// A rubric read from a file, before it's added to the course.
public struct RubricDraft: Codable, Equatable, Sendable, Identifiable {
    public struct Item: Codable, Equatable, Sendable {
        public var text: String
        public var maxPoints: Double
        public var isHeading: Bool

        public init(text: String, maxPoints: Double = 0, isHeading: Bool = false) {
            self.text = text
            self.maxPoints = maxPoints
            self.isHeading = isHeading
        }
    }

    public struct Section: Codable, Equatable, Sendable {
        public var title: String
        /// The "/N" the sheet shows for this section, if any.
        public var statedTotal: Double?
        public var items: [Item]

        public init(title: String, statedTotal: Double? = nil, items: [Item] = []) {
            self.title = title
            self.statedTotal = statedTotal
            self.items = items
        }

        public var computedTotal: Double {
            items.filter { !$0.isHeading }.reduce(0) { $0 + $1.maxPoints }
        }
    }

    /// The sheet name, such as "Rubric - Lab 3 full".
    public var sourceName: String
    /// The title at the top of the sheet, such as "Lab 3 - Full Report".
    public var title: String
    /// The "/N" on the sheet's "Final Paper Grade" row, if any.
    public var statedTotal: Double?
    public var sections: [Section]

    public var id: String { sourceName }

    public init(sourceName: String, title: String, statedTotal: Double? = nil, sections: [Section]) {
        self.sourceName = sourceName
        self.title = title
        self.statedTotal = statedTotal
        self.sections = sections
    }

    public var computedTotal: Double { sections.reduce(0) { $0 + $1.computedTotal } }
    public var scoredItemCount: Int { sections.reduce(0) { $0 + $1.items.filter { !$0.isHeading }.count } }

    /// Places where the points don't add up to the totals the sheet shows.
    public var problems: [String] {
        var problems: [String] = []
        for section in sections {
            if let stated = section.statedTotal, abs(stated - section.computedTotal) > 0.001 {
                problems.append("“\(section.title)” items add up to \(Scoring.format(section.computedTotal)), but the sheet says /\(Scoring.format(stated)).")
            }
        }
        if let statedTotal, abs(statedTotal - computedTotal) > 0.001 {
            problems.append("The items add up to \(Scoring.format(computedTotal)), but the sheet says /\(Scoring.format(statedTotal)).")
        }
        return problems
    }

    /// A lab name to suggest when this rubric starts a new lab.
    public var suggestedLabName: String {
        title.isEmpty ? sheetLabel : title
    }

    /// A short name to suggest, matching the comment list's "Lab Report"
    /// column: "Lab 3", "IP", "Intro".
    public var suggestedShortName: String {
        let text = sourceName + " " + title
        if let match = text.firstMatch(of: /(?i)\blab\s*(\d+)/) {
            return "Lab \(match.1)"
        }
        let lower = text.lowercased()
        if lower.contains("proposal") || lower.contains("independent") { return "IP" }
        if lower.contains("intro") { return "Intro" }
        return sheetLabel
    }

    /// The sheet name without a leading "Rubric - ".
    public var sheetLabel: String {
        let trimmed = sourceName.replacing(/(?i)^\s*rubric\s*[-–:]\s*/, with: "")
        return trimmed.isEmpty ? sourceName : trimmed
    }
}

// MARK: - Reading rubrics from the workbook

/// Reads rubrics from an Excel workbook laid out like `211 - Rubrics …xlsx`:
///
/// - each rubric is on its own sheet (sheets without rubric sections, such as
///   "Grade Breakdown", are skipped);
/// - a section starts with a row whose column B says "Possible points";
/// - rows with a number in column B are scored items; rows with text but no
///   number are labels;
/// - a row ending in "Grade" with "/N" in it closes the section;
/// - "Final Paper Grade … /N" gives the rubric's total.
public enum RubricWorkbookReader {
    public static func rubrics(in workbook: XLSXWorkbook) -> [RubricDraft] {
        workbook.sheets.compactMap(rubric(in:))
    }

    public static func rubric(in sheet: XLSXWorkbook.Sheet) -> RubricDraft? {
        guard let scan = scan(sheet) else { return nil }
        return RubricDraft(sourceName: sheet.name, title: scan.title, statedTotal: scan.statedTotal,
                           sections: scan.sections.map(\.section))
    }

    /// Where each item of a sheet's rubric is: its row number, by section.
    static func itemRows(in sheet: XLSXWorkbook.Sheet) -> [(title: String, items: [(item: RubricDraft.Item, row: Int)])] {
        (scan(sheet)?.sections ?? []).map { ($0.section.title, Array(zip($0.section.items, $0.rows))) }
    }

    struct Scan {
        var title = ""
        var statedTotal: Double?
        /// Each section with the row number of each of its items.
        var sections: [(section: RubricDraft.Section, rows: [Int])] = []
    }

    static func scan(_ sheet: XLSXWorkbook.Sheet) -> Scan? {
        var title = ""
        var statedTotal: Double?
        var sections: [(section: RubricDraft.Section, rows: [Int])] = []
        var current: RubricDraft.Section?
        var currentRows: [Int] = []

        func closeSection() {
            if let section = current { sections.append((section, currentRows)) }
            current = nil
            currentRows = []
        }

        for rowNumber in sheet.rowNumbers {
            let cells = sheet.row(rowNumber, columns: 6).map { $0.map(Text.clean) ?? "" }
            let label = cells[0]
            let points = cells[1]
            guard cells.contains(where: { !$0.isEmpty }) else { continue }
            let slashTotal = cells.lazy.compactMap(slashNumber).first

            if points.lowercased() == "possible points" {
                closeSection()
                current = RubricDraft.Section(title: label)
                continue
            }
            if label.lowercased().hasPrefix("final paper grade") {
                statedTotal = slashTotal
                continue
            }
            if current == nil {
                if title.isEmpty, sections.isEmpty, !label.isEmpty { title = label }
                continue
            }
            if label.lowercased().hasSuffix("grade"), let slashTotal {
                current?.statedTotal = slashTotal
                closeSection()
                continue
            }
            if let value = Double(points) {
                current?.items.append(.init(text: label, maxPoints: value))
                currentRows.append(rowNumber)
            } else if !label.isEmpty {
                current?.items.append(.init(text: label, isHeading: true))
                currentRows.append(rowNumber)
            }
        }
        closeSection()

        guard !sections.isEmpty else { return nil }
        return Scan(title: title, statedTotal: statedTotal, sections: sections)
    }

    /// "/68" → 68.
    static func slashNumber(_ text: String) -> Double? {
        guard let match = text.firstMatch(of: /^\s*\/\s*(\d+(?:\.\d+)?)\s*$/) else { return nil }
        return Double(match.1)
    }
}

// MARK: - Adding a rubric to a lab

/// What importing a rubric into a lab will change.
public struct RubricChanges: Equatable, Sendable {
    public var added = 0
    public var changed = 0
    public var removed = 0
    /// Removed items that already had scores; those scores go with them.
    public var removedWithScores = 0
    public var unchanged = 0

    public init() {}

    public var isNewRubric: Bool { changed == 0 && removed == 0 && unchanged == 0 }
}

public enum RubricImporter {
    /// What `apply` would change, without changing anything.
    @MainActor
    public static func preview(_ draft: RubricDraft, into lab: Lab?) -> RubricChanges {
        guard let lab else {
            var changes = RubricChanges()
            changes.added = draft.sections.reduce(0) { $0 + $1.items.count }
            return changes
        }
        return merge(draft, into: lab, context: nil)
    }

    /// Replaces the lab's rubric with the draft. Sections and items that
    /// match by wording are updated in place, so scores already given to
    /// them are kept.
    @MainActor
    @discardableResult
    public static func apply(_ draft: RubricDraft, to lab: Lab, context: ModelContext) -> RubricChanges {
        merge(draft, into: lab, context: context)
    }

    @MainActor
    private static func merge(_ draft: RubricDraft, into lab: Lab, context: ModelContext?) -> RubricChanges {
        let write = context != nil
        var changes = RubricChanges()
        var unusedSections = lab.orderedRubricSections

        for (sectionIndex, draftSection) in draft.sections.enumerated() {
            let section: RubricSection
            var unusedItems: [RubricItem]
            if let match = unusedSections.firstIndex(where: { Text.key($0.title) == Text.key(draftSection.title) }) {
                section = unusedSections.remove(at: match)
                unusedItems = section.orderedItems
                if write {
                    section.title = draftSection.title
                    section.sortOrder = sectionIndex
                }
            } else {
                guard write else {
                    changes.added += draftSection.items.count
                    continue
                }
                section = RubricSection(title: draftSection.title, sortOrder: sectionIndex)
                section.lab = lab
                lab.rubricSections.append(section)
                unusedItems = []
            }

            for (itemIndex, draftItem) in draftSection.items.enumerated() {
                if let match = unusedItems.firstIndex(where: { Text.key($0.text) == Text.key(draftItem.text) }) {
                    let item = unusedItems.remove(at: match)
                    let differs = item.maxPoints != draftItem.maxPoints || item.isHeading != draftItem.isHeading
                        || item.text != draftItem.text
                    if differs { changes.changed += 1 } else { changes.unchanged += 1 }
                    if write {
                        item.text = draftItem.text
                        item.maxPoints = draftItem.maxPoints
                        item.isHeading = draftItem.isHeading
                        item.sortOrder = itemIndex
                    }
                } else {
                    changes.added += 1
                    if write {
                        let item = RubricItem(text: draftItem.text, maxPoints: draftItem.maxPoints,
                                              isHeading: draftItem.isHeading, sortOrder: itemIndex)
                        item.section = section
                        section.items.append(item)
                    }
                }
            }

            for item in unusedItems {
                changes.removed += 1
                if !item.scores.isEmpty { changes.removedWithScores += 1 }
                if write {
                    section.items.removeAll { $0.persistentModelID == item.persistentModelID }
                    context?.delete(item)
                }
            }
        }

        for section in unusedSections {
            for item in section.items {
                changes.removed += 1
                if !item.scores.isEmpty { changes.removedWithScores += 1 }
            }
            if write {
                lab.rubricSections.removeAll { $0.persistentModelID == section.persistentModelID }
                context?.delete(section)
            }
        }
        return changes
    }
}

// MARK: - Text matching

enum Text {
    /// Trims and collapses runs of spaces, tabs, and line breaks to one space.
    static func clean(_ text: String) -> String {
        text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    /// A form of the text for matching: cleaned, lowercased, and with curly
    /// quotes made straight.
    static func key(_ text: String) -> String {
        clean(text).lowercased()
            .replacingOccurrences(of: "’", with: "'")
            .replacingOccurrences(of: "‘", with: "'")
            .replacingOccurrences(of: "“", with: "\"")
            .replacingOccurrences(of: "”", with: "\"")
    }
}
