import CryptoKit
import Foundation
import Testing
@testable import SpielPasswordsCore

private let password = "fake-master-password"
private let newPassword = "fake-new-password"
/// Low, so the suite stays fast. Only the one calibrated test uses the real count.
private let testIterations: UInt32 = 1_000
private let idA = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
private let idB = UUID(uuidString: "22222222-2222-2222-2222-222222222222")!
private let t1 = Date(timeIntervalSinceReferenceDate: 1_000.25)
private let t2 = Date(timeIntervalSinceReferenceDate: 2_000.5)
private let t3 = Date(timeIntervalSinceReferenceDate: 3_000.75)
private let t4 = Date(timeIntervalSinceReferenceDate: 4_000.0)

private func makeRecord(id: UUID = idA, accountName: String = "Example Bank") -> Record {
    Record(
        id: id,
        accountName: accountName,
        websiteURL: "https://www.example.com",
        logins: [Login(userName: "alice@example.com", password: "fake-password-1")],
        notes: "fake notes",
        created: t1,
        modified: t1
    )
}

private func makeVault() throws -> Vault {
    try Vault.create(password: password, iterations: testIterations)
}

private func keyBytes(_ key: SymmetricKey) -> Data {
    key.withUnsafeBytes { Data($0) }
}

@Suite("Vault")
struct VaultTests {
    // MARK: Create and life cycle

    @Test func newVaultIsEmptyWithItsOwnDatabaseID() throws {
        let first = try makeVault()
        let second = try makeVault()
        #expect(first.database == Database(records: [], tombstones: []))
        #expect(first.databaseID != second.databaseID)
        #expect(first.dataKey.bitCount == 256)
        #expect(keyBytes(first.dataKey) != keyBytes(second.dataKey))
    }

    @Test func publicCreateCalibratesIterationsToAtLeastTheFloor() throws {
        let vault = try Vault.create(password: password)
        let (header, _) = try FileHeader.parse(try vault.fileData())
        #expect(header.iterations >= 600_000)
        #expect(header.databaseID == vault.databaseID)
    }

    @Test func createRejectsIterationsOutsideTheReadableRange() {
        #expect(throws: DatabaseFileCreationError.iterationsOutOfRange) {
            try Vault.create(password: password, iterations: 0)
        }
    }

    @Test func fullLifeCycleSurvivesWritingAndUnlocking() throws {
        var vault = try makeVault()
        vault.save(makeRecord(id: idA, accountName: "Example Bank"), now: t2)
        vault.save(makeRecord(id: idB, accountName: "Example Mail"), now: t2)
        vault.delete(id: idB, now: t3)

        let bytes = try vault.fileData()
        let reopened = try Vault.unlock(bytes, password: password)

        #expect(reopened.database.records.map(\.id) == [idA])
        #expect(reopened.database.records.first?.modified == t2)
        #expect(reopened.database.tombstones == [Tombstone(id: idB, deletedAt: t3)])
        #expect(reopened.databaseID == vault.databaseID)
        #expect(keyBytes(reopened.dataKey) == keyBytes(vault.dataKey))
        #expect(reopened.database == vault.database)
    }

    @Test func deletingSeveralRecordsSurvivesWritingAndUnlocking() throws {
        var vault = try makeVault()
        let idC = UUID(uuidString: "33333333-3333-3333-3333-333333333333")!
        vault.save(makeRecord(id: idA, accountName: "Example Bank"), now: t2)
        vault.save(makeRecord(id: idB, accountName: "Example Mail"), now: t2)
        vault.save(makeRecord(id: idC, accountName: "Example Shop"), now: t2)
        vault.delete(ids: [idA, idC, UUID()], now: t3)

        let reopened = try Vault.unlock(try vault.fileData(), password: password)

        #expect(reopened.database.records.map(\.id) == [idB])
        #expect(Set(reopened.database.tombstones)
            == [Tombstone(id: idA, deletedAt: t3), Tombstone(id: idC, deletedAt: t3)])
        #expect(reopened.database == vault.database)
    }

    @Test func fileDataUsesAFreshNonceEachCall() throws {
        var vault = try makeVault()
        vault.save(makeRecord(), now: t2)
        let first = try vault.fileData()
        let second = try vault.fileData()
        #expect(first != second)
        #expect(try Vault.unlock(first, password: password).database
            == Vault.unlock(second, password: password).database)
    }

    @Test func unlockWithWrongPasswordThrows() throws {
        let bytes = try makeVault().fileData()
        #expect(throws: DatabaseFileError.wrongPassword) {
            try Vault.unlock(bytes, password: "not-the-password")
        }
    }

    @Test func unlockWithDataKeyFromAPreviousVault() throws {
        var vault = try makeVault()
        vault.save(makeRecord(), now: t2)
        let bytes = try vault.fileData()

        let reopened = try Vault.unlock(bytes, dataKey: vault.dataKey)
        #expect(reopened.database == vault.database)
        #expect(reopened.databaseID == vault.databaseID)
        #expect(keyBytes(reopened.dataKey) == keyBytes(vault.dataKey))
        // The header is kept, so the master password still works on what it writes.
        let rewritten = try reopened.fileData()
        #expect(try Vault.unlock(rewritten, password: password).database == vault.database)
    }

    @Test func unlockWithAWrongDataKeyThrows() throws {
        let bytes = try makeVault().fileData()
        #expect(throws: DatabaseFileError.dataKeyRejected) {
            try Vault.unlock(bytes, dataKey: SymmetricKey(size: .bits256))
        }
    }

    @Test func unlockRejectsGarbage() {
        #expect(throws: DatabaseFileError.notADatabase) {
            try Vault.unlock(Data("not a database".utf8), password: password)
        }
    }

    @Test func saveAndDeleteFollowTheEditingRules() throws {
        var vault = try makeVault()
        var record = makeRecord()
        record.logins.append(Login(userName: "", password: ""))
        vault.save(record, now: t2)
        #expect(vault.database.records.count == 1)
        #expect(vault.database.records[0].logins.count == 1)
        #expect(vault.database.records[0].modified == t2)

        vault.delete(id: UUID(), now: t3)
        #expect(vault.database.tombstones.isEmpty)
    }

    @Test func searchAndJSONExportForwardToTheDatabase() throws {
        var vault = try makeVault()
        vault.save(makeRecord(id: idA, accountName: "Example Bank"), now: t2)
        vault.save(makeRecord(id: idB, accountName: "Example Mail"), now: t2)

        #expect(vault.search("mail", scope: .accountName).map(\.id) == [idB])
        #expect(vault.search("", scope: .allFields).count == 2)
        #expect(vault.jsonExport(now: t4) == vault.database.jsonExport(now: t4))
    }

    // MARK: Change password

    @Test func changePasswordKeepsRecordsDatabaseIDAndDataKey() throws {
        var vault = try makeVault()
        vault.save(makeRecord(id: idA), now: t2)
        vault.save(makeRecord(id: idB, accountName: "Example Mail"), now: t2)
        vault.delete(id: idB, now: t3)
        let before = vault
        let oldBytes = try before.fileData()

        try vault.changePassword(current: password, new: newPassword, iterations: testIterations)
        let bytes = try vault.fileData()

        let reopened = try Vault.unlock(bytes, password: newPassword)
        #expect(reopened.database == before.database)
        #expect(reopened.databaseID == before.databaseID)
        #expect(keyBytes(reopened.dataKey) == keyBytes(before.dataKey))
        #expect(throws: DatabaseFileError.wrongPassword) {
            try Vault.unlock(bytes, password: password)
        }
        // The data key from before the change still opens the new file.
        #expect(try Vault.unlock(bytes, dataKey: before.dataKey).database == before.database)
        // And the old file still opens with the old password (it is untouched).
        #expect(try Vault.unlock(oldBytes, password: password).database == before.database)
    }

    @Test func changePasswordStoresTheGivenIterationCount() throws {
        var vault = try makeVault()
        try vault.changePassword(current: password, new: newPassword, iterations: 2_000)
        #expect(try FileHeader.parse(try vault.fileData()).header.iterations == 2_000)
    }

    @Test func changePasswordWithWrongCurrentLeavesTheVaultUnchanged() throws {
        var vault = try makeVault()
        vault.save(makeRecord(), now: t2)
        let before = vault

        #expect(throws: DatabaseFileError.wrongPassword) {
            try vault.changePassword(
                current: "not-the-password", new: newPassword, iterations: testIterations)
        }

        #expect(vault.database == before.database)
        #expect(vault.header == before.header)
        #expect(keyBytes(vault.dataKey) == keyBytes(before.dataKey))
        let bytes = try vault.fileData()
        #expect(try Vault.unlock(bytes, password: password).database == before.database)
        #expect(throws: DatabaseFileError.wrongPassword) {
            try Vault.unlock(bytes, password: newPassword)
        }
    }

    @Test func changePasswordWithBadIterationsLeavesTheVaultUnchanged() throws {
        var vault = try makeVault()
        let before = vault
        #expect(throws: DatabaseFileCreationError.iterationsOutOfRange) {
            try vault.changePassword(current: password, new: newPassword, iterations: 0)
        }
        #expect(vault.header == before.header)
    }

    @Test func publicChangePasswordCalibratesIterations() throws {
        var vault = try makeVault()
        try vault.changePassword(current: password, new: newPassword)
        let header = try FileHeader.parse(try vault.fileData()).header
        #expect(header.iterations >= 600_000)
        #expect(try Vault.unlock(try vault.fileData(), password: newPassword).databaseID
            == vault.databaseID)
    }

    // MARK: Absorb

    private let idC = UUID(uuidString: "33333333-3333-3333-3333-333333333333")!

    /// Two vaults holding the same file, as two accounts or devices would.
    private func twoCopies(of original: Vault) throws -> (here: Vault, there: Vault) {
        let bytes = try original.fileData()
        return (try Vault.unlock(bytes, password: password),
                try Vault.unlock(bytes, password: password))
    }

    private func expectUnchanged(_ vault: Vault, from before: Vault) {
        #expect(vault.database == before.database)
        #expect(vault.header == before.header)
        #expect(keyBytes(vault.dataKey) == keyBytes(before.dataKey))
    }

    @Test func absorbingTheFileThisVaultJustWroteChangesNothing() throws {
        var here = try makeVault()
        here.save(makeRecord(id: idA), now: t1)
        here.save(makeRecord(id: idB, accountName: "Example Mail"), now: t2)
        here.delete(id: idB, now: t3)
        let before = here

        let changed = try here.absorb(fileData: try here.fileData())

        #expect(changed == false)
        expectUnchanged(here, from: before)
    }

    @Test func absorbingTheSameFileDoesNotReportAChangeBecauseOfOrdering() throws {
        // Saved in descending id order, so this vault's own record list is not in the
        // order a merge returns.
        var here = try makeVault()
        here.save(makeRecord(id: idC, accountName: "C"), now: t1)
        here.save(makeRecord(id: idB, accountName: "B"), now: t1)
        here.save(makeRecord(id: idA, accountName: "A"), now: t1)
        let before = here

        #expect(try here.absorb(fileData: try here.fileData()) == false)
        expectUnchanged(here, from: before)
    }

    @Test func absorbingAnEditedCopyMergesEditsDeletesAndNewRecordsAndKeepsLocalEdits() throws {
        var original = try makeVault()
        original.save(makeRecord(id: idA, accountName: "Example Bank"), now: t1)
        original.save(makeRecord(id: idB, accountName: "Example Mail"), now: t1)
        var (here, there) = try twoCopies(of: original)

        var edited = makeRecord(id: idA, accountName: "Example Bank (edited here)")
        edited.created = t1
        here.save(edited, now: t3)
        there.save(makeRecord(id: idC, accountName: "Added elsewhere"), now: t2)
        there.delete(id: idB, now: t2)

        let changed = try here.absorb(fileData: try there.fileData())

        #expect(changed == true)
        #expect(Set(here.database.records.map(\.id)) == [idA, idC])
        #expect(here.database.records.first { $0.id == idA }?.accountName
            == "Example Bank (edited here)")
        #expect(here.database.tombstones == [Tombstone(id: idB, deletedAt: t2)])
        // The merged result writes and reopens.
        #expect(try Vault.unlock(try here.fileData(), password: password).database
            == here.database)
    }

    @Test func absorbingACopyEditedElsewhereTakesTheNewerRemoteRecord() throws {
        var original = try makeVault()
        original.save(makeRecord(id: idA, accountName: "Example Bank"), now: t1)
        var (here, there) = try twoCopies(of: original)
        var edited = makeRecord(id: idA, accountName: "Edited elsewhere")
        edited.created = t1
        there.save(edited, now: t3)

        #expect(try here.absorb(fileData: try there.fileData()) == true)
        #expect(here.database.records.map(\.accountName) == ["Edited elsewhere"])
    }

    @Test func absorbingTwiceReportsAChangeOnlyTheFirstTime() throws {
        var original = try makeVault()
        var (here, there) = try twoCopies(of: original)
        there.save(makeRecord(id: idA), now: t2)
        let bytes = try there.fileData()

        #expect(try here.absorb(fileData: bytes) == true)
        #expect(try here.absorb(fileData: bytes) == false)
        original = here
        #expect(original.database.records.count == 1)
    }

    @Test func absorbingAFileWithOlderContentChangesNothing() throws {
        // A stale copy: this vault already holds everything in it.
        var original = try makeVault()
        original.save(makeRecord(id: idA), now: t1)
        let stale = try original.fileData()
        var here = original
        here.save(makeRecord(id: idB, accountName: "Example Mail"), now: t2)
        here.delete(id: idA, now: t3)
        let before = here

        #expect(try here.absorb(fileData: stale) == false)
        expectUnchanged(here, from: before)
    }

    @Test func absorbingACopyWhoseMasterPasswordWasChangedElsewhereAdoptsItsHeader() throws {
        var original = try makeVault()
        original.save(makeRecord(id: idA), now: t1)
        var (here, there) = try twoCopies(of: original)
        try there.changePassword(current: password, new: newPassword, iterations: 2_000)
        let before = here
        let remoteHeader = there.header
        #expect(remoteHeader != here.header)

        let changed = try here.absorb(fileData: try there.fileData())

        #expect(changed == true)
        #expect(here.header == remoteHeader)
        // The records and data key are as they were.
        #expect(here.database == before.database)
        #expect(keyBytes(here.dataKey) == keyBytes(before.dataKey))
        #expect(here.databaseID == before.databaseID)
        // The next save opens with the new password, not the old one.
        let bytes = try here.fileData()
        #expect(try Vault.unlock(bytes, password: newPassword).database == here.database)
        #expect(throws: DatabaseFileError.wrongPassword) {
            try Vault.unlock(bytes, password: password)
        }
        // And the vault keeps working: it can edit and save again.
        here.save(makeRecord(id: idB, accountName: "Example Mail"), now: t2)
        #expect(try Vault.unlock(try here.fileData(), password: newPassword).database.records.count
            == 2)
    }

    @Test func absorbingAPasswordChangeAndRecordChangesAbsorbsBoth() throws {
        var original = try makeVault()
        original.save(makeRecord(id: idA), now: t1)
        original.save(makeRecord(id: idB, accountName: "Example Mail"), now: t1)
        var (here, there) = try twoCopies(of: original)
        here.save(makeRecord(id: idC, accountName: "Added here"), now: t2)
        try there.changePassword(current: password, new: newPassword, iterations: testIterations)
        there.delete(id: idB, now: t2)
        there.save(makeRecord(id: idA, accountName: "Edited elsewhere"), now: t3)

        #expect(try here.absorb(fileData: try there.fileData()) == true)

        #expect(here.header == there.header)
        #expect(Set(here.database.records.map(\.id)) == [idA, idC])
        #expect(here.database.records.first { $0.id == idA }?.accountName == "Edited elsewhere")
        #expect(here.database.tombstones == [Tombstone(id: idB, deletedAt: t2)])
        let reopened = try Vault.unlock(try here.fileData(), password: newPassword)
        #expect(reopened.database == here.database)
        #expect(throws: DatabaseFileError.wrongPassword) {
            try Vault.unlock(try here.fileData(), password: password)
        }
    }

    @Test func absorbingWithoutAdoptingKeepsThisVaultsHeaderWhenTheFilesDiffers() throws {
        var original = try makeVault()
        original.save(makeRecord(id: idA), now: t1)
        var (here, there) = try twoCopies(of: original)
        try there.changePassword(current: password, new: newPassword, iterations: testIterations)
        let before = here
        #expect(there.header != here.header)

        _ = try here.absorb(fileData: try there.fileData(), adoptingHeader: false)

        #expect(here.header == before.header)
        // Still opens with this vault's password, and not the file's.
        let bytes = try here.fileData()
        #expect(try Vault.unlock(bytes, password: password).database == here.database)
        #expect(throws: DatabaseFileError.wrongPassword) {
            try Vault.unlock(bytes, password: newPassword)
        }
    }

    @Test func absorbingWithoutAdoptingStillMergesRecordsAndReportsTheChange() throws {
        var original = try makeVault()
        original.save(makeRecord(id: idA), now: t1)
        original.save(makeRecord(id: idB, accountName: "Example Mail"), now: t1)
        var (here, there) = try twoCopies(of: original)
        here.save(makeRecord(id: idC, accountName: "Added here"), now: t2)
        try there.changePassword(current: password, new: newPassword, iterations: testIterations)
        there.delete(id: idB, now: t2)
        there.save(makeRecord(id: idA, accountName: "Edited elsewhere"), now: t3)
        let headerBefore = here.header

        let changed = try here.absorb(fileData: try there.fileData(), adoptingHeader: false)

        #expect(changed == true)
        #expect(here.header == headerBefore)
        #expect(Set(here.database.records.map(\.id)) == [idA, idC])
        #expect(here.database.records.first { $0.id == idA }?.accountName == "Edited elsewhere")
        #expect(here.database.tombstones == [Tombstone(id: idB, deletedAt: t2)])
        let reopened = try Vault.unlock(try here.fileData(), password: password)
        #expect(reopened.database == here.database)
    }

    @Test func absorbingWithoutAdoptingAFileThatDiffersOnlyInHeaderChangesNothing() throws {
        var original = try makeVault()
        original.save(makeRecord(id: idA), now: t1)
        var (here, there) = try twoCopies(of: original)
        try there.changePassword(current: password, new: newPassword, iterations: testIterations)
        let before = here

        #expect(try here.absorb(fileData: try there.fileData(), adoptingHeader: false) == false)
        expectUnchanged(here, from: before)
    }

    @Test func absorbingWithoutAdoptingStillRejectsAnotherDatabaseAndDamage() throws {
        var here = try makeVault()
        here.save(makeRecord(id: idA), now: t1)
        let before = here
        var other = try makeVault()
        other.save(makeRecord(id: idB, accountName: "Other"), now: t2)
        #expect(throws: DatabaseFileError.differentDatabase) {
            try here.absorb(fileData: try other.fileData(), adoptingHeader: false)
        }
        // Same database, a data key that does not open the payload.
        let wrongKey = try DatabaseFile.create(
            database: Database(records: [], tombstones: []), password: password,
            iterations: testIterations, databaseID: here.databaseID)
        #expect(throws: DatabaseFileError.dataKeyRejected) {
            try here.absorb(fileData: wrongKey.fileData, adoptingHeader: false)
        }
        var damaged = try here.fileData()
        damaged[damaged.endIndex - 1] ^= 0x01
        #expect(throws: DatabaseFileError.dataKeyRejected) {
            try here.absorb(fileData: damaged, adoptingHeader: false)
        }
        #expect(throws: DatabaseFileError.corrupted) {
            try here.absorb(fileData: Data(try here.fileData().prefix(30)), adoptingHeader: false)
        }
        #expect(throws: DatabaseFileError.notADatabase) {
            try here.absorb(fileData: Data(), adoptingHeader: false)
        }
        expectUnchanged(here, from: before)
    }

    @Test func absorbingAnotherDatabasesFileThrowsAndLeavesTheVaultUnchanged() throws {
        var here = try makeVault()
        here.save(makeRecord(id: idA), now: t1)
        let before = here
        var other = try makeVault()
        other.save(makeRecord(id: idB, accountName: "Other"), now: t2)

        #expect(throws: DatabaseFileError.differentDatabase) {
            try here.absorb(fileData: try other.fileData())
        }
        expectUnchanged(here, from: before)
    }

    @Test func differentDatabaseIsCheckedBeforeDecrypting() throws {
        // Same data key, different database UUID: only the UUID check can reject this.
        var here = try makeVault()
        let sameKeyOtherID = try DatabaseFile.create(
            database: Database(records: [], tombstones: []), password: password,
            iterations: testIterations, databaseID: UUID())
        #expect(throws: DatabaseFileError.differentDatabase) {
            try here.absorb(fileData: sameKeyOtherID.fileData)
        }
        // A payload that cannot decrypt still reports the database mismatch first.
        var damaged = sameKeyOtherID.fileData
        damaged[damaged.endIndex - 1] ^= 0x01
        #expect(throws: DatabaseFileError.differentDatabase) {
            try here.absorb(fileData: damaged)
        }
    }

    @Test func absorbingGarbageAndEmptyDataThrowsNotADatabaseAndLeavesTheVaultUnchanged() throws {
        var here = try makeVault()
        here.save(makeRecord(id: idA), now: t1)
        let before = here

        #expect(throws: DatabaseFileError.notADatabase) {
            try here.absorb(fileData: Data("garbage".utf8))
        }
        #expect(throws: DatabaseFileError.notADatabase) {
            try here.absorb(fileData: Data())
        }
        expectUnchanged(here, from: before)
    }

    @Test func absorbingAFileWithADamagedPayloadThrowsAndLeavesTheVaultUnchanged() throws {
        var here = try makeVault()
        here.save(makeRecord(id: idA), now: t1)
        let before = here
        let good = try here.fileData()

        // A flipped byte in the sealed payload: first, middle, and last.
        let payloadStart = try FileHeader.parse(good).payloadOffset
        for index in [payloadStart, (payloadStart + good.count) / 2, good.count - 1] {
            var damaged = good
            damaged[index] ^= 0x01
            #expect(throws: DatabaseFileError.dataKeyRejected, "byte \(index)") {
                try here.absorb(fileData: damaged)
            }
        }
        expectUnchanged(here, from: before)
    }

    @Test func absorbingAFileWithADamagedHeaderThrowsAndLeavesTheVaultUnchanged() throws {
        var here = try makeVault()
        here.save(makeRecord(id: idA), now: t1)
        let before = here
        var damaged = try here.fileData()
        // A salt byte: the header still parses, but it is the GCM authenticated data, so
        // the payload no longer opens, and the damaged header is not adopted.
        damaged[30] ^= 0x01

        #expect(throws: DatabaseFileError.self) {
            try here.absorb(fileData: damaged)
        }
        expectUnchanged(here, from: before)
    }

    @Test func absorbingATruncatedFileThrowsAndLeavesTheVaultUnchanged() throws {
        var here = try makeVault()
        here.save(makeRecord(id: idA), now: t1)
        let before = here
        let bytes = try here.fileData()
        for cut in [1, 20, bytes.count - 90, bytes.count - 1] where cut < bytes.count {
            let truncated = bytes.prefix(bytes.count - cut)
            #expect(throws: DatabaseFileError.self, "cut \(cut) bytes") {
                try here.absorb(fileData: Data(truncated))
            }
        }
        expectUnchanged(here, from: before)
    }

    @Test func absorbingAFileUnderAnotherDataKeyThrowsAndLeavesTheVaultUnchanged() throws {
        // Same database UUID, a different data key (a re-created file), sealed with the
        // same header so only the key differs.
        var here = try makeVault()
        here.save(makeRecord(id: idA), now: t1)
        let before = here
        let otherKey = SymmetricKey(size: .bits256)
        #expect(keyBytes(otherKey) != keyBytes(here.dataKey))
        var theirs = Database(records: [], tombstones: [])
        theirs.save(makeRecord(id: idB, accountName: "Theirs"), now: t2)
        let impostor = try DatabaseFile.seal(theirs, header: here.header, dataKey: otherKey)

        #expect(throws: DatabaseFileError.dataKeyRejected) {
            try here.absorb(fileData: impostor)
        }
        expectUnchanged(here, from: before)
    }

    @Test func absorbingAFileUnderAnotherDataKeyAndAnotherHeaderDoesNotAdoptTheHeader() throws {
        var here = try makeVault()
        let before = here
        let impostor = try DatabaseFile.create(
            database: Database(records: [], tombstones: []), password: newPassword,
            iterations: testIterations, databaseID: here.databaseID)

        #expect(throws: DatabaseFileError.dataKeyRejected) {
            try here.absorb(fileData: impostor.fileData)
        }
        expectUnchanged(here, from: before)
    }

    // MARK: Reading only the header (Open Database)

    @Test func databaseIDOfFileReadsTheHeaderWithoutAPassword() throws {
        let vault = try makeVault()
        let bytes = try vault.fileData()
        #expect(try Vault.databaseID(ofFile: bytes) == vault.databaseID)
    }

    @Test func databaseIDOfFileAcceptsADataSlice() throws {
        let vault = try makeVault()
        var padded = Data([0xAA, 0xBB])
        padded.append(try vault.fileData())
        #expect(try Vault.databaseID(ofFile: padded.dropFirst(2)) == vault.databaseID)
    }

    @Test func databaseIDOfFileRejectsANonDatabaseAndEmptyData() {
        #expect(throws: DatabaseFileError.notADatabase) {
            try Vault.databaseID(ofFile: Data("just a text file\n".utf8))
        }
        #expect(throws: DatabaseFileError.notADatabase) {
            try Vault.databaseID(ofFile: Data())
        }
    }

    @Test func databaseIDOfFilePassesHeaderErrorsThrough() throws {
        let good = try makeVault().fileData()
        var wrongVersion = good
        wrongVersion[4] = 0x00
        wrongVersion[5] = 0x02
        #expect(throws: DatabaseFileError.unsupportedVersion(2)) {
            try Vault.databaseID(ofFile: wrongVersion)
        }
        var wrongKDF = good
        wrongKDF[22] = 9
        #expect(throws: DatabaseFileError.unsupportedKDF(9)) {
            try Vault.databaseID(ofFile: wrongKDF)
        }
        #expect(throws: DatabaseFileError.corrupted) {
            try Vault.databaseID(ofFile: Data(good.prefix(30)))
        }
    }

    @Test func accountNameLookupForwardsToTheDatabase() throws {
        var vault = try makeVault()
        vault.save(makeRecord(id: idA, accountName: "Example Bank"), now: t2)
        #expect(vault.recordUsingAccountName(" example bank", excluding: nil)?.id == idA)
        #expect(vault.recordUsingAccountName("example bank", excluding: idA) == nil)
    }

    @Test func accountNameProblemForwardsToTheDatabase() throws {
        var vault = try makeVault()
        vault.save(makeRecord(id: idA, accountName: "Example Bank"), now: t2)
        let other = makeRecord(id: idB, accountName: "example bank")
        #expect(
            vault.accountNameProblem(for: other, isNew: true, originalName: "")
                == .alreadyUsed("Example Bank"))
        let blank = makeRecord(id: idB, accountName: " ")
        #expect(vault.accountNameProblem(for: blank, isNew: true, originalName: "") == .required)
    }
}

@Suite("Vault duplicates and copies")
struct VaultCopyTests {
    @Test func duplicateRecordIDsForwardsToTheDatabase() throws {
        var vault = try makeVault()
        vault.save(makeRecord(id: idA, accountName: "Example Bank"), now: t2)
        vault.save(makeRecord(id: idB, accountName: " example bank"), now: t2)
        #expect(vault.duplicateRecordIDs == [idA, idB])
    }

    @Test func insertCopiesForwardsAndSurvivesWritingAndUnlocking() throws {
        var vault = try makeVault()
        vault.save(makeRecord(id: idA, accountName: "Example Bank"), now: t2)
        let ids = vault.insertCopies(of: vault.database.records, now: t3)
        #expect(ids.count == 1)
        #expect(vault.database.records.map(\.id) == [idA, ids[0]])

        let reopened = try Vault.unlock(try vault.fileData(), password: password)
        #expect(reopened.database == vault.database)
        let copy = try #require(reopened.database.records.last)
        #expect(copy.id == ids[0])
        #expect(copy.created == t1)
        #expect(copy.modified == t3)
        #expect(reopened.duplicateRecordIDs == [idA, ids[0]])
    }

    @Test func insertCopiesOfNothingChangesNothing() throws {
        var vault = try makeVault()
        vault.save(makeRecord(id: idA), now: t2)
        let before = vault.database
        #expect(vault.insertCopies(of: [], now: t3).isEmpty)
        #expect(vault.database == before)
    }
}
