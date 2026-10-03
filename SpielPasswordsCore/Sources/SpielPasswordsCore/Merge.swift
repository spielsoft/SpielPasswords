import Foundation

extension Database {
    /// Combines two copies of a database, as when iCloud delivers a second version of the
    /// file. The result is the same whichever copy is `self` and whichever is `other`, and
    /// merging three copies gives the same result in any grouping.
    ///
    /// Both sides are pooled first, because a single side can itself hold two entries for
    /// one `id` (for example a record saved again after it was deleted). Then, per `id`:
    ///
    /// - The record with the latest `modified` is the candidate. When two share the
    ///   latest `modified`, the one whose sorted-keys JSON encoding is smaller wins (D6).
    /// - The tombstone with the latest `deletedAt` is the candidate (D9).
    /// - With both, the tombstone wins when `deletedAt >= modified` (D7) and the record
    ///   is dropped; otherwise the record wins and the tombstone is dropped (D8).
    ///
    /// Records and tombstones come back sorted by `id.uuidString`. Every entry in the
    /// result is identical to one of the inputs; merge never builds a new record.
    public func merged(with other: Database) -> Database {
        var newestRecord: [UUID: Record] = [:]
        for record in records + other.records {
            if let current = newestRecord[record.id], !Self.record(record, beats: current) {
                continue
            }
            newestRecord[record.id] = record
        }

        var latestTombstone: [UUID: Tombstone] = [:]
        for tombstone in tombstones + other.tombstones {
            if let current = latestTombstone[tombstone.id], current.deletedAt >= tombstone.deletedAt {
                continue
            }
            latestTombstone[tombstone.id] = tombstone
        }

        var survivingRecords: [Record] = []
        var survivingTombstones: [Tombstone] = []
        for id in Set(newestRecord.keys).union(latestTombstone.keys) {
            switch (newestRecord[id], latestTombstone[id]) {
            case let (record?, tombstone?):
                if tombstone.deletedAt >= record.modified {
                    survivingTombstones.append(tombstone)
                } else {
                    survivingRecords.append(record)
                }
            case let (record?, nil):
                survivingRecords.append(record)
            case let (nil, tombstone?):
                survivingTombstones.append(tombstone)
            case (nil, nil):
                break
            }
        }

        survivingRecords.sort { $0.id.uuidString < $1.id.uuidString }
        survivingTombstones.sort { $0.id.uuidString < $1.id.uuidString }
        return Database(records: survivingRecords, tombstones: survivingTombstones)
    }

    /// Whether `candidate` replaces `current`, two records with the same `id`: the later
    /// `modified` wins, and on a tie the smaller JSON encoding does (D6).
    private static func record(_ candidate: Record, beats current: Record) -> Bool {
        if candidate.modified != current.modified {
            return candidate.modified > current.modified
        }
        return encoding(of: candidate).lexicographicallyPrecedes(encoding(of: current))
    }

    private static func encoding(of record: Record) -> Data {
        do {
            return try PayloadCoding.makeEncoder().encode(record)
        } catch {
            // Same reasoning as `encodedPayload()`: only a non-finite date can fail.
            preconditionFailure("Record failed to encode: \(error)")
        }
    }
}
