import Foundation

/// Reads and writes comma-separated files the way Excel and D2L do:
/// quoted fields may hold commas, quotes ("" inside quotes), and line breaks.
public enum CSV {
    public static func parse(_ text: String) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var inQuotes = false
        var iterator = text.unicodeScalars.makeIterator()
        var pending: Unicode.Scalar? = nil

        func endField() { row.append(field); field = "" }
        func endRow() {
            endField()
            if !(row.count == 1 && row[0].isEmpty) { rows.append(row) }
            row = []
        }

        while let scalar = pending ?? iterator.next() {
            pending = nil
            if inQuotes {
                if scalar == "\"" {
                    let next = iterator.next()
                    if next == "\"" {
                        field.unicodeScalars.append("\"")
                    } else {
                        inQuotes = false
                        pending = next
                    }
                } else {
                    field.unicodeScalars.append(scalar)
                }
                continue
            }
            switch scalar {
            case "\"" where field.isEmpty: inQuotes = true
            case ",": endField()
            case "\r":
                let next = iterator.next()
                if next != "\n" { pending = next }
                endRow()
            case "\n": endRow()
            case "\u{FEFF}" where rows.isEmpty && row.isEmpty && field.isEmpty:
                break   // byte-order mark at the start of the file
            default: field.unicodeScalars.append(scalar)
            }
        }
        if !field.isEmpty || !row.isEmpty { endRow() }
        return rows
    }

    /// Reads a CSV file, trying UTF-8 first and then the Windows and Mac
    /// encodings Excel sometimes uses.
    public static func read(_ url: URL) throws -> [[String]] {
        let data = try Data(contentsOf: url)
        for encoding in [String.Encoding.utf8, .windowsCP1252, .macOSRoman] {
            if let text = String(data: data, encoding: encoding) { return parse(text) }
        }
        throw CocoaError(.fileReadInapplicableStringEncoding)
    }

    /// Text that Excel won't treat as a formula: a field starting with
    /// = + - @ (or a tab or return) gets a leading apostrophe.
    public static func inert(_ field: String) -> String {
        guard let first = field.unicodeScalars.first, "=+-@\t\r".unicodeScalars.contains(first) else { return field }
        return "'" + field
    }

    /// One CSV line, quoting fields that need it.
    public static func line(_ fields: [String]) -> String {
        fields.map { field in
            if field.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" }) {
                return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
            }
            return field
        }.joined(separator: ",")
    }
}
