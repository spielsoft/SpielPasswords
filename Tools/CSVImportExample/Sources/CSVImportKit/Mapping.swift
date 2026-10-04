import Foundation

public enum Field: CaseIterable, Sendable {
    case accountName, notes, password, userName, websiteURL, created, modified

    var headerNames: [String] {
        switch self {
        case .accountName: ["account name"]
        case .notes: ["notes"]
        case .password: ["password"]
        case .userName: ["user name"]
        case .websiteURL: ["website url"]
        case .created: ["created", "date created"]
        case .modified: ["modified", "date modified"]
        }
    }
}

/// Maps columns to fields by header name, ignoring case and surrounding spaces.
public struct ColumnMapping: Sendable {
    public let headers: [String]
    private let indices: [Int: Field]

    public init(headers: [String]) {
        self.headers = headers
        var found: [Int: Field] = [:]
        var taken = Set<Int>()
        for field in Field.allCases {
            let names = field.headerNames
            if let index = headers.indices.first(where: { i in
                !taken.contains(i)
                    && names.contains(headers[i].trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
            }) {
                found[index] = field
                taken.insert(index)
            }
        }
        indices = found
    }

    public func index(of field: Field) -> Int? {
        indices.first { $0.value == field }?.key
    }

    public func field(at index: Int) -> Field? { indices[index] }

    /// Header names that map to no field, in column order.
    public var unmapped: [String] {
        headers.indices.filter { indices[$0] == nil }.map { headers[$0] }
    }
}
