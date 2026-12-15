import Compression
import Foundation

// A small PDF reader and writer, just enough to add pages and drawings to a
// student's PDF without rewriting what's already in it (an "incremental
// update": the new objects are appended after the original bytes).
//
// The export uses it only when redrawing a report would lose its text (see
// `FeedbackPDF`), so the student's own pages stay exactly as they were.
//
// Students make these files, so every number read from one (offsets,
// counts, lengths, widths) is checked before it's used: a damaged or
// crafted PDF must give an error, not crash the app or use up memory.

enum PDFError: Error, LocalizedError {
    case unreadable(String)
    case encrypted

    var errorDescription: String? {
        switch self {
        case .unreadable(let detail): "The PDF couldn't be read (\(detail))."
        case .encrypted: "The PDF is password-protected."
        }
    }
}

/// One PDF value.
indirect enum PDFObject: Equatable {
    case null
    case bool(Bool)
    case int(Int)
    case real(Double)
    /// The string's bytes, with escapes already undone.
    case string([UInt8])
    /// The name without its slash, with #xx escapes undone.
    case name(String)
    case array([PDFObject])
    case dictionary([String: PDFObject])
    case reference(Int, Int)
    /// A stream: its dictionary and its bytes as stored (still compressed).
    case stream([String: PDFObject], [UInt8])

    var dictionary: [String: PDFObject]? {
        switch self {
        case .dictionary(let entries), .stream(let entries, _): entries
        default: nil
        }
    }

    var array: [PDFObject]? {
        if case .array(let items) = self { return items }
        return nil
    }

    var int: Int? {
        switch self {
        case .int(let value): value
        case .real(let value): Int(value)
        default: nil
        }
    }

    var number: Double? {
        switch self {
        case .int(let value): Double(value)
        case .real(let value): value
        default: nil
        }
    }

    var name: String? {
        if case .name(let value) = self { return value }
        return nil
    }

    var reference: (Int, Int)? {
        if case .reference(let number, let generation) = self { return (number, generation) }
        return nil
    }

    subscript(key: String) -> PDFObject? { dictionary?[key] }

    // MARK: Writing

    /// The object as PDF text.
    func serialized() -> [UInt8] {
        var out: [UInt8] = []
        write(to: &out)
        return out
    }

    func write(to out: inout [UInt8]) {
        switch self {
        case .null: out += Array("null".utf8)
        case .bool(let value): out += Array((value ? "true" : "false").utf8)
        case .int(let value): out += Array(String(value).utf8)
        case .real(let value): out += Array(Self.format(value).utf8)
        case .string(let bytes):
            out.append(UInt8(ascii: "<"))
            for byte in bytes { out += Array(String(format: "%02X", byte).utf8) }
            out.append(UInt8(ascii: ">"))
        case .name(let name): out += Self.nameBytes(name)
        case .array(let items):
            out.append(UInt8(ascii: "["))
            for (index, item) in items.enumerated() {
                if index > 0 { out.append(UInt8(ascii: " ")) }
                item.write(to: &out)
            }
            out.append(UInt8(ascii: "]"))
        case .dictionary(let entries):
            Self.writeDictionary(entries, to: &out)
        case .reference(let number, let generation):
            out += Array("\(number) \(generation) R".utf8)
        case .stream(var entries, let bytes):
            entries["Length"] = .int(bytes.count)
            Self.writeDictionary(entries, to: &out)
            out += Array("\nstream\n".utf8)
            out += bytes
            out += Array("\nendstream".utf8)
        }
    }

    private static func writeDictionary(_ entries: [String: PDFObject], to out: inout [UInt8]) {
        out += Array("<<".utf8)
        for key in entries.keys.sorted() {
            out += nameBytes(key)
            out.append(UInt8(ascii: " "))
            entries[key]!.write(to: &out)
            out.append(UInt8(ascii: " "))
        }
        out += Array(">>".utf8)
    }

    static func format(_ value: Double) -> String {
        if value == value.rounded(), abs(value) < 1e9 { return String(Int(value)) }
        var text = String(format: "%.4f", value)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text
    }

    static func nameBytes(_ name: String) -> [UInt8] {
        var out: [UInt8] = [UInt8(ascii: "/")]
        for byte in name.unicodeScalars.map({ UInt8(truncatingIfNeeded: $0.value) }) {
            if byte < 0x21 || byte > 0x7E || PDFLexer.isDelimiter(byte) || byte == UInt8(ascii: "#") {
                out += Array(String(format: "#%02X", byte).utf8)
            } else {
                out.append(byte)
            }
        }
        return out
    }
}

// MARK: - Reading objects

struct PDFLexer {
    let bytes: [UInt8]
    var position: Int

    /// How deeply arrays and dictionaries may nest. Real files use a few
    /// levels; thousands would run the app out of stack.
    static let maxNesting = 256
    private var nesting = 0

    init(_ bytes: [UInt8], at position: Int = 0) {
        self.bytes = bytes
        self.position = min(max(position, 0), bytes.count)
    }

    static func isWhitespace(_ byte: UInt8) -> Bool {
        byte == 0x20 || byte == 0x0A || byte == 0x0D || byte == 0x09 || byte == 0x0C || byte == 0x00
    }

    static func isDelimiter(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "("), UInt8(ascii: ")"), UInt8(ascii: "<"), UInt8(ascii: ">"),
             UInt8(ascii: "["), UInt8(ascii: "]"), UInt8(ascii: "{"), UInt8(ascii: "}"),
             UInt8(ascii: "/"), UInt8(ascii: "%"): true
        default: false
        }
    }

    var atEnd: Bool { position >= bytes.count }

    mutating func skipWhitespace() {
        while position < bytes.count {
            let byte = bytes[position]
            if Self.isWhitespace(byte) {
                position += 1
            } else if byte == UInt8(ascii: "%") {
                while position < bytes.count, bytes[position] != 0x0A, bytes[position] != 0x0D { position += 1 }
            } else {
                break
            }
        }
    }

    /// A run of regular characters: a number, keyword, or the like.
    mutating func word() -> String {
        skipWhitespace()
        let start = position
        while position < bytes.count, !Self.isWhitespace(bytes[position]), !Self.isDelimiter(bytes[position]) {
            position += 1
        }
        guard start < position else { return "" }
        return String(decoding: bytes[start..<position], as: UTF8.self)
    }

    func peekWord() -> String {
        var copy = self
        return copy.word()
    }

    /// Reads one object. `int int R` is read as a reference.
    mutating func object() throws -> PDFObject {
        skipWhitespace()
        guard position < bytes.count else { throw PDFError.unreadable("ran out of data") }
        guard nesting < Self.maxNesting else { throw PDFError.unreadable("objects nested too deeply") }
        nesting += 1
        defer { nesting -= 1 }
        let byte = bytes[position]
        switch byte {
        case UInt8(ascii: "/"):
            position += 1
            return .name(nameText())
        case UInt8(ascii: "("):
            position += 1
            return .string(literalString())
        case UInt8(ascii: "<"):
            if position + 1 < bytes.count, bytes[position + 1] == UInt8(ascii: "<") {
                position += 2
                return .dictionary(try dictionaryEntries())
            }
            position += 1
            return .string(hexString())
        case UInt8(ascii: "["):
            position += 1
            var items: [PDFObject] = []
            while true {
                skipWhitespace()
                guard position < bytes.count else { throw PDFError.unreadable("unfinished array") }
                if bytes[position] == UInt8(ascii: "]") { position += 1; break }
                items.append(try object())
            }
            return .array(items)
        default:
            let text = word()
            switch text {
            case "true": return .bool(true)
            case "false": return .bool(false)
            case "null": return .null
            case "": throw PDFError.unreadable("unexpected character at \(position)")
            default: break
            }
            if let number = Int(text) {
                // Maybe "number generation R".
                var lookahead = self
                if let generation = Int(lookahead.word()), lookahead.word() == "R" {
                    self = lookahead
                    return .reference(number, generation)
                }
                return .int(number)
            }
            if let value = Double(text) { return .real(value) }
            if text.hasPrefix("."), let value = Double("0" + text) { return .real(value) }
            if text.hasPrefix("-."), let value = Double("-0" + text.dropFirst()) { return .real(value) }
            throw PDFError.unreadable("unknown word “\(text.prefix(20))”")
        }
    }

    private mutating func dictionaryEntries() throws -> [String: PDFObject] {
        var entries: [String: PDFObject] = [:]
        while true {
            skipWhitespace()
            guard position < bytes.count else { throw PDFError.unreadable("unfinished dictionary") }
            if bytes[position] == UInt8(ascii: ">") {
                position = min(position + 2, bytes.count)
                return entries
            }
            guard case .name(let key) = try object() else { throw PDFError.unreadable("dictionary key isn't a name") }
            entries[key] = try object()
        }
    }

    private mutating func nameText() -> String {
        var scalars: [UInt8] = []
        while position < bytes.count, !Self.isWhitespace(bytes[position]), !Self.isDelimiter(bytes[position]) {
            let byte = bytes[position]
            if byte == UInt8(ascii: "#"), position + 2 < bytes.count,
               let value = UInt8(String(decoding: bytes[(position + 1)...(position + 2)], as: UTF8.self), radix: 16) {
                scalars.append(value)
                position += 3
            } else {
                scalars.append(byte)
                position += 1
            }
        }
        return String(String.UnicodeScalarView(scalars.map { Unicode.Scalar($0) }))
    }

    private mutating func literalString() -> [UInt8] {
        var out: [UInt8] = []
        var depth = 1
        while position < bytes.count {
            let byte = bytes[position]
            position += 1
            switch byte {
            case UInt8(ascii: "\\"):
                guard position < bytes.count else { return out }
                let next = bytes[position]
                position += 1
                switch next {
                case UInt8(ascii: "n"): out.append(0x0A)
                case UInt8(ascii: "r"): out.append(0x0D)
                case UInt8(ascii: "t"): out.append(0x09)
                case UInt8(ascii: "b"): out.append(0x08)
                case UInt8(ascii: "f"): out.append(0x0C)
                case 0x0D:
                    if position < bytes.count, bytes[position] == 0x0A { position += 1 }
                case 0x0A: break
                case UInt8(ascii: "0")...UInt8(ascii: "7"):
                    var value = Int(next - UInt8(ascii: "0"))
                    for _ in 0..<2 {
                        guard position < bytes.count, (UInt8(ascii: "0")...UInt8(ascii: "7")).contains(bytes[position]) else { break }
                        value = value * 8 + Int(bytes[position] - UInt8(ascii: "0"))
                        position += 1
                    }
                    out.append(UInt8(truncatingIfNeeded: value))
                default: out.append(next)
                }
            case UInt8(ascii: "("):
                depth += 1
                out.append(byte)
            case UInt8(ascii: ")"):
                depth -= 1
                if depth == 0 { return out }
                out.append(byte)
            default:
                out.append(byte)
            }
        }
        return out
    }

    private mutating func hexString() -> [UInt8] {
        var digits: [UInt8] = []
        while position < bytes.count, bytes[position] != UInt8(ascii: ">") {
            if let value = Self.hexValue(bytes[position]) { digits.append(value) }
            position += 1
        }
        position += 1
        if digits.count % 2 == 1 { digits.append(0) }
        return stride(from: 0, to: digits.count, by: 2).map { digits[$0] << 4 | digits[$0 + 1] }
    }

    static func hexValue(_ byte: UInt8) -> UInt8? {
        switch byte {
        case UInt8(ascii: "0")...UInt8(ascii: "9"): byte - UInt8(ascii: "0")
        case UInt8(ascii: "a")...UInt8(ascii: "f"): byte - UInt8(ascii: "a") + 10
        case UInt8(ascii: "A")...UInt8(ascii: "F"): byte - UInt8(ascii: "A") + 10
        default: nil
        }
    }
}

// MARK: - The document

/// Reads a PDF's objects through its cross-reference sections (tables,
/// cross-reference streams, or both) and object streams.
final class PDFReader {
    enum Location {
        case offset(Int)
        case compressed(stream: Int, index: Int)
    }

    let bytes: [UInt8]
    private(set) var locations: [Int: Location] = [:]
    private(set) var generations: [Int: Int] = [:]
    /// The newest trailer.
    private(set) var trailer: [String: PDFObject] = [:]
    /// Where the newest cross-reference section starts.
    private(set) var lastXRefOffset = 0
    /// Whether the newest section is a cross-reference stream (rather than a table).
    private(set) var lastXRefIsStream = false
    private var cache: [Int: PDFObject] = [:]
    private var objectStreams: [Int: (bytes: [UInt8], offsets: [Int: Int])] = [:]

    init(data: Data) throws {
        bytes = [UInt8](data)
        guard let start = Self.startXRef(in: bytes) else { throw PDFError.unreadable("no startxref") }
        lastXRefOffset = start
        var offset: Int? = start
        var seen = Set<Int>()
        var first = true
        while let current = offset, !seen.contains(current) {
            seen.insert(current)
            let section = try readSection(at: current)
            if first {
                trailer = section.trailer
                lastXRefIsStream = section.isStream
                first = false
            }
            offset = section.trailer["Prev"]?.int
        }
        if trailer["Encrypt"] != nil { throw PDFError.encrypted }
        guard trailer["Root"]?.reference != nil else { throw PDFError.unreadable("no document catalog") }
    }

    /// The highest object number in use, plus one.
    var size: Int {
        max(trailer["Size"]?.int ?? 0, (locations.keys.max() ?? 0) + 1)
    }

    static func startXRef(in bytes: [UInt8]) -> Int? {
        let marker = Array("startxref".utf8)
        var index = bytes.count - marker.count
        let lowest = max(0, bytes.count - 4096)
        while index >= lowest {
            if bytes[index] == marker[0], Array(bytes[index..<(index + marker.count)]) == marker {
                var lexer = PDFLexer(bytes, at: index + marker.count)
                return Int(lexer.word())
            }
            index -= 1
        }
        return nil
    }

    private func record(_ number: Int, _ location: Location, generation: Int) {
        // Newer sections are read first, so the first entry for a number wins.
        guard locations[number] == nil else { return }
        locations[number] = location
        generations[number] = generation
    }

    private func readSection(at offset: Int) throws -> (trailer: [String: PDFObject], isStream: Bool) {
        guard offset >= 0, offset < bytes.count else { throw PDFError.unreadable("cross-reference offset out of range") }
        var lexer = PDFLexer(bytes, at: offset)
        if lexer.peekWord() == "xref" {
            _ = lexer.word()
            while true {
                let next = lexer.peekWord()
                if next == "trailer" { _ = lexer.word(); break }
                // Each entry takes 20 bytes, so a count bigger than the file is wrong.
                guard let start = Int(lexer.word()), let count = Int(lexer.word()),
                      start >= 0, count >= 0, count <= bytes.count / 18, start <= Int(Int32.max) else {
                    throw PDFError.unreadable("bad cross-reference table")
                }
                for index in 0..<count {
                    guard let entryOffset = Int(lexer.word()), let generation = Int(lexer.word()) else {
                        throw PDFError.unreadable("bad cross-reference entry")
                    }
                    let kind = lexer.word()
                    let number = start + index
                    // Free entries are skipped: in a "hybrid" file they stand
                    // for objects the cross-reference stream lists instead.
                    if kind == "n", entryOffset > 0 {
                        record(number, .offset(entryOffset), generation: generation)
                    }
                }
            }
            guard case .dictionary(let trailer) = try lexer.object() else {
                throw PDFError.unreadable("bad trailer")
            }
            // A "hybrid" file also lists objects in a cross-reference stream.
            if let streamOffset = trailer["XRefStm"]?.int {
                _ = try? readSection(at: streamOffset)
            }
            return (trailer, false)
        }

        // A cross-reference stream: "n g obj << /Type /XRef … >> stream".
        let (_, object) = try indirectObject(at: offset)
        guard case .stream(let dictionary, _) = object, dictionary["Type"]?.name == "XRef" else {
            throw PDFError.unreadable("no cross-reference section at \(offset)")
        }
        let data = try decodedStream(object)
        let widths = dictionary["W"]?.array?.compactMap(\.int) ?? []
        guard widths.count == 3, widths.allSatisfy({ (0...8).contains($0) }), widths.reduce(0, +) > 0 else {
            throw PDFError.unreadable("bad cross-reference stream")
        }
        let size = dictionary["Size"]?.int ?? 0
        let index = dictionary["Index"]?.array?.compactMap(\.int) ?? [0, size]
        let rowLength = widths.reduce(0, +)
        var cursor = 0
        func field(_ width: Int) -> Int {
            var value = 0
            for _ in 0..<width {
                value = value << 8 | Int(cursor < data.count ? data[cursor] : 0)
                cursor += 1
            }
            return value
        }
        for pair in stride(from: 0, to: index.count - 1, by: 2) {
            let start = index[pair], count = index[pair + 1]
            guard start >= 0, count >= 0, start <= Int(Int32.max), count <= data.count / rowLength else {
                throw PDFError.unreadable("bad cross-reference stream index")
            }
            for number in start..<(start + count) {
                guard cursor + rowLength <= data.count else { break }
                let kind = widths[0] == 0 ? 1 : field(widths[0])
                let second = field(widths[1])
                let third = field(widths[2])
                switch kind {
                case 1: record(number, .offset(second), generation: third)
                case 2: record(number, .compressed(stream: second, index: third), generation: 0)
                default: break
                }
            }
        }
        return (dictionary, true)
    }

    /// Reads "n g obj … endobj" at an offset.
    func indirectObject(at offset: Int) throws -> (Int, PDFObject) {
        guard offset >= 0, offset < bytes.count else { throw PDFError.unreadable("object offset out of range") }
        var lexer = PDFLexer(bytes, at: offset)
        guard let number = Int(lexer.word()), Int(lexer.word()) != nil, lexer.word() == "obj" else {
            throw PDFError.unreadable("no object at \(offset)")
        }
        let object = try lexer.object()
        guard case .dictionary(let dictionary) = object, lexer.peekWord() == "stream" else {
            return (number, object)
        }
        _ = lexer.word()
        var start = lexer.position
        if start < bytes.count, bytes[start] == 0x0D { start += 1 }
        if start < bytes.count, bytes[start] == 0x0A { start += 1 }
        var length = -1
        switch dictionary["Length"] {
        case .int(let value)?: length = value
        case .reference(let lengthNumber, _)?:
            if lengthNumber != number, case .int(let value)? = try? self.object(lengthNumber) { length = value }
        default: break
        }
        let endMarker = Array("endstream".utf8)
        if length < 0 || length > bytes.count - start
            || !Self.matches(endMarker, in: bytes, near: start + length) {
            // Find "endstream" instead of trusting a missing or wrong length.
            var end = start
            while end + endMarker.count <= bytes.count, Array(bytes[end..<(end + endMarker.count)]) != endMarker { end += 1 }
            guard end + endMarker.count <= bytes.count else { throw PDFError.unreadable("unfinished stream") }
            var trimmed = end
            if trimmed > start, bytes[trimmed - 1] == 0x0A { trimmed -= 1 }
            if trimmed > start, bytes[trimmed - 1] == 0x0D { trimmed -= 1 }
            length = trimmed - start
        }
        return (number, .stream(dictionary, Array(bytes[start..<(start + length)])))
    }

    private static func matches(_ marker: [UInt8], in bytes: [UInt8], near position: Int) -> Bool {
        var index = position
        while index < bytes.count, PDFLexer.isWhitespace(bytes[index]) { index += 1 }
        return index + marker.count <= bytes.count && Array(bytes[index..<(index + marker.count)]) == marker
    }

    /// The object with this number, or nil if there's none.
    func object(_ number: Int) throws -> PDFObject? {
        if let cached = cache[number] { return cached }
        guard let location = locations[number] else { return nil }
        let object: PDFObject
        switch location {
        case .offset(let offset):
            object = try indirectObject(at: offset).1
        case .compressed(let streamNumber, let index):
            object = try compressedObject(number, inStream: streamNumber, index: index)
        }
        cache[number] = object
        return object
    }

    private func compressedObject(_ number: Int, inStream streamNumber: Int, index: Int) throws -> PDFObject {
        if objectStreams[streamNumber] == nil {
            guard let stream = try object(streamNumber), case .stream(let dictionary, _) = stream else {
                throw PDFError.unreadable("missing object stream \(streamNumber)")
            }
            let data = try decodedStream(stream)
            let count = dictionary["N"]?.int ?? 0
            let first = dictionary["First"]?.int ?? 0
            guard count >= 0, count <= data.count, first >= 0, first <= data.count else {
                throw PDFError.unreadable("bad object stream \(streamNumber)")
            }
            var lexer = PDFLexer(data)
            var offsets: [Int: Int] = [:]
            for _ in 0..<count {
                guard let objectNumber = Int(lexer.word()), let objectOffset = Int(lexer.word()),
                      objectOffset >= 0, objectOffset <= data.count - first else { break }
                offsets[objectNumber] = first + objectOffset
            }
            objectStreams[streamNumber] = (data, offsets)
        }
        guard let entry = objectStreams[streamNumber], let offset = entry.offsets[number] else {
            throw PDFError.unreadable("object \(number) missing from its object stream")
        }
        var lexer = PDFLexer(entry.bytes, at: offset)
        return try lexer.object()
    }

    /// Follows references to the object they point at.
    func resolve(_ object: PDFObject?) -> PDFObject? {
        var current = object
        var hops = 0
        while case .reference(let number, _)? = current, hops < 32 {
            current = try? self.object(number)
            hops += 1
        }
        return current
    }

    // MARK: Streams

    /// A stream's bytes with its filters undone. Only FlateDecode (with or
    /// without PNG predictors) is supported, which is what cross-reference
    /// streams, object streams, and page contents use in practice.
    func decodedStream(_ object: PDFObject) throws -> [UInt8] {
        guard case .stream(let dictionary, let raw) = object else { throw PDFError.unreadable("not a stream") }
        let filters: [String]
        switch resolve(dictionary["Filter"]) {
        case .name(let name)?: filters = [name]
        case .array(let items)?: filters = items.compactMap { resolve($0)?.name }
        default: filters = []
        }
        let parameters: [PDFObject?]
        switch resolve(dictionary["DecodeParms"]) {
        case .array(let items)?: parameters = items.map { resolve($0) }
        case let single?: parameters = [single]
        case nil: parameters = []
        }
        var data = raw
        for (index, filter) in filters.enumerated() {
            guard filter == "FlateDecode" || filter == "Fl" else {
                throw PDFError.unreadable("unsupported stream filter \(filter)")
            }
            data = try Self.inflate(data)
            if let parameter = parameters.indices.contains(index) ? parameters[index]?.dictionary : nil,
               let predictor = parameter["Predictor"]?.int, predictor >= 10 {
                data = try Self.unpredict(data, columns: parameter["Columns"]?.int ?? 1,
                                          colors: parameter["Colors"]?.int ?? 1,
                                          bitsPerComponent: parameter["BitsPerComponent"]?.int ?? 8)
            }
        }
        return data
    }

    static func inflate(_ data: [UInt8]) throws -> [UInt8] {
        // FlateDecode data is zlib: a 2-byte header, raw deflate, a checksum.
        var body = data
        if body.count >= 2, body[0] & 0x0F == 8, (UInt16(body[0]) << 8 | UInt16(body[1])) % 31 == 0 {
            body.removeFirst(2)
        }
        // Expanded in pieces, stopping at a limit, so a "zip bomb" stream
        // can't use up memory.
        var out: [UInt8] = []
        do {
            let filter = try OutputFilter(.decompress, using: .zlib) { chunk in
                guard let chunk else { return }
                guard out.count + chunk.count <= maxInflatedSize else { throw PDFError.unreadable("a stream is too large") }
                out += chunk
            }
            try filter.write(Data(body))
            try filter.finalize()
        } catch let error as PDFError {
            throw error
        } catch {
            throw PDFError.unreadable("couldn't expand a stream")
        }
        return out
    }

    /// The most one stream may expand to (256 MB).
    static let maxInflatedSize = 256 << 20

    static func unpredict(_ data: [UInt8], columns: Int, colors: Int, bitsPerComponent: Int) throws -> [UInt8] {
        guard (1...(1 << 20)).contains(columns), (1...32).contains(colors), [1, 2, 4, 8, 16].contains(bitsPerComponent) else {
            throw PDFError.unreadable("bad predictor settings")
        }
        let bytesPerPixel = max(1, colors * bitsPerComponent / 8)
        let rowLength = (columns * colors * bitsPerComponent + 7) / 8
        var out: [UInt8] = []
        var previous = [UInt8](repeating: 0, count: rowLength)
        var cursor = 0
        while cursor + 1 + rowLength <= data.count {
            let type = data[cursor]
            var row = Array(data[(cursor + 1)...(cursor + rowLength)])
            for i in 0..<rowLength {
                let left = i >= bytesPerPixel ? Int(row[i - bytesPerPixel]) : 0
                let up = Int(previous[i])
                let upLeft = i >= bytesPerPixel ? Int(previous[i - bytesPerPixel]) : 0
                let add: Int
                switch type {
                case 0: add = 0
                case 1: add = left
                case 2: add = up
                case 3: add = (left + up) / 2
                case 4:
                    let estimate = left + up - upLeft
                    let (dl, du, dul) = (abs(estimate - left), abs(estimate - up), abs(estimate - upLeft))
                    add = dl <= du && dl <= dul ? left : (du <= dul ? up : upLeft)
                default: throw PDFError.unreadable("unknown PNG predictor \(type)")
                }
                row[i] = UInt8(truncatingIfNeeded: Int(row[i]) + add)
            }
            out += row
            previous = row
            cursor += 1 + rowLength
        }
        return out
    }

    // MARK: Pages

    struct Page {
        var number: Int
        var generation: Int
        var dictionary: [String: PDFObject]
        /// Values the page takes from the page tree above it.
        var inherited: [String: PDFObject]

        func value(_ key: String) -> PDFObject? { dictionary[key] ?? inherited[key] }
    }

    var catalog: [String: PDFObject]? { resolve(trailer["Root"])?.dictionary }

    /// The page tree's top node.
    var pagesReference: (Int, Int)? { catalog?["Pages"]?.reference }

    func pages() throws -> [Page] {
        guard let (number, generation) = pagesReference else { throw PDFError.unreadable("no page tree") }
        var pages: [Page] = []
        var visited = Set<Int>()
        func walk(_ number: Int, _ generation: Int, inherited: [String: PDFObject], depth: Int = 0) throws {
            guard depth < PDFLexer.maxNesting else { throw PDFError.unreadable("page tree nested too deeply") }
            guard !visited.contains(number), let node = try object(number)?.dictionary else { return }
            visited.insert(number)
            if node["Type"]?.name == "Pages" || node["Kids"] != nil {
                var passed = inherited
                for key in ["Resources", "MediaBox", "CropBox", "Rotate"] where node[key] != nil {
                    passed[key] = node[key]
                }
                for kid in resolve(node["Kids"])?.array ?? [] {
                    guard let (kidNumber, kidGeneration) = kid.reference else { continue }
                    try walk(kidNumber, kidGeneration, inherited: passed, depth: depth + 1)
                }
            } else {
                pages.append(Page(number: number, generation: generation, dictionary: node, inherited: inherited))
            }
        }
        try walk(number, generation, inherited: [:])
        return pages
    }

    /// A page's content streams, decoded and joined.
    func contents(of page: Page) throws -> [UInt8] {
        var out: [UInt8] = []
        for item in contentReferences(of: page) {
            guard let stream = resolve(item) else { continue }
            out += try decodedStream(stream)
            out.append(0x0A)
        }
        return out
    }

    /// The page's /Contents as a list, whether it's one stream or an array.
    func contentReferences(of page: Page) -> [PDFObject] {
        guard let contents = page.dictionary["Contents"] else { return [] }
        if case .reference = contents, let resolved = resolve(contents), case .array(let items) = resolved {
            return items
        }
        if case .array(let items) = contents { return items }
        return [contents]
    }
}

// MARK: - Writing an update

/// Collects new and changed objects and appends them to the original PDF.
final class PDFUpdateWriter {
    let reader: PDFReader
    private(set) var nextNumber: Int
    private var objects: [(number: Int, generation: Int, object: PDFObject)] = []

    init(reader: PDFReader) {
        self.reader = reader
        nextNumber = reader.size
    }

    /// Adds a new object and returns a reference to it.
    func add(_ object: PDFObject) -> PDFObject {
        let number = reserve()
        set(number, object)
        return .reference(number, 0)
    }

    func reserve() -> Int {
        defer { nextNumber += 1 }
        return nextNumber
    }

    func set(_ number: Int, _ object: PDFObject, generation: Int = 0) {
        objects.removeAll { $0.number == number }
        objects.append((number, generation, object))
    }

    /// Copies an object from another PDF, with everything it refers to.
    /// `map` remembers what's been copied, so shared objects are copied once.
    func copy(_ object: PDFObject, from source: PDFReader, map: inout [Int: Int]) -> PDFObject {
        switch object {
        case .reference(let number, _):
            if let copied = map[number] { return .reference(copied, 0) }
            let newNumber = reserve()
            map[number] = newNumber
            let original = (try? source.object(number)) ?? .null
            set(newNumber, copy(original, from: source, map: &map))
            return .reference(newNumber, 0)
        case .array(let items):
            return .array(items.map { copy($0, from: source, map: &map) })
        case .dictionary(let entries):
            return .dictionary(entries.mapValues { copy($0, from: source, map: &map) })
        case .stream(let entries, let bytes):
            var copied = entries.mapValues { copy($0, from: source, map: &map) }
            copied["Length"] = .int(bytes.count)
            return .stream(copied, bytes)
        default:
            return object
        }
    }

    /// The original bytes followed by the new objects and a cross-reference
    /// section that points back to the original's.
    func finish() -> Data {
        var out = reader.bytes
        if out.last != 0x0A { out.append(0x0A) }
        var offsets: [(number: Int, generation: Int, offset: Int)] = []
        for entry in objects.sorted(by: { $0.number < $1.number }) {
            offsets.append((entry.number, entry.generation, out.count))
            out += Array("\(entry.number) \(entry.generation) obj\n".utf8)
            entry.object.write(to: &out)
            out += Array("\nendobj\n".utf8)
        }

        var trailer: [String: PDFObject] = [:]
        for key in ["Root", "Info", "ID"] {
            if let value = reader.trailer[key] { trailer[key] = value }
        }
        trailer["Prev"] = .int(reader.lastXRefOffset)

        if reader.lastXRefIsStream {
            // Answer a cross-reference stream with one, for readers that
            // don't mix the two kinds.
            let streamNumber = nextNumber
            let xrefOffset = out.count
            let all = offsets + [(streamNumber, 0, xrefOffset)]
            var data: [UInt8] = []
            var index: [PDFObject] = []
            for entry in all {
                index += [.int(entry.number), .int(1)]
                data.append(1)
                for shift in [24, 16, 8, 0] { data.append(UInt8(truncatingIfNeeded: entry.offset >> shift)) }
                data.append(UInt8(truncatingIfNeeded: entry.generation >> 8))
                data.append(UInt8(truncatingIfNeeded: entry.generation))
            }
            trailer["Type"] = .name("XRef")
            trailer["Size"] = .int(streamNumber + 1)
            trailer["W"] = .array([.int(1), .int(4), .int(2)])
            trailer["Index"] = .array(index)
            out += Array("\(streamNumber) 0 obj\n".utf8)
            PDFObject.stream(trailer, data).write(to: &out)
            out += Array("\nendobj\nstartxref\n\(xrefOffset)\n%%EOF\n".utf8)
        } else {
            let xrefOffset = out.count
            out += Array("xref\n".utf8)
            for entry in offsets {
                out += Array("\(entry.number) 1\n".utf8)
                out += Array(String(format: "%010d %05d n\r\n", entry.offset, entry.generation).utf8)
            }
            trailer["Size"] = .int(nextNumber)
            out += Array("trailer\n".utf8)
            PDFObject.dictionary(trailer).write(to: &out)
            out += Array("\nstartxref\n\(xrefOffset)\n%%EOF\n".utf8)
        }
        return Data(out)
    }
}
