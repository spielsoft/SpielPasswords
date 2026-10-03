import Foundation

extension Record {
    /// A blank record for the New Record command: a fresh `id`, one empty login, and
    /// `created` and `modified` both set to `now`. It is not in any database until it is
    /// saved.
    public static func newDraft(now: Date) -> Record {
        Record(
            id: UUID(),
            accountName: "",
            websiteURL: "",
            logins: [Login(userName: "", password: "")],
            notes: "",
            created: now,
            modified: now
        )
    }
}

extension Database {
    /// Saves an edited or new record, as the interface does when an edit is finished.
    ///
    /// Logins whose user name and password are both empty are dropped, and `modified`
    /// is set to `now`. A record with the same `id` is replaced where it stands, keeping
    /// the `created` date already stored; a record with a new `id` is appended. An
    /// existing tombstone for the `id` is left alone.
    public mutating func save(_ record: Record, now: Date) {
        var saved = record
        saved.logins.removeAll { $0.userName.isEmpty && $0.password.isEmpty }
        saved.modified = now
        if let index = records.firstIndex(where: { $0.id == saved.id }) {
            saved.created = records[index].created
            records[index] = saved
        } else {
            records.append(saved)
        }
    }

    /// Deletes a record and leaves a tombstone stamped `now`, so merging with an older
    /// copy of the file does not bring it back. An unknown `id` changes nothing.
    public mutating func delete(id: UUID, now: Date) {
        guard let index = records.firstIndex(where: { $0.id == id }) else { return }
        records.remove(at: index)
        tombstones.append(Tombstone(id: id, deletedAt: now))
    }
}
