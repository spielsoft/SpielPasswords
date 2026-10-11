import Foundation
import Testing
import SpielPasswordsCore

private let when = Date(timeIntervalSinceReferenceDate: 1_000)

private func uuid(_ n: Int) -> UUID {
    UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))!
}

private func makeRecord(
    _ n: Int,
    name: String = "Account",
    url: String = "",
    logins: [Login] = [],
    notes: String = ""
) -> Record {
    Record(id: uuid(n), accountName: name, websiteURL: url, logins: logins,
           notes: notes, created: when, modified: when)
}

/// Five records, each with text unique to one field, so a scope test can tell which field
/// matched.
private func scopeDatabase() -> Database {
    Database(records: [
        makeRecord(1, name: "zebra-name", url: "https://plain.example", logins: [], notes: ""),
        makeRecord(2, name: "Plain Two", url: "https://zebra-site.example", logins: [], notes: ""),
        makeRecord(3, name: "Plain Three", url: "https://plain.example",
                   logins: [Login(userName: "zebra-user", password: "pw-fake-1")], notes: ""),
        makeRecord(4, name: "Plain Four", url: "https://plain.example",
                   logins: [Login(userName: "user-fake-4", password: "zebra-pass")], notes: ""),
        makeRecord(5, name: "Plain Five", url: "https://plain.example",
                   logins: [], notes: "zebra-note"),
    ], tombstones: [])
}

private func ids(_ records: [Record]) -> [UUID] { records.map(\.id) }

@Suite struct SearchTests {
    @Test func caseAndAccentFolding() {
        let db = Database(records: [
            makeRecord(1, name: "ÉCOLE Normale"),
            makeRecord(2, name: "Other"),
        ], tombstones: [])
        #expect(ids(db.search("ecole", scope: .allFields)) == [uuid(1)])
        #expect(ids(db.search("ÉCOLE", scope: .accountName)) == [uuid(1)])
        #expect(ids(db.search("école", scope: .accountName)) == [uuid(1)])
        let plain = Database(records: [makeRecord(1, name: "ecole")], tombstones: [])
        #expect(ids(plain.search("ÉCOLE", scope: .accountName)) == [uuid(1)])
    }

    @Test func substringMatchesInTheMiddle() {
        let db = Database(records: [makeRecord(1, name: "My Brave Browser")], tombstones: [])
        #expect(ids(db.search("brave", scope: .accountName)) == [uuid(1)])
    }

    @Test func accountNameScopeFindsOnlyTheAccountName() {
        #expect(ids(scopeDatabase().search("zebra", scope: .accountName)) == [uuid(1)])
    }

    @Test func websiteURLScopeFindsOnlyTheWebsiteURL() {
        #expect(ids(scopeDatabase().search("zebra", scope: .websiteURL)) == [uuid(2)])
    }

    @Test func userNameScopeFindsOnlyUserNames() {
        #expect(ids(scopeDatabase().search("zebra", scope: .userName)) == [uuid(3)])
    }

    @Test func passwordScopeFindsOnlyPasswords() {
        #expect(ids(scopeDatabase().search("zebra", scope: .password)) == [uuid(4)])
    }

    @Test func infoScopeFindsOnlyInfo() {
        let db = Database(records: [
            makeRecord(1, name: "zebra-name"),
            makeRecord(2, url: "https://zebra-site.example"),
            makeRecord(3, logins: [Login(userName: "zebra-user", password: "pw-fake-1")]),
            makeRecord(4, logins: [Login(userName: "user-fake-4", password: "zebra-pass")]),
            makeRecord(5, notes: "zebra-note"),
            makeRecord(6, logins: [Login(userName: "user-fake-6", password: "pw-fake-6", info: "was zebra-old")]),
        ], tombstones: [])
        #expect(ids(db.search("zebra", scope: .info)) == [uuid(6)])
    }

    @Test func aSecondLoginsInfoIsFound() {
        let db = Database(records: [
            makeRecord(1, logins: [Login(userName: "first-fake", password: "pw-a", info: "one"),
                                   Login(userName: "second-fake", password: "pw-b", info: "was Älter")]),
            makeRecord(2, logins: [Login(userName: "other-fake", password: "pw-c")]),
        ], tombstones: [])
        #expect(ids(db.search("alter", scope: .info)) == [uuid(1)])
        #expect(ids(db.search("alter", scope: .allFields)) == [uuid(1)])
    }

    @Test func allFieldsFindsInfo() {
        let db = Database(records: [
            makeRecord(1, logins: [Login(userName: "u", password: "p", info: "was old-fake")]),
            makeRecord(2),
        ], tombstones: [])
        #expect(ids(db.search("old-fake", scope: .allFields)) == [uuid(1)])
    }

    @Test func infoScopeDoesNotMatchOtherFields() {
        #expect(scopeDatabase().search("zebra", scope: .info).isEmpty)
    }

    @Test func notesScopeFindsOnlyNotes() {
        #expect(ids(scopeDatabase().search("zebra", scope: .notes)) == [uuid(5)])
    }

    @Test func notesScopeDoesNotMatchAccountNameText() {
        let db = Database(records: [makeRecord(1, name: "Brave", notes: "nothing here")],
                          tombstones: [])
        #expect(db.search("brave", scope: .notes).isEmpty)
    }

    @Test func allFieldsFindsEveryField() {
        // Sorted by account name: Plain Five, Plain Four, Plain Three, Plain Two, zebra-name.
        #expect(ids(scopeDatabase().search("zebra", scope: .allFields))
            == [uuid(5), uuid(4), uuid(3), uuid(2), uuid(1)])
    }

    @Test func aSecondLoginsUserNameIsFound() {
        let db = Database(records: [
            makeRecord(1, logins: [Login(userName: "first-fake", password: "pw-a"),
                                   Login(userName: "second-fake", password: "pw-b")]),
            makeRecord(2, logins: [Login(userName: "other-fake", password: "pw-c")]),
        ], tombstones: [])
        #expect(ids(db.search("second", scope: .userName)) == [uuid(1)])
        #expect(ids(db.search("second", scope: .allFields)) == [uuid(1)])
    }

    @Test func aSecondLoginsPasswordIsFound() {
        let db = Database(records: [
            makeRecord(1, logins: [Login(userName: "first-fake", password: "pw-a"),
                                   Login(userName: "second-fake", password: "pw-second")]),
            makeRecord(2, logins: [Login(userName: "other-fake", password: "pw-c")]),
        ], tombstones: [])
        #expect(ids(db.search("pw-second", scope: .password)) == [uuid(1)])
        #expect(ids(db.search("pw-second", scope: .allFields)) == [uuid(1)])
    }

    @Test func aRecordWithNoLoginsDoesNotMatchLoginScopes() {
        let db = Database(records: [makeRecord(1, logins: [])], tombstones: [])
        #expect(db.search("a", scope: .userName).isEmpty)
        #expect(db.search("a", scope: .password).isEmpty)
    }

    @Test func emptyQueryReturnsEveryRecordSorted() {
        let db = Database(records: [
            makeRecord(1, name: "Brave"), makeRecord(2, name: "apple"), makeRecord(3, name: "Émile"),
        ], tombstones: [])
        for scope in SearchScope.allCases {
            #expect(ids(db.search("", scope: scope)) == [uuid(2), uuid(1), uuid(3)])
        }
    }

    @Test func whitespaceOnlyQueryReturnsEveryRecord() {
        let db = Database(records: [makeRecord(1, name: "B"), makeRecord(2, name: "A")],
                          tombstones: [])
        #expect(ids(db.search("   \t\n", scope: .allFields)) == [uuid(2), uuid(1)])
        #expect(ids(db.search(" ", scope: .notes)) == [uuid(2), uuid(1)])
    }

    @Test func storedFieldsAreNotTrimmedWhenMatching() {
        let db = Database(records: [makeRecord(1, name: "Brave ")], tombstones: [])
        #expect(ids(db.search("e ", scope: .accountName)) == [uuid(1)])
    }

    @Test func noMatchReturnsEmpty() {
        #expect(scopeDatabase().search("no-such-text", scope: .allFields).isEmpty)
    }

    @Test func resultsAreSortedForTheList() {
        let db = Database(records: [
            makeRecord(1, name: "Zed Match"), makeRecord(2, name: "Alpha Match"),
            makeRecord(3, name: "Middle Match"), makeRecord(4, name: "Skipped"),
        ], tombstones: [])
        #expect(ids(db.search("match", scope: .accountName)) == [uuid(2), uuid(3), uuid(1)])
    }

    @Test func searchDoesNotChangeTheDatabase() {
        let db = scopeDatabase()
        _ = db.search("zebra", scope: .allFields)
        #expect(db == scopeDatabase())
    }
}

@Suite struct SortingTests {
    @Test func sortsIgnoringCaseAndDiacritics() {
        let db = Database(records: [
            makeRecord(1, name: "Brave"), makeRecord(2, name: "apple"),
            makeRecord(3, name: "Émile"), makeRecord(4, name: "Eagle"),
            makeRecord(5, name: "Ezra"), makeRecord(6, name: "Dune"),
        ], tombstones: [])
        // "Émile" sorts with the E's: Eagle < Émile < Ezra.
        #expect(db.sortedRecords.map(\.accountName)
            == ["apple", "Brave", "Dune", "Eagle", "Émile", "Ezra"])
    }

    @Test func tiesInAccountNameSortByIDString() {
        // Same name modulo case and accents, so the comparison ties; ids decide.
        let db = Database(records: [
            makeRecord(3, name: "cafe"), makeRecord(1, name: "Café"), makeRecord(2, name: "CAFE"),
        ], tombstones: [])
        #expect(ids(db.sortedRecords) == [uuid(1), uuid(2), uuid(3)])
    }

    @Test func orderDoesNotDependOnStoredOrder() {
        let records = [
            makeRecord(1, name: "Same"), makeRecord(2, name: "same"), makeRecord(3, name: "SAME"),
            makeRecord(4, name: "Other"),
        ]
        let forward = Database(records: records, tombstones: []).sortedRecords
        let backward = Database(records: records.reversed(), tombstones: []).sortedRecords
        #expect(forward == backward)
    }

    @Test func emptyDatabaseSortsToEmpty() {
        #expect(Database(records: [], tombstones: []).sortedRecords.isEmpty)
    }

    @Test func sortedRecordsKeepsEveryRecordUnchanged() {
        let db = scopeDatabase()
        #expect(Set(db.sortedRecords) == Set(db.records))
        #expect(db.sortedRecords.count == db.records.count)
    }
}

@Suite struct SectionLetterTests {
    private func letter(_ name: String) -> String {
        makeRecord(1, name: name).sectionLetter
    }

    @Test func plainLettersAreUppercased() {
        #expect(letter("apple") == "A")
        #expect(letter("Brave") == "B")
    }

    @Test func accentedLettersFoldToTheirBaseLetter() {
        #expect(letter("Éclair") == "E")
        #expect(letter("émile") == "E")
        #expect(letter("Ñandú") == "N")
    }

    @Test func digitsSymbolsAndEmptyGoUnderHash() {
        #expect(letter("1Password") == "#")
        #expect(letter("") == "#")
        #expect(letter("_private") == "#")
        #expect(letter("(none)") == "#")
    }

    @Test func nonLatinLettersGoUnderHash() {
        #expect(letter("Яндекс") == "#")
        #expect(letter("例え") == "#")
    }

    @Test func leadingWhitespaceIsIgnored() {
        #expect(letter("  brave") == "B")
        #expect(letter("\n\tÉclair") == "E")
        #expect(letter("   ") == "#")
    }
}
