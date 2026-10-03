import Foundation

/// Marks a deleted record so that merging with an older copy of the file does not bring
/// it back.
public struct Tombstone: Codable, Hashable, Sendable {
    public let id: UUID
    public let deletedAt: Date

    public init(id: UUID, deletedAt: Date) {
        self.id = id
        self.deletedAt = deletedAt
    }
}
