import Foundation
import SpielPasswordsCore

public enum ImportError: Error, Equatable, Sendable {
    case missingAccountNameColumn
    case unmappedColumns([String])
    case emptyPassword
    case verificationFailed
    /// Data rows (spreadsheet-style numbers) whose field count differs from the header's.
    /// Carries row numbers only, never field values.
    case rowWidthMismatch(rows: [Int], expected: Int)
}

public struct ImportReport: Sendable {
    public struct Duplicate: Sendable {
        public let name: String
        public let count: Int
    }
    public var totalLogins = 0
    public var multiLoginRecords = 0
    public var mismatchedAccountNames: [String] = []
    public var interiorBlankLineAccountNames: [String] = []
    public var emptyNameRows: [Int] = []
    public var duplicateNames: [Duplicate] = []
    public var unparsedDateCount = 0
    /// Stray byte order marks dropped at row starts (`CSVTable.droppedRowStartBOMs`).
    public var droppedRowStartBOMs = 0
}

public struct ImportPlan: Sendable {
    public let records: [Record]
    public let report: ImportReport
}

public enum CSVImport {
    public static func plan(csv: String, ignoredColumns: [String], now: Date) throws -> ImportPlan {
        let table = try CSVTable.parse(csv)
        let mapping = ColumnMapping(headers: table.headers)
        guard let nameColumn = mapping.index(of: .accountName) else {
            throw ImportError.missingAccountNameColumn
        }
        let ignored = Set(ignoredColumns.map { $0.trimmingCharacters(in: .whitespaces).lowercased() })
        let unmapped = mapping.unmapped.filter {
            !ignored.contains($0.trimmingCharacters(in: .whitespaces).lowercased())
        }
        if !unmapped.isEmpty { throw ImportError.unmappedColumns(unmapped) }
        // A row with another field count than the header is usually an unquoted comma or
        // line break inside a field; importing it would silently cut or pad the data.
        let badRows = table.mismatchedRowNumbers
        if !badRows.isEmpty {
            throw ImportError.rowWidthMismatch(rows: badRows, expected: table.headers.count)
        }

        func value(_ row: [String], _ field: Field) -> String {
            guard let i = mapping.index(of: field), i < row.count else { return "" }
            return row[i]
        }

        var report = ImportReport()
        report.droppedRowStartBOMs = table.droppedRowStartBOMs
        let dates = DateParsers()
        var records: [Record] = []
        for (row, number) in zip(table.rows, table.rowNumbers) {
            let name = nameColumn < row.count ? row[nameColumn] : ""
            let pairing = LoginPairing.pair(
                userNames: value(row, .userName), passwords: value(row, .password))
            let created = date(value(row, .created), now: now, dates: dates, report: &report)
            let modified = date(value(row, .modified), now: now, dates: dates, report: &report)
            records.append(
                Record(
                    id: UUID(), accountName: name, websiteURL: value(row, .websiteURL),
                    logins: pairing.logins,
                    notes: ImportText.normalizeNotes(value(row, .notes)),
                    created: created, modified: modified))
            report.totalLogins += pairing.logins.count
            if pairing.logins.count > 1 { report.multiLoginRecords += 1 }
            if pairing.mismatched { report.mismatchedAccountNames.append(name) }
            if pairing.hadInteriorBlankLines { report.interiorBlankLineAccountNames.append(name) }
            if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                report.emptyNameRows.append(number)
            }
        }

        var groups: [String: (name: String, count: Int)] = [:]
        for record in records {
            let trimmed = record.accountName.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }
            let key = trimmed.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            groups[key, default: (trimmed, 0)].count += 1
        }
        report.duplicateNames = groups.values.filter { $0.count > 1 }
            .sorted { $0.name < $1.name }
            .map { ImportReport.Duplicate(name: $0.name, count: $0.count) }
        return ImportPlan(records: records, report: report)
    }

    /// Builds the encrypted file bytes. Each record is saved at its own modified date so
    /// the core's `save` (which stamps `modified`) keeps the date from the CSV.
    public static func write(_ plan: ImportPlan, password: String) throws -> Data {
        if password.isEmpty { throw ImportError.emptyPassword }
        var vault = try Vault.create(password: password)
        for record in plan.records { vault.save(record, now: record.modified) }
        return try vault.fileData()
    }

    public struct Verification: Sendable {
        public let ok: Bool
        public let records: Int
        public let logins: Int
    }

    /// Re-unlocks the file and compares record and login counts with the plan.
    public static func verify(fileData: Data, password: String, plan: ImportPlan) throws -> Verification {
        let vault = try Vault.unlock(fileData, password: password)
        let records = vault.database.records
        let logins = records.reduce(0) { $0 + $1.logins.count }
        return Verification(
            ok: records.count == plan.records.count && logins == plan.report.totalLogins,
            records: records.count, logins: logins)
    }

    // MARK: Dates

    private static func date(
        _ text: String, now: Date, dates: DateParsers, report: inout ImportReport
    ) -> Date {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return now }
        if let d = dates.parse(t) { return d }
        report.unparsedDateCount += 1
        return now
    }

    /// The formatters, built once per `plan` call rather than once per field.
    struct DateParsers {
        private let plainISO: ISO8601DateFormatter
        private let fractionalISO: ISO8601DateFormatter
        private let formatters: [DateFormatter]

        init() {
            plainISO = ISO8601DateFormatter()
            plainISO.formatOptions = [.withInternetDateTime]
            fractionalISO = ISO8601DateFormatter()
            fractionalISO.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            let formats = [
                "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd",
                "MM/dd/yyyy HH:mm:ss", "MM/dd/yyyy h:mm:ss a", "MM/dd/yyyy h:mm a",
                "MM/dd/yyyy HH:mm", "MM/dd/yyyy", "MMM d, yyyy h:mm:ss a", "MMM d, yyyy",
            ]
            formatters = formats.map { format in
                let formatter = DateFormatter()
                formatter.locale = Locale(identifier: "en_US_POSIX")
                formatter.timeZone = TimeZone.current
                formatter.dateFormat = format
                return formatter
            }
        }

        func parse(_ text: String) -> Date? {
            if let d = plainISO.date(from: text) { return d }
            if let d = fractionalISO.date(from: text) { return d }
            for formatter in formatters {
                if let d = formatter.date(from: text) { return d }
            }
            return nil
        }
    }
}
