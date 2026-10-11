import Foundation

/// The export file's own shape, independent of `Record`'s coding, so the export format
/// cannot change by accident when the internal payload does. Keys are written sorted.
private struct ExportFile: Encodable {
    var format = "SpielPasswords export"
    var version = 1
    var exported: Date
    var records: [ExportRecord]
}

private struct ExportRecord: Encodable {
    struct ExportLogin: Encodable {
        var userName: String
        var password: String
        var info: String
    }

    var id: UUID
    var accountName: String
    var websiteURL: String
    var logins: [ExportLogin]
    var notes: String
    var created: Date
    var modified: Date

    init(_ record: Record) {
        id = record.id
        accountName = record.accountName
        websiteURL = record.websiteURL
        logins = record.logins.map { ExportLogin(userName: $0.userName, password: $0.password, info: $0.info) }
        notes = record.notes
        created = record.created
        modified = record.modified
    }
}

extension Database {
    /// The live records as JSON: UTF-8, pretty-printed, keys sorted, dates ISO 8601 in UTC
    /// to whole seconds, slashes unescaped (see `DESIGN.md` → Export).
    ///
    /// Records follow `sortedRecords` and each record's logins keep their order. Tombstones
    /// are not exported, and no value is trimmed or altered. `now` is written as `exported`.
    public func jsonExport(now: Date) -> Data {
        let file = ExportFile(exported: now, records: sortedRecords.map(ExportRecord.init))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        do {
            return try encoder.encode(file)
        } catch {
            // Strings and UUIDs always encode; only a non-finite date can fail.
            preconditionFailure("JSON export failed: \(error)")
        }
    }
}
