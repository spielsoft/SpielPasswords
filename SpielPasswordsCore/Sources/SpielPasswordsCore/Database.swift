import Foundation

/// All records and tombstones: the content of one database file.
public struct Database: Codable, Equatable, Sendable {
    public var records: [Record]
    public var tombstones: [Tombstone]

    public init(records: [Record], tombstones: [Tombstone]) {
        self.records = records
        self.tombstones = tombstones
    }

    /// The JSON payload that gets encrypted into the file.
    ///
    /// Keys are sorted so the same database always encodes to the same bytes. Dates use
    /// the default strategy (seconds since the reference date as a `Double`), which
    /// round-trips exactly; merge compares `modified` dates that have been through a save
    /// and a load.
    public func encodedPayload() -> Data {
        do {
            return try PayloadCoding.makeEncoder().encode(self)
        } catch {
            // Only a non-finite date can make encoding fail, and no code path stamps one.
            preconditionFailure("Database payload failed to encode: \(error)")
        }
    }

    /// Reads a payload made by `encodedPayload()`. Anything that is not a valid payload
    /// throws `DatabaseFileError.corrupted`.
    public init(payload: Data) throws {
        do {
            self = try PayloadCoding.makeDecoder().decode(Database.self, from: payload)
        } catch {
            throw DatabaseFileError.corrupted
        }
    }
}

/// The one JSON configuration for the payload. A fresh coder per call, because
/// `JSONEncoder` and `JSONDecoder` are not `Sendable`.
enum PayloadCoding {
    static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }

    static func makeDecoder() -> JSONDecoder {
        JSONDecoder()
    }
}
