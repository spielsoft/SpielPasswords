import Foundation

public enum CSVTextDecodingError: Error, Equatable, Sendable, CustomStringConvertible {
    case utf32Unsupported
    case invalidUTF16
    case invalidUTF8
    case unrecognizedEncoding

    /// Messages never include file contents.
    public var description: String {
        switch self {
        case .utf32Unsupported: "the file is UTF-32, which is not supported; re-export it as UTF-8 or UTF-16"
        case .invalidUTF16: "the file has a UTF-16 byte order mark but is not valid UTF-16"
        case .invalidUTF8: "the file has a UTF-8 byte order mark but is not valid UTF-8"
        case .unrecognizedEncoding: "the file is not valid UTF-8 or UTF-16 text"
        }
    }
}

/// Turns the bytes of a CSV file into text. Detects UTF-8 and UTF-16 (LE/BE) by byte order
/// mark, or without one by the NUL-byte pattern. The BOM is dropped here, so the text
/// returned never starts with U+FEFF (CSVTable.parse's own BOM drop only serves strings
/// that did not come through this function).
public enum CSVTextDecoding {
    public static func decode(_ data: Data) throws -> String {
        let b = [UInt8](data.prefix(4))
        // UTF-32 first: FF FE 00 00 would otherwise look like a UTF-16 LE BOM.
        if b.starts(with: [0xFF, 0xFE, 0x00, 0x00]) || b.starts(with: [0x00, 0x00, 0xFE, 0xFF]) {
            throw CSVTextDecodingError.utf32Unsupported
        }
        if b.starts(with: [0xFF, 0xFE]) {
            return try utf16(data.dropFirst(2), .utf16LittleEndian, or: .invalidUTF16)
        }
        if b.starts(with: [0xFE, 0xFF]) {
            return try utf16(data.dropFirst(2), .utf16BigEndian, or: .invalidUTF16)
        }
        if b.starts(with: [0xEF, 0xBB, 0xBF]) {
            guard let s = String(data: data.dropFirst(3), encoding: .utf8) else {
                throw CSVTextDecodingError.invalidUTF8
            }
            return s
        }
        // No BOM. Text with NUL bytes is not UTF-8 (valid UTF-8 would also accept "A\0B\0"),
        // so check for UTF-16 first: NULs only at odd offsets = LE, only at even = BE.
        var evenNULs = 0, oddNULs = 0
        for (i, byte) in data.enumerated() where byte == 0 {
            if i % 2 == 0 { evenNULs += 1 } else { oddNULs += 1 }
        }
        if evenNULs == 0, oddNULs == 0 {
            if let s = String(data: data, encoding: .utf8) { return s }
        } else if evenNULs == 0 {
            if let s = String(data: data, encoding: .utf16LittleEndian) { return s }
        } else if oddNULs == 0 {
            if let s = String(data: data, encoding: .utf16BigEndian) { return s }
        }
        throw CSVTextDecodingError.unrecognizedEncoding
    }

    private static func utf16(
        _ body: Data, _ encoding: String.Encoding, or error: CSVTextDecodingError
    ) throws -> String {
        guard body.count % 2 == 0, let s = String(data: Data(body), encoding: encoding) else { throw error }
        return s
    }
}
