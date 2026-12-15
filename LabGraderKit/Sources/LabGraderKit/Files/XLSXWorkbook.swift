import Foundation

public enum XLSXError: Error, LocalizedError {
    case notAWorkbook
    case unreadable(String)

    public var errorDescription: String? {
        switch self {
        case .notAWorkbook: "The file isn't an Excel workbook (.xlsx)."
        case .unreadable(let part): "Part of the workbook couldn't be read (\(part))."
        }
    }
}

/// The cell values of an Excel workbook (.xlsx), as text.
///
/// Formulas give their last calculated value, as Excel saved it. Numbers
/// come back as Excel stores them ("0.5", "4").
public struct XLSXWorkbook: Sendable {
    public struct Sheet: Sendable {
        public let name: String
        /// Row number → column number → value. Both start at 1.
        let cells: [Int: [Int: String]]

        public var rowNumbers: [Int] { cells.keys.sorted() }

        public func value(row: Int, column: Int) -> String? {
            cells[row]?[column]
        }

        /// The rightmost column with a value in a row, or 0 for an empty row.
        public func lastColumn(inRow row: Int) -> Int {
            cells[row]?.keys.max() ?? 0
        }

        /// The values of one row, columns 1...count, with nil for empty cells.
        public func row(_ row: Int, columns count: Int) -> [String?] {
            guard count > 0 else { return [] }
            return (1...min(count, maxColumns)).map { cells[row]?[$0] }
        }
    }

    public let sheets: [Sheet]

    public init(url: URL) throws {
        try self.init(data: Data(contentsOf: url))
    }

    public init(data: Data) throws {
        let zip: ZipArchive
        do { zip = try ZipArchive(data: data) } catch { throw XLSXError.notAWorkbook }
        guard let workbookXML = try? zip.contents(of: "xl/workbook.xml") else { throw XLSXError.notAWorkbook }

        let relationships = (try? zip.contents(of: "xl/_rels/workbook.xml.rels"))
            .map(RelationshipsParser.parse) ?? [:]
        let sharedStrings = (try? zip.contents(of: "xl/sharedStrings.xml"))
            .map(SharedStringsParser.parse) ?? []

        var sheets: [Sheet] = []
        for (name, relationshipID) in WorkbookParser.parse(workbookXML) {
            guard let target = relationships[relationshipID] else { continue }
            let path = target.hasPrefix("/") ? String(target.dropFirst()) : "xl/" + target
            guard let xml = try? zip.contents(of: path) else {
                throw XLSXError.unreadable("sheet “\(name)”")
            }
            sheets.append(Sheet(name: name, cells: SheetParser.parse(xml, sharedStrings: sharedStrings)))
        }
        self.sheets = sheets
    }

    public func sheet(named name: String) -> Sheet? {
        sheets.first { $0.name == name }
    }

    /// Reads one sheet's XML, for a workbook that's being changed.
    static func sheet(named name: String, xml: Data, sharedStrings: Data?) -> Sheet {
        let strings = sharedStrings.map(SharedStringsParser.parse) ?? []
        return Sheet(name: name, cells: SheetParser.parse(xml, sharedStrings: strings))
    }
}

/// Excel's largest sheet: columns A to XFD and 1,048,576 rows. Cells
/// past these, which only a damaged or crafted file has, are ignored.
let maxColumns = 16_384
let maxRows = 1_048_576

/// Turns a cell reference's column letters into a number: A → 1, AB → 28.
/// Nil past column XFD.
func columnNumber(fromCellReference reference: String) -> Int? {
    var number = 0
    var sawLetter = false
    for scalar in reference.unicodeScalars {
        guard scalar.value >= 65 && scalar.value <= 90 else { break }
        number = number * 26 + Int(scalar.value - 64)
        guard number <= maxColumns else { return nil }
        sawLetter = true
    }
    return sawLetter ? number : nil
}

// MARK: - XML parsers

private final class WorkbookParser: NSObject, XMLParserDelegate {
    var sheets: [(String, String)] = []

    static func parse(_ data: Data) -> [(String, String)] {
        let delegate = WorkbookParser()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()
        return delegate.sheets
    }

    func parser(_ parser: XMLParser, didStartElement element: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String] = [:]) {
        guard element == "sheet", let name = attributes["name"] else { return }
        let id = attributes["r:id"] ?? attributes.first { $0.key.hasSuffix(":id") }?.value
        if let id { sheets.append((name, id)) }
    }
}

private final class RelationshipsParser: NSObject, XMLParserDelegate {
    var targets: [String: String] = [:]

    static func parse(_ data: Data) -> [String: String] {
        let delegate = RelationshipsParser()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()
        return delegate.targets
    }

    func parser(_ parser: XMLParser, didStartElement element: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String] = [:]) {
        if element == "Relationship", let id = attributes["Id"], let target = attributes["Target"] {
            targets[id] = target
        }
    }
}

final class SharedStringsParser: NSObject, XMLParserDelegate {
    var strings: [String] = []
    private var current = ""
    private var inText = false
    private var inPhonetic = false

    static func parse(_ data: Data) -> [String] {
        let delegate = SharedStringsParser()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()
        return delegate.strings
    }

    func parser(_ parser: XMLParser, didStartElement element: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String] = [:]) {
        switch element {
        case "si": current = ""
        case "t": inText = true
        case "rPh": inPhonetic = true   // pronunciation guides aren't part of the text
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inText && !inPhonetic { current += string }
    }

    func parser(_ parser: XMLParser, didEndElement element: String, namespaceURI: String?, qualifiedName: String?) {
        switch element {
        case "si": strings.append(current)
        case "t": inText = false
        case "rPh": inPhonetic = false
        default: break
        }
    }
}

final class SheetParser: NSObject, XMLParserDelegate {
    let sharedStrings: [String]
    var cells: [Int: [Int: String]] = [:]

    private var reference = ""
    private var type = ""
    private var value = ""
    private var inline = ""
    private var capturing: Capture?
    private var currentRow = 0
    private var columnInRow = 0

    private enum Capture { case value, inline }

    init(sharedStrings: [String]) {
        self.sharedStrings = sharedStrings
    }

    static func parse(_ data: Data, sharedStrings: [String]) -> [Int: [Int: String]] {
        let delegate = SheetParser(sharedStrings: sharedStrings)
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()
        return delegate.cells
    }

    func parser(_ parser: XMLParser, didStartElement element: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String] = [:]) {
        switch element {
        case "row":
            if let number = Int(attributes["r"] ?? ""), (1...maxRows).contains(number) {
                currentRow = number
            } else {
                currentRow = min(currentRow + 1, maxRows + 1)
            }
            columnInRow = 0
        case "c":
            reference = attributes["r"] ?? ""
            type = attributes["t"] ?? "n"
            value = ""
            inline = ""
        case "v": capturing = .value
        case "t" where type == "inlineStr": capturing = .inline
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        switch capturing {
        case .value: value += string
        case .inline: inline += string
        case nil: break
        }
    }

    func parser(_ parser: XMLParser, didEndElement element: String, namespaceURI: String?, qualifiedName: String?) {
        switch element {
        case "v", "t": capturing = nil
        case "c":
            columnInRow = min(columnInRow + 1, maxColumns + 1)
            let column = columnNumber(fromCellReference: reference) ?? columnInRow
            columnInRow = column
            let text: String
            switch type {
            case "s": text = Int(value).flatMap { sharedStrings.indices.contains($0) ? sharedStrings[$0] : nil } ?? ""
            case "inlineStr": text = inline
            case "b": text = value == "1" ? "TRUE" : "FALSE"
            default: text = value
            }
            if !text.isEmpty, column <= maxColumns, currentRow <= maxRows { cells[currentRow, default: [:]][column] = text }
        default: break
        }
    }
}
