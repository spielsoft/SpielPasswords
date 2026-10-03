import CryptoKit
import Foundation
import Testing
@testable import SpielPasswordsCore

private let fakeID = UUID(uuidString: "00112233-4455-6677-8899-AABBCCDDEEFF")!
private let idA = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
private let idB = UUID(uuidString: "22222222-2222-2222-2222-222222222222")!
private let password = "fake-master-password"
/// Low, so the suite stays fast. `create` does not enforce the 600,000 floor.
private let testIterations: UInt32 = 1_000

// Byte positions inside a version-1 header (see `FileHeader`).
private let databaseIDRange = 6..<22
private let iterationsRange = 23..<27
private let saltRange = 28..<44
/// Total size of a valid version-1 header.
private let headerLength = 85

private func makeRecord(id: UUID = idA, accountName: String = "Example Bank") -> Record {
    Record(
        id: id,
        accountName: accountName,
        websiteURL: "https://www.example.com/login",
        logins: [
            Login(userName: "alice@example.com", password: "fake-password-1"),
            Login(userName: "bob@example.com", password: "fake-password-2"),
        ],
        notes: "Line one\nLine two, with \"quotes\" and ünïcode",
        created: Date(timeIntervalSinceReferenceDate: 1_000.25),
        modified: Date(timeIntervalSinceReferenceDate: 2_000.75)
    )
}

private func makeDatabase() -> Database {
    Database(
        records: [makeRecord(id: idA), makeRecord(id: idB, accountName: "Example Mail")],
        tombstones: [Tombstone(id: UUID(uuidString: "33333333-3333-3333-3333-333333333333")!,
                               deletedAt: Date(timeIntervalSinceReferenceDate: 3_000.5))]
    )
}

private func makeFile(
    _ database: Database = makeDatabase(),
    iterations: UInt32 = testIterations
) throws -> (fileData: Data, dataKey: SymmetricKey) {
    try DatabaseFile.create(
        database: database, password: password, iterations: iterations, databaseID: fakeID)
}

private func flipped(_ data: Data, at offset: Int, mask: UInt8 = 0x01) -> Data {
    var copy = data
    copy[copy.startIndex + offset] ^= mask
    return copy
}

private func keyBytes(_ key: SymmetricKey) -> Data {
    key.withUnsafeBytes { Data($0) }
}

@Suite struct DatabaseFileTests {
    // MARK: Create and open

    @Test func createThenOpenReturnsTheSameDatabase() throws {
        let database = makeDatabase()
        let created = try makeFile(database)
        let opened = try DatabaseFile.open(created.fileData, password: password)
        #expect(opened.database == database)
        #expect(opened.header.databaseID == fakeID)
        #expect(opened.header.iterations == testIterations)
        #expect(keyBytes(opened.dataKey) == keyBytes(created.dataKey))
    }

    @Test func anEmptyDatabaseRoundTrips() throws {
        let empty = Database(records: [], tombstones: [])
        let created = try makeFile(empty)
        #expect(try DatabaseFile.open(created.fileData, password: password).database == empty)
    }

    @Test func theFileStartsWithTheHeaderAndKeepsNoPlaintext() throws {
        let created = try makeFile()
        let parsed = try FileHeader.parse(created.fileData)
        #expect(parsed.payloadOffset == headerLength)
        #expect(created.fileData.prefix(parsed.payloadOffset) == parsed.header.encoded())
        #expect(created.fileData.count > parsed.payloadOffset + 12 + 16)
        #expect(created.fileData.range(of: Data("example.com".utf8)) == nil)
        #expect(created.fileData.range(of: Data("fake-password-1".utf8)) == nil)
    }

    @Test func eachCreateUsesAFreshDataKeyAndSalt() throws {
        let first = try makeFile()
        let second = try makeFile()
        #expect(keyBytes(first.dataKey) != keyBytes(second.dataKey))
        #expect(try FileHeader.parse(first.fileData).header.salt
                != FileHeader.parse(second.fileData).header.salt)
    }

    @Test func theDataKeyIs256Bits() throws {
        #expect(try makeFile().dataKey.bitCount == 256)
    }

    @Test func aPasswordTypedInEitherUnicodeFormOpensTheFile() throws {
        let nfc = "caf\u{00E9}-fake"
        let nfd = "cafe\u{0301}-fake"
        let created = try DatabaseFile.create(
            database: makeDatabase(), password: nfc, iterations: testIterations, databaseID: fakeID)
        #expect(try DatabaseFile.open(created.fileData, password: nfd).database == makeDatabase())
    }

    // MARK: Iteration bounds

    @Test(arguments: [0, KeyDerivation.maximumIterations + 1, UInt32.max])
    func createRejectsIterationsOutsideTheReadersRange(iterations: UInt32) {
        #expect(throws: DatabaseFileCreationError.iterationsOutOfRange) {
            try DatabaseFile.create(
                database: makeDatabase(), password: password,
                iterations: iterations, databaseID: fakeID)
        }
    }

    @Test func createAcceptsTheLowestIterationCount() throws {
        let created = try makeFile(iterations: 1)
        let opened = try DatabaseFile.open(created.fileData, password: password)
        #expect(opened.header.iterations == 1)
        #expect(opened.database == makeDatabase())
    }

    // MARK: Wrong password and damage

    @Test func aWrongPasswordIsReported() throws {
        let created = try makeFile()
        #expect(throws: DatabaseFileError.wrongPassword) {
            try DatabaseFile.open(created.fileData, password: "fake-wrong-password")
        }
    }

    @Test func anEmptyPasswordCannotOpenAFileMadeWithAPassword() throws {
        let created = try makeFile()
        #expect(throws: DatabaseFileError.wrongPassword) {
            try DatabaseFile.open(created.fileData, password: "")
        }
    }

    @Test func aWrongPasswordOnACorruptedPayloadStillReportsWrongPassword() throws {
        let created = try makeFile()
        let damaged = flipped(created.fileData, at: headerLength + 20)
        #expect(throws: DatabaseFileError.wrongPassword) {
            try DatabaseFile.open(damaged, password: "fake-wrong-password")
        }
    }

    @Test func flippingOnePayloadByteIsCorrupted() throws {
        let created = try makeFile()
        let damaged = flipped(created.fileData, at: headerLength + 20)
        #expect(throws: DatabaseFileError.corrupted) {
            try DatabaseFile.open(damaged, password: password)
        }
    }

    @Test func flippingTheDatabaseIDFailsToOpen() throws {
        let created = try makeFile()
        let damaged = flipped(created.fileData, at: databaseIDRange.lowerBound + 5)
        // The UUID is not an input to the key, so the key check passes and the
        // authenticated header makes the payload fail.
        #expect(throws: DatabaseFileError.corrupted) {
            try DatabaseFile.open(damaged, password: password)
        }
    }

    @Test func flippingTheSaltFailsToOpen() throws {
        let created = try makeFile()
        let damaged = flipped(created.fileData, at: saltRange.lowerBound + 3)
        #expect(throws: DatabaseFileError.wrongPassword) {
            try DatabaseFile.open(damaged, password: password)
        }
    }

    @Test func flippingTheIterationCountFailsToOpen() throws {
        let created = try makeFile()
        // Low byte of the count: 1000 becomes 1001, still in range, so the derived key
        // differs and the unwrap fails.
        let damaged = flipped(created.fileData, at: iterationsRange.upperBound - 1)
        #expect(throws: DatabaseFileError.wrongPassword) {
            try DatabaseFile.open(damaged, password: password)
        }
    }

    @Test func aFlippedWrappedKeyFailsToOpen() throws {
        let created = try makeFile()
        let damaged = flipped(created.fileData, at: headerLength - 5)
        #expect(throws: DatabaseFileError.wrongPassword) {
            try DatabaseFile.open(damaged, password: password)
        }
    }

    @Test func flippingAnyHeaderByteNeverOpens() throws {
        let created = try makeFile()
        for offset in 0..<headerLength {
            // The top byte of the iteration count gets 0x80 so the count lands above the
            // reader's limit and is refused at once; 0x01 there would ask for 16 million
            // iterations. Every other byte takes 0x01, which keeps any count small.
            let mask: UInt8 = offset == iterationsRange.lowerBound ? 0x80 : 0x01
            let damaged = flipped(created.fileData, at: offset, mask: mask)
            do {
                let opened = try DatabaseFile.open(damaged, password: password)
                Issue.record("Header byte \(offset) flipped but the file opened: \(opened.database.records.count) records")
            } catch is DatabaseFileError {
                // Expected: any DatabaseFileError is a clean refusal.
            } catch {
                Issue.record("Header byte \(offset) flipped and open threw a non-DatabaseFileError: \(error)")
            }
        }
    }

    @Test func flippingAnyPayloadByteNeverOpens() throws {
        let created = try makeFile(Database(records: [makeRecord()], tombstones: []))
        for offset in headerLength..<created.fileData.count {
            let damaged = flipped(created.fileData, at: offset)
            #expect(throws: DatabaseFileError.corrupted, "payload byte \(offset)") {
                try DatabaseFile.open(damaged, password: password)
            }
        }
    }

    @Test func truncatingThePayloadIsCorrupted() throws {
        let created = try makeFile()
        let cuts = [1, 16, 28, created.fileData.count - headerLength - 1]
        for cut in cuts {
            let truncated = created.fileData.dropLast(cut)
            #expect(throws: DatabaseFileError.corrupted, "cut \(cut) bytes") {
                try DatabaseFile.open(Data(truncated), password: password)
            }
        }
    }

    @Test func aFileWithNoPayloadIsCorrupted() throws {
        let created = try makeFile()
        let headerOnly = created.fileData.prefix(headerLength)
        #expect(throws: DatabaseFileError.corrupted) {
            try DatabaseFile.open(Data(headerOnly), password: password)
        }
    }

    @Test func aPayloadShorterThanANonceAndTagIsCorrupted() throws {
        let created = try makeFile()
        let tiny = created.fileData.prefix(headerLength) + Data(repeating: 0xAB, count: 10)
        #expect(throws: DatabaseFileError.corrupted) {
            try DatabaseFile.open(Data(tiny), password: password)
        }
    }

    @Test func appendedBytesAreCorrupted() throws {
        let created = try makeFile()
        #expect(throws: DatabaseFileError.corrupted) {
            try DatabaseFile.open(created.fileData + Data([0x00]), password: password)
        }
    }

    @Test func aPayloadThatDecryptsToGarbageIsCorrupted() throws {
        let created = try makeFile()
        // Properly sealed under the right key and header, but not a database.
        let header = try FileHeader.parse(created.fileData).header
        let sealed = try AES.GCM.seal(
            Data("not json".utf8), using: created.dataKey, authenticating: header.encoded())
        let file = header.encoded() + sealed.combined!
        #expect(throws: DatabaseFileError.corrupted) {
            try DatabaseFile.open(file, password: password)
        }
    }

    @Test func notADatabaseAndOtherHeaderErrorsPassThrough() throws {
        #expect(throws: DatabaseFileError.notADatabase) {
            try DatabaseFile.open(Data(), password: password)
        }
        #expect(throws: DatabaseFileError.notADatabase) {
            try DatabaseFile.open(Data("this is a text file".utf8), password: password)
        }
        let created = try makeFile()
        var version2 = created.fileData
        version2[5] = 2
        #expect(throws: DatabaseFileError.unsupportedVersion(2)) {
            try DatabaseFile.open(version2, password: password)
        }
        var kdf9 = created.fileData
        kdf9[22] = 9
        #expect(throws: DatabaseFileError.unsupportedKDF(9)) {
            try DatabaseFile.open(kdf9, password: password)
        }
    }

    @Test func aFileWithAnEditedHeaderLengthIsRejectedNotMisread() throws {
        let created = try makeFile()
        // Salt length byte 16 -> 1.
        let damaged = flipped(created.fileData, at: saltRange.lowerBound - 1, mask: 0x11)
        #expect(throws: DatabaseFileError.corrupted) {
            try DatabaseFile.open(damaged, password: password)
        }
    }

    // MARK: Data slices

    @Test func openingASliceThatDoesNotStartAtIndexZeroWorks() throws {
        let created = try makeFile()
        let padded = Data([0xDE, 0xAD, 0xBE, 0xEF, 0x00]) + created.fileData + Data([0xFF, 0xFF])
        let slice = padded[5..<(5 + created.fileData.count)]
        #expect(slice.startIndex == 5)
        let opened = try DatabaseFile.open(slice, password: password)
        #expect(opened.database == makeDatabase())
    }

    @Test func aDamagedSliceThatDoesNotStartAtIndexZeroIsStillRefused() throws {
        let created = try makeFile()
        let padded = Data(repeating: 0x00, count: 7) + flipped(created.fileData, at: headerLength + 20)
        let slice = padded[7...]
        #expect(throws: DatabaseFileError.corrupted) {
            try DatabaseFile.open(slice, password: password)
        }
        let headerDamaged = Data(repeating: 0x00, count: 7)
            + flipped(created.fileData, at: databaseIDRange.lowerBound)
        #expect(throws: DatabaseFileError.corrupted) {
            try DatabaseFile.open(headerDamaged[7...], password: password)
        }
    }

    // MARK: Seal

    @Test func twoSealsOfTheSameDatabaseDifferAndBothOpen() throws {
        let database = makeDatabase()
        let created = try makeFile(database)
        let header = try FileHeader.parse(created.fileData).header
        let first = try DatabaseFile.seal(database, header: header, dataKey: created.dataKey)
        let second = try DatabaseFile.seal(database, header: header, dataKey: created.dataKey)
        #expect(first != second)
        #expect(first.prefix(headerLength) == second.prefix(headerLength))
        #expect(try DatabaseFile.open(first, password: password).database == database)
        #expect(try DatabaseFile.open(second, password: password).database == database)
    }

    @Test func aLaterSaveWithEditsRoundTrips() throws {
        let created = try makeFile()
        let opened = try DatabaseFile.open(created.fileData, password: password)
        var edited = opened.database
        edited.records[0].accountName = "Example Bank (edited)"
        edited.tombstones.append(Tombstone(id: idB, deletedAt: Date(timeIntervalSinceReferenceDate: 4_000)))
        let resealed = try DatabaseFile.seal(edited, header: opened.header, dataKey: opened.dataKey)
        let reopened = try DatabaseFile.open(resealed, password: password)
        #expect(reopened.database == edited)
        #expect(reopened.header == opened.header)
    }

    @Test func sealAuthenticatesTheHeaderItWasGiven() throws {
        let created = try makeFile()
        var header = try FileHeader.parse(created.fileData).header
        let sealed = try DatabaseFile.seal(makeDatabase(), header: header, dataKey: created.dataKey)
        // Swap in a different header (another database ID) in front of the same payload.
        header.databaseID = UUID(uuidString: "99999999-9999-9999-9999-999999999999")!
        let payload = sealed.dropFirst(headerLength)
        let swapped = header.encoded() + payload
        #expect(throws: DatabaseFileError.corrupted) {
            try DatabaseFile.open(swapped, password: password)
        }
    }

    @Test func sealWithTheWrongDataKeyProducesAFileThatDoesNotOpen() throws {
        let created = try makeFile()
        let header = try FileHeader.parse(created.fileData).header
        let sealed = try DatabaseFile.seal(
            makeDatabase(), header: header, dataKey: SymmetricKey(size: .bits256))
        #expect(throws: DatabaseFileError.corrupted) {
            try DatabaseFile.open(sealed, password: password)
        }
    }
}

private let newPassword = "fake-new-master-password"
private let newIterations: UInt32 = 2_000

/// Slice C6: master password change and data-key unlock.
@Suite struct DatabaseFilePasswordChangeTests {
    // MARK: Change password

    @Test func afterAChangeTheNewPasswordOpensAndTheOldOneIsWrong() throws {
        let created = try makeFile()
        let changed = try DatabaseFile.changePassword(
            created.fileData, old: password, new: newPassword, iterations: newIterations)
        let opened = try DatabaseFile.open(changed.fileData, password: newPassword)
        #expect(opened.header == changed.header)
        #expect(throws: DatabaseFileError.wrongPassword) {
            try DatabaseFile.open(changed.fileData, password: password)
        }
    }

    @Test func recordsAndTombstonesAreIdenticalBeforeAndAfter() throws {
        let database = makeDatabase()
        let created = try makeFile(database)
        let changed = try DatabaseFile.changePassword(
            created.fileData, old: password, new: newPassword, iterations: newIterations)
        let opened = try DatabaseFile.open(changed.fileData, password: newPassword)
        #expect(opened.database == database)
    }

    @Test func anEmptyDatabaseSurvivesAChange() throws {
        let empty = Database(records: [], tombstones: [])
        let created = try makeFile(empty)
        let changed = try DatabaseFile.changePassword(
            created.fileData, old: password, new: newPassword, iterations: newIterations)
        #expect(try DatabaseFile.open(changed.fileData, password: newPassword).database == empty)
    }

    @Test func theDataKeyFromBeforeTheChangeStillOpensTheNewFile() throws {
        let created = try makeFile()
        let changed = try DatabaseFile.changePassword(
            created.fileData, old: password, new: newPassword, iterations: newIterations)
        let viaKey = try DatabaseFile.open(changed.fileData, dataKey: created.dataKey)
        #expect(viaKey.database == makeDatabase())
        let viaPassword = try DatabaseFile.open(changed.fileData, password: newPassword)
        #expect(keyBytes(viaPassword.dataKey) == keyBytes(created.dataKey))
    }

    @Test func theHeaderChangesSaltAndWrappedKeyButNotTheDatabaseID() throws {
        let created = try makeFile()
        let before = try FileHeader.parse(created.fileData).header
        let changed = try DatabaseFile.changePassword(
            created.fileData, old: password, new: newPassword, iterations: newIterations)
        #expect(changed.header.databaseID == before.databaseID)
        #expect(changed.header.databaseID == fakeID)
        #expect(changed.header.salt != before.salt)
        #expect(changed.header.wrappedKey != before.wrappedKey)
        #expect(changed.header.iterations == newIterations)
        #expect(changed.header.formatVersion == before.formatVersion)
        #expect(changed.header.kdfID == before.kdfID)
        // The returned header is the one in the file.
        #expect(try FileHeader.parse(changed.fileData).header == changed.header)
        #expect(changed.fileData.prefix(headerLength) == changed.header.encoded())
    }

    @Test func changingToTheSamePasswordStillMakesANewSaltAndOpens() throws {
        let created = try makeFile()
        let before = try FileHeader.parse(created.fileData).header
        let changed = try DatabaseFile.changePassword(
            created.fileData, old: password, new: password, iterations: testIterations)
        #expect(changed.header.salt != before.salt)
        #expect(changed.header.wrappedKey != before.wrappedKey)
        #expect(changed.fileData != created.fileData)
        #expect(try DatabaseFile.open(changed.fileData, password: password).database == makeDatabase())
    }

    @Test func thePayloadIsResealedWithAFreshNonce() throws {
        let created = try makeFile()
        let changed = try DatabaseFile.changePassword(
            created.fileData, old: password, new: newPassword, iterations: newIterations)
        let oldNonce = created.fileData.dropFirst(headerLength).prefix(12)
        let newNonce = changed.fileData.dropFirst(headerLength).prefix(12)
        #expect(oldNonce.count == 12 && newNonce.count == 12)
        #expect(oldNonce != newNonce)
        // The old payload does not open under the new header: the header is authenticated.
        let oldPayload = created.fileData.dropFirst(headerLength)
        let spliced = changed.header.encoded() + oldPayload
        #expect(throws: DatabaseFileError.corrupted) {
            try DatabaseFile.open(spliced, password: newPassword)
        }
    }

    @Test func aWrongOldPasswordThrowsAndProducesNothing() throws {
        let created = try makeFile()
        #expect(throws: DatabaseFileError.wrongPassword) {
            try DatabaseFile.changePassword(
                created.fileData, old: "fake-wrong-password", new: newPassword,
                iterations: newIterations)
        }
    }

    @Test(arguments: [0, KeyDerivation.maximumIterations + 1, UInt32.max])
    func changeRejectsIterationsOutsideTheReadersRange(iterations: UInt32) throws {
        let created = try makeFile()
        #expect(throws: DatabaseFileCreationError.iterationsOutOfRange) {
            try DatabaseFile.changePassword(
                created.fileData, old: password, new: newPassword, iterations: iterations)
        }
    }

    @Test func changeAcceptsTheLowestIterationCount() throws {
        let created = try makeFile()
        let changed = try DatabaseFile.changePassword(
            created.fileData, old: password, new: newPassword, iterations: 1)
        #expect(try DatabaseFile.open(changed.fileData, password: newPassword).header.iterations == 1)
    }

    @Test func fileErrorsOnTheOldFilePassThroughUnchanged() throws {
        #expect(throws: DatabaseFileError.notADatabase) {
            try DatabaseFile.changePassword(
                Data("this is a text file".utf8), old: password, new: newPassword,
                iterations: newIterations)
        }
        let created = try makeFile()
        let damaged = flipped(created.fileData, at: headerLength + 20)
        #expect(throws: DatabaseFileError.corrupted) {
            try DatabaseFile.changePassword(
                damaged, old: password, new: newPassword, iterations: newIterations)
        }
        var version2 = created.fileData
        version2[5] = 2
        #expect(throws: DatabaseFileError.unsupportedVersion(2)) {
            try DatabaseFile.changePassword(
                version2, old: password, new: newPassword, iterations: newIterations)
        }
    }

    @Test func aNewPasswordTypedInEitherUnicodeFormOpensTheChangedFile() throws {
        let created = try makeFile()
        let changed = try DatabaseFile.changePassword(
            created.fileData, old: password, new: "caf\u{00E9}-fake", iterations: newIterations)
        let opened = try DatabaseFile.open(changed.fileData, password: "cafe\u{0301}-fake")
        #expect(opened.database == makeDatabase())
    }

    @Test func twoChangesInARowKeepEverything() throws {
        let created = try makeFile()
        let first = try DatabaseFile.changePassword(
            created.fileData, old: password, new: newPassword, iterations: newIterations)
        let second = try DatabaseFile.changePassword(
            first.fileData, old: newPassword, new: "fake-third-password", iterations: testIterations)
        #expect(try DatabaseFile.open(second.fileData, password: "fake-third-password").database
                == makeDatabase())
        #expect(throws: DatabaseFileError.wrongPassword) {
            try DatabaseFile.open(second.fileData, password: newPassword)
        }
        #expect(throws: DatabaseFileError.wrongPassword) {
            try DatabaseFile.open(second.fileData, password: password)
        }
        #expect(try DatabaseFile.open(second.fileData, dataKey: created.dataKey).database
                == makeDatabase())
    }

    @Test func theOldWrappedKeyAndSaltCannotBeGraftedOntoTheNewFile() throws {
        // The old password must be useless: putting the old salt and wrapped key back into
        // the header of the new file does not give a file the old password opens.
        let created = try makeFile()
        let before = try FileHeader.parse(created.fileData).header
        let changed = try DatabaseFile.changePassword(
            created.fileData, old: password, new: newPassword, iterations: newIterations)
        var grafted = changed.header
        grafted.salt = before.salt
        grafted.wrappedKey = before.wrappedKey
        grafted.iterations = before.iterations
        let file = grafted.encoded() + changed.fileData.dropFirst(headerLength)
        // The old password unwraps the data key, but the payload was sealed against the new
        // header, so the file does not open.
        #expect(throws: DatabaseFileError.corrupted) {
            try DatabaseFile.open(file, password: password)
        }
    }

    // MARK: Open by data key

    @Test func theDataKeyOpensTheFile() throws {
        let database = makeDatabase()
        let created = try makeFile(database)
        let opened = try DatabaseFile.open(created.fileData, dataKey: created.dataKey)
        #expect(opened.database == database)
        #expect(opened.header.databaseID == fakeID)
        #expect(opened.header == (try FileHeader.parse(created.fileData).header))
    }

    @Test func aRandomDataKeyIsRejected() throws {
        let created = try makeFile()
        #expect(throws: DatabaseFileError.dataKeyRejected) {
            try DatabaseFile.open(created.fileData, dataKey: SymmetricKey(size: .bits256))
        }
    }

    @Test(arguments: [SymmetricKeySize.bits128, .bits192])
    func aKeyThatIsNot256BitsIsRejected(size: SymmetricKeySize) throws {
        let created = try makeFile()
        #expect(throws: DatabaseFileError.dataKeyRejected) {
            try DatabaseFile.open(created.fileData, dataKey: SymmetricKey(size: size))
        }
    }

    @Test func aFlippedPayloadByteIsDataKeyRejectedNotCorrupted() throws {
        let created = try makeFile(Database(records: [makeRecord()], tombstones: []))
        for offset in headerLength..<created.fileData.count {
            let damaged = flipped(created.fileData, at: offset)
            #expect(throws: DatabaseFileError.dataKeyRejected, "payload byte \(offset)") {
                try DatabaseFile.open(damaged, dataKey: created.dataKey)
            }
        }
    }

    @Test func aTruncatedOrEmptyPayloadIsDataKeyRejected() throws {
        let created = try makeFile()
        for cut in [1, 16, 28, created.fileData.count - headerLength - 1] {
            let truncated = Data(created.fileData.dropLast(cut))
            #expect(throws: DatabaseFileError.dataKeyRejected, "cut \(cut) bytes") {
                try DatabaseFile.open(truncated, dataKey: created.dataKey)
            }
        }
        #expect(throws: DatabaseFileError.dataKeyRejected) {
            try DatabaseFile.open(Data(created.fileData.prefix(headerLength)), dataKey: created.dataKey)
        }
        #expect(throws: DatabaseFileError.dataKeyRejected) {
            try DatabaseFile.open(created.fileData + Data([0x00]), dataKey: created.dataKey)
        }
    }

    @Test func aChangedAuthenticatedHeaderByteIsDataKeyRejected() throws {
        let created = try makeFile()
        // The database ID is not used by the key, so only the authenticated header catches it.
        let damaged = flipped(created.fileData, at: databaseIDRange.lowerBound + 5)
        #expect(throws: DatabaseFileError.dataKeyRejected) {
            try DatabaseFile.open(damaged, dataKey: created.dataKey)
        }
    }

    @Test func aFileThatIsNotADatabaseIsReportedAsSuchBeforeTheKeyIsTried() throws {
        let key = SymmetricKey(size: .bits256)
        #expect(throws: DatabaseFileError.notADatabase) {
            try DatabaseFile.open(Data(), dataKey: key)
        }
        #expect(throws: DatabaseFileError.notADatabase) {
            try DatabaseFile.open(Data("this is a text file".utf8), dataKey: key)
        }
    }

    @Test func otherHeaderErrorsPassThroughOnTheDataKeyPath() throws {
        let created = try makeFile()
        var version2 = created.fileData
        version2[5] = 2
        #expect(throws: DatabaseFileError.unsupportedVersion(2)) {
            try DatabaseFile.open(version2, dataKey: created.dataKey)
        }
        var kdf9 = created.fileData
        kdf9[22] = 9
        #expect(throws: DatabaseFileError.unsupportedKDF(9)) {
            try DatabaseFile.open(kdf9, dataKey: created.dataKey)
        }
        // Salt length byte 16 -> 1.
        let badLength = flipped(created.fileData, at: saltRange.lowerBound - 1, mask: 0x11)
        #expect(throws: DatabaseFileError.corrupted) {
            try DatabaseFile.open(badLength, dataKey: created.dataKey)
        }
    }

    @Test func aPayloadThatDecryptsToGarbageIsCorruptedNotDataKeyRejected() throws {
        let created = try makeFile()
        // Properly sealed under the right key and header, but not a database: the key was
        // right, so this is real corruption.
        let header = try FileHeader.parse(created.fileData).header
        let sealed = try AES.GCM.seal(
            Data("not json".utf8), using: created.dataKey, authenticating: header.encoded())
        let file = header.encoded() + sealed.combined!
        #expect(throws: DatabaseFileError.corrupted) {
            try DatabaseFile.open(file, dataKey: created.dataKey)
        }
    }

    @Test func openingASliceByDataKeyWorks() throws {
        let created = try makeFile()
        let padded = Data([0xDE, 0xAD, 0xBE, 0xEF, 0x00]) + created.fileData + Data([0xFF, 0xFF])
        let slice = padded[5..<(5 + created.fileData.count)]
        #expect(slice.startIndex == 5)
        #expect(try DatabaseFile.open(slice, dataKey: created.dataKey).database == makeDatabase())
    }
}
