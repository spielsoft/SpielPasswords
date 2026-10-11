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

    @Test func aLoginWithOnlyInfoIsKept() throws {
        var database = Database(records: [], tombstones: [])
        let logins = [
            Login(userName: "", password: "", info: "only-info"),
            Login(userName: "", password: "", info: ""),
        ]
        database.save(makeRecord(logins: logins), now: t2)
        #expect(try #require(database.records.first).logins
            == [Login(userName: "", password: "", info: "only-info")])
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

    // MARK: delete several

    private let idC = UUID(uuidString: "33333333-3333-3333-3333-333333333333")!

    @Test func deletingSeveralIDsTombstonesEachAndLeavesTheRestAlone() {
        let keep = makeRecord(id: idC, name: "Keep")
        let old = Tombstone(id: UUID(uuidString: "44444444-4444-4444-4444-444444444444")!, deletedAt: t1)
        var database = Database(
            records: [makeRecord(id: idA), makeRecord(id: idB, name: "Other"), keep],
            tombstones: [old])
        database.delete(ids: [idA, idB], now: t2)
        #expect(database.records == [keep])
        #expect(database.tombstones.count == 3)
        #expect(database.tombstones.first == old)
        #expect(Set(database.tombstones.dropFirst())
            == [Tombstone(id: idA, deletedAt: t2), Tombstone(id: idB, deletedAt: t2)])
    }

    @Test func deletingSeveralIgnoresUnknownIDs() {
        let unknown = UUID(uuidString: "99999999-9999-9999-9999-999999999999")!
        let keep = makeRecord(id: idB, name: "Keep")
        var database = Database(records: [makeRecord(id: idA), keep], tombstones: [])
        database.delete(ids: [idA, unknown], now: t2)
        #expect(database.records == [keep])
        #expect(database.tombstones == [Tombstone(id: idA, deletedAt: t2)])
    }

    @Test func deletingAnEmptySetChangesNothing() {
        let original = Database(
            records: [makeRecord(id: idA)], tombstones: [Tombstone(id: idB, deletedAt: t1)])
        var database = original
        database.delete(ids: [], now: t2)
        #expect(database == original)
    }

    @Test func deletingSeveralOnlyUnknownIDsChangesNothing() {
        let original = Database(records: [makeRecord(id: idA)], tombstones: [])
        var database = original
        database.delete(ids: [idB, idC], now: t2)
        #expect(database == original)
    }

    @Test func deletingSeveralDoesNotTombstoneAnIDAlreadyDeleted() {
        var database = Database(records: [makeRecord(id: idA), makeRecord(id: idB, name: "B")], tombstones: [])
        database.delete(id: idA, now: t2)
        database.delete(ids: [idA, idB], now: t3)
        #expect(database.records.isEmpty)
        #expect(database.tombstones
            == [Tombstone(id: idA, deletedAt: t2), Tombstone(id: idB, deletedAt: t3)])
    }
}

@Suite struct UniqueAccountNameTests {
    private let idC = UUID(uuidString: "33333333-3333-3333-3333-333333333333")!

    private func database(_ names: String...) -> Database {
        let ids = [idA, idB, idC]
        return Database(
            records: names.enumerated().map { makeRecord(id: ids[$0.offset], name: $0.element) },
            tombstones: [])
    }

    @Test func anExactMatchFindsTheRecord() {
        let db = database("Example Bank", "Other")
        #expect(db.recordUsingAccountName("Example Bank", excluding: nil)?.id == idA)
    }

    @Test func aNameNoRecordUsesFindsNothing() {
        let db = database("Example Bank", "Other")
        #expect(db.recordUsingAccountName("Third", excluding: nil) == nil)
    }

    @Test func caseDoesNotMatter() {
        let db = database("Example Bank")
        #expect(db.recordUsingAccountName("EXAMPLE bank", excluding: nil)?.id == idA)
    }

    @Test func accentsDoNotMatter() {
        let db = database("Café Crédit")
        #expect(db.recordUsingAccountName("Cafe Credit", excluding: nil)?.id == idA)
        let plain = database("Cafe Credit")
        #expect(plain.recordUsingAccountName("Café Crédit", excluding: nil)?.id == idA)
    }

    @Test func surroundingWhitespaceIsIgnoredOnBothSides() {
        let db = database("  Example Bank \n")
        #expect(db.recordUsingAccountName("Example Bank", excluding: nil)?.id == idA)
        #expect(db.recordUsingAccountName("\tExample Bank  ", excluding: nil)?.id == idA)
    }

    @Test func theRecordItselfIsExcluded() {
        let db = database("Example Bank")
        #expect(db.recordUsingAccountName("Example Bank", excluding: idA) == nil)
    }

    @Test func excludingOneRecordStillFindsAnotherWithTheName() {
        let db = database("Example Bank", "example bank")
        #expect(db.recordUsingAccountName("Example Bank", excluding: idA)?.id == idB)
    }

    @Test func anEmptyNameNeverMatches() {
        let db = database("", "   ")
        #expect(db.recordUsingAccountName("", excluding: nil) == nil)
        #expect(db.recordUsingAccountName("  \n", excluding: nil) == nil)
    }

    @Test func innerSpacesMatter() {
        let db = database("Bank A")
        #expect(db.recordUsingAccountName("BankA", excluding: nil) == nil)
        #expect(db.recordUsingAccountName("Bank  A", excluding: nil) == nil)
        #expect(db.recordUsingAccountName("bank a", excluding: nil)?.id == idA)
    }

    @Test func aDeletedRecordDoesNotHoldItsName() {
        var db = database("Example Bank")
        db.delete(id: idA, now: t2)
        #expect(db.recordUsingAccountName("Example Bank", excluding: nil) == nil)
    }
}

@Suite struct AccountNameProblemTests {
    private let idC = UUID(uuidString: "33333333-3333-3333-3333-333333333333")!

    private func database(_ names: String...) -> Database {
        let ids = [idA, idB, idC]
        return Database(
            records: names.enumerated().map { makeRecord(id: ids[$0.offset], name: $0.element) },
            tombstones: [])
    }

    @Test func anEmptyNameIsRequired() {
        let db = database("Example Bank")
        let draft = makeRecord(id: idC, name: "")
        #expect(db.accountNameProblem(for: draft, isNew: true, originalName: "") == .required)
        #expect(db.accountNameProblem(for: draft, isNew: false, originalName: "Old") == .required)
    }

    @Test func aWhitespaceOnlyNameIsRequired() {
        let db = database("Example Bank")
        let draft = makeRecord(id: idC, name: " \t\n ")
        #expect(db.accountNameProblem(for: draft, isNew: true, originalName: "") == .required)
    }

    @Test func aRequiredNameIsReportedEvenWhenUnchanged() {
        let db = database("")
        let existing = makeRecord(id: idA, name: "")
        #expect(db.accountNameProblem(for: existing, isNew: false, originalName: "") == .required)
    }

    @Test func aUniqueNameHasNoProblem() {
        let db = database("Example Bank")
        let draft = makeRecord(id: idC, name: "Other Place")
        #expect(db.accountNameProblem(for: draft, isNew: true, originalName: "") == nil)
    }

    @Test func aDuplicateOnANewRecordIsRefusedWithTheOtherNameAsStored() {
        let db = database("Example Bank")
        let draft = makeRecord(id: idC, name: "Example Bank")
        #expect(
            db.accountNameProblem(for: draft, isNew: true, originalName: "Example Bank")
                == .alreadyUsed("Example Bank"))
        let padded = database("  Example Bank ")
        #expect(
            padded.accountNameProblem(for: draft, isNew: true, originalName: "")
                == .alreadyUsed("  Example Bank "))
    }

    @Test func aDuplicateOnARenameIsRefused() {
        let db = database("Example Bank", "Other Place")
        let renamed = makeRecord(id: idB, name: "Example Bank")
        #expect(
            db.accountNameProblem(for: renamed, isNew: false, originalName: "Other Place")
                == .alreadyUsed("Example Bank"))
    }

    @Test func anUnchangedRecordThatAlreadySharesANameIsAllowed() {
        let db = database("Example Bank", "example bank")
        let existing = makeRecord(id: idA, name: "Example Bank")
        #expect(
            db.accountNameProblem(for: existing, isNew: false, originalName: "Example Bank")
                == nil)
    }

    @Test func caseOnlyAndAccentOnlyVariantsCountAsDuplicates() {
        let db = database("Café Crédit", "Example Bank")
        let accent = makeRecord(id: idC, name: "Cafe Credit")
        #expect(
            db.accountNameProblem(for: accent, isNew: true, originalName: "")
                == .alreadyUsed("Café Crédit"))
        let letterCase = makeRecord(id: idC, name: "EXAMPLE BANK")
        #expect(
            db.accountNameProblem(for: letterCase, isNew: true, originalName: "")
                == .alreadyUsed("Example Bank"))
    }

    @Test func aCaseOnlyRenameOfAnotherRecordsNameIsRefused() {
        let db = database("Example Bank", "Other Place")
        let renamed = makeRecord(id: idB, name: "example bank")
        #expect(
            db.accountNameProblem(for: renamed, isNew: false, originalName: "Other Place")
                == .alreadyUsed("Example Bank"))
    }

    @Test func theRecordItselfIsExcluded() {
        let db = database("Example Bank")
        let renamed = makeRecord(id: idA, name: "EXAMPLE BANK")
        #expect(
            db.accountNameProblem(for: renamed, isNew: false, originalName: "Example Bank")
                == nil)
    }

    @Test func renamingBackToTheOriginalNameIsFine() {
        let db = database("Example Bank", "Other Place")
        let restored = makeRecord(id: idB, name: "Other Place")
        #expect(
            db.accountNameProblem(for: restored, isNew: false, originalName: "Other Place")
                == nil)
    }
}

@Suite struct DuplicateRecordIDsTests {
    private let idC = UUID(uuidString: "33333333-3333-3333-3333-333333333333")!
    private let idD = UUID(uuidString: "44444444-4444-4444-4444-444444444444")!
    private let idE = UUID(uuidString: "55555555-5555-5555-5555-555555555555")!

    private func database(_ pairs: (UUID, String)...) -> Database {
        Database(records: pairs.map { makeRecord(id: $0.0, name: $0.1) }, tombstones: [])
    }

    @Test func anEmptyDatabaseHasNoDuplicates() {
        #expect(Database(records: [], tombstones: []).duplicateRecordIDs.isEmpty)
    }

    @Test func distinctNamesHaveNoDuplicates() {
        #expect(database((idA, "One"), (idB, "Two"), (idC, "Three")).duplicateRecordIDs.isEmpty)
    }

    @Test func aPairOfSameNamesAreBothReported() {
        let db = database((idA, "Example Bank"), (idB, "Example Bank"), (idC, "Other"))
        #expect(db.duplicateRecordIDs == [idA, idB])
    }

    @Test func threeOfOneNameAndAPairOfAnotherAreAllReported() {
        let db = database(
            (idA, "Bank"), (idB, "Mail"), (idC, "Bank"), (idD, "Mail"), (idE, "Bank"),
            (UUID(), "Alone"))
        #expect(db.duplicateRecordIDs == [idA, idB, idC, idD, idE])
    }

    @Test func caseAccentAndSurroundingSpaceVariantsCollide() {
        let caseDb = database((idA, "Example Bank"), (idB, "EXAMPLE bank"))
        #expect(caseDb.duplicateRecordIDs == [idA, idB])
        let accentDb = database((idA, "Café Crédit"), (idB, "Cafe Credit"))
        #expect(accentDb.duplicateRecordIDs == [idA, idB])
        let spaceDb = database((idA, "  Example Bank \n"), (idB, "Example Bank"))
        #expect(spaceDb.duplicateRecordIDs == [idA, idB])
    }

    @Test func innerSpacesStillDistinguishNames() {
        #expect(database((idA, "Bank A"), (idB, "BankA")).duplicateRecordIDs.isEmpty)
    }

    @Test func emptyAndWhitespaceNamesNeverCollide() {
        #expect(database((idA, ""), (idB, ""), (idC, "  \n")).duplicateRecordIDs.isEmpty)
    }

    @Test func aTombstonedRecordDoesNotCountAsADuplicate() {
        var db = database((idA, "Example Bank"), (idB, "example bank"))
        db.delete(id: idB, now: t2)
        #expect(db.duplicateRecordIDs.isEmpty)
    }

    @Test func tombstonesAloneCreateNoDuplicates() {
        let db = Database(
            records: [makeRecord(id: idA, name: "Example Bank")],
            tombstones: [Tombstone(id: idB, deletedAt: t2), Tombstone(id: idC, deletedAt: t2)])
        #expect(db.duplicateRecordIDs.isEmpty)
    }
}

@Suite struct InsertCopiesTests {
    private let idC = UUID(uuidString: "33333333-3333-3333-3333-333333333333")!

    @Test func copiesGetNewIDsAndKeepFieldsAndCreated() throws {
        var target = Database(records: [], tombstones: [])
        let source = makeRecord(id: idA, name: "Example Bank", created: t1, modified: t2)
        let ids = target.insertCopies(of: [source], now: t3)
        #expect(ids.count == 1)
        #expect(ids[0] != idA)
        let copy = try #require(target.records.first)
        #expect(target.records.count == 1)
        #expect(copy.id == ids[0])
        #expect(copy.accountName == source.accountName)
        #expect(copy.websiteURL == source.websiteURL)
        #expect(copy.logins == source.logins)
        #expect(copy.notes == source.notes)
        #expect(copy.created == t1)
        #expect(copy.modified == t3)
    }

    @Test func returnedIDsAreDistinctAndInTheOrderOfTheInput() {
        var target = Database(records: [], tombstones: [])
        let sources = [
            makeRecord(id: idA, name: "A"), makeRecord(id: idB, name: "B"),
            makeRecord(id: idC, name: "C"),
        ]
        let ids = target.insertCopies(of: sources, now: t3)
        #expect(Set(ids).count == 3)
        #expect(target.records.map(\.id) == ids)
        #expect(target.records.map(\.accountName) == ["A", "B", "C"])
        #expect(Set(ids).isDisjoint(with: [idA, idB, idC]))
    }

    @Test func originalsAreLeftUntouched() {
        let original = makeRecord(id: idA, name: "Example Bank", created: t1, modified: t2)
        var db = Database(records: [original], tombstones: [Tombstone(id: idB, deletedAt: t2)])
        let before = db
        let ids = db.insertCopies(of: [original], now: t3)
        #expect(db.records.first == original)
        #expect(db.records.count == 2)
        #expect(db.records.last?.id == ids[0])
        #expect(db.tombstones == before.tombstones)
    }

    @Test func loginsWithBothFieldsEmptyAreDropped() throws {
        var db = Database(records: [], tombstones: [])
        let logins = [
            Login(userName: "", password: ""),
            Login(userName: "first@example.com", password: "pw-a"),
            Login(userName: "", password: "pw-only"),
            Login(userName: "name-only", password: ""),
            Login(userName: "", password: ""),
        ]
        db.insertCopies(of: [makeRecord(logins: logins)], now: t3)
        #expect(try #require(db.records.first).logins == [
            Login(userName: "first@example.com", password: "pw-a"),
            Login(userName: "", password: "pw-only"),
            Login(userName: "name-only", password: ""),
        ])
    }

    @Test func copyingIntoAnotherDatabaseKeepsItsOwnRecords() {
        let other = makeRecord(id: idB, name: "Mine")
        var target = Database(records: [other], tombstones: [])
        let ids = target.insertCopies(of: [makeRecord(id: idA, name: "Theirs")], now: t3)
        #expect(target.records.map(\.accountName) == ["Mine", "Theirs"])
        #expect(target.records.last?.id == ids[0])
        #expect(target.duplicateRecordIDs.isEmpty)
    }

    @Test func copyingIntoTheSameDatabaseCreatesReportedDuplicates() {
        var db = Database(
            records: [makeRecord(id: idA, name: "Example Bank"), makeRecord(id: idB, name: "Other")],
            tombstones: [])
        #expect(db.duplicateRecordIDs.isEmpty)
        let ids = db.insertCopies(of: [db.records[0]], now: t3)
        #expect(db.duplicateRecordIDs == [idA, ids[0]])
    }

    @Test func copyingTwiceCreatesTwoDistinctCopies() {
        var db = Database(records: [makeRecord(id: idA)], tombstones: [])
        let first = db.insertCopies(of: [db.records[0]], now: t2)
        let second = db.insertCopies(of: [db.records[0]], now: t3)
        #expect(Set(first + second + [idA]).count == 3)
        #expect(db.duplicateRecordIDs == Set(first + second + [idA]))
    }

    @Test func copyingNothingReturnsNothingAndChangesNothing() {
        var db = Database(
            records: [makeRecord(id: idA)], tombstones: [Tombstone(id: idB, deletedAt: t2)])
        let before = db
        #expect(db.insertCopies(of: [], now: t3).isEmpty)
        #expect(db == before)
    }
}
