import Foundation

public enum StudentWorkbookError: Error, LocalizedError, Equatable {
    case noTemplate
    case noTab(lab: String)
    case missingTab(String)

    public var errorDescription: String? {
        switch self {
        case .noTemplate:
            "The course doesn't have a copy of the rubric workbook. Choose the workbook the rubrics came from."
        case .noTab(let lab):
            "No tab in the rubric workbook matches “\(lab)”."
        case .missingTab(let name):
            "The student's workbook has no tab named “\(name)”."
        }
    }
}

/// Fills in one lab's tab of a student's rubric workbook ("Last, First.xlsx"),
/// a copy of the workbook the rubrics were imported from.
///
/// For each item it puts an "x" under Unsatisfactory, Needs Improvement, or
/// Proficient (the sheet's own formulas read those), and the points in
/// "Points awarded": the sheet's formula for Unsatisfactory and Proficient,
/// and the points typed in for Needs Improvement. Everything else in the
/// file is left as it was, and Excel recalculates the totals on opening.
public enum StudentWorkbook {
    public struct Result: Equatable, Sendable {
        /// The tab that was filled in.
        public var tabName: String
        /// Whether the resubmission tab was made by copying the lab's tab.
        public var addedTab: Bool
        /// Rubric items that weren't found on the tab, so weren't filled in.
        public var unmatchedItems: [String]
    }

    /// One item's row and what goes in it.
    struct Fill: Equatable {
        var row: Int
        var level: RubricLevel?
        var points: Double?
    }

    /// The template's tab for a lab: the one the rubric came from, or the
    /// tab whose rubric shares the most items with the lab's.
    @MainActor
    public static func templateTabName(for lab: Lab, in template: XLSXWorkbook) -> String? {
        if !lab.rubricSheetName.isEmpty, template.sheet(named: lab.rubricSheetName) != nil {
            return lab.rubricSheetName
        }
        let labItems = Set(lab.rubricSections.flatMap(\.items).filter { !$0.isHeading }.map { Text.key($0.text) })
        guard !labItems.isEmpty else { return nil }
        var best: (name: String, shared: Int)?
        for rubric in RubricWorkbookReader.rubrics(in: template) {
            let items = Set(rubric.sections.flatMap(\.items).filter { !$0.isHeading }.map { Text.key($0.text) })
            let shared = items.intersection(labItems).count
            if shared > (best?.shared ?? 0) { best = (rubric.sourceName, shared) }
        }
        guard let best, best.shared * 2 >= labItems.count else { return nil }
        return best.name
    }

    /// The resubmission tab's name: "Rubric - Lab 2 Resubmit".
    public static func resubmitTabName(for tab: String) -> String {
        String((tab + " Resubmit").prefix(31))
    }

    /// Fills in the submission's tab. `existing` is the student's workbook
    /// from an earlier export, or nil to start from the template.
    @MainActor
    public static func update(existing: Data?, template: Data, submission: Submission) throws -> (Data, Result) {
        guard let lab = submission.lab else { throw StudentWorkbookError.noTab(lab: "") }
        let templateBook = try XLSXWorkbook(data: template)
        guard let baseTab = templateTabName(for: lab, in: templateBook) else {
            throw StudentWorkbookError.noTab(lab: lab.name)
        }
        var package = try XLSXPackage(data: existing ?? template)
        var tab = baseTab
        var addedTab = false
        if submission.round > 1 {
            tab = resubmitTabName(for: baseTab)
            if package.sheetPath(named: tab) == nil {
                guard package.sheetPath(named: baseTab) != nil else { throw StudentWorkbookError.missingTab(baseTab) }
                try package.duplicateSheet(named: baseTab, as: tab)
                addedTab = true
            }
        }
        guard let sheetPath = package.sheetPath(named: tab), let sheetXML = package.text(sheetPath) else {
            throw StudentWorkbookError.missingTab(tab)
        }

        // Rows come from the template's tab. (A student's tab from an earlier
        // export has no saved formula results, which the reader looks at.)
        guard let templateSheet = templateBook.sheet(named: baseTab) else { throw StudentWorkbookError.noTab(lab: lab.name) }
        let (fills, unmatched) = fills(for: submission, layout: RubricWorkbookReader.itemRows(in: templateSheet))

        // The template's formulas, to put back where a score is cleared.
        var formulas: [Int: String] = [:]
        if let templatePackage = try? XLSXPackage(data: template),
           let path = templatePackage.sheetPath(named: baseTab), let xml = templatePackage.text(path) {
            formulas = SheetXML(xml).formulas(inColumn: 6)
        }

        var edited = SheetXML(sheetXML)
        edited.fill(fills, templateFormulas: formulas)
        if let row = finalGradeRow(in: templateSheet), let formula = formulas[row] {
            edited.setFinalGrade(row: row, templateFormula: formula, latePenalty: submission.latePenalty)
        }
        package.setText(sheetPath, edited.xml)
        package.recalculateOnOpen()
        return (package.data(), Result(tabName: tab, addedTab: addedTab, unmatchedItems: unmatched))
    }

    /// The "Final Paper Grade" row at the top of a rubric tab.
    static func finalGradeRow(in sheet: XLSXWorkbook.Sheet) -> Int? {
        sheet.rowNumbers.first { Text.key(sheet.value(row: $0, column: 1) ?? "") == "final paper grade" }
    }

    /// Matches the lab's rubric to the tab's rows by section and wording.
    @MainActor
    static func fills(for submission: Submission,
                      layout: [(title: String, items: [(item: RubricDraft.Item, row: Int)])]) -> ([Fill], [String]) {
        guard let lab = submission.lab else { return ([], []) }
        let (rows, unmatched) = itemRows(for: lab, layout: layout)
        let fills = rows.map { item, row in
            let score = submission.score(for: item)
            return Fill(row: row, level: score?.level, points: score?.points)
        }
        return (fills, unmatched)
    }

    /// Each of the lab's rubric items and its row on the tab, matched by
    /// section and wording, and the items that weren't found.
    @MainActor
    static func itemRows(for lab: Lab, layout: [(title: String, items: [(item: RubricDraft.Item, row: Int)])])
        -> ([(item: RubricItem, row: Int)], [String]) {
        var found: [(item: RubricItem, row: Int)] = []
        var unmatched: [String] = []
        var unusedSections = Array(layout.indices)
        for (index, section) in lab.orderedRubricSections.enumerated() {
            let match = unusedSections.first { Text.key(layout[$0].title) == Text.key(section.title) }
                ?? (unusedSections.contains(index) ? index : nil)
            var rows = match.map { layout[$0].items.filter { !$0.item.isHeading } } ?? []
            if let match { unusedSections.removeAll { $0 == match } }
            for item in section.orderedItems where !item.isHeading {
                guard let at = rows.firstIndex(where: { Text.key($0.item.text) == Text.key(item.text) }) else {
                    unmatched.append(item.text)
                    continue
                }
                found.append((item, rows.remove(at: at).row))
            }
        }
        return (found, unmatched)
    }

    // MARK: Reading scores back

    /// The scores on one lab's tab of a student's workbook.
    public struct ReadScores {
        public struct Score {
            public var item: RubricItem
            /// Nil when the row has no mark: the item wasn't scored.
            public var level: RubricLevel?
            public var points: Double
        }
        public var tabName: String
        /// Every item found on the tab, marked or not.
        public var scores: [Score]
        /// Rubric items that weren't found on the tab.
        public var unmatchedItems: [String]

        /// Items with a mark.
        public var scoredCount: Int { scores.filter { $0.level != nil }.count }
        /// The total of the marked items.
        public var total: Double { scores.filter { $0.level != nil }.reduce(0) { $0 + $1.points } }
    }

    /// Reads the scores back from the lab's tab (or its resubmission tab)
    /// of a student's workbook: the "x" under Unsatisfactory, Needs
    /// Improvement, or Proficient, and the points typed in for Needs
    /// Improvement. Rows come from the template's tab, as when writing.
    @MainActor
    public static func readScores(workbook: Data, template: Data, lab: Lab, round: Int) throws -> ReadScores {
        let templateBook = try XLSXWorkbook(data: template)
        guard let baseTab = templateTabName(for: lab, in: templateBook),
              let templateSheet = templateBook.sheet(named: baseTab) else {
            throw StudentWorkbookError.noTab(lab: lab.name)
        }
        let tab = round > 1 ? resubmitTabName(for: baseTab) : baseTab
        guard let sheet = try XLSXWorkbook(data: workbook).sheet(named: tab) else {
            throw StudentWorkbookError.missingTab(tab)
        }
        let (rows, unmatched) = itemRows(for: lab, layout: RubricWorkbookReader.itemRows(in: templateSheet))
        let scores = rows.map { item, row -> ReadScores.Score in
            func marked(_ column: Int) -> Bool { !(sheet.value(row: row, column: column) ?? "").trimmingCharacters(in: .whitespaces).isEmpty }
            let level: RubricLevel? = marked(5) ? .proficient : marked(4) ? .needsImprovement : marked(3) ? .unsatisfactory : nil
            var points = 0.0
            switch level {
            case .proficient?: points = item.maxPoints
            case .needsImprovement?:
                let typed = Double(sheet.value(row: row, column: 6) ?? "") ?? 0
                points = typed > 0 && typed < item.maxPoints ? typed : 0
            default: break
            }
            // Needs Improvement without usable points can't be kept as typed.
            if level == .needsImprovement && points == 0 { return ReadScores.Score(item: item, level: nil, points: 0) }
            return ReadScores.Score(item: item, level: level, points: points)
        }
        return ReadScores(tabName: tab, scores: scores, unmatchedItems: unmatched)
    }

    /// Puts read scores on a submission: each item found on the tab gets
    /// the workbook's score, or none if its row has no mark. Items not on
    /// the tab are left alone. Returns how many items were scored.
    @MainActor
    @discardableResult
    public static func apply(_ read: ReadScores, to submission: Submission) -> Int {
        var scored = 0
        for score in read.scores {
            if let level = score.level {
                let entered = level == .needsImprovement ? score.points : nil
                if (try? submission.setScore(level, for: score.item, entered: entered)) != nil { scored += 1 }
            } else {
                submission.clearScore(for: score.item)
            }
        }
        submission.updateStatus()
        return scored
    }
}

// MARK: - A sheet's XML

/// A worksheet's XML, changed cell by cell. Rows and cells that aren't
/// changed keep their XML exactly.
struct SheetXML {
    struct Cell {
        var column: Int
        var xml: String
    }

    struct Row {
        var number: Int
        /// The opening tag, such as `<row r="5" spans="1:6">`.
        var openTag: String
        var cells: [Cell]
    }

    private var head: String
    private var tail: String
    private var rows: [Row]

    init(_ xml: String) {
        guard let open = xml.range(of: "<sheetData"),
              let openEnd = xml[open.upperBound...].firstIndex(of: ">") else {
            head = xml
            tail = ""
            rows = []
            return
        }
        if xml[xml.index(before: openEnd)] == "/" {
            // <sheetData/>: no rows yet.
            head = String(xml[..<open.lowerBound]) + "<sheetData>"
            tail = "</sheetData>" + xml[xml.index(after: openEnd)...]
            rows = []
            return
        }
        let close = xml.range(of: "</sheetData>", range: openEnd..<xml.endIndex)!
        head = String(xml[...openEnd])
        tail = String(xml[close.lowerBound...])
        let body = String(xml[xml.index(after: openEnd)..<close.lowerBound])
        rows = body.matches(of: /<row\b[^>]*?\/>|<row\b[^>]*>[\s\S]*?<\/row>/).map { match in
            let text = String(match.output)
            let tagEnd = text.firstIndex(of: ">")!
            var openTag = String(text[...tagEnd])
            var cells: [Cell] = []
            if openTag.hasSuffix("/>") {
                openTag = String(openTag.dropLast(2)) + ">"
            } else {
                let inside = text[text.index(after: tagEnd)...].dropLast("</row>".count)
                cells = inside.matches(of: /<c\b[^>]*?\/>|<c\b[^>]*>[\s\S]*?<\/c>/).map { cell in
                    let xml = String(cell.output)
                    let reference = SheetXML.attribute("r", in: xml) ?? ""
                    return Cell(column: columnNumber(fromCellReference: reference) ?? 0, xml: xml)
                }
            }
            let number = Int(SheetXML.attribute("r", in: openTag) ?? "") ?? 0
            return Row(number: number, openTag: openTag, cells: cells)
        }
        unshareFormulas()
    }

    var xml: String {
        var out = head
        for row in rows {
            if row.cells.isEmpty {
                out += String(row.openTag.dropLast()) + "/>"
            } else {
                out += row.openTag + row.cells.map(\.xml).joined() + "</row>"
            }
        }
        return out + tail
    }

    static func attribute(_ name: String, in tag: String) -> String? {
        let escaped = NSRegularExpression.escapedPattern(for: name)
        guard let regex = try? NSRegularExpression(pattern: "\\s\(escaped)=\"([^\"]*)\""),
              let match = regex.firstMatch(in: tag, range: NSRange(tag.startIndex..., in: tag)),
              let range = Range(match.range(at: 1), in: tag) else { return nil }
        return String(tag[range])
    }

    /// The cell's opening tag.
    static func openTag(of cell: String) -> String {
        String(cell[...cell.firstIndex(of: ">")!])
    }

    static func reference(column: Int, row: Int) -> String {
        var letters = ""
        var value = column
        while value > 0 {
            let remainder = (value - 1) % 26
            letters = String(UnicodeScalar(65 + remainder)!) + letters
            value = (value - 1) / 26
        }
        return "\(letters)\(row)"
    }

    // MARK: Formulas

    /// The formula in each row's cell of one column, by row (XML-escaped,
    /// as stored).
    func formulas(inColumn column: Int) -> [Int: String] {
        var result: [Int: String] = [:]
        for row in rows {
            guard let cell = row.cells.first(where: { $0.column == column }),
                  let formula = Self.formula(in: cell.xml) else { continue }
            result[row.number] = formula
        }
        return result
    }

    static func formula(in cell: String) -> String? {
        guard let match = cell.firstMatch(of: /<f\b[^>]*>([\s\S]*?)<\/f>/) else { return nil }
        return String(match.1)
    }

    /// Excel can store one formula for a block of cells ("shared"), written
    /// out in the first cell only. Each cell gets its own copy here, so any
    /// cell can be changed without breaking the others.
    mutating func unshareFormulas() {
        var masters: [String: (formula: String, row: Int, column: Int)] = [:]
        for rowIndex in rows.indices {
            for cellIndex in rows[rowIndex].cells.indices {
                let cell = rows[rowIndex].cells[cellIndex]
                guard cell.xml.contains("t=\"shared\""),
                      let match = cell.xml.firstMatch(of: /<f\b([^>]*?)(?:\/>|>([\s\S]*?)<\/f>)/) else { continue }
                let attributes = " " + String(match.1)
                guard Self.attribute("t", in: attributes) == "shared", let index = Self.attribute("si", in: attributes) else { continue }
                let formula: String
                if let text = match.2.map(String.init), !text.isEmpty {
                    masters[index] = (text, rows[rowIndex].number, cell.column)
                    formula = text
                } else if let master = masters[index] {
                    formula = FormulaShift.shift(master.formula, rows: rows[rowIndex].number - master.row,
                                                 columns: cell.column - master.column)
                } else {
                    continue
                }
                var xml = cell.xml
                xml.replaceSubrange(match.range, with: "<f>\(formula)</f>")
                rows[rowIndex].cells[cellIndex].xml = xml
            }
        }
    }

    // MARK: Filling in scores

    /// Puts the scores in. Columns C, D, E get the "x"; F gets the points.
    mutating func fill(_ fills: [StudentWorkbook.Fill], templateFormulas: [Int: String]) {
        var written = Set<String>()
        for fill in fills {
            let marked: Int? = switch fill.level {
            case .unsatisfactory?: 3
            case .needsImprovement?: 4
            case .proficient?: 5
            case nil: nil
            }
            for column in 3...5 {
                let style = styleAttribute(row: fill.row, column: column)
                let reference = Self.reference(column: column, row: fill.row)
                let xml = column == marked
                    ? "<c r=\"\(reference)\"\(style) t=\"inlineStr\"><is><t>x</t></is></c>"
                    : "<c r=\"\(reference)\"\(style)/>"
                setCell(row: fill.row, column: column, xml: xml)
            }

            let reference = Self.reference(column: 6, row: fill.row)
            let style = styleAttribute(row: fill.row, column: 6)
            let formula = templateFormulas[fill.row]
            let xml: String
            switch (fill.level, fill.points, formula) {
            case (.needsImprovement?, let points?, _):
                // The formula only handles Unsatisfactory and Proficient.
                xml = "<c r=\"\(reference)\"\(style)><v>\(ExportNames.number(points))</v></c>"
            case (_?, let points?, let formula?):
                xml = "<c r=\"\(reference)\"\(style)><f>\(formula)</f><v>\(ExportNames.number(points))</v></c>"
            case (_?, let points?, nil):
                xml = "<c r=\"\(reference)\"\(style)><v>\(ExportNames.number(points))</v></c>"
            case (_, _, let formula?):
                xml = "<c r=\"\(reference)\"\(style)><f>\(formula)</f></c>"
            default:
                xml = "<c r=\"\(reference)\"\(style)/>"
            }
            setCell(row: fill.row, column: 6, xml: xml)
            written.insert(reference)
        }
        clearCachedResults(except: written)
    }

    /// Puts the template's "Final Paper Grade" formula back, taking off the
    /// late penalty when there is one, with a "Late" note beside it. A
    /// student no longer marked late gets the plain formula and no note.
    mutating func setFinalGrade(row: Int, templateFormula: String, latePenalty: Double) {
        var formula = templateFormula
        var note = ""
        if latePenalty > 0 {
            let points = ExportNames.number(latePenalty)
            if let match = templateFormula.firstMatch(of: /^IF\((SUM\([^()]*\))&gt;0,\s*(SUM\([^()]*\)),/) {
                formula = "IF(\(match.1)&gt;0, MAX(0,\(match.2)-\(points)),"
                    + templateFormula[match.range.upperBound...]
                note = "Late: −\(points) points"
            } else {
                note = "Late: −\(points) points (not taken off the total)"
            }
        }
        let reference = Self.reference(column: 6, row: row)
        setCell(row: row, column: 6, xml: "<c r=\"\(reference)\"\(styleAttribute(row: row, column: 6))><f>\(formula)</f></c>")
        let noteReference = Self.reference(column: 7, row: row)
        let noteStyle = styleAttribute(row: row, column: 7)
        setCell(row: row, column: 7, xml: note.isEmpty
                ? "<c r=\"\(noteReference)\"\(noteStyle)/>"
                : "<c r=\"\(noteReference)\"\(noteStyle) t=\"inlineStr\"><is><t>\(note)</t></is></c>")
    }

    /// ` s="12"` from the cell now there, or "".
    func styleAttribute(row: Int, column: Int) -> String {
        guard let cell = rows.first(where: { $0.number == row })?.cells.first(where: { $0.column == column }),
              let style = Self.attribute("s", in: Self.openTag(of: cell.xml)) else { return "" }
        return " s=\"\(style)\""
    }

    mutating func setCell(row number: Int, column: Int, xml: String) {
        guard let rowIndex = rows.firstIndex(where: { $0.number == number }) else {
            let insertAt = rows.firstIndex { $0.number > number } ?? rows.count
            rows.insert(Row(number: number, openTag: "<row r=\"\(number)\">", cells: [Cell(column: column, xml: xml)]),
                        at: insertAt)
            return
        }
        if let cellIndex = rows[rowIndex].cells.firstIndex(where: { $0.column == column }) {
            rows[rowIndex].cells[cellIndex].xml = xml
        } else {
            let insertAt = rows[rowIndex].cells.firstIndex { $0.column > column } ?? rows[rowIndex].cells.count
            rows[rowIndex].cells.insert(Cell(column: column, xml: xml), at: insertAt)
        }
    }

    /// Removes the saved results of the sheet's other formulas, such as the
    /// section totals, so no app shows an old total before Excel works out
    /// the new one.
    mutating func clearCachedResults(except kept: Set<String>) {
        for rowIndex in rows.indices {
            for cellIndex in rows[rowIndex].cells.indices {
                let xml = rows[rowIndex].cells[cellIndex].xml
                guard xml.contains("<f"), !kept.contains(Self.attribute("r", in: Self.openTag(of: xml)) ?? "") else { continue }
                var cleaned = xml.replacing(/<v>[\s\S]*?<\/v>|<v\/>/, with: "")
                // A formula with no saved result has no type until it's worked out.
                let tag = Self.openTag(of: cleaned)
                let untyped = tag.replacing(/\st="[^"]*"/, with: "")
                cleaned.replaceSubrange(cleaned.startIndex..<cleaned.index(cleaned.startIndex, offsetBy: tag.count),
                                        with: untyped)
                rows[rowIndex].cells[cellIndex].xml = cleaned
            }
        }
    }
}

// MARK: - Moving formulas

/// Moves a formula's relative cell references, the way Excel does when a
/// formula is copied to another cell: B5 moved down 2 rows is B7, but
/// $B$5 stays.
enum FormulaShift {
    static func shift(_ escaped: String, rows: Int, columns: Int) -> String {
        guard rows != 0 || columns != 0 else { return escaped }
        let formula = unescape(escaped)
        var out = ""
        let characters = Array(formula)
        var index = 0
        var inString = false
        var inSheetName = false
        while index < characters.count {
            let character = characters[index]
            if inString {
                out.append(character)
                if character == "\"" { inString = false }
                index += 1
                continue
            }
            if inSheetName {
                out.append(character)
                if character == "'" { inSheetName = false }
                index += 1
                continue
            }
            if character == "\"" { inString = true; out.append(character); index += 1; continue }
            if character == "'" { inSheetName = true; out.append(character); index += 1; continue }

            let previous = index > 0 ? characters[index - 1] : " "
            if (character == "$" || character.isUppercaseASCIILetter), !(previous.isLetter || previous.isNumber || previous == "_" || previous == "."),
               let (reference, length) = reference(in: characters, at: index) {
                out += reference.shifted(rows: rows, columns: columns)
                index += length
                continue
            }
            out.append(character)
            index += 1
        }
        return escape(out)
    }

    struct Reference {
        var absoluteColumn: Bool
        var column: Int
        var absoluteRow: Bool
        var row: Int

        func shifted(rows: Int, columns: Int) -> String {
            let newColumn = absoluteColumn ? column : max(1, column + columns)
            let newRow = absoluteRow ? row : max(1, row + rows)
            let letters = SheetXML.reference(column: newColumn, row: 1).dropLast(1)
            return (absoluteColumn ? "$" : "") + letters + (absoluteRow ? "$" : "") + String(newRow)
        }
    }

    /// A cell reference such as `B5` or `$B$5` starting at `index`, and its
    /// length. Function names (`LOG10(`) and longer words aren't references.
    static func reference(in characters: [Character], at start: Int) -> (Reference, Int)? {
        var index = start
        let absoluteColumn = characters[index] == "$"
        if absoluteColumn { index += 1 }
        var letters = ""
        while index < characters.count, characters[index].isUppercaseASCIILetter, letters.count < 3 {
            letters.append(characters[index])
            index += 1
        }
        guard !letters.isEmpty, index < characters.count else { return nil }
        let absoluteRow = characters[index] == "$"
        if absoluteRow { index += 1 }
        var digits = ""
        while index < characters.count, characters[index].isASCII, characters[index].isNumber {
            digits.append(characters[index])
            index += 1
        }
        guard !digits.isEmpty, let row = Int(digits) else { return nil }
        if index < characters.count {
            let next = characters[index]
            if next.isLetter || next.isNumber || next == "(" || next == "_" || next == "!" { return nil }
        }
        let column = columnNumber(fromCellReference: letters) ?? 1
        return (Reference(absoluteColumn: absoluteColumn, column: column, absoluteRow: absoluteRow, row: row),
                index - start)
    }

    static func unescape(_ text: String) -> String {
        text.replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }
}

private extension Character {
    var isUppercaseASCIILetter: Bool { isASCII && isUppercase && isLetter }
}

// MARK: - The workbook's files

/// The files inside an .xlsx, changed in memory and written back as a new
/// .xlsx. Files that aren't changed are copied as they are.
struct XLSXPackage {
    private var paths: [String]
    private var files: [String: Data]

    init(data: Data) throws {
        let archive: ZipArchive
        do { archive = try ZipArchive(data: data) } catch { throw XLSXError.notAWorkbook }
        paths = []
        files = [:]
        for entry in archive.entries where !entry.isDirectory {
            paths.append(entry.path)
            files[entry.path] = try archive.contents(of: entry)
        }
        guard files["xl/workbook.xml"] != nil else { throw XLSXError.notAWorkbook }
    }

    func data(_ path: String) -> Data? { files[path] }

    func text(_ path: String) -> String? { files[path].map { String(decoding: $0, as: UTF8.self) } }

    mutating func setData(_ path: String, _ data: Data) {
        if files[path] == nil { paths.append(path) }
        files[path] = data
    }

    mutating func setText(_ path: String, _ text: String) { setData(path, Data(text.utf8)) }

    mutating func remove(_ path: String) {
        files[path] = nil
        paths.removeAll { $0 == path }
    }

    /// The finished workbook.
    func data() -> Data {
        var writer = ZipWriter()
        // [Content_Types].xml goes first, as Excel writes it.
        for path in paths.sorted(by: { ($0 == "[Content_Types].xml" ? 0 : 1) < ($1 == "[Content_Types].xml" ? 0 : 1) }) {
            if let data = files[path] { writer.add(path, data: data) }
        }
        return writer.finish()
    }

    // MARK: Sheets

    /// Each `<sheet …/>` tag in workbook.xml, in tab order.
    var sheetTags: [String] {
        (text("xl/workbook.xml") ?? "").matches(of: /<sheet\b[^>]*\/>/).map { String($0.output) }
    }

    var relationships: [(id: String, target: String, tag: String)] {
        (text("xl/_rels/workbook.xml.rels") ?? "").matches(of: /<Relationship\b[^>]*\/>/).compactMap { match in
            let tag = String(match.output)
            guard let id = SheetXML.attribute("Id", in: tag), let target = SheetXML.attribute("Target", in: tag) else { return nil }
            return (id, target, tag)
        }
    }

    static func unescape(_ text: String) -> String { FormulaShift.unescape(text) }

    static func escapeAttribute(_ text: String) -> String {
        FormulaShift.escape(text).replacingOccurrences(of: "\"", with: "&quot;")
    }

    /// The path of the sheet with this tab name, such as "xl/worksheets/sheet4.xml".
    func sheetPath(named name: String) -> String? {
        guard let tag = sheetTags.first(where: { SheetXML.attribute("name", in: $0).map(Self.unescape) == name }),
              let id = SheetXML.attribute("r:id", in: tag),
              let target = relationships.first(where: { $0.id == id })?.target else { return nil }
        return target.hasPrefix("/") ? String(target.dropFirst()) : "xl/" + target
    }

    /// Copies a tab to a new tab right after it.
    mutating func duplicateSheet(named name: String, as newName: String) throws {
        guard let sourcePath = sheetPath(named: name), var xml = text(sourcePath),
              var workbook = text("xl/workbook.xml"),
              let sourceTag = sheetTags.first(where: { SheetXML.attribute("name", in: $0).map(Self.unescape) == name }),
              let sourceIndex = sheetTags.firstIndex(of: sourceTag) else { throw StudentWorkbookError.missingTab(name) }

        // The new sheet's file.
        let numbers = paths.compactMap { path -> Int? in
            guard let match = path.firstMatch(of: /^xl\/worksheets\/sheet(\d+)\.xml$/) else { return nil }
            return Int(match.1)
        }
        let newNumber = (numbers.max() ?? 0) + 1
        let newPath = "xl/worksheets/sheet\(newNumber).xml"
        xml = xml.replacing(/\stabSelected="1"/, with: "")
        xml = xml.replacing(/xr:uid="\{[^}]*\}"/, with: "xr:uid=\"{\(UUID().uuidString)}\"")
        setText(newPath, xml)

        // Its relationships: printer settings get their own copy; anything
        // else (such as a hyperlink) is shared.
        let sourceRels = "xl/worksheets/_rels/" + (sourcePath as NSString).lastPathComponent + ".rels"
        if var rels = text(sourceRels) {
            for match in rels.matches(of: /Target="\.\.\/printerSettings\/(printerSettings\d+\.bin)"/) {
                let oldName = String(match.1)
                guard let bin = data("xl/printerSettings/\(oldName)") else { continue }
                let binNumbers = paths.compactMap { path -> Int? in
                    guard let found = path.firstMatch(of: /printerSettings(\d+)\.bin$/) else { return nil }
                    return Int(found.1)
                }
                let newName = "printerSettings\((binNumbers.max() ?? 0) + 1).bin"
                setData("xl/printerSettings/\(newName)", bin)
                rels = rels.replacingOccurrences(of: "../printerSettings/\(oldName)", with: "../printerSettings/\(newName)")
            }
            setText("xl/worksheets/_rels/sheet\(newNumber).xml.rels", rels)
        }

        // Its content type.
        if var types = text("[Content_Types].xml") {
            let override = "<Override PartName=\"/\(newPath)\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/>"
            types = types.replacingOccurrences(of: "</Types>", with: override + "</Types>")
            setText("[Content_Types].xml", types)
        }

        // The workbook's link to it.
        let ids = relationships.compactMap { Int($0.id.dropFirst(3)) }
        let newID = "rId\((ids.max() ?? 0) + 1)"
        if var rels = text("xl/_rels/workbook.xml.rels") {
            let tag = "<Relationship Id=\"\(newID)\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet\(newNumber).xml\"/>"
            rels = rels.replacingOccurrences(of: "</Relationships>", with: tag + "</Relationships>")
            setText("xl/_rels/workbook.xml.rels", rels)
        }

        // The tab, right after the one it copies. Tabs after it move along
        // one place, so their print areas and the open tab move too.
        let sheetIDs = sheetTags.compactMap { SheetXML.attribute("sheetId", in: $0).flatMap(Int.init) }
        let newTag = "<sheet name=\"\(Self.escapeAttribute(newName))\" sheetId=\"\((sheetIDs.max() ?? 0) + 1)\" r:id=\"\(newID)\"/>"
        let newIndex = sourceIndex + 1
        workbook = workbook.replacingOccurrences(of: sourceTag, with: sourceTag + newTag)
        workbook = Self.shiftSheetIndexes(in: workbook, from: newIndex)

        // Copy the source tab's print area, if it has one.
        let escapedSource = Self.escapeAttribute(name).replacingOccurrences(of: "'", with: "''")
        let escapedNew = Self.escapeAttribute(newName).replacingOccurrences(of: "'", with: "''")
        if let printArea = workbook.matches(of: /<definedName name="_xlnm\.Print_Area" localSheetId="(\d+)">([^<]*)<\/definedName>/)
            .first(where: { Int($0.1) == sourceIndex }) {
            let range = String(printArea.2).replacingOccurrences(of: "'\(escapedSource)'!", with: "'\(escapedNew)'!")
            let copy = "<definedName name=\"_xlnm.Print_Area\" localSheetId=\"\(newIndex)\">\(range)</definedName>"
            workbook = workbook.replacingOccurrences(of: String(printArea.0), with: String(printArea.0) + copy)
        }
        setText("xl/workbook.xml", workbook)
    }

    /// Adds one to every tab index at or after `index`.
    static func shiftSheetIndexes(in workbook: String, from index: Int) -> String {
        var result = workbook
        for attribute in ["localSheetId", "activeTab", "firstSheet"] {
            result = result.replacing(try! Regex("\(attribute)=\"(\\d+)\"")) { match in
                let value = Int(match.output[1].substring ?? "") ?? 0
                return "\(attribute)=\"\(value >= index ? value + 1 : value)\""
            }
        }
        return result
    }

    /// Makes Excel recalculate every formula when the file opens, and
    /// removes the saved calculation order, which no longer matches.
    mutating func recalculateOnOpen() {
        guard var workbook = text("xl/workbook.xml") else { return }
        if let calc = workbook.firstMatch(of: /<calcPr\b[^>]*?\/?>/) {
            var tag = String(calc.output)
            if tag.contains("fullCalcOnLoad=") {
                tag = tag.replacing(/fullCalcOnLoad="[^"]*"/, with: "fullCalcOnLoad=\"1\"")
            } else {
                let closing = tag.hasSuffix("/>") ? "/>" : ">"
                tag = String(tag.dropLast(closing.count)) + " fullCalcOnLoad=\"1\"" + closing
            }
            workbook.replaceSubrange(calc.range, with: tag)
        } else {
            let tag = "<calcPr fullCalcOnLoad=\"1\"/>"
            let anchors = ["<oleSize", "<customWorkbookViews", "<pivotCaches", "<smartTagPr", "<smartTagTypes",
                           "<webPublishing", "<fileRecoveryPr", "<webPublishObjects", "<extLst", "</workbook>"]
            if let anchor = anchors.compactMap({ workbook.range(of: $0) }).min(by: { $0.lowerBound < $1.lowerBound }) {
                workbook.insert(contentsOf: tag, at: anchor.lowerBound)
            }
        }
        setText("xl/workbook.xml", workbook)

        if data("xl/calcChain.xml") != nil {
            remove("xl/calcChain.xml")
            if let rels = text("xl/_rels/workbook.xml.rels") {
                setText("xl/_rels/workbook.xml.rels", rels.replacing(/<Relationship\b[^>]*calcChain\.xml"[^>]*\/>/, with: ""))
            }
            if let types = text("[Content_Types].xml") {
                setText("[Content_Types].xml", types.replacing(/<Override\b[^>]*\/xl\/calcChain\.xml"[^>]*\/>/, with: ""))
            }
        }
    }
}
