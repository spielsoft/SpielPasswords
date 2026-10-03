import Foundation
import Testing
import SpielPasswordsCore

private let idA = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
private let idB = UUID(uuidString: "22222222-2222-2222-2222-222222222222")!
private let t1 = Date(timeIntervalSinceReferenceDate: 1_000.25)
private let t2 = Date(timeIntervalSinceReferenceDate: 2_000.5)
private let t3 = Date(timeIntervalSinceReferenceDate: 3_000.75)

private func makeRecord(
    id: UUID = idA,
    name: String = "Example Bank",
    logins: [Login] = [Login(userName: "alice@example.com", password: "correct-horse-1")],
    created: Date = t1,
    modified: Date = t1
) -> Record {
    Record(id: id, accountName: name, websiteURL: "https://www.example.com",
           logins: logins, notes: "fake notes", created: created, modified: modified)
}

@Suite struct EditingRulesTests {
    @Test func newDraftHasFreshIDOneEmptyLoginAndNowTimestamps() {
        let draft = Record.newDraft(now: t1)
        #expect(draft.logins == [Login(userName: "", password: "")])
        #expect(draft.created == t1)
        #expect(draft.modified == t1)
        #expect(draft.accountName.isEmpty)
        #expect(draft.websiteURL.isEmpty)
        #expect(draft.notes.isEmpty)
        #expect(Record.newDraft(now: t1).id != draft.id)
    }

    // MARK: save

    @Test func savingANewRecordAppendsItAndStampsModified() throws {
        var database = Database(records: [makeRecord(id: idA)], tombstones: [])
        let draft = makeRecord(id: idB, name: "New Place", created: t1, modified: t1)
        database.save(draft, now: t2)
        #expect(database.records.map(\.id) == [idA, idB])
        let saved = try #require(database.records.last)
        #expect(saved.modified == t2)
        #expect(saved.created == t1)
        #expect(saved.accountName == "New Place")
    }

    @Test func savingDropsLoginsWithBothFieldsEmpty() throws {
        var database = Database(records: [], tombstones: [])
        let logins = [
            Login(userName: "", password: ""),
            Login(userName: "first@example.com", password: "pw-a"),
            Login(userName: "", password: ""),
            Login(userName: "second@example.com", password: "pw-b"),
        ]
        database.save(makeRecord(logins: logins), now: t2)
        #expect(try #require(database.records.first).logins == [
            Login(userName: "first@example.com", password: "pw-a"),
            Login(userName: "second@example.com", password: "pw-b"),
        ])
    }

    @Test func aLoginWithOnlyOneFieldFilledIsKept() throws {
        var database = Database(records: [], tombstones: [])
        let logins = [
            Login(userName: "only-user@example.com", password: ""),
            Login(userName: "", password: "only-password"),
        ]
        database.save(makeRecord(logins: logins), now: t2)
        #expect(try #require(database.records.first).logins == logins)
    }

    @Test func savingAnUntouchedDraftLeavesNoLogins() throws {
        var database = Database(records: [], tombstones: [])
        database.save(Record.newDraft(now: t1), now: t2)
        #expect(try #require(database.records.first).logins.isEmpty)
    }

    @Test func savingAnExistingIDReplacesInPlaceAndKeepsPosition() {
        var database = Database(
            records: [makeRecord(id: idA, name: "First"), makeRecord(id: idB, name: "Second")],
            tombstones: []
        )
        database.save(makeRecord(id: idA, name: "First, renamed"), now: t2)
        #expect(database.records.map(\.id) == [idA, idB])
        #expect(database.records.map(\.accountName) == ["First, renamed", "Second"])
    }

    @Test func replacingKeepsTheStoredCreatedDate() throws {
        var database = Database(records: [makeRecord(created: t1, modified: t1)], tombstones: [])
        let edited = makeRecord(name: "Edited", created: t3, modified: t1)
        database.save(edited, now: t2)
        let saved = try #require(database.records.first)
        #expect(saved.created == t1)
        #expect(saved.modified == t2)
        #expect(saved.accountName == "Edited")
    }

    @Test func savingTwiceKeepsOneRecord() throws {
        var database = Database(records: [], tombstones: [])
        let record = makeRecord()
        database.save(record, now: t2)
        database.save(record, now: t3)
        #expect(database.records.count == 1)
        #expect(try #require(database.records.first).modified == t3)
    }

    @Test func savingNeverTouchesOtherRecordsOrTombstones() {
        let tombstone = Tombstone(id: idB, deletedAt: t1)
        let other = makeRecord(id: idB, name: "Other")
        var database = Database(records: [other], tombstones: [tombstone])
        database.save(makeRecord(id: idA), now: t2)
        #expect(database.records.first == other)
        #expect(database.tombstones == [tombstone])
    }

    @Test func savingARecordWhoseIDHasATombstoneIsAllowed() {
        var database = Database(records: [], tombstones: [Tombstone(id: idA, deletedAt: t1)])
        database.save(makeRecord(id: idA), now: t2)
        #expect(database.records.map(\.id) == [idA])
        #expect(database.records.first?.modified == t2)
    }

    // MARK: delete

    @Test func deleteRemovesTheRecordAndLeavesATombstone() {
        let keep = makeRecord(id: idB, name: "Keep")
        var database = Database(records: [makeRecord(id: idA), keep], tombstones: [])
        database.delete(id: idA, now: t2)
        #expect(database.records == [keep])
        #expect(database.tombstones == [Tombstone(id: idA, deletedAt: t2)])
    }

    @Test func deleteKeepsExistingTombstones() {
        let old = Tombstone(id: idB, deletedAt: t1)
        var database = Database(records: [makeRecord(id: idA)], tombstones: [old])
        database.delete(id: idA, now: t2)
        #expect(database.tombstones == [old, Tombstone(id: idA, deletedAt: t2)])
    }

    @Test func deletingAnUnknownIDChangesNothing() {
        let tombstone = Tombstone(id: idB, deletedAt: t1)
        let original = Database(records: [makeRecord(id: idA)], tombstones: [tombstone])
        var database = original
        database.delete(id: UUID(uuidString: "99999999-9999-9999-9999-999999999999")!, now: t2)
        #expect(database == original)
    }

    @Test func deletingTwiceWritesOneTombstone() {
        var database = Database(records: [makeRecord(id: idA)], tombstones: [])
        database.delete(id: idA, now: t2)
        database.delete(id: idA, now: t3)
        #expect(database.records.isEmpty)
        #expect(database.tombstones == [Tombstone(id: idA, deletedAt: t2)])
    }
}
