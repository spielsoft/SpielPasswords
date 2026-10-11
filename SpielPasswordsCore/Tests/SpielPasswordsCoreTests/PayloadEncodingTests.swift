import Foundation
import Testing
import SpielPasswordsCore

private let idA = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
private let idB = UUID(uuidString: "22222222-2222-2222-2222-222222222222")!

private func makeRecord(
    id: UUID = idA,
    logins: [Login] = [Login(userName: "alice@example.com", password: "correct-horse-1")],
    created: Date = Date(timeIntervalSinceReferenceDate: 1_000),
    modified: Date = Date(timeIntervalSinceReferenceDate: 2_000)
) -> Record {
    Record(
        id: id,
        accountName: "Example Bank",
        websiteURL: "https://www.example.com/login",
        logins: logins,
        notes: "Line one\nLine two, with \"quotes\" and ünïcode",
        created: created,
        modified: modified
    )
}

private func roundTrip(_ database: Database) throws -> Database {
    try Database(payload: database.encodedPayload())
}

@Suite struct PayloadEncodingTests {
    @Test func roundTripKeepsEveryField() throws {
        let database = Database(
            records: [makeRecord(id: idA), makeRecord(id: idB)],
            tombstones: [Tombstone(id: UUID(uuidString: "33333333-3333-3333-3333-333333333333")!,
                                   deletedAt: Date(timeIntervalSinceReferenceDate: 3_000))]
        )
        let restored = try roundTrip(database)
        #expect(restored == database)
        let first = try #require(restored.records.first)
        #expect(first.id == idA)
        #expect(first.accountName == "Example Bank")
        #expect(first.websiteURL == "https://www.example.com/login")
        #expect(first.notes == "Line one\nLine two, with \"quotes\" and ünïcode")
        #expect(first.logins == [Login(userName: "alice@example.com", password: "correct-horse-1")])
        #expect(restored.records.count == 2)
        #expect(restored.tombstones.count == 1)
    }

    @Test func loginOrderIsKept() throws {
        let logins = [
            Login(userName: "third@example.com", password: "pw-c"),
            Login(userName: "first@example.com", password: "pw-a"),
            Login(userName: "second@example.com", password: "pw-b"),
            Login(userName: "", password: "only-password"),
        ]
        let restored = try roundTrip(Database(records: [makeRecord(logins: logins)], tombstones: []))
        #expect(try #require(restored.records.first).logins == logins)
    }

    @Test func infoRoundTripsAndIsWrittenLikeTheOtherLoginFields() throws {
        let login = Login(userName: "alice@example.com", password: "fake-pw", info: "was old-fake-name")
        let database = Database(records: [makeRecord(logins: [login])], tombstones: [])
        let restored = try roundTrip(database)
        #expect(try #require(restored.records.first).logins == [login])
        #expect(try #require(restored.records.first).logins.first?.info == "was old-fake-name")
        let json = String(decoding: database.encodedPayload(), as: UTF8.self)
        #expect(json.contains(#""info":"was old-fake-name""#))
    }

    @Test func aLoginWithoutInfoDecodesWithEmptyInfo() throws {
        let json = Data(#"{"userName":"alice@example.com","password":"fake-pw"}"#.utf8)
        let login = try JSONDecoder().decode(Login.self, from: json)
        #expect(login == Login(userName: "alice@example.com", password: "fake-pw"))
        #expect(login.info == "")
    }

    @Test func aPayloadWithoutInfoOnItsLoginsStillReads() throws {
        let payload = Data("""
        {"records":[{"id":"11111111-1111-1111-1111-111111111111","accountName":"Fake",
        "websiteURL":"","logins":[{"userName":"u","password":"p"}],"notes":"",
        "created":0,"modified":0}],"tombstones":[]}
        """.utf8)
        let database = try Database(payload: payload)
        #expect(try #require(database.records.first).logins == [Login(userName: "u", password: "p", info: "")])
    }

    @Test func emptyLoginsListRoundTrips() throws {
        let restored = try roundTrip(Database(records: [makeRecord(logins: [])], tombstones: []))
        #expect(try #require(restored.records.first).logins.isEmpty)
    }

    @Test func emptyDatabaseRoundTrips() throws {
        let empty = Database(records: [], tombstones: [])
        #expect(try roundTrip(empty) == empty)
    }

    @Test func subSecondDatesComeBackExactlyEqual() throws {
        let awkward = Date(timeIntervalSinceReferenceDate: 781_234_567.123_456_789)
        let tiny = Date(timeIntervalSinceReferenceDate: 0.1 + 0.2)
        let record = makeRecord(created: tiny, modified: awkward)
        let tombstone = Tombstone(id: idB, deletedAt: awkward)
        let restored = try roundTrip(Database(records: [record], tombstones: [tombstone]))
        let first = try #require(restored.records.first)
        let deleted = try #require(restored.tombstones.first)
        #expect(first.created.timeIntervalSinceReferenceDate == tiny.timeIntervalSinceReferenceDate)
        #expect(first.modified.timeIntervalSinceReferenceDate == awkward.timeIntervalSinceReferenceDate)
        #expect(deleted.deletedAt.timeIntervalSinceReferenceDate == awkward.timeIntervalSinceReferenceDate)
    }

    @Test func encodingIsDeterministic() {
        let database = Database(records: [makeRecord()], tombstones: [])
        #expect(database.encodedPayload() == database.encodedPayload())
    }

    @Test func garbageThrowsCorrupted() {
        #expect(throws: DatabaseFileError.corrupted) {
            try Database(payload: Data("not json at all".utf8))
        }
        #expect(throws: DatabaseFileError.corrupted) {
            try Database(payload: Data())
        }
        #expect(throws: DatabaseFileError.corrupted) {
            try Database(payload: Data([0xFF, 0x00, 0xFE, 0x01]))
        }
    }

    @Test func wellFormedJSONOfTheWrongShapeThrowsCorrupted() {
        #expect(throws: DatabaseFileError.corrupted) {
            try Database(payload: Data(#"{"records": 5}"#.utf8))
        }
        #expect(throws: DatabaseFileError.corrupted) {
            try Database(payload: Data("[]".utf8))
        }
    }
}
