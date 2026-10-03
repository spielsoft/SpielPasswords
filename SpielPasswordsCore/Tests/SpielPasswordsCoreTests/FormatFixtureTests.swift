import Foundation
import Testing
@testable import SpielPasswordsCore

/// The one set of fixed values behind the format-version-1 fixture. The generator writes
/// the file from these and the tests check the file against them, so the two cannot drift.
/// All values are obviously fake.
private enum FormatV1 {
    static let fileName = "format-v1.fixture"
    static let password = "fixture-password"
    static let iterations: UInt32 = 1_000
    static let databaseID = UUID(uuidString: "F1F1F1F1-0000-4000-8000-000000000001")!

    static let bankID = UUID(uuidString: "B0B0B0B0-0000-4000-8000-000000000001")!
    static let bank = Record(
        id: bankID,
        accountName: "Example Bank",
        websiteURL: "https://bank.example.com",
        logins: [
            Login(userName: "alice@example.com", password: "correct-horse-1"),
            Login(userName: "bob@example.com", password: "correct-horse-2"),
        ],
        notes: "First line of notes\nSecond line of notes",
        created: Date(timeIntervalSinceReferenceDate: 700_000_000.25),
        modified: Date(timeIntervalSinceReferenceDate: 750_000_000.75)
    )

    static let cafeID = UUID(uuidString: "C0C0C0C0-0000-4000-8000-000000000002")!
    static let cafe = Record(
        id: cafeID,
        accountName: "Caf\u{E9} Example",
        websiteURL: "",
        logins: [],
        notes: "",
        created: Date(timeIntervalSinceReferenceDate: 710_000_000.125),
        modified: Date(timeIntervalSinceReferenceDate: 710_000_000.5)
    )

    static let tombstone = Tombstone(
        id: UUID(uuidString: "D0D0D0D0-0000-4000-8000-000000000003")!,
        deletedAt: Date(timeIntervalSinceReferenceDate: 760_000_000.375)
    )

    static let database = Database(records: [bank, cafe], tombstones: [tombstone])

    /// Where the generator writes: the source folder, not the copy in the test bundle.
    static func sourceURL(from file: String = #filePath) -> URL {
        URL(fileURLWithPath: file).deletingLastPathComponent()
            .appendingPathComponent("Fixtures").appendingPathComponent(fileName)
    }

    static func loadFixture() throws -> Data {
        let url = try #require(
            Bundle.module.url(forResource: "format-v1", withExtension: "fixture",
                              subdirectory: "Fixtures"),
            "Fixtures/\(fileName) is missing from the test bundle")
        return try Data(contentsOf: url)
    }
}

@Suite struct FormatFixtureTests {
    @Test("The checked-in format-version-1 file opens and every value matches")
    func fixtureOpens() throws {
        let data = try FormatV1.loadFixture()
        let opened = try DatabaseFile.open(data, password: FormatV1.password)

        #expect(opened.header.formatVersion == 1)
        #expect(opened.header.kdfID == 1)
        #expect(opened.header.iterations == FormatV1.iterations)
        #expect(opened.header.databaseID == FormatV1.databaseID)

        let records = opened.database.records
        #expect(records.count == 2)
        let tombstones = opened.database.tombstones
        #expect(tombstones.count == 1)
        guard records.count == 2, tombstones.count == 1 else { return }

        for (actual, expected) in zip(records, [FormatV1.bank, FormatV1.cafe]) {
            #expect(actual.id == expected.id)
            #expect(actual.accountName == expected.accountName)
            // Swift string equality ignores normalization form; the stored bytes should not.
            #expect(Array(actual.accountName.unicodeScalars) ==
                    Array(expected.accountName.unicodeScalars))
            #expect(actual.websiteURL == expected.websiteURL)
            #expect(actual.logins == expected.logins)
            #expect(actual.notes == expected.notes)
            #expect(actual.created == expected.created)
            #expect(actual.modified == expected.modified)
        }
        #expect(tombstones[0].id == FormatV1.tombstone.id)
        #expect(tombstones[0].deletedAt == FormatV1.tombstone.deletedAt)

        #expect(opened.database == FormatV1.database)
    }

    @Test("The fixture refuses a wrong password")
    func fixtureWrongPassword() throws {
        let data = try FormatV1.loadFixture()
        #expect(throws: DatabaseFileError.wrongPassword) {
            try DatabaseFile.open(data, password: "not-the-fixture-password")
        }
    }

    /// Writes the fixture into the source tree. Salt, data key, and nonce are random, so
    /// the file is different each time; regenerate only if the format version changes
    /// (and then add a new fixture rather than replacing this one).
    @Test(.disabled("Run by hand to regenerate the fixture"))
    func generateFixture() throws {
        let created = try DatabaseFile.create(
            database: FormatV1.database, password: FormatV1.password,
            iterations: FormatV1.iterations, databaseID: FormatV1.databaseID)
        try created.fileData.write(to: FormatV1.sourceURL())
    }
}
