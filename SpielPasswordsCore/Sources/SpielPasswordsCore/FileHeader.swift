import Foundation

/// The plaintext start of a database file (slice C4, decisions D3 and D5).
///
/// Big-endian layout, version 1:
///
///     "SPWD"                      4 bytes
///     format version (UInt16)     2 bytes, = 1
///     database UUID               16 bytes
///     KDF id (UInt8)              1 byte, 1 = PBKDF2-HMAC-SHA256
///     iterations (UInt32)         4 bytes
///     salt length (UInt8) + salt
///     wrapped-key length (UInt8) + wrapped key
///
/// Everything after the header is the encrypted payload. The header bytes are the GCM
/// additional authenticated data (C5), so `encoded()` of a parsed header must reproduce
/// the original bytes exactly.
struct FileHeader: Equatable {
    static let magic = Data("SPWD".utf8)
    static let currentVersion: UInt16 = 1
    static let pbkdf2SHA256ID: UInt8 = 1
    /// An AES-key-wrapped 256-bit key: 32 bytes plus the 8-byte integrity block.
    static let wrappedKeyLength = 40

    var formatVersion: UInt16 = FileHeader.currentVersion
    var databaseID: UUID
    var kdfID: UInt8 = FileHeader.pbkdf2SHA256ID
    var iterations: UInt32
    var salt: Data
    var wrappedKey: Data

    /// The exact bytes of the header. The salt and wrapped key each carry a one-byte
    /// length, so a value longer than 255 bytes cannot be encoded; the core only ever
    /// builds headers with 16- and 40-byte values, and `parse` rejects any other length.
    func encoded() -> Data {
        var out = Data(FileHeader.magic)
        out.append(contentsOf: formatVersion.bigEndianBytes)
        withUnsafeBytes(of: databaseID.uuid) { out.append(contentsOf: $0) }
        out.append(kdfID)
        out.append(contentsOf: iterations.bigEndianBytes)
        out.append(UInt8(truncatingIfNeeded: salt.count))
        out.append(salt)
        out.append(UInt8(truncatingIfNeeded: wrappedKey.count))
        out.append(wrappedKey)
        return out
    }

    /// Reads a header from the start of `data`. `payloadOffset` counts from
    /// `data.startIndex`, so it is right for a `Data` slice as well.
    ///
    /// Errors, in this order: not starting with the magic (`.notADatabase`, also for data
    /// shorter than the magic), then an unknown version, then an unknown KDF id, then
    /// anything else wrong with a version-1 PBKDF2 header (`.corrupted`).
    static func parse(_ data: Data) throws -> (header: FileHeader, payloadOffset: Int) {
        var reader = ByteReader(data)

        guard let magicBytes = reader.take(magic.count), magicBytes == Array(magic) else {
            throw DatabaseFileError.notADatabase
        }
        guard let version = reader.readUInt16() else { throw DatabaseFileError.corrupted }
        guard version == currentVersion else { throw DatabaseFileError.unsupportedVersion(version) }

        guard let uuidBytes = reader.take(16) else { throw DatabaseFileError.corrupted }
        guard let kdfID = reader.readUInt8() else { throw DatabaseFileError.corrupted }
        guard kdfID == pbkdf2SHA256ID else { throw DatabaseFileError.unsupportedKDF(kdfID) }

        guard let iterations = reader.readUInt32(),
              (1...KeyDerivation.maximumIterations).contains(iterations),
              let saltLength = reader.readUInt8(),
              saltLength == KeyDerivation.saltLength,
              let salt = reader.take(Int(saltLength)),
              let wrappedLength = reader.readUInt8(),
              Int(wrappedLength) == wrappedKeyLength,
              let wrappedKey = reader.take(Int(wrappedLength))
        else { throw DatabaseFileError.corrupted }

        let id = uuidBytes.withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
        let header = FileHeader(
            formatVersion: version, databaseID: id, kdfID: kdfID,
            iterations: iterations, salt: Data(salt), wrappedKey: Data(wrappedKey))
        return (header, reader.offset)
    }
}

/// Bounds-checked sequential reader. Every read returns nil instead of trapping when the
/// data runs out. Offsets are relative to the first byte, whatever `startIndex` is.
private struct ByteReader {
    private let data: Data
    private(set) var offset = 0

    init(_ data: Data) { self.data = data }

    mutating func take(_ count: Int) -> [UInt8]? {
        guard count >= 0, count <= data.count - offset else { return nil }
        let start = data.index(data.startIndex, offsetBy: offset)
        let end = data.index(start, offsetBy: count)
        offset += count
        return Array(data[start..<end])
    }

    mutating func readUInt8() -> UInt8? { take(1)?[0] }

    mutating func readUInt16() -> UInt16? {
        guard let b = take(2) else { return nil }
        return UInt16(b[0]) << 8 | UInt16(b[1])
    }

    mutating func readUInt32() -> UInt32? {
        guard let b = take(4) else { return nil }
        return b.reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
    }
}

private extension FixedWidthInteger {
    var bigEndianBytes: [UInt8] {
        withUnsafeBytes(of: bigEndian) { Array($0) }
    }
}
