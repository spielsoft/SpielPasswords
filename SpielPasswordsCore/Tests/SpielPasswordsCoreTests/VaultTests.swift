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

    // MARK: Merge

    @Test func mergeCombinesEditsMadeOnTwoCopies() throws {
        var original = try makeVault()
        original.save(makeRecord(id: idA, accountName: "Example Bank"), now: t1)
        original.save(makeRecord(id: idB, accountName: "Example Mail"), now: t1)
        let bytes = try original.fileData()

        var here = try Vault.unlock(bytes, password: password)
        var there = try Vault.unlock(bytes, password: password)
        var edited = makeRecord(id: idA, accountName: "Example Bank (edited)")
        edited.created = t1
        here.save(edited, now: t3)
        let added = UUID(uuidString: "33333333-3333-3333-3333-333333333333")!
        there.save(makeRecord(id: added, accountName: "Added elsewhere"), now: t2)
        there.delete(id: idB, now: t2)

        try here.merge(remoteFileData: try there.fileData())

        #expect(Set(here.database.records.map(\.id)) == [idA, added])
        #expect(here.database.records.first { $0.id == idA }?.accountName == "Example Bank (edited)")
        #expect(here.database.tombstones == [Tombstone(id: idB, deletedAt: t2)])
        // The merged result writes and reopens.
        #expect(try Vault.unlock(try here.fileData(), password: password).database == here.database)
    }

    @Test func mergeKeepsThisVaultsHeader() throws {
        var here = try makeVault()
        let there = try Vault.unlock(try here.fileData(), password: password)
        let headerBefore = here.header
        try here.merge(remoteFileData: try there.fileData())
        #expect(here.header == headerBefore)
    }

    @Test func mergeAcceptsACopyWhoseMasterPasswordWasChangedElsewhere() throws {
        var here = try makeVault()
        here.save(makeRecord(id: idA), now: t1)
        var there = try Vault.unlock(try here.fileData(), password: password)
        try there.changePassword(current: password, new: newPassword, iterations: testIterations)
        there.save(makeRecord(id: idB, accountName: "Example Mail"), now: t2)

        try here.merge(remoteFileData: try there.fileData())
        #expect(Set(here.database.records.map(\.id)) == [idA, idB])
    }

    @Test func mergeWithAnotherDatabasesFileThrowsAndLeavesTheVaultUnchanged() throws {
        var here = try makeVault()
        here.save(makeRecord(id: idA), now: t1)
        let before = here
        var other = try makeVault()
        other.save(makeRecord(id: idB, accountName: "Other"), now: t2)

        #expect(throws: DatabaseFileError.differentDatabase) {
            try here.merge(remoteFileData: try other.fileData())
        }
        #expect(here.database == before.database)
        #expect(here.header == before.header)
    }

    @Test func differentDatabaseIsCheckedBeforeDecrypting() throws {
        // Same data key, different database UUID: only the UUID check can reject this.
        var here = try makeVault()
        let sameKeyOtherID = try DatabaseFile.create(
            database: Database(records: [], tombstones: []), password: password,
            iterations: testIterations, databaseID: UUID())
        #expect(throws: DatabaseFileError.differentDatabase) {
            try here.merge(remoteFileData: sameKeyOtherID.fileData)
        }
    }

    @Test func mergeWithGarbageThrowsAndLeavesTheVaultUnchanged() throws {
        var here = try makeVault()
        here.save(makeRecord(id: idA), now: t1)
        let before = here

        #expect(throws: DatabaseFileError.notADatabase) {
            try here.merge(remoteFileData: Data("garbage".utf8))
        }
        #expect(throws: DatabaseFileError.notADatabase) {
            try here.merge(remoteFileData: Data())
        }
        #expect(here.database == before.database)
        #expect(here.header == before.header)
    }

    @Test func mergeWithDamagedPayloadThrowsAndLeavesTheVaultUnchanged() throws {
        var here = try makeVault()
        here.save(makeRecord(id: idA), now: t1)
        let before = here
        var damaged = try here.fileData()
        damaged[damaged.endIndex - 1] ^= 0x01

        #expect(throws: DatabaseFileError.dataKeyRejected) {
            try here.merge(remoteFileData: damaged)
        }
        #expect(here.database == before.database)
    }

    @Test func mergeWithATruncatedFileThrowsAndLeavesTheVaultUnchanged() throws {
        var here = try makeVault()
        let before = here
        let bytes = try here.fileData()
        for cut in [1, 20, bytes.count - 90, bytes.count - 1] where cut < bytes.count {
            let truncated = bytes.prefix(bytes.count - cut)
            #expect(throws: DatabaseFileError.self, "cut \(cut) bytes") {
                try here.merge(remoteFileData: Data(truncated))
            }
        }
        #expect(here.database == before.database)
    }

    @Test func mergeWithAFileUnderAnotherDataKeyThrowsAndLeavesTheVaultUnchanged() throws {
        // Same database UUID, but a different data key (a re-created file).
        var here = try makeVault()
        let before = here
        let impostor = try DatabaseFile.create(
            database: Database(records: [], tombstones: []), password: password,
            iterations: testIterations, databaseID: here.databaseID)
        #expect(throws: DatabaseFileError.dataKeyRejected) {
            try here.merge(remoteFileData: impostor.fileData)
        }
        #expect(here.database == before.database)
    }
}
