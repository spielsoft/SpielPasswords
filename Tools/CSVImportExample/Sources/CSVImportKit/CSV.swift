import Foundation

public enum CSVError: Error, Equatable, Sendable {
    case noHeader
    case unterminatedQuote
}

/// A parsed CSV: header names and data rows. Blank rows are dropped.
public struct CSVTable: Sendable {
    public let headers: [String]
    public let rows: [[String]]
    /// Spreadsheet-style row number of each kept row (the header is row 1, blank rows count).
    public let rowNumbers: [Int]
    /// How many stray U+FEFF were dropped at the start of a row (a file made of
    /// concatenated pieces carries one per piece). The file-start BOM is not counted.
    public let droppedRowStartBOMs: Int

    /// Spreadsheet-style numbers of the kept rows whose field count differs from the
    /// header's, in order. Never the field values.
    public var mismatchedRowNumbers: [Int] {
        zip(rows, rowNumbers).filter { $0.0.count != headers.count }.map(\.1)
    }

    /// RFC 4180 with quoting, embedded line breaks, and doubled quotes. Works on Unicode
    /// scalars so that only a bare LF, CR, or CRLF outside quotes ends a row; U+2028,
    /// U+2029, and every other character pass through untouched. A U+FEFF at the start of a
    /// row (before the first field's first character) is dropped so quoting is recognized;
    /// anywhere else it is data.
    public static func parse(_ text: String) throws -> CSVTable {
        var records: [[String]] = []
        var field = String.UnicodeScalarView()
        var row: [String] = []
        var inQuotes = false
        var fieldStarted = false
        var rowStart = true
        var dropped = 0
        var scalars = Array(text.unicodeScalars)
        if scalars.first == "\u{FEFF}" { scalars.removeFirst() }

        func endField() {
            row.append(String(field))
            field = String.UnicodeScalarView()
            fieldStarted = false
        }
        func endRow() {
            endField()
            records.append(row)
            row = []
            rowStart = true
        }

        var i = 0
        while i < scalars.count {
            let c = scalars[i]
            if rowStart, !inQuotes, c == "\u{FEFF}" {
                dropped += 1
                i += 1
                continue
            }
            if inQuotes {
                if c == "\"" {
                    if i + 1 < scalars.count, scalars[i + 1] == "\"" {
                        field.append("\"")
                        i += 1
                    } else {
                        inQuotes = false
                    }
                } else {
                    field.append(c)
                }
            } else {
                if c != "\n", c != "\r" { rowStart = false }
                switch c {
                case "\"" where !fieldStarted:
                    inQuotes = true
                    fieldStarted = true
                case ",":
                    endField()
                case "\n":
                    endRow()
                case "\r":
                    if i + 1 < scalars.count, scalars[i + 1] == "\n" { i += 1 }
                    endRow()
                default:
                    field.append(c)
                    fieldStarted = true
                }
            }
            i += 1
        }
        if inQuotes { throw CSVError.unterminatedQuote }
        if fieldStarted || !field.isEmpty || !row.isEmpty { endRow() }

        guard let first = records.first,
            !(first.count == 1 && first[0].isEmpty)
        else { throw CSVError.noHeader }
        var kept: [[String]] = []
        var numbers: [Int] = []
        for (index, record) in records.enumerated().dropFirst() {
            let blank = record.allSatisfy {
                $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
            if blank { continue }
            kept.append(record)
            numbers.append(index + 1)
        }
        return CSVTable(headers: first, rows: kept, rowNumbers: numbers,
            droppedRowStartBOMs: dropped)
    }
}
