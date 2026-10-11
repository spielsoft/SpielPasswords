import Foundation

/// Which field of a record a search looks in.
public enum SearchScope: CaseIterable, Sendable {
    case allFields, accountName, websiteURL, userName, password, info, notes
}

/// Case and diacritic folding used by both matching and sorting. No locale-dependent
/// API is involved, so results do not depend on the machine's language settings.
private let foldingOptions: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]

extension Database {
    /// Every record in list order: by `accountName` ignoring case and diacritics, ties
    /// broken by `id.uuidString` so the order is fully deterministic.
    public var sortedRecords: [Record] {
        records.sorted { lhs, rhs in
            switch lhs.accountName.compare(rhs.accountName, options: foldingOptions) {
            case .orderedAscending: true
            case .orderedDescending: false
            case .orderedSame: lhs.id.uuidString < rhs.id.uuidString
            }
        }
    }

    /// The records matching `query` in `scope`, in list order.
    ///
    /// Matching is a case- and diacritic-insensitive substring test on the stored text,
    /// which is never trimmed. An empty or whitespace-only query matches every record.
    /// The user name, password, and info scopes match any of a record's logins, and
    /// `.allFields` matches any of the five fields or any login.
    public func search(_ query: String, scope: SearchScope) -> [Record] {
        let sorted = sortedRecords
        if query.allSatisfy(\.isWhitespace) { return sorted }
        return sorted.filter { $0.matches(query, in: scope) }
    }
}

extension Record {
    fileprivate func matches(_ query: String, in scope: SearchScope) -> Bool {
        func found(_ text: String) -> Bool {
            text.range(of: query, options: foldingOptions) != nil
        }
        switch scope {
        case .accountName: return found(accountName)
        case .websiteURL: return found(websiteURL)
        case .userName: return logins.contains { found($0.userName) }
        case .password: return logins.contains { found($0.password) }
        case .info: return logins.contains { found($0.info) }
        case .notes: return found(notes)
        case .allFields:
            return found(accountName) || found(websiteURL) || found(notes)
                || logins.contains { found($0.userName) || found($0.password) || found($0.info) }
        }
    }

    /// The letter of the list section this record sits under: the first character of the
    /// account name (leading whitespace ignored) folded to an uppercase ASCII letter, or
    /// `#` for a digit, symbol, empty name, or non-Latin letter.
    public var sectionLetter: String {
        let trimmed = accountName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.first else { return "#" }
        let folded = String(first)
            .folding(options: foldingOptions, locale: nil)
            .uppercased()
        guard let scalar = folded.unicodeScalars.first,
              folded.unicodeScalars.count == 1,
              ("A"..."Z").contains(scalar)
        else { return "#" }
        return folded
    }
}
