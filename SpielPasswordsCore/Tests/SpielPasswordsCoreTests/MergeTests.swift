import Foundation
import Testing
import SpielPasswordsCore

private let idA = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
private let idB = UUID(uuidString: "22222222-2222-2222-2222-222222222222")!
private let idC = UUID(uuidString: "00000000-0000-0000-0000-00000000000C")!
private let t1 = Date(timeIntervalSinceReferenceDate: 1_000.25)
private let t2 = Date(timeIntervalSinceReferenceDate: 2_000.5)
private let t3 = Date(timeIntervalSinceReferenceDate: 3_000.75)

private func makeRecord(
    id: UUID = idA,
    name: String = "Example Bank",
    password: String = "correct-horse-1",
    created: Date = t1,
    modified: Date = t1
) -> Record {
    Record(id: id, accountName: name, websiteURL: "https://www.example.com",
           logins: [Login(userName: "alice@example.com", password: password)],
           notes: "fake notes", created: created, modified: modified)
}

private func db(_ records: [Record] = [], _ tombstones: [Tombstone] = []) -> Database {
    Database(records: records, tombstones: tombstones)
}

private let empty = Database(records: [], tombstones: [])

// MARK: - Seeded randomness

private struct SplitMix64: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

private let poolIDs: [UUID] = [
    UUID(uuidString: "AAAAAAAA-0000-0000-0000-000000000001")!,
    UUID(uuidString: "AAAAAAAA-0000-0000-0000-000000000002")!,
    UUID(uuidString: "AAAAAAAA-0000-0000-0000-000000000003")!,
    UUID(uuidString: "AAAAAAAA-0000-0000-0000-000000000004")!,
]
private let poolTimes = [t1, t2, t3]
private let poolNames = ["Example Bank", "Example Mail"]
private let poolPasswords = ["fake-pass-1", "fake-pass-2"]

private func randomDatabase(using rng: inout SplitMix64) -> Database {
    // Duplicate ids within one side, and a record plus a tombstone for one id, are
    // allowed on purpose: merge must not assume a side is clean.
    let records = (0..<Int.random(in: 0...5, using: &rng)).map { _ in
        makeRecord(
            id: poolIDs.randomElement(using: &rng)!,
            name: poolNames.randomElement(using: &rng)!,
            password: poolPasswords.randomElement(using: &rng)!,
            created: poolTimes.randomElement(using: &rng)!,
            modified: poolTimes.randomElement(using: &rng)!
        )
    }
    let tombstones = (0..<Int.random(in: 0...4, using: &rng)).map { _ in
        Tombstone(id: poolIDs.randomElement(using: &rng)!,
                  deletedAt: poolTimes.randomElement(using: &rng)!)
    }
    return Database(records: records, tombstones: tombstones)
}

private let randomCaseCount = 500

/// Runs `body` on `randomCaseCount` random triples. The seed of a failing case is in the
/// message of the failed expectation.
private func forRandomTriples(_ body: (_ seed: UInt64, _ a: Database, _ b: Database, _ c: Database) -> Void) {
    for seed in UInt64(1)...UInt64(randomCaseCount) {
        var rng = SplitMix64(seed: seed)
        body(seed, randomDatabase(using: &rng), randomDatabase(using: &rng), randomDatabase(using: &rng))
    }
}

// MARK: - Tests

@Suite struct MergeTests {
    // MARK: records

    @Test func disjointRecordsAreUnioned() {
        let a = db([makeRecord(id: idA, name: "One")])
        let b = db([makeRecord(id: idB, name: "Two")])
        let result = a.merged(with: b)
        #expect(Set(result.records.map(\.id)) == [idA, idB])
        #expect(result.records.count == 2)
        #expect(result.tombstones.isEmpty)
    }

    @Test func newerModifiedWinsFromEitherSide() {
        let old = makeRecord(password: "old-pass", modified: t1)
        let new = makeRecord(password: "new-pass", modified: t2)
        #expect(db([old]).merged(with: db([new])).records == [new])
        #expect(db([new]).merged(with: db([old])).records == [new])
    }

    @Test func equalModifiedGivesTheSameResultBothWays() {
        let x = makeRecord(password: "fake-pass-x", modified: t2)
        let y = makeRecord(password: "fake-pass-y", modified: t2)
        let xy = db([x]).merged(with: db([y]))
        let yx = db([y]).merged(with: db([x]))
        #expect(xy == yx)
        #expect(xy.records.count == 1)
    }

    @Test func equalModifiedPicksTheCopyWhoseSortedKeyJSONSortsFirst() throws {
        // Both copies differ only in the account name, so the encodings differ first
        // there ("accountName" is the first sorted key); "Alpha" sorts before "Bravo".
        let alpha = makeRecord(name: "Alpha", modified: t2)
        let bravo = makeRecord(name: "Bravo", modified: t2)
        #expect(db([bravo]).merged(with: db([alpha])).records == [alpha])
        #expect(db([alpha]).merged(with: db([bravo])).records == [alpha])
    }

    @Test func identicalRecordsOnBothSidesGiveOneRecord() {
        let r = makeRecord(modified: t2)
        #expect(db([r]).merged(with: db([r])).records == [r])
    }

    // MARK: duplicates inside one side

    @Test func duplicateIDsOnOneSideKeepTheNewest() {
        let old = makeRecord(password: "old-pass", modified: t1)
        let new = makeRecord(password: "new-pass", modified: t3)
        #expect(db([new, old]).merged(with: empty).records == [new])
        #expect(db([old, new]).merged(with: empty).records == [new])
    }

    @Test func duplicateTombstonesOnOneSideKeepTheLater() {
        let result = db([], [Tombstone(id: idA, deletedAt: t3), Tombstone(id: idA, deletedAt: t1)])
            .merged(with: empty)
        #expect(result.tombstones == [Tombstone(id: idA, deletedAt: t3)])
    }

    @Test func aRecordAndATombstoneOnTheSameSideAreResolvedToo() {
        // What `save` after `delete` leaves behind in one database.
        let tombstoneWins = db([makeRecord(modified: t1)], [Tombstone(id: idA, deletedAt: t2)])
        let r = tombstoneWins.merged(with: empty)
        #expect(r.records.isEmpty)
        #expect(r.tombstones == [Tombstone(id: idA, deletedAt: t2)])

        let recordWins = db([makeRecord(modified: t3)], [Tombstone(id: idA, deletedAt: t2)])
        let r2 = recordWins.merged(with: empty)
        #expect(r2.records == [makeRecord(modified: t3)])
        #expect(r2.tombstones.isEmpty)
    }

    // MARK: tombstones

    @Test func aTombstoneRemovesAnOlderRecordFromEitherSide() {
        let record = makeRecord(modified: t1)
        let tombstone = Tombstone(id: idA, deletedAt: t2)
        for result in [db([record]).merged(with: db([], [tombstone])),
                       db([], [tombstone]).merged(with: db([record]))] {
            #expect(result.records.isEmpty)
            #expect(result.tombstones == [tombstone])
        }
    }

    @Test func aRecordEditedAfterTheDeleteSurvivesAndTheTombstoneGoes() {
        let record = makeRecord(modified: t3)
        let tombstone = Tombstone(id: idA, deletedAt: t2)
        for result in [db([record]).merged(with: db([], [tombstone])),
                       db([], [tombstone]).merged(with: db([record]))] {
            #expect(result.records == [record])
            #expect(result.tombstones.isEmpty)
        }
    }

    @Test func atEqualTimestampsTheTombstoneWins() {
        let record = makeRecord(modified: t2)
        let tombstone = Tombstone(id: idA, deletedAt: t2)
        for result in [db([record]).merged(with: db([], [tombstone])),
                       db([], [tombstone]).merged(with: db([record]))] {
            #expect(result.records.isEmpty)
            #expect(result.tombstones == [tombstone])
        }
    }

    @Test func twoTombstonesKeepTheLaterOne() {
        let early = Tombstone(id: idA, deletedAt: t1)
        let late = Tombstone(id: idA, deletedAt: t3)
        #expect(db([], [early]).merged(with: db([], [late])).tombstones == [late])
        #expect(db([], [late]).merged(with: db([], [early])).tombstones == [late])
    }

    @Test func aTombstoneForOneIDDoesNotTouchOtherRecords() {
        let other = makeRecord(id: idB, modified: t1)
        let result = db([other]).merged(with: db([], [Tombstone(id: idA, deletedAt: t3)]))
        #expect(result.records == [other])
        #expect(result.tombstones == [Tombstone(id: idA, deletedAt: t3)])
    }

    @Test func aTombstoneWithNoRecordIsKept() {
        let tombstone = Tombstone(id: idA, deletedAt: t1)
        #expect(db([], [tombstone]).merged(with: empty).tombstones == [tombstone])
    }

    // MARK: plain-language scenarios

    @Test func anEditOnAnotherMacAfterMyDeleteBringsTheRecordBack() {
        let original = makeRecord(modified: t1)
        var mine = db([original])
        mine.delete(id: idA, now: t2)
        var theirs = db([original])
        theirs.save(original, now: t3)

        for result in [mine.merged(with: theirs), theirs.merged(with: mine)] {
            #expect(result.records.map(\.id) == [idA])
            #expect(result.records.first?.modified == t3)
            #expect(result.tombstones.isEmpty)
        }
    }

    @Test func myDeleteBeatsAnOlderEditFromAnotherMac() {
        let original = makeRecord(modified: t1)
        var theirs = db([original])
        theirs.save(original, now: t2)
        var mine = db([original])
        mine.delete(id: idA, now: t3)

        for result in [mine.merged(with: theirs), theirs.merged(with: mine)] {
            #expect(result.records.isEmpty)
            #expect(result.tombstones == [Tombstone(id: idA, deletedAt: t3)])
        }
    }

    @Test func theSameRecordEditedOnTwoMacsKeepsTheLaterEditWhicheverFileIsMergedIntoWhich() {
        let original = makeRecord(modified: t1)
        var macOne = db([original])
        var edit = original
        edit.accountName = "Edited On Mac One"
        macOne.save(edit, now: t2)
        var macTwo = db([original])
        edit.accountName = "Edited On Mac Two"
        macTwo.save(edit, now: t3)

        for result in [macOne.merged(with: macTwo), macTwo.merged(with: macOne)] {
            #expect(result.records.count == 1)
            #expect(result.records.first?.accountName == "Edited On Mac Two")
            #expect(result.records.first?.created == t1)
        }
    }

    // MARK: output shape

    @Test func resultIsSortedByIDString() {
        let a = db([makeRecord(id: idB), makeRecord(id: idA)],
                   [Tombstone(id: idB, deletedAt: t1), Tombstone(id: idC, deletedAt: t1)])
        let b = db([makeRecord(id: idC)], [Tombstone(id: idA, deletedAt: t1)])
        for result in [a.merged(with: b), b.merged(with: a)] {
            let recordIDs = result.records.map(\.id.uuidString)
            let tombstoneIDs = result.tombstones.map(\.id.uuidString)
            #expect(recordIDs == recordIDs.sorted())
            #expect(tombstoneIDs == tombstoneIDs.sorted())
        }
    }

    @Test func mergingWithAnEmptyDatabaseIsCanonicalAndIdempotent() {
        let a = db(
            [makeRecord(id: idB, modified: t1), makeRecord(id: idA, modified: t2),
             makeRecord(id: idA, name: "Older Duplicate", modified: t1)],
            [Tombstone(id: idC, deletedAt: t1), Tombstone(id: idB, deletedAt: t3)]
        )
        let canonical = a.merged(with: empty)
        #expect(canonical.records.map(\.id.uuidString) == canonical.records.map(\.id.uuidString).sorted())
        #expect(canonical.merged(with: canonical) == canonical)
        #expect(canonical.merged(with: empty) == canonical)
        #expect(empty.merged(with: canonical) == canonical)
        #expect(empty.merged(with: empty) == empty)
    }

    @Test func aMergedDatabaseSurvivesASaveAndLoad() throws {
        let a = db([makeRecord(id: idA, modified: t2)], [Tombstone(id: idB, deletedAt: t3)])
        let b = db([makeRecord(id: idC, modified: Date(timeIntervalSinceReferenceDate: 5.123456789))])
        let merged = a.merged(with: b)
        let reloaded = try Database(payload: merged.encodedPayload())
        #expect(reloaded == merged)
        #expect(reloaded.merged(with: merged) == merged)
    }

    // MARK: properties over random databases

    @Test func mergeWithEmptyIsCanonicalAndMergingACanonicalDatabaseWithItselfChangesNothing() {
        forRandomTriples { seed, a, _, _ in
            let c = a.merged(with: empty)
            #expect(c.merged(with: c) == c, "idempotence failed, seed \(seed)")
            #expect(empty.merged(with: a) == c, "empty on the left differs, seed \(seed)")
        }
    }

    @Test func mergeIsCommutative() {
        forRandomTriples { seed, a, b, _ in
            #expect(a.merged(with: b) == b.merged(with: a), "commutativity failed, seed \(seed)")
        }
    }

    @Test func mergeIsAssociative() {
        forRandomTriples { seed, a, b, c in
            #expect(a.merged(with: b).merged(with: c) == a.merged(with: b.merged(with: c)),
                    "associativity failed, seed \(seed)")
        }
    }

    @Test func inputOrderWithinASideDoesNotMatter() {
        forRandomTriples { seed, a, b, _ in
            let shuffled = Database(records: a.records.reversed(), tombstones: a.tombstones.reversed())
            #expect(a.merged(with: b) == shuffled.merged(with: b), "order dependence, seed \(seed)")
        }
    }

    @Test func resultHasOneEntryPerIDAndNoIDHasBothARecordAndATombstone() {
        forRandomTriples { seed, a, b, _ in
            let result = a.merged(with: b)
            let recordIDs = result.records.map(\.id)
            let tombstoneIDs = result.tombstones.map(\.id)
            #expect(Set(recordIDs).count == recordIDs.count, "duplicate record id, seed \(seed)")
            #expect(Set(tombstoneIDs).count == tombstoneIDs.count, "duplicate tombstone id, seed \(seed)")
            #expect(Set(recordIDs).isDisjoint(with: tombstoneIDs), "id in both, seed \(seed)")
            #expect(recordIDs.map(\.uuidString) == recordIDs.map(\.uuidString).sorted(), "unsorted records, seed \(seed)")
            #expect(tombstoneIDs.map(\.uuidString) == tombstoneIDs.map(\.uuidString).sorted(), "unsorted tombstones, seed \(seed)")
        }
    }

    @Test func mergeNeverInventsData() {
        forRandomTriples { seed, a, b, _ in
            let result = a.merged(with: b)
            let inputRecords = a.records + b.records
            let inputTombstones = a.tombstones + b.tombstones
            for record in result.records {
                #expect(inputRecords.contains(record), "invented record, seed \(seed)")
            }
            for tombstone in result.tombstones {
                #expect(inputTombstones.contains(tombstone), "invented tombstone, seed \(seed)")
            }
        }
    }

    @Test func mergeNeverLosesTheNewestVersionOfAnythingNotDeleted() {
        // Every input id ends as either a record or a tombstone, and the surviving
        // record is at least as new as every input record for that id.
        forRandomTriples { seed, a, b, _ in
            let result = a.merged(with: b)
            let inputRecords = a.records + b.records
            let inputTombstones = a.tombstones + b.tombstones
            let ids = Set(inputRecords.map(\.id)).union(inputTombstones.map(\.id))
            let outputIDs = Set(result.records.map(\.id)).union(result.tombstones.map(\.id))
            #expect(ids == outputIDs, "an id vanished or appeared, seed \(seed)")
            for record in result.records {
                let newest = inputRecords.filter { $0.id == record.id }.map(\.modified).max()!
                #expect(record.modified == newest, "older edit won, seed \(seed)")
                for tombstone in inputTombstones where tombstone.id == record.id {
                    #expect(tombstone.deletedAt < record.modified, "record survived an equal-or-later delete, seed \(seed)")
                }
            }
            for tombstone in result.tombstones {
                let latest = inputTombstones.filter { $0.id == tombstone.id }.map(\.deletedAt).max()!
                #expect(tombstone.deletedAt == latest, "earlier tombstone kept, seed \(seed)")
                for record in inputRecords where record.id == tombstone.id {
                    #expect(record.modified <= tombstone.deletedAt, "tombstone beat a later edit, seed \(seed)")
                }
            }
        }
    }
}
