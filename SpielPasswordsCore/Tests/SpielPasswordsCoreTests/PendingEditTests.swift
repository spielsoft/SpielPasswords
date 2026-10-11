import CryptoKit
import Foundation
import Testing
@testable import SpielPasswordsCore

private let password = "fake-master-password"
private let newPassword = "fake-new-password"
private let testIterations: UInt32 = 1_000
private let idA = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
/// Sub-second values that only survive a lossless date encoding.
private let created = Date(timeIntervalSinceReferenceDate: 1_000.123456789)
private let modified = Date(timeIntervalSinceReferenceDate: 2_000.987654321)

private func makeVault() throws -> Vault {
    try Vault.create(password: password, iterations: testIterations)
}

private func simpleRecord() -> Record {
    Record(
        id: idA, accountName: "Example Bank", websiteURL: "https://www.example.com",
        logins: [Login(userName: "alice@example.com", password: "fake-password-1")],
        notes: "fake notes", created: created, modified: modified)
}

private func richRecord() -> Record {
    Record(
        id: idA, accountName: "Café Ünïcode 銀行 🏦", websiteURL: "https://例え.example/path?q=1",
        logins: [
            Login(userName: "alice@example.com", password: "fake-password-1"),
            Login(userName: "bob", password: "fäke-pässword-2 🔑"),
            Login(userName: "", password: ""),
            Login(userName: "carol", password: "fake-pw-3", info: "was fake-old-name"),
        ],
        notes: "line one\nline two\t\"quoted\" \\ back", created: created, modified: modified)
}

private let headerLength = 22

@Suite("Pending edit")
struct PendingEditTests {
    // MARK: Round trips

    @Test func existingRecordEditRoundTrips() throws {
        let vault = try makeVault()
        let edit = PendingEdit(draft: simpleRecord(), isNew: false)
        let opened = try vault.openPendingEdit(try vault.sealPendingEdit(edit))
        #expect(opened == edit)
        #expect(opened.isNew == false)
    }

    @Test func newRecordEditRoundTripsAndKeepsIsNew() throws {
        let vault = try makeVault()
        let edit = PendingEdit(draft: simpleRecord(), isNew: true)
        let opened = try vault.openPendingEdit(try vault.sealPendingEdit(edit))
        #expect(opened == edit)
        #expect(opened.isNew == true)
    }

    @Test func severalLoginsUnicodeAndSubSecondDatesComeBackExactlyEqual() throws {
        let vault = try makeVault()
        let edit = PendingEdit(draft: richRecord(), isNew: false)
        let opened = try vault.openPendingEdit(try vault.sealPendingEdit(edit))
        #expect(opened == edit)
        #expect(opened.draft.logins.count == 4)
        #expect(opened.draft.logins.last?.info == "was fake-old-name")
        #expect(opened.draft.created == created)
        #expect(opened.draft.modified == modified)
        #expect(opened.draft.created.timeIntervalSinceReferenceDate == 1_000.123456789)
    }

    @Test func sealedBytesHaveTheDocumentedHeader() throws {
        let vault = try makeVault()
        let sealed = try vault.sealPendingEdit(PendingEdit(draft: simpleRecord(), isNew: true))
        #expect(Array(sealed.prefix(4)) == Array("SPPE".utf8))
        #expect(Array(sealed[4..<6]) == [0, 1])
        let idBytes = withUnsafeBytes(of: vault.databaseID.uuid) { Array($0) }
        #expect(Array(sealed[6..<22]) == idBytes)
        // Nonce (12) + tag (16) at least, after the header.
        #expect(sealed.count > headerLength + 28)
    }

    @Test func plaintextDoesNotAppearInTheSealedBytes() throws {
        let vault = try makeVault()
        let sealed = try vault.sealPendingEdit(PendingEdit(draft: simpleRecord(), isNew: false))
        #expect(sealed.range(of: Data("fake-password-1".utf8)) == nil)
        #expect(sealed.range(of: Data("Example Bank".utf8)) == nil)
    }

    @Test func twoSealsOfTheSameEditDifferAndBothOpen() throws {
        let vault = try makeVault()
        let edit = PendingEdit(draft: richRecord(), isNew: true)
        let first = try vault.sealPendingEdit(edit)
        let second = try vault.sealPendingEdit(edit)
        #expect(first != second)
        #expect(try vault.openPendingEdit(first) == edit)
        #expect(try vault.openPendingEdit(second) == edit)
    }

    // MARK: Which vaults open it

    @Test func aVaultUnlockedFromTheSameFileOpensIt() throws {
        let vault = try makeVault()
        let edit = PendingEdit(draft: richRecord(), isNew: false)
        let sealed = try vault.sealPendingEdit(edit)

        let byPassword = try Vault.unlock(try vault.fileData(), password: password)
        #expect(try byPassword.openPendingEdit(sealed) == edit)

        let byDataKey = try Vault.unlock(try vault.fileData(), dataKey: vault.dataKey)
        #expect(try byDataKey.openPendingEdit(sealed) == edit)
    }

    @Test func theSameVaultAfterChangingThePasswordStillOpensIt() throws {
        var vault = try makeVault()
        let edit = PendingEdit(draft: simpleRecord(), isNew: true)
        let sealed = try vault.sealPendingEdit(edit)
        try vault.changePassword(current: password, new: newPassword, iterations: testIterations)
        #expect(try vault.openPendingEdit(sealed) == edit)

        let reopened = try Vault.unlock(try vault.fileData(), password: newPassword)
        #expect(try reopened.openPendingEdit(sealed) == edit)
    }

    @Test func aVaultOfADifferentDatabaseThrowsDifferentDatabase() throws {
        let vault = try makeVault()
        let other = try makeVault()
        let sealed = try vault.sealPendingEdit(PendingEdit(draft: simpleRecord(), isNew: false))
        #expect(throws: DatabaseFileError.differentDatabase) {
            try other.openPendingEdit(sealed)
        }
    }

    @Test func differentDatabaseIsCheckedBeforeDecrypting() throws {
        let vault = try makeVault()
        let other = try makeVault()
        var sealed = try vault.sealPendingEdit(PendingEdit(draft: simpleRecord(), isNew: false))
        // Damage the ciphertext too: the UUID mismatch must still be what is reported.
        sealed[sealed.count - 1] ^= 0xFF
        #expect(throws: DatabaseFileError.differentDatabase) {
            try other.openPendingEdit(sealed)
        }
    }

    @Test func aPendingEditDoesNotOpenAsAFileAndAFileDoesNotOpenAsAPendingEdit() throws {
        let vault = try makeVault()
        let sealed = try vault.sealPendingEdit(PendingEdit(draft: simpleRecord(), isNew: false))
        #expect(throws: DatabaseFileError.notADatabase) {
            try Vault.unlock(sealed, password: password)
        }
        #expect(throws: DatabaseFileError.notADatabase) {
            try vault.openPendingEdit(try vault.fileData())
        }
    }

    // MARK: Damaged input

    @Test func flippingAnyByteIsRejectedAndNeverReturnsAnEdit() throws {
        let vault = try makeVault()
        let sealed = try vault.sealPendingEdit(PendingEdit(draft: richRecord(), isNew: true))
        for index in 0..<sealed.count {
            var damaged = sealed
            damaged[index] ^= 0x01
            do {
                let edit = try vault.openPendingEdit(damaged)
                Issue.record("Byte \(index) flipped but an edit was returned: \(edit)")
            } catch is DatabaseFileError {
                // Expected: any DatabaseFileError.
            } catch {
                Issue.record("Byte \(index): unexpected error \(error)")
            }
        }
    }

    @Test func flippedBytesReportTheExpectedErrorByRegion() throws {
        let vault = try makeVault()
        let sealed = try vault.sealPendingEdit(PendingEdit(draft: simpleRecord(), isNew: false))
        func error(flipping index: Int) -> DatabaseFileError? {
            var damaged = sealed
            damaged[index] ^= 0x01
            do { _ = try vault.openPendingEdit(damaged) } catch { return error as? DatabaseFileError }
            return nil
        }
        for index in 0..<4 { #expect(error(flipping: index) == .notADatabase) }
        #expect(error(flipping: 5) == .unsupportedVersion(0))
        for index in 6..<22 { #expect(error(flipping: index) == .differentDatabase) }
        for index in 22..<sealed.count { #expect(error(flipping: index) == .corrupted) }
    }

    @Test func truncationAtEveryLengthIsRejected() throws {
        let vault = try makeVault()
        let sealed = try vault.sealPendingEdit(PendingEdit(draft: richRecord(), isNew: false))
        for length in 0..<sealed.count {
            do {
                let edit = try vault.openPendingEdit(sealed.prefix(length))
                Issue.record("Length \(length) returned an edit: \(edit)")
            } catch is DatabaseFileError {
            } catch {
                Issue.record("Length \(length): unexpected error \(error)")
            }
        }
    }

    @Test func truncationReportsNotADatabaseInsideTheHeaderAndCorruptedAfterIt() throws {
        let vault = try makeVault()
        let sealed = try vault.sealPendingEdit(PendingEdit(draft: simpleRecord(), isNew: false))
        for length in 0..<headerLength {
            #expect(throws: DatabaseFileError.notADatabase) {
                try vault.openPendingEdit(sealed.prefix(length))
            }
        }
        for length in headerLength..<sealed.count {
            #expect(throws: DatabaseFileError.corrupted) {
                try vault.openPendingEdit(sealed.prefix(length))
            }
        }
    }

    @Test func extraTrailingBytesAreRejected() throws {
        let vault = try makeVault()
        let sealed = try vault.sealPendingEdit(PendingEdit(draft: simpleRecord(), isNew: false))
        #expect(throws: DatabaseFileError.corrupted) {
            try vault.openPendingEdit(sealed + Data([0]))
        }
    }

    @Test func emptyDataIsNotADatabase() throws {
        let vault = try makeVault()
        #expect(throws: DatabaseFileError.notADatabase) {
            try vault.openPendingEdit(Data())
        }
    }

    @Test func wrongMagicIsNotADatabase() throws {
        let vault = try makeVault()
        var sealed = try vault.sealPendingEdit(PendingEdit(draft: simpleRecord(), isNew: false))
        sealed.replaceSubrange(0..<4, with: Data("SPWD".utf8))
        #expect(throws: DatabaseFileError.notADatabase) {
            try vault.openPendingEdit(sealed)
        }
    }

    @Test func versionTwoIsUnsupported() throws {
        let vault = try makeVault()
        var sealed = try vault.sealPendingEdit(PendingEdit(draft: simpleRecord(), isNew: false))
        sealed[4] = 0
        sealed[5] = 2
        #expect(throws: DatabaseFileError.unsupportedVersion(2)) {
            try vault.openPendingEdit(sealed)
        }
    }

    @Test func aDataSliceThatDoesNotStartAtZeroOpens() throws {
        let vault = try makeVault()
        let edit = PendingEdit(draft: simpleRecord(), isNew: true)
        let padded = Data([9, 9, 9]) + (try vault.sealPendingEdit(edit))
        #expect(try vault.openPendingEdit(padded.dropFirst(3)) == edit)
    }

    @Test func validEncryptionOfJSONThatIsNotAPendingEditIsCorrupted() throws {
        let vault = try makeVault()
        // Build a well-formed envelope around the wrong JSON, sealed with the vault's own
        // key, so only the decode step can fail.
        var header = Data("SPPE".utf8)
        header.append(contentsOf: [0, 1])
        withUnsafeBytes(of: vault.databaseID.uuid) { header.append(contentsOf: $0) }
        for plaintext in [Data("{\"draft\":1}".utf8), Data("not json".utf8), Data()] {
            let box = try AES.GCM.seal(plaintext, using: vault.dataKey, authenticating: header)
            let forged = header + box.combined!
            #expect(throws: DatabaseFileError.corrupted) {
                try vault.openPendingEdit(forged)
            }
        }
    }

    @Test func anEnvelopeSealedWithAnotherKeyIsCorrupted() throws {
        let vault = try makeVault()
        var header = Data("SPPE".utf8)
        header.append(contentsOf: [0, 1])
        withUnsafeBytes(of: vault.databaseID.uuid) { header.append(contentsOf: $0) }
        let plaintext = try PayloadCoding.makeEncoder().encode(
            PendingEdit(draft: simpleRecord(), isNew: false))
        let box = try AES.GCM.seal(
            plaintext, using: SymmetricKey(size: .bits256), authenticating: header)
        #expect(throws: DatabaseFileError.corrupted) {
            try vault.openPendingEdit(header + box.combined!)
        }
    }

    @Test func theHeaderIsAuthenticated() throws {
        // Same key, same UUID, valid ciphertext, but sealed without the header as
        // authenticated data: it must not open.
        let vault = try makeVault()
        let edit = PendingEdit(draft: simpleRecord(), isNew: false)
        var header = Data("SPPE".utf8)
        header.append(contentsOf: [0, 1])
        withUnsafeBytes(of: vault.databaseID.uuid) { header.append(contentsOf: $0) }
        let box = try AES.GCM.seal(
            try PayloadCoding.makeEncoder().encode(edit), using: vault.dataKey)
        #expect(throws: DatabaseFileError.corrupted) {
            try vault.openPendingEdit(header + box.combined!)
        }
    }
}
