import Foundation
import Compression

/// Pure-Swift minimal ZIP reader & writer backed by Apple's Compression framework.
/// Supports Stored (0) and Deflated (8) entries for XLSX/DOCX import and .timaibak archives.
public enum MiniZip {
    public enum ZipError: LocalizedError {
        case invalidArchive
        case unsupportedCompression(UInt16)
        case decompressionFailed
        case entryNotFound(String)

        public var errorDescription: String? {
            switch self {
            case .invalidArchive: return "ZIP 文件结构无效或已损坏"
            case .unsupportedCompression(let m): return "不支持的 ZIP 压缩方式（\(m)）"
            case .decompressionFailed: return "ZIP 条目解压失败"
            case .entryNotFound(let n): return "缺少必需的条目：\(n)"
            }
        }
    }

    public struct Entry {
        public let name: String
        public let compressionMethod: UInt16
        public let compressedSize: UInt32
        public let uncompressedSize: UInt32
        public let localHeaderOffset: UInt32
    }

    public static func readEntries(from archive: Data) throws -> [Entry] {
        let bytes = [UInt8](archive)
        guard bytes.count >= 22 else { throw ZipError.invalidArchive }

        // Locate End of Central Directory signature 0x06054b50
        let maxSearch = min(bytes.count, 65557)
        var eocdOffset: Int?
        var i = bytes.count - 22
        let lowerBound = max(0, bytes.count - maxSearch)
        while i >= lowerBound {
            if bytes[i] == 0x50 && bytes[i + 1] == 0x4b && bytes[i + 2] == 0x05 && bytes[i + 3] == 0x06 {
                eocdOffset = i
                break
            }
            if i == 0 { break }
            i -= 1
        }
        guard let eocd = eocdOffset else { throw ZipError.invalidArchive }

        let totalEntries = Int(readU16(bytes, eocd + 10))
        let cdOffset = Int(readU32(bytes, eocd + 16))
        guard cdOffset >= 0 && cdOffset <= bytes.count else { throw ZipError.invalidArchive }

        var entries: [Entry] = []
        var cursor = cdOffset
        for _ in 0..<totalEntries {
            guard cursor + 46 <= bytes.count,
                  bytes[cursor] == 0x50, bytes[cursor + 1] == 0x4b,
                  bytes[cursor + 2] == 0x01, bytes[cursor + 3] == 0x02 else {
                break
            }
            let method = readU16(bytes, cursor + 10)
            let compSize = readU32(bytes, cursor + 20)
            let uncompSize = readU32(bytes, cursor + 24)
            let nameLen = Int(readU16(bytes, cursor + 28))
            let extraLen = Int(readU16(bytes, cursor + 30))
            let commentLen = Int(readU16(bytes, cursor + 32))
            let localOffset = readU32(bytes, cursor + 42)
            let nameStart = cursor + 46
            guard nameStart + nameLen <= bytes.count else { break }
            let nameData = Data(bytes[nameStart..<(nameStart + nameLen)])
            let name = String(data: nameData, encoding: .utf8) ?? String(data: nameData, encoding: .isoLatin1) ?? ""
            entries.append(Entry(
                name: name,
                compressionMethod: method,
                compressedSize: compSize,
                uncompressedSize: uncompSize,
                localHeaderOffset: localOffset
            ))
            cursor = nameStart + nameLen + extraLen + commentLen
        }
        return entries
    }

    public static func extractEntry(named name: String, from archive: Data) throws -> Data {
        let entries = try readEntries(from: archive)
        guard let entry = entries.first(where: { $0.name == name }) else {
            throw ZipError.entryNotFound(name)
        }
        return try extract(entry, from: archive)
    }

    public static func extract(_ entry: Entry, from archive: Data) throws -> Data {
        let bytes = [UInt8](archive)
        let off = Int(entry.localHeaderOffset)
        guard off + 30 <= bytes.count,
              bytes[off] == 0x50, bytes[off + 1] == 0x4b,
              bytes[off + 2] == 0x03, bytes[off + 3] == 0x04 else {
            throw ZipError.invalidArchive
        }
        let nameLen = Int(readU16(bytes, off + 26))
        let extraLen = Int(readU16(bytes, off + 28))
        let dataStart = off + 30 + nameLen + extraLen
        let dataEnd = dataStart + Int(entry.compressedSize)
        guard dataEnd <= bytes.count else { throw ZipError.invalidArchive }

        let compData = Data(bytes[dataStart..<dataEnd])
        switch entry.compressionMethod {
        case 0:
            return compData
        case 8:
            return try inflateRaw(compData, expectedSize: Int(entry.uncompressedSize))
        default:
            throw ZipError.unsupportedCompression(entry.compressionMethod)
        }
    }

    /// Creates a minimal Stored ZIP archive (fast, deterministic, ideal for unit tests & .xlsx/.timaibak export).
    public static func createArchive(files: [(name: String, data: Data)]) -> Data {
        var out = Data()
        var centralDir = Data()

        for file in files {
            let nameData = Data(file.name.utf8)
            let crc = crc32(file.data)
            let size = UInt32(file.data.count)
            let localOffset = UInt32(out.count)

            // Local file header
            out.append(contentsOf: [0x50, 0x4b, 0x03, 0x04])
            appendU16(&out, 20) // version needed
            appendU16(&out, 0x0800) // UTF-8 flag
            appendU16(&out, 0) // Stored
            appendU16(&out, 0) // mod time
            appendU16(&out, 0) // mod date
            appendU32(&out, crc)
            appendU32(&out, size)
            appendU32(&out, size)
            appendU16(&out, UInt16(nameData.count))
            appendU16(&out, 0) // extra len
            out.append(nameData)
            out.append(file.data)

            // Central directory header
            centralDir.append(contentsOf: [0x50, 0x4b, 0x01, 0x02])
            appendU16(&centralDir, 20)
            appendU16(&centralDir, 20)
            appendU16(&centralDir, 0x0800)
            appendU16(&centralDir, 0)
            appendU16(&centralDir, 0)
            appendU16(&centralDir, 0)
            appendU32(&centralDir, crc)
            appendU32(&centralDir, size)
            appendU32(&centralDir, size)
            appendU16(&centralDir, UInt16(nameData.count))
            appendU16(&centralDir, 0)
            appendU16(&centralDir, 0)
            appendU16(&centralDir, 0)
            appendU16(&centralDir, 0)
            appendU32(&centralDir, 0)
            appendU32(&centralDir, localOffset)
            centralDir.append(nameData)
        }

        let cdOffset = UInt32(out.count)
        out.append(centralDir)

        // End of central directory
        out.append(contentsOf: [0x50, 0x4b, 0x05, 0x06])
        appendU16(&out, 0)
        appendU16(&out, 0)
        appendU16(&out, UInt16(files.count))
        appendU16(&out, UInt16(files.count))
        appendU32(&out, UInt32(centralDir.count))
        appendU32(&out, cdOffset)
        appendU16(&out, 0)
        return out
    }

    private static func inflateRaw(_ compressed: Data, expectedSize: Int) throws -> Data {
        if compressed.isEmpty { return Data() }
        var capacity = max(expectedSize + 64, compressed.count * 4, 4096)
        for _ in 0..<6 {
            var destination = Data(count: capacity)
            let decodedCount = destination.withUnsafeMutableBytes { dstRaw -> Int in
                compressed.withUnsafeBytes { srcRaw -> Int in
                    guard let dstPtr = dstRaw.bindMemory(to: UInt8.self).baseAddress,
                          let srcPtr = srcRaw.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                    return compression_decode_buffer(
                        dstPtr, capacity,
                        srcPtr, compressed.count,
                        nil,
                        COMPRESSION_ZLIB
                    )
                }
            }
            if decodedCount > 0 && decodedCount < capacity {
                destination.count = decodedCount
                return destination
            }
            if decodedCount == expectedSize && expectedSize > 0 {
                destination.count = decodedCount
                return destination
            }
            capacity *= 2
        }
        throw ZipError.decompressionFailed
    }

    private static let crcTable: [UInt32] = {
        (0..<256).map { i -> UInt32 in
            var c = UInt32(i)
            for _ in 0..<8 {
                c = (c & 1) != 0 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1)
            }
            return c
        }
    }()

    public static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFFFFFF
        for byte in data {
            let idx = Int((crc ^ UInt32(byte)) & 0xFF)
            crc = crcTable[idx] ^ (crc >> 8)
        }
        return crc ^ 0xFFFFFFFF
    }

    private static func readU16(_ b: [UInt8], _ o: Int) -> UInt16 {
        UInt16(b[o]) | (UInt16(b[o + 1]) << 8)
    }

    private static func readU32(_ b: [UInt8], _ o: Int) -> UInt32 {
        UInt32(b[o]) | (UInt32(b[o + 1]) << 8) | (UInt32(b[o + 2]) << 16) | (UInt32(b[o + 3]) << 24)
    }

    private static func appendU16(_ d: inout Data, _ v: UInt16) {
        var le = v.littleEndian
        withUnsafeBytes(of: &le) { d.append(contentsOf: $0) }
    }

    private static func appendU32(_ d: inout Data, _ v: UInt32) {
        var le = v.littleEndian
        withUnsafeBytes(of: &le) { d.append(contentsOf: $0) }
    }
}
