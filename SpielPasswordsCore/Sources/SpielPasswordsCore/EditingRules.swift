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
    /// Logins whose user name, password, and info are all empty are dropped, and `modified`
    /// is set to `now`. A record with the same `id` is replaced where it stands, keeping
    /// the `created` date already stored; a record with a new `id` is appended. An
    /// existing tombstone for the `id` is left alone.
    public mutating func save(_ record: Record, now: Date) {
        var saved = record
        saved.logins.removeAll { $0.userName.isEmpty && $0.password.isEmpty && $0.info.isEmpty }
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
        delete(ids: [id], now: now)
    }

    /// Deletes several records at once, each leaving a tombstone stamped `now`. Tombstones
    /// are appended in the records' order. An id that is not in `records` is ignored, so an
    /// empty set, or one with only unknown ids, changes nothing; other records and existing
    /// tombstones are untouched.
    public mutating func delete(ids: Set<UUID>, now: Date) {
        let doomed = records.filter { ids.contains($0.id) }
        guard !doomed.isEmpty else { return }
        records.removeAll { ids.contains($0.id) }
        tombstones.append(contentsOf: doomed.map { Tombstone(id: $0.id, deletedAt: now) })
    }
}

extension Database {
    /// The record, other than `id`, whose account name equals `name`, or nil. Names are
    /// compared ignoring case, accents, and spaces or line breaks at either end; spaces
    /// inside a name count. A name that is empty after trimming matches nothing. Pass nil
    /// for `id` when the record being checked is not in the database yet.
    ///
    /// The interface uses this to refuse a duplicate account name when an edit is finished.
    public func recordUsingAccountName(_ name: String, excluding id: UUID?) -> Record? {
        guard let wanted = Record.accountNameKey(for: name) else { return nil }
        return records.first { $0.id != id && $0.accountNameKey == wanted }
    }

    /// The ids of live records whose account names collide with another live record's, by
    /// the same comparison as `recordUsingAccountName`. Empty names never count, and
    /// tombstones are not records, so deleted names do not collide. The interface shades
    /// these rows in the list.
    public var duplicateRecordIDs: Set<UUID> {
        var idsByKey: [String: [UUID]] = [:]
        for record in records {
            guard let key = record.accountNameKey else { continue }
            idsByKey[key, default: []].append(record.id)
        }
        return Set(idsByKey.values.filter { $0.count > 1 }.joined())
    }

    /// Adds a copy of each record, as a drag or paste between databases does. Every copy
    /// gets a fresh `id` and keeps the other fields and `created`; `modified` is `now`.
    /// Logins with both fields empty are dropped, as in `save`. Returns the new ids in the
    /// order of `records`. The copies are appended after the existing records, and the
    /// originals, wherever they live, are untouched. An empty array changes nothing.
    @discardableResult
    public mutating func insertCopies(of records: [Record], now: Date) -> [UUID] {
        records.map { original in
            let copy = Record(
                id: UUID(), accountName: original.accountName, websiteURL: original.websiteURL,
                logins: original.logins, notes: original.notes, created: original.created,
                modified: now)
            // A fresh id is never replacing, so `save` appends and keeps `created`.
            save(copy, now: now)
            return copy.id
        }
    }
}

extension Record {
    /// What account names are compared by: trimmed of spaces and line breaks at either end
    /// and folded for case and accents. Inner spaces count. Nil when the name is empty
    /// after trimming, so an empty name never equals anything. This is the one place the
    /// rule lives; `recordUsingAccountName` and `duplicateRecordIDs` both use it.
    static func accountNameKey(for name: String) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return nil }
        return trimmed.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    var accountNameKey: String? { Record.accountNameKey(for: accountName) }
}

/// Why an account name cannot be saved. The interface supplies the wording.
public enum AccountNameProblem: Equatable, Sendable {
    /// The name is empty or only whitespace.
    case required
    /// Another record already uses the name; carries that record's name as stored.
    case alreadyUsed(String)
}

extension Database {
    /// What stops `record` being saved under its account name, or nil if nothing does.
    ///
    /// An empty or whitespace-only name is `.required`. The uniqueness check
    /// (`recordUsingAccountName`) applies only when the record is new or its name differs
    /// from `originalName`, compared exactly as stored; an existing record that already
    /// shares a name, say from imported data, can still be edited without renaming it.
    public func accountNameProblem(
        for record: Record, isNew: Bool, originalName: String
    ) -> AccountNameProblem? {
        if record.accountName.allSatisfy(\.isWhitespace) { return .required }
        guard isNew || record.accountName != originalName else { return nil }
        guard let other = recordUsingAccountName(record.accountName, excluding: record.id)
        else { return nil }
        return .alreadyUsed(other.accountName)
    }
}

extension Database {
    /// The ids of the records that differ from `older`: records added or changed, records
    /// that are gone, and records deleted since (tombstones `older` did not have). The
    /// interface uses it to remember which records have changes that could not be written.
    public func idsOfChanges(since older: Database) -> Set<UUID> {
        let olderByID = Dictionary(
            older.records.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var ids = Set<UUID>()
        for record in records where olderByID[record.id] != record { ids.insert(record.id) }
        let currentIDs = Set(records.map(\.id))
        for record in older.records where !currentIDs.contains(record.id) { ids.insert(record.id) }
        let olderTombstones = Set(older.tombstones)
        for tombstone in tombstones where !olderTombstones.contains(tombstone) {
            ids.insert(tombstone.id)
        }
        return ids
    }
}
