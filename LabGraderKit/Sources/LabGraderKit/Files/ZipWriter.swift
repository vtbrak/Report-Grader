import Compression
import Foundation

/// Writes a ZIP archive: the ZIP files D2L takes for bulk feedback, and
/// Excel workbooks (.xlsx), which are ZIP archives too.
///
/// Files are compressed with deflate when that makes them smaller, and
/// stored as they are otherwise. Names are written as UTF-8.
public struct ZipWriter {
    private var output = Data()
    private var directory = Data()
    private var count = 0
    private var names = Set<String>()
    private let modified: (time: UInt16, date: UInt16)

    public init(modified: Date = .now) {
        self.modified = Self.dosDateTime(modified)
    }

    /// Adds a file. A name already in the archive is skipped, so a later
    /// copy never hides an earlier one.
    public mutating func add(_ path: String, data: Data) {
        guard !names.contains(path) else { return }
        names.insert(path)

        let crc = CRC32.checksum(data)
        var method: UInt16 = 0
        var stored = data
        if data.count > 64, let packed = Self.deflate(data), packed.count < data.count {
            method = 8
            stored = packed
        }
        let name = Data(path.utf8)
        let offset = UInt32(output.count)
        let flags: UInt16 = 0x0800   // names are UTF-8

        var local = Data()
        local.append32(0x0403_4b50)
        local.append16(20)                    // version needed
        local.append16(flags)
        local.append16(method)
        local.append16(modified.time)
        local.append16(modified.date)
        local.append32(crc)
        local.append32(UInt32(stored.count))
        local.append32(UInt32(data.count))
        local.append16(UInt16(name.count))
        local.append16(0)                     // extra field length
        local.append(name)
        output.append(local)
        output.append(stored)

        directory.append32(0x0201_4b50)
        directory.append16(0x031E)            // made by: Unix, ZIP 3.0
        directory.append16(20)
        directory.append16(flags)
        directory.append16(method)
        directory.append16(modified.time)
        directory.append16(modified.date)
        directory.append32(crc)
        directory.append32(UInt32(stored.count))
        directory.append32(UInt32(data.count))
        directory.append16(UInt16(name.count))
        directory.append16(0)                 // extra
        directory.append16(0)                 // comment
        directory.append16(0)                 // disk
        directory.append16(0)                 // internal attributes
        directory.append32(0o100644 << 16)    // external: a regular file, rw-r--r--
        directory.append32(offset)
        directory.append(name)
        count += 1
    }

    /// The finished archive.
    public func finish() -> Data {
        var data = output
        let directoryOffset = UInt32(data.count)
        data.append(directory)
        data.append32(0x0605_4b50)
        data.append16(0)
        data.append16(0)
        data.append16(UInt16(count))
        data.append16(UInt16(count))
        data.append32(UInt32(directory.count))
        data.append32(directoryOffset)
        data.append16(0)
        return data
    }

    /// Raw deflate, the way ZIP stores it.
    static func deflate(_ data: Data) -> Data? {
        let capacity = data.count + data.count / 10 + 1024
        var buffer = [UInt8](repeating: 0, count: capacity)
        let written = data.withUnsafeBytes { source in
            buffer.withUnsafeMutableBufferPointer { destination in
                compression_encode_buffer(destination.baseAddress!, capacity,
                                          source.bindMemory(to: UInt8.self).baseAddress!, data.count,
                                          nil, COMPRESSION_ZLIB)
            }
        }
        return written > 0 ? Data(buffer.prefix(written)) : nil
    }

    static func dosDateTime(_ date: Date) -> (time: UInt16, date: UInt16) {
        let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let year = max(1980, parts.year ?? 1980)
        let time = UInt16((parts.hour ?? 0) << 11 | (parts.minute ?? 0) << 5 | (parts.second ?? 0) / 2)
        let day = UInt16((year - 1980) << 9 | (parts.month ?? 1) << 5 | (parts.day ?? 1))
        return (time, day)
    }
}

/// The CRC-32 checksum ZIP files use.
enum CRC32 {
    static let table: [UInt32] = (0..<256).map { index in
        var value = UInt32(index)
        for _ in 0..<8 {
            value = value & 1 == 1 ? 0xEDB8_8320 ^ (value >> 1) : value >> 1
        }
        return value
    }

    static func checksum(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        data.withUnsafeBytes { bytes in
            for byte in bytes {
                crc = table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
            }
        }
        return crc ^ 0xFFFF_FFFF
    }
}

extension Data {
    mutating func append16(_ value: UInt16) {
        append(UInt8(value & 0xFF))
        append(UInt8(value >> 8))
    }

    mutating func append32(_ value: UInt32) {
        append16(UInt16(value & 0xFFFF))
        append16(UInt16(value >> 16))
    }
}
