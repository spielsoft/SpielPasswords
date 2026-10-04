import Foundation
import SpielPasswordsCore

public enum ImportText {
    /// U+2028 becomes a newline, U+2029 two, and CRLF or CR a newline,
    /// and U+00A0 NO-BREAK SPACE a regular space. Nothing else changes. Notes only.
    public static func normalizeNotes(_ text: String) -> String {
        var out = String.UnicodeScalarView()
        let s = Array(text.unicodeScalars)
        var i = 0
        while i < s.count {
            switch s[i] {
            case "\u{2028}": out.append("\n")
            case "\u{2029}": out.append("\n"); out.append("\n")
            case "\u{00A0}": out.append(" ")
            case "\r":
                if i + 1 < s.count, s[i + 1] == "\n" { i += 1 }
                out.append("\n")
            default: out.append(s[i])
            }
            i += 1
        }
        return String(out)
    }

    /// Splits on LF, CRLF, CR, U+2028, and U+2029, one separator per break. Each line is
    /// returned exactly as written. Keeps empty lines.
    static func lines(_ text: String) -> [String] {
        var result: [String] = []
        var current = String.UnicodeScalarView()
        let s = Array(text.unicodeScalars)
        var i = 0
        while i < s.count {
            switch s[i] {
            case "\n", "\u{2028}", "\u{2029}":
                result.append(String(current)); current = String.UnicodeScalarView()
            case "\r":
                if i + 1 < s.count, s[i + 1] == "\n" { i += 1 }
                result.append(String(current)); current = String.UnicodeScalarView()
            default: current.append(s[i])
            }
            i += 1
        }
        result.append(String(current))
        return result
    }
}

public enum LoginPairing {
    public struct Result: Sendable {
        public let logins: [Login]
        /// The two fields had different numbers of lines (after trailing blanks).
        public let mismatched: Bool
        /// Either field had an empty line between non-empty lines.
        public let hadInteriorBlankLines: Bool
    }

    public static func pair(userNames: String, passwords: String) -> Result {
        var users = ImportText.lines(userNames)
        var passes = ImportText.lines(passwords)
        while users.last == "" { users.removeLast() }
        while passes.last == "" { passes.removeLast() }
        let interior = users.contains("") || passes.contains("")
        let count = max(users.count, passes.count)
        var logins: [Login] = []
        for i in 0..<count {
            let u = i < users.count ? users[i] : ""
            let p = i < passes.count ? passes[i] : ""
            if u.isEmpty && p.isEmpty { continue }
            logins.append(Login(userName: u, password: p))
        }
        return Result(
            logins: logins, mismatched: users.count != passes.count, hadInteriorBlankLines: interior)
    }
}

public struct NonASCIIProfile: Sendable {
    public struct Count: Sendable {
        public let codePoint: String
        public let name: String
        public let count: Int
    }
    public let header: String
    public let counts: [Count]

    /// Counts of non-ASCII scalars per column, never the field values. Columns with none are omitted.
    public static func make(_ table: CSVTable) -> [NonASCIIProfile] {
        var result: [NonASCIIProfile] = []
        for (column, header) in table.headers.enumerated() {
            var tally: [UInt32: Int] = [:]
            for row in table.rows where column < row.count {
                for scalar in row[column].unicodeScalars where !scalar.isASCII {
                    tally[scalar.value, default: 0] += 1
                }
            }
            if tally.isEmpty { continue }
            let counts = tally.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
                .map { value, n -> Count in
                    let scalar = Unicode.Scalar(value)!
                    let hex = String(value, radix: 16, uppercase: true)
                    return Count(
                        codePoint: "U+" + String(repeating: "0", count: max(0, 4 - hex.count)) + hex,
                        name: scalar.properties.name ?? "UNNAMED", count: n)
                }
            result.append(NonASCIIProfile(header: header, counts: counts))
        }
        return result
    }
}
