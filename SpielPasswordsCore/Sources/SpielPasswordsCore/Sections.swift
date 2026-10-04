import Foundation

/// One lettered group of the record list: the header letter and the records under it.
public struct RecordSection: Identifiable, Hashable, Sendable {
    public let letter: String
    public let records: [Record]

    public var id: String { letter }

    public init(letter: String, records: [Record]) {
        self.letter = letter
        self.records = records
    }
}

extension Array where Element == Record {
    /// Groups records already in list order by `sectionLetter`. Sections run A to Z with
    /// `#` last, as in Contacts, and each keeps the order its records had in the input.
    /// Letters with no records get no section.
    public func sections() -> [RecordSection] {
        let grouped = Dictionary(grouping: self, by: \.sectionLetter)
        let letters = grouped.keys.sorted { lhs, rhs in
            if lhs == "#" { return false }
            if rhs == "#" { return true }
            return lhs < rhs
        }
        return letters.map { RecordSection(letter: $0, records: grouped[$0] ?? []) }
    }
}
