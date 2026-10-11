import Foundation
import Testing
import SpielPasswordsCore

private let when = Date(timeIntervalSince1970: 1_554_199_200)  // 2019-04-02T10:00:00Z
private let exportTime = Date(timeIntervalSince1970: 1_791_039_600)  // 2026-10-03T15:00:00Z

private func uuid(_ n: Int) -> UUID {
    UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))!
}

private func makeRecord(
    _ n: Int,
    name: String = "Account",
    url: String = "",
    logins: [Login] = [],
    notes: String = "",
    created: Date = when,
    modified: Date = when
) -> Record {
    Record(id: uuid(n), accountName: name, websiteURL: url, logins: logins,
           notes: notes, created: created, modified: modified)
}

/// The expected shape, declared here so the tests do not depend on the export's own types.
private struct ExportedFile: Decodable {
    struct ExportedRecord: Decodable {
        struct ExportedLogin: Decodable { let userName: String; let password: String; let info: String }
        let id: UUID
        let accountName: String
        let websiteURL: String
        let logins: [ExportedLogin]
        let notes: String
        let created: Date
        let modified: Date
    }
    let format: String
    let version: Int
    let exported: Date
    let records: [ExportedRecord]
}

private func decode(_ data: Data) throws -> ExportedFile {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    return try decoder.decode(ExportedFile.self, from: data)
}

private func text(_ data: Data) -> String { String(decoding: data, as: UTF8.self) }

@Suite struct JSONExportTests {
    @Test func everyFieldOfEveryLiveRecordRoundTrips() throws {
        let created = Date(timeIntervalSince1970: 1_554_199_200)
        let modified = Date(timeIntervalSince1970: 1_789_720_200)
        let db = Database(records: [
            makeRecord(2, name: "Beta", url: "https://beta.example", logins: [],
                       notes: "n2", created: created, modified: modified),
            makeRecord(1, name: "Alpha", url: "https://alpha.example",
                       logins: [Login(userName: "ann", password: "pw-fake-1", info: "was fake-old"),
                                Login(userName: "", password: "pw-fake-2")],
                       notes: "line one\nline \"two\"", created: created, modified: modified),
        ], tombstones: [])
        let file = try decode(db.jsonExport(now: exportTime))
        #expect(file.records.count == 2)
        for (exported, record) in zip(file.records, db.sortedRecords) {
            #expect(exported.id == record.id)
            #expect(exported.accountName == record.accountName)
            #expect(exported.websiteURL == record.websiteURL)
            #expect(exported.notes == record.notes)
            #expect(exported.created == record.created)
            #expect(exported.modified == record.modified)
            #expect(exported.logins.map(\.userName) == record.logins.map(\.userName))
            #expect(exported.logins.map(\.password) == record.logins.map(\.password))
            #expect(exported.logins.map(\.info) == record.logins.map(\.info))
        }
    }

    @Test func recordsFollowListOrder() throws {
        let db = Database(records: [
            makeRecord(1, name: "zulu"),
            makeRecord(2, name: "Ätna"),
            makeRecord(3, name: "Bravo"),
            makeRecord(4, name: "alpha"),
        ], tombstones: [])
        let file = try decode(db.jsonExport(now: exportTime))
        #expect(file.records.map(\.accountName) == ["alpha", "Ätna", "Bravo", "zulu"])
        #expect(file.records.map(\.id) == db.sortedRecords.map(\.id))
    }

    @Test func loginsKeepTheirOrder() throws {
        let logins = [
            Login(userName: "user-three", password: "pw-fake-3"),
            Login(userName: "user-one", password: "pw-fake-1"),
            Login(userName: "user-two", password: "pw-fake-2"),
        ]
        let db = Database(records: [makeRecord(1, logins: logins)], tombstones: [])
        let file = try decode(db.jsonExport(now: exportTime))
        #expect(file.records[0].logins.map(\.userName) == ["user-three", "user-one", "user-two"])
        #expect(file.records[0].logins.map(\.password) == ["pw-fake-3", "pw-fake-1", "pw-fake-2"])
    }

    @Test func tombstonesAreNotExported() throws {
        let db = Database(
            records: [makeRecord(1, name: "Live")],
            tombstones: [Tombstone(id: uuid(2), deletedAt: when)]
        )
        let data = db.jsonExport(now: exportTime)
        let file = try decode(data)
        #expect(file.records.map(\.accountName) == ["Live"])
        #expect(!text(data).contains(uuid(2).uuidString))
        #expect(!text(data).contains("deletedAt"))
    }

    @Test func topLevelFormatVersionAndExportedTime() throws {
        let file = try decode(Database(records: [], tombstones: []).jsonExport(now: exportTime))
        #expect(file.format == "SpielPasswords export")
        #expect(file.version == 1)
        #expect(file.exported == exportTime)
        #expect(file.records.isEmpty)
    }

    @Test func datesAreWholeSecondsInUTC() {
        let fractional = Date(timeIntervalSince1970: 1_554_199_200.25)
        let db = Database(records: [makeRecord(1, created: fractional, modified: fractional)],
                          tombstones: [])
        let out = text(db.jsonExport(now: Date(timeIntervalSince1970: 1_791_039_600.25)))
        #expect(out.contains("\"exported\" : \"2026-10-03T15:00:00Z\""))
        #expect(out.contains("\"created\" : \"2019-04-02T10:00:00Z\""))
        #expect(out.contains("\"modified\" : \"2019-04-02T10:00:00Z\""))
    }

    @Test func slashesInURLsAreNotEscaped() {
        let db = Database(records: [makeRecord(1, url: "https://x.example/a/b?c=d")],
                          tombstones: [])
        let out = text(db.jsonExport(now: exportTime))
        #expect(out.contains("\"https://x.example/a/b?c=d\""))
        #expect(!out.contains("\\/"))
    }

    @Test func accentedAndNonLatinTextSurvivesAsUTF8() throws {
        let db = Database(records: [
            makeRecord(1, name: "Café Münster", notes: "naïve – 日本語 🔐"),
        ], tombstones: [])
        let data = db.jsonExport(now: exportTime)
        #expect(text(data).contains("Café Münster"))
        #expect(!text(data).contains("\\u"))
        let file = try decode(data)
        #expect(file.records[0].accountName == "Café Münster")
        #expect(file.records[0].notes == "naïve – 日本語 🔐")
    }

    @Test func valuesAreNotTrimmedOrAltered() throws {
        let record = makeRecord(
            1, name: "  spaced  ", url: " https://x.example ",
            logins: [Login(userName: " u ", password: "  p  ")], notes: "\n trailing \r\n"
        )
        let file = try decode(Database(records: [record], tombstones: []).jsonExport(now: exportTime))
        let exported = file.records[0]
        #expect(exported.accountName == "  spaced  ")
        #expect(exported.websiteURL == " https://x.example ")
        #expect(exported.logins[0].userName == " u ")
        #expect(exported.logins[0].password == "  p  ")
        #expect(exported.notes == "\n trailing \r\n")
    }

    @Test func exactOutputForAOneRecordDatabase() {
        let db = Database(
            records: [makeRecord(
                1, name: "Example Bank", url: "https://bank.example.com/login",
                logins: [Login(userName: "ann", password: "pw-fake-1", info: "was fake-old"),
                         Login(userName: "ann2", password: "pw-fake-2")],
                notes: "fake note",
                created: when, modified: Date(timeIntervalSince1970: 1_789_720_200))],
            tombstones: [Tombstone(id: uuid(2), deletedAt: when)]
        )
        let expected = """
        {
          "exported" : "2026-10-03T15:00:00Z",
          "format" : "SpielPasswords export",
          "records" : [
            {
              "accountName" : "Example Bank",
              "created" : "2019-04-02T10:00:00Z",
              "id" : "00000000-0000-0000-0000-000000000001",
              "logins" : [
                {
                  "info" : "was fake-old",
                  "password" : "pw-fake-1",
                  "userName" : "ann"
                },
                {
                  "info" : "",
                  "password" : "pw-fake-2",
                  "userName" : "ann2"
                }
              ],
              "modified" : "2026-09-18T08:30:00Z",
              "notes" : "fake note",
              "websiteURL" : "https://bank.example.com/login"
            }
          ],
          "version" : 1
        }
        """
        #expect(Array(db.jsonExport(now: exportTime)) == Array(expected.utf8))
    }
}
