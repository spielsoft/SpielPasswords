import Foundation
import Testing
import SpielPasswordsCore

private let idA = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
private let idB = UUID(uuidString: "22222222-2222-2222-2222-222222222222")!
private let idC = UUID(uuidString: "33333333-3333-3333-3333-333333333333")!
private let t1 = Date(timeIntervalSinceReferenceDate: 1_000.25)
private let t2 = Date(timeIntervalSinceReferenceDate: 2_000.5)

private func makeRecord(_ id: UUID, name: String = "Example Bank", modified: Date = t1) -> Record {
    Record(
        id: id, accountName: name, websiteURL: "https://www.example.com",
        logins: [Login(userName: "alice@example.com", password: "fake-password-1")],
        notes: "fake notes", created: t1, modified: modified)
}

@Suite("Changed records")
struct ChangedRecordsTests {
    @Test func identicalDatabasesHaveNoChanges() {
        let database = Database(records: [makeRecord(idA)], tombstones: [])
        #expect(database.idsOfChanges(since: database).isEmpty)
    }

    @Test func aSavedRecordIsAChange() {
        let before = Database(records: [makeRecord(idA), makeRecord(idB)], tombstones: [])
        var after = before
        after.save(makeRecord(idA, name: "Renamed"), now: t2)
        #expect(after.idsOfChanges(since: before) == [idA])
    }

    @Test func anAddedRecordIsAChange() {
        let before = Database(records: [makeRecord(idA)], tombstones: [])
        var after = before
        after.save(makeRecord(idB), now: t2)
        #expect(after.idsOfChanges(since: before) == [idB])
    }

    @Test func aDeletedRecordIsAChange() {
        let before = Database(records: [makeRecord(idA), makeRecord(idB)], tombstones: [])
        var after = before
        after.delete(ids: [idA, idB], now: t2)
        #expect(after.idsOfChanges(since: before) == [idA, idB])
    }

    @Test func aTombstoneThatWasThereBeforeIsNotAChange() {
        let before = Database(records: [], tombstones: [Tombstone(id: idC, deletedAt: t1)])
        #expect(before.idsOfChanges(since: before).isEmpty)
    }

    @Test func aRecordLostWithoutATombstoneIsAChange() {
        let before = Database(records: [makeRecord(idA)], tombstones: [])
        let after = Database(records: [], tombstones: [])
        #expect(after.idsOfChanges(since: before) == [idA])
    }

    @Test func aRecordsOtherDatabaseChangesDoNotCount() {
        let before = Database(records: [makeRecord(idA), makeRecord(idB)], tombstones: [])
        var after = before
        after.save(makeRecord(idB, name: "Changed"), now: t2)
        after.save(makeRecord(idB, name: "Changed again"), now: t2)
        #expect(after.idsOfChanges(since: before) == [idB])
    }
}
