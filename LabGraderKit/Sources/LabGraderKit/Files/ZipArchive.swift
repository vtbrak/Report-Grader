import Compression
import Foundation

public enum ZipError: Error, Equatable, LocalizedError {
    case notAZipFile
    case damaged(String)
    case unsupportedCompression(method: Int, path: String)
    case tooLarge(path: String)
    case missingEntry(String)

    public var errorDescription: String? {
        switch self {
        case .notAZipFile: "The file isn't a ZIP archive."
        case .damaged(let detail): "The ZIP archive is damaged (\(detail))."
        case .unsupportedCompression(_, let path): "“\(path)” is compressed in a way Lab Grader can't read."
        case .tooLarge(let path): "“\(path)” is too large to read."
        case .missingEntry(let path): "“\(path)” is missing from the archive."
        }
    }
}

/// Reads the files inside a ZIP archive. Excel workbooks (.xlsx) and D2L
/// submission downloads are both ZIP archives.
///
/// Supports the two compression methods those files use: stored (0) and
/// deflate (8). ZIP64 archives (over 4 GB) aren't supported.
public struct ZipArchive: Sendable {
    public struct Entry: Sendable, Equatable {
        public let path: String
        public let isDirectory: Bool
        public let uncompressedSize: Int
        let method: Int
        let compressedSize: Int
        let localHeaderOffset: Int
    }

    public let entries: [Entry]
    private let bytes: [UInt8]

    public init(url: URL) throws {
        try self.init(data: Data(contentsOf: url, options: .mappedIfSafe))
    }

    /// How many times its packed size a file may expand to…
    static let maxExpansion = 200
    /// …unless it's still this small (16 MB).
    static let alwaysAllowed = 16 << 20

    public init(data: Data) throws {
        let bytes = [UInt8](data)
        self.bytes = bytes
        entries = try Self.readCentralDirectory(bytes)
    }

    public func entry(_ path: String) -> Entry? {
        entries.first { $0.path == path }
    }

    /// The uncompressed contents of a file in the archive.
    public func contents(of path: String) throws -> Data {
        guard let entry = entry(path) else { throw ZipError.missingEntry(path) }
        return try contents(of: entry)
    }

    public func contents(of entry: Entry) throws -> Data {
        let header = entry.localHeaderOffset
        guard header + 30 <= bytes.count, read32(bytes, header) == 0x0403_4b50 else {
            throw ZipError.damaged("bad file header for \(entry.path)")
        }
        let nameLength = Int(read16(bytes, header + 26))
        let extraLength = Int(read16(bytes, header + 28))
        let start = header + 30 + nameLength + extraLength
        let end = start + entry.compressedSize
        guard end <= bytes.count else { throw ZipError.damaged("\(entry.path) runs past the end") }

        switch entry.method {
        case 0:
            return Data(bytes[start..<end])
        case 8:
            if entry.uncompressedSize == 0 { return Data() }
            // A file that expands to hundreds of times its packed size is a
            // "zip bomb", made to use up memory; real files don't do that.
            guard entry.uncompressedSize < 1 << 31,
                  entry.uncompressedSize <= Self.maxExpansion * max(entry.compressedSize, 1) || entry.uncompressedSize <= Self.alwaysAllowed
            else { throw ZipError.tooLarge(path: entry.path) }
            var output = [UInt8](repeating: 0, count: entry.uncompressedSize)
            let written = bytes.withUnsafeBufferPointer { source in
                output.withUnsafeMutableBufferPointer { destination in
                    // COMPRESSION_ZLIB is raw DEFLATE, which is what ZIP uses.
                    compression_decode_buffer(destination.baseAddress!, entry.uncompressedSize,
                                              source.baseAddress! + start, entry.compressedSize,
                                              nil, COMPRESSION_ZLIB)
                }
            }
            guard written == entry.uncompressedSize else {
                throw ZipError.damaged("couldn't expand \(entry.path)")
            }
            return Data(output)
        default:
            throw ZipError.unsupportedCompression(method: entry.method, path: entry.path)
        }
    }

    // MARK: Reading the directory

    private static func readCentralDirectory(_ bytes: [UInt8]) throws -> [Entry] {
        // The end-of-central-directory record is in the last 22 + 65,535 bytes.
        guard bytes.count >= 22 else { throw ZipError.notAZipFile }
        var eocd = -1
        let lowest = max(0, bytes.count - 22 - 65_535)
        var position = bytes.count - 22
        while position >= lowest {
            if read32(bytes, position) == 0x0605_4b50 { eocd = position; break }
            position -= 1
        }
        guard eocd >= 0 else { throw ZipError.notAZipFile }

        let count = Int(read16(bytes, eocd + 10))
        let directorySize = Int(read32(bytes, eocd + 12))
        let directoryOffset = Int(read32(bytes, eocd + 16))
        guard directoryOffset != 0xFFFF_FFFF, count != 0xFFFF else {
            throw ZipError.damaged("ZIP64 archives aren't supported")
        }
        guard directoryOffset + directorySize <= bytes.count else {
            throw ZipError.damaged("directory runs past the end")
        }

        var entries: [Entry] = []
        var cursor = directoryOffset
        for _ in 0..<count {
            guard cursor + 46 <= bytes.count, read32(bytes, cursor) == 0x0201_4b50 else {
                throw ZipError.damaged("bad directory entry")
            }
            let flags = read16(bytes, cursor + 8)
            let method = Int(read16(bytes, cursor + 10))
            let compressedSize = Int(read32(bytes, cursor + 20))
            let uncompressedSize = Int(read32(bytes, cursor + 24))
            let nameLength = Int(read16(bytes, cursor + 28))
            let extraLength = Int(read16(bytes, cursor + 30))
            let commentLength = Int(read16(bytes, cursor + 32))
            let localOffset = Int(read32(bytes, cursor + 42))
            guard cursor + 46 + nameLength <= bytes.count else { throw ZipError.damaged("bad file name") }
            let nameBytes = Array(bytes[(cursor + 46)..<(cursor + 46 + nameLength)])
            // Bit 11 marks UTF-8 names; older tools use the DOS character set,
            // and Latin-1 is the closest safe reading of that.
            let path = (flags & 0x0800 != 0 ? String(bytes: nameBytes, encoding: .utf8) : nil)
                ?? String(bytes: nameBytes, encoding: .utf8)
                ?? String(bytes: nameBytes, encoding: .isoLatin1)
                ?? ""
            entries.append(Entry(path: path, isDirectory: path.hasSuffix("/"),
                                 uncompressedSize: uncompressedSize, method: method,
                                 compressedSize: compressedSize, localHeaderOffset: localOffset))
            cursor += 46 + nameLength + extraLength + commentLength
        }
        return entries
    }
}

private func read16(_ bytes: [UInt8], _ offset: Int) -> UInt16 {
    UInt16(bytes[offset]) | UInt16(bytes[offset + 1]) << 8
}

private func read32(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
    UInt32(bytes[offset]) | UInt32(bytes[offset + 1]) << 8
        | UInt32(bytes[offset + 2]) << 16 | UInt32(bytes[offset + 3]) << 24
}
