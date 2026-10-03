import Foundation

/// One account: a name, a website, an ordered list of logins, and notes.
public struct Record: Codable, Hashable, Identifiable, Sendable {
    public let id: UUID
    public var accountName: String
    public var websiteURL: String
    public var logins: [Login]
    public var notes: String
    public var created: Date
    public var modified: Date

    public init(
        id: UUID,
        accountName: String,
        websiteURL: String,
        logins: [Login],
        notes: String,
        created: Date,
        modified: Date
    ) {
        self.id = id
        self.accountName = accountName
        self.websiteURL = websiteURL
        self.logins = logins
        self.notes = notes
        self.created = created
        self.modified = modified
    }
}
