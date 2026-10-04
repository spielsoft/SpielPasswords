import Foundation
import SpielPasswordsCore
import Testing
@testable import CSVImportKit

private let header = "Account Name,Notes,Password,User Name,Website URL"
private let now = Date(timeIntervalSince1970: 1_800_000_000)

@Suite struct CSVParserTests {
    @Test func quotedFieldsKeepNewlinesCommasAndDoubledQuotes() throws {
        let csv = "\(header)\nAcme,\"line1\nline2, \"\"quoted\"\"\",asdf,fake@example.test,https://example.test\n"
        let table = try CSVTable.parse(csv)
        #expect(table.headers == header.components(separatedBy: ","))
        #expect(table.rows.count == 1)
        #expect(table.rows[0][1] == "line1\nline2, \"quoted\"")
    }

    @Test func byteOrderMarkAndCRLFAreHandled() throws {
        let csv = "\u{FEFF}\(header)\r\nAcme,\"a\r\nb\",asdf,u,\r\nBeta,,,,\r\n"
        let table = try CSVTable.parse(csv)
        #expect(table.headers[0] == "Account Name")
        #expect(table.rows.count == 2)
        #expect(table.rows[0][0] == "Acme")
        #expect(table.rows[1][0] == "Beta")
    }

    @Test func blankRowsAndTrailingBlankLinesAreSkipped() throws {
        let csv = "\(header)\nAcme,,asdf,u,\n,,,,\nBeta,,asdf,u,\n\n\n"
        let table = try CSVTable.parse(csv)
        #expect(table.rows.count == 2)
        // Row numbers count the header as row 1, so the blank row is row 3.
        #expect(table.rowNumbers == [2, 4])
    }

    @Test func unterminatedQuoteThrows() {
        #expect(throws: CSVError.unterminatedQuote) {
            try CSVTable.parse("\(header)\nAcme,\"oops,asdf,u,\n")
        }
    }

    @Test func emptyInputThrows() {
        #expect(throws: CSVError.noHeader) { try CSVTable.parse("") }
    }
}

@Suite struct ColumnMappingTests {
    @Test func matchesByHeaderNameIgnoringCaseAndSpaces() {
        let mapping = ColumnMapping(headers: [" user name", "PASSWORD ", "website url", "account name", "NOTES"])
        #expect(mapping.index(of: .userName) == 0)
        #expect(mapping.index(of: .password) == 1)
        #expect(mapping.index(of: .websiteURL) == 2)
        #expect(mapping.index(of: .accountName) == 3)
        #expect(mapping.index(of: .notes) == 4)
        #expect(mapping.unmapped.isEmpty)
    }

    @Test func recognizesDateColumnsAndReportsUnmapped() {
        let mapping = ColumnMapping(headers: ["Account Name", "Date Created", "Modified", "Favorite"])
        #expect(mapping.index(of: .created) == 1)
        #expect(mapping.index(of: .modified) == 2)
        #expect(mapping.unmapped == ["Favorite"])
    }

    @Test func accountNameColumnIsRequired() {
        #expect(throws: ImportError.missingAccountNameColumn) {
            try CSVImport.plan(csv: "Notes,Password\nx,y\n", ignoredColumns: [], now: now)
        }
    }
}

@Suite struct PairingTests {
    @Test func pairsLinesByPosition() {
        let logins = LoginPairing.pair(userNames: "a\nb", passwords: "p1\np2")
        #expect(logins.logins == [Login(userName: "a", password: "p1"), Login(userName: "b", password: "p2")])
        #expect(!logins.mismatched)
    }

    @Test func extraLinesBecomeLoginsWithOneSideEmpty() {
        let more = LoginPairing.pair(userNames: "a\nb\nc", passwords: "p1")
        #expect(more.logins == [
            Login(userName: "a", password: "p1"),
            Login(userName: "b", password: ""),
            Login(userName: "c", password: ""),
        ])
        #expect(more.mismatched)
        let fewer = LoginPairing.pair(userNames: "a", passwords: "p1\np2")
        #expect(fewer.logins.last == Login(userName: "", password: "p2"))
        #expect(fewer.mismatched)
    }

    @Test func noUserNameAndNoPasswordMeansNoLogins() {
        let none = LoginPairing.pair(userNames: "", passwords: "")
        #expect(none.logins.isEmpty)
        #expect(!none.mismatched)
    }

    @Test func crlfAndTrailingNewlineAreTolerated() {
        let pairs = LoginPairing.pair(userNames: "a\r\nb\r\n", passwords: "p1\r\np2\n")
        #expect(pairs.logins.count == 2)
        #expect(!pairs.mismatched)
    }
}

@Suite struct PlanTests {
    @Test func unmappedColumnIsRefusedUnlessIgnored() throws {
        let csv = "\(header),Favorite\nAcme,,asdf,u,,yes\n"
        #expect(throws: ImportError.unmappedColumns(["Favorite"])) {
            try CSVImport.plan(csv: csv, ignoredColumns: [], now: now)
        }
        let plan = try CSVImport.plan(csv: csv, ignoredColumns: ["favorite"], now: now)
        #expect(plan.records.count == 1)
    }

    @Test func reorderedColumnsMapByName() throws {
        let csv = "User Name,Website URL,Account Name,Password,Notes\nu1,https://example.test,Acme,asdf,hello\n"
        let plan = try CSVImport.plan(csv: csv, ignoredColumns: [], now: now)
        let record = plan.records[0]
        #expect(record.accountName == "Acme")
        #expect(record.websiteURL == "https://example.test")
        #expect(record.notes == "hello")
        #expect(record.logins == [Login(userName: "u1", password: "asdf")])
        #expect(record.created == now && record.modified == now)
    }

    @Test func reportListsMismatchesEmptyNamesAndDuplicates() throws {
        let csv = """
        \(header)
        Acme,,"p1
        p2",u1,
        ,,asdf,u,
        acme,,,,
        Beta,,asdf,u,
        """
        let plan = try CSVImport.plan(csv: csv, ignoredColumns: [], now: now)
        #expect(plan.records.count == 4)
        #expect(plan.report.mismatchedAccountNames == ["Acme"])
        #expect(plan.report.emptyNameRows == [3])
        #expect(plan.report.duplicateNames.count == 1)
        #expect(plan.report.duplicateNames[0].count == 2)
        #expect(plan.report.multiLoginRecords == 1)
        #expect(plan.report.totalLogins == 4)
    }

    @Test func dateColumnsAreParsed() throws {
        let csv = "Account Name,Date Created,Date Modified\nAcme,2020-01-02T03:04:05Z,01/02/2021 10:30:00\nBeta,garbage,\n"
        let plan = try CSVImport.plan(csv: csv, ignoredColumns: [], now: now)
        #expect(plan.records[0].created == Date(timeIntervalSince1970: 1_577_934_245))
        #expect(plan.records[0].modified > plan.records[0].created)
        #expect(plan.records[1].created == now)
        #expect(plan.records[1].modified == now)
    }
}

@Suite struct RoundTripTests {
    @Test func writtenFileUnlocksWithMatchingCounts() throws {
        let csv = "\(header)\nAcme,\"n\n\"\"q\"\"\",\"p1\np2\",\"u1\nu2\",https://example.test\n,,,,\nBeta,,,,\n"
        let plan = try CSVImport.plan(csv: csv, ignoredColumns: [], now: now)
        let data = try CSVImport.write(plan, password: "asdf-test-password")
        let check = try CSVImport.verify(fileData: data, password: "asdf-test-password", plan: plan)
        #expect(check.ok)
        let vault = try Vault.unlock(data, password: "asdf-test-password")
        #expect(vault.database.records.count == 2)
        #expect(vault.database.records.map(\.logins.count).reduce(0, +) == 2)
        #expect(vault.database.records.first?.notes == "n\n\"q\"")
    }

    @Test func modifiedDateIsKeptThroughSave() throws {
        let csv = "Account Name,Date Created,Date Modified\nAcme,2020-01-02T03:04:05Z,2021-01-02T03:04:05Z\n"
        let plan = try CSVImport.plan(csv: csv, ignoredColumns: [], now: now)
        let data = try CSVImport.write(plan, password: "asdf")
        let record = try Vault.unlock(data, password: "asdf").database.records[0]
        #expect(record.modified == plan.records[0].modified)
        #expect(record.created == plan.records[0].created)
    }

    @Test func wrongPasswordFailsVerification() throws {
        let plan = try CSVImport.plan(csv: "\(header)\nAcme,,asdf,u,\n", ignoredColumns: [], now: now)
        let data = try CSVImport.write(plan, password: "asdf")
        #expect(throws: (any Error).self) {
            try CSVImport.verify(fileData: data, password: "wrong", plan: plan)
        }
    }

    @Test func emptyPasswordIsRefused() throws {
        let plan = try CSVImport.plan(csv: "\(header)\nAcme,,asdf,u,\n", ignoredColumns: [], now: now)
        #expect(throws: ImportError.emptyPassword) { try CSVImport.write(plan, password: "") }
    }
}

@Suite struct UnicodeHandlingTests {
    @Test func lineSeparatorsNeverEndARowOrChangeFields() throws {
        let csv = "\(header)\nAcme,a\u{2028}b\u{2029}c,p\u{2028}q,u\u{2028}v,\nBeta,,,,\n"
        let table = try CSVTable.parse(csv)
        #expect(table.rows.count == 2)
        #expect(table.rows[0][1] == "a\u{2028}b\u{2029}c")
    }

    @Test func bareCRendsARowButCRLFisOneBreak() throws {
        let table = try CSVTable.parse("\(header)\rAcme,,,,\r\nBeta,,,,\r")
        #expect(table.rows.count == 2)
    }

    @Test func notesNormalizeLineBreaksOnly() throws {
        #expect(ImportText.normalizeNotes("a\u{2028}b\u{2029}c\r\nd\re") == "a\nb\n\nc\nd\ne")
        // Unicode forms and other characters are untouched.
        let decomposed = "e\u{301} \u{00E9}  x "
        #expect(ImportText.normalizeNotes(decomposed) == decomposed)
    }

    @Test func notesConvertNoBreakSpaceToRegularSpace() {
        #expect(ImportText.normalizeNotes("a\u{00A0}b\u{00A0}\u{00A0}c") == "a b  c")
    }

    @Test func noBreakSpaceSurvivesInEveryFieldExceptNotes() throws {
        let csv = "Account Name,Notes,Password,User Name,Website URL\n"
            + "Ac\u{00A0}me,n\u{00A0}x,pa\u{00A0}ss,us\u{00A0}er,https://example.test/a\u{00A0}b\n"
        let plan = try CSVImport.plan(csv: csv, ignoredColumns: [], now: now)
        let record = plan.records[0]
        #expect(record.logins[0].password == "pa\u{00A0}ss")
        #expect(record.logins[0].userName == "us\u{00A0}er")
        #expect(record.accountName == "Ac\u{00A0}me")
        #expect(record.websiteURL == "https://example.test/a\u{00A0}b")
        #expect(record.notes == "n x")
    }

    @Test func loginLinesSplitOnAllBreakKindsWithoutAlteringContent() {
        let pairs = LoginPairing.pair(
            userNames: "a\u{2028}b\r\nc\rd\u{2029}e", passwords: " p1 \u{2028}p\u{2}2\r\n\u{00E9}\re\u{301}\u{2029}x")
        #expect(pairs.logins.count == 5)
        #expect(pairs.logins[0].password == " p1 ")
        #expect(pairs.logins[2].password == "\u{00E9}")
        #expect(pairs.logins[3].password == "e\u{301}")
        #expect(!pairs.mismatched)
    }

    @Test func trailingBlankLinesIgnoredInteriorBlankKeptAndFlagged() {
        let trailing = LoginPairing.pair(userNames: "a\n\n", passwords: "p\n")
        #expect(trailing.logins == [Login(userName: "a", password: "p")])
        #expect(!trailing.hadInteriorBlankLines)
        let interior = LoginPairing.pair(userNames: "a\n\nb", passwords: "p1\nq\np2")
        #expect(interior.logins.count == 3)
        #expect(interior.logins[1] == Login(userName: "", password: "q"))
        #expect(interior.hadInteriorBlankLines)
        let both = LoginPairing.pair(userNames: "a\n\nb", passwords: "p1\n\np2")
        #expect(both.logins.count == 2)
        #expect(both.hadInteriorBlankLines)
    }

    @Test func planNormalizesNotesAndFlagsInteriorBlankFields() throws {
        let csv = "\(header)\nAcme,\"x\u{2028}y\",\"p1\n\np2\",\"u1\n\nu2\",\n"
        let plan = try CSVImport.plan(csv: csv, ignoredColumns: [], now: now)
        #expect(plan.records[0].notes == "x\ny")
        #expect(plan.report.interiorBlankLineAccountNames == ["Acme"])
    }

    @Test func profileCountsNonASCIIScalarsPerColumnWithoutValues() throws {
        let table = try CSVTable.parse("\(header)\nAcme,a\u{2028}b\u{2028}c,p\u{00E9},u,\n")
        let profile = NonASCIIProfile.make(table)
        let notes = profile.first { $0.header == "Notes" }
        #expect(notes?.counts.first?.codePoint == "U+2028")
        #expect(notes?.counts.first?.name == "LINE SEPARATOR")
        #expect(notes?.counts.first?.count == 2)
        #expect(profile.first { $0.header == "Password" }?.counts.first?.codePoint == "U+00E9")
        #expect(profile.first { $0.header == "User Name" } == nil)
    }
}

@Suite struct CSVTextDecodingTests {
    private func utf16(_ s: String, bigEndian: Bool = false, bom: Bool) -> Data {
        var units = Array(s.utf16)
        if bom { units.insert(0xFEFF, at: 0) }
        var d = Data()
        for u in units {
            let hi = UInt8(u >> 8), lo = UInt8(u & 0xFF)
            d.append(contentsOf: bigEndian ? [hi, lo] : [lo, hi])
        }
        return d
    }

    private let sample = "Name,Note\nCaf\u{E9} \u{A0}x,\"a\u{2028}b \u{1F511}\"\n"

    @Test func utf16LittleEndianWithBOM() throws {
        let text = try CSVTextDecoding.decode(utf16(sample, bom: true))
        #expect(text == sample)
    }

    @Test func utf16BigEndianWithBOM() throws {
        let text = try CSVTextDecoding.decode(utf16(sample, bigEndian: true, bom: true))
        #expect(text == sample)
    }

    @Test func utf8WithBOMIsStripped() throws {
        let data = Data([0xEF, 0xBB, 0xBF]) + Data(sample.utf8)
        let text = try CSVTextDecoding.decode(data)
        #expect(text == sample)
        #expect(!text.unicodeScalars.contains("\u{FEFF}"))
    }

    @Test func plainUTF8() throws {
        #expect(try CSVTextDecoding.decode(Data(sample.utf8)) == sample)
    }

    @Test func utf16WithoutBOMIsDetectedByNulPattern() throws {
        let ascii = "Account Name,Notes\nAcme,hello\n"
        #expect(try CSVTextDecoding.decode(utf16(ascii, bom: false)) == ascii)
        #expect(try CSVTextDecoding.decode(utf16(ascii, bigEndian: true, bom: false)) == ascii)
    }

    @Test func invalidBytesThrowWithoutLeakingContents() {
        let data = Data("secret-fake-value ".utf8) + Data([0xFF, 0xC0, 0x80])
        do {
            _ = try CSVTextDecoding.decode(data)
            Issue.record("expected an error")
        } catch let error as CSVTextDecodingError {
            #expect(error == .unrecognizedEncoding)
            #expect(!"\(error)".contains("secret"))
            #expect(!error.description.contains("secret"))
        } catch { Issue.record("wrong error \(error)") }
    }

    @Test func utf32IsRejectedNotMisdecoded() {
        let le = Data([0xFF, 0xFE, 0x00, 0x00, 0x41, 0x00, 0x00, 0x00])
        let be = Data([0x00, 0x00, 0xFE, 0xFF, 0x00, 0x00, 0x00, 0x41])
        #expect(throws: CSVTextDecodingError.utf32Unsupported) { try CSVTextDecoding.decode(le) }
        #expect(throws: CSVTextDecodingError.utf32Unsupported) { try CSVTextDecoding.decode(be) }
    }

    @Test func oddLengthUTF16Throws() {
        let data = Data([0xFF, 0xFE, 0x41])
        #expect(throws: CSVTextDecodingError.self) { try CSVTextDecoding.decode(data) }
    }

    @Test func utf16CSVEndToEndMapsHeaders() throws {
        let csv = "\(header)\nAcme,\"line\u{2028}two \u{1F511}\",asdf,fake@example.test,https://example.test\n"
        let text = try CSVTextDecoding.decode(utf16(csv, bom: true))
        let table = try CSVTable.parse(text)
        #expect(table.headers[0] == "Account Name")
        #expect(ColumnMapping(headers: table.headers).unmapped.isEmpty)
        #expect(table.rows[0][1] == "line\u{2028}two \u{1F511}")
    }
}

@Suite struct RowStartBOMTests {
    private let bom = "\u{FEFF}"

    @Test func quotedFirstFieldWithCommaAfterBOMKeepsItsQuoting() throws {
        let csv = "\(header)\n\(bom)\"NIST General EPS (email, Windows, phone...)\",\"notes\",\"pw\",user,\n"
        let table = try CSVTable.parse(csv)
        #expect(table.rows.count == 1)
        #expect(table.rows[0].count == 5)
        #expect(table.rows[0][0] == "NIST General EPS (email, Windows, phone...)")
        #expect(table.rows[0][1] == "notes")
        #expect(table.rows[0][2] == "pw")
        #expect(table.rows[0][3] == "user")
    }

    @Test func unquotedFirstFieldAfterBOMHasNoBOM() throws {
        let csv = "\(header)\n\(bom)NIST Business Objects,,asdf,user,\n"
        let table = try CSVTable.parse(csv)
        #expect(table.rows[0][0] == "NIST Business Objects")
        #expect(!table.rows[0][0].unicodeScalars.contains("\u{FEFF}"))
    }

    @Test func bomAfterBlankRowsIsDropped() throws {
        let csv = "\(header)\n\n\(bom)\n\(bom)Acme,,asdf,u,\n\r\n\(bom)\"Beta, Inc\",,asdf,u,\n"
        let table = try CSVTable.parse(csv)
        #expect(table.rows.map { $0[0] } == ["Acme", "Beta, Inc"])
        #expect(table.droppedRowStartBOMs == 3)
    }

    @Test func bomInsideQuotedFieldOrMidFieldIsPreserved() throws {
        let csv = "\(header)\n\(bom)\"a\(bom)b\",mid\(bom)field,asdf,u,\n"
        let table = try CSVTable.parse(csv)
        #expect(table.rows[0][0] == "a\u{FEFF}b")
        #expect(table.rows[0][1] == "mid\u{FEFF}field")
        #expect(table.droppedRowStartBOMs == 1)
    }

    @Test func bomAtStartOfHeaderRowIsDroppedEvenWhenRepeated() throws {
        let table = try CSVTable.parse("\(bom)\(bom)\"Account Name\",Notes\nAcme,x\n")
        #expect(table.headers == ["Account Name", "Notes"])
        #expect(table.droppedRowStartBOMs == 1)
    }

    @Test func bomAfterCommaInRowIsData() throws {
        let table = try CSVTable.parse("A,B\nx,\(bom)y\n")
        #expect(table.rows[0][1] == "\u{FEFF}y")
        #expect(table.droppedRowStartBOMs == 0)
    }

    @Test func droppedCountIsReported() throws {
        let csv = "\(bom)\(header)\n\(bom)A,,p,u,\n\(bom)B,,p,u,\n\(bom)\"C, D\",,p,u,\n"
        let table = try CSVTable.parse(csv)
        #expect(table.rows.count == 3)
        #expect(table.droppedRowStartBOMs == 3)
        let clean = try CSVTable.parse("\(header)\nA,,p,u,\n")
        #expect(clean.droppedRowStartBOMs == 0)
    }

    @Test func utf16CSVWithBOMAtEveryRowImportsCleanly() throws {
        let ls = "\u{2028}"
        var csv = "\(header)\n"
        csv += "\(bom)\"Fake Corp (email, Windows, phone...)\",\"note one\(ls)note two\nsecond line\",\"fakepw1\(ls)fakepw2\",\"user1\(ls)user2\",\n"
        csv += "\(bom)Fake Unquoted,,asdf,fakeuser,\n"
        csv += "\(bom)\"Fake Corp (email, Windows, phone...)\",,asdf,fakeuser,\n"
        csv += "\(bom)Fake Mismatch,,\"p1\np2\",onlyone,\n"
        var units: [UInt16] = [0xFEFF]
        units += Array(csv.utf16)
        var data = Data()
        for u in units { data.append(UInt8(u & 0xFF)); data.append(UInt8(u >> 8)) }

        let text = try CSVTextDecoding.decode(data)
        let plan = try CSVImport.plan(csv: text, ignoredColumns: [], now: now)
        #expect(plan.records.count == 4)
        #expect(plan.records.map(\.accountName) == [
            "Fake Corp (email, Windows, phone...)", "Fake Unquoted",
            "Fake Corp (email, Windows, phone...)", "Fake Mismatch",
        ])
        #expect(plan.records[0].notes.contains("note two"))
        #expect(plan.records[0].logins.count == 2)
        #expect(plan.report.mismatchedAccountNames == ["Fake Mismatch"])
        #expect(plan.report.duplicateNames.map(\.name) == ["Fake Corp (email, Windows, phone...)"])
        #expect(plan.report.duplicateNames.map(\.count) == [2])
        #expect(plan.report.emptyNameRows.isEmpty)
        #expect(try CSVTable.parse(text).droppedRowStartBOMs == 4)
        #expect(plan.report.droppedRowStartBOMs == 4)
    }

    @Test func planReportsDroppedRowStartBOMs() throws {
        let csv = "\(bom)\(header)\n\(bom)A,,p,u,\n\(bom)B,,p,u,\n"
        #expect(try CSVImport.plan(csv: csv, ignoredColumns: [], now: now).report.droppedRowStartBOMs == 2)
        let clean = try CSVImport.plan(csv: "\(header)\nA,,p,u,\n", ignoredColumns: [], now: now)
        #expect(clean.report.droppedRowStartBOMs == 0)
    }
}

@Suite struct RowWidthTests {
    @Test func rowWithAnExtraFieldIsRejectedWithItsRowNumber() {
        // An unquoted comma inside a fake password splits it into two fields.
        let csv = "\(header)\nAcme,,fake,pass,u,\n"
        #expect(throws: ImportError.rowWidthMismatch(rows: [2], expected: 5)) {
            try CSVImport.plan(csv: csv, ignoredColumns: [], now: now)
        }
    }

    @Test func rowWithTooFewFieldsIsRejected() {
        let csv = "\(header)\nAcme,,asdf\n"
        #expect(throws: ImportError.rowWidthMismatch(rows: [2], expected: 5)) {
            try CSVImport.plan(csv: csv, ignoredColumns: [], now: now)
        }
    }

    @Test func severalBadRowsAreAllListedInOrderAndGoodRowsAreNotListed() {
        let csv = "\(header)\nA,,p,u,\nB,,p\nC,,p,u,\nD,,p,u,,extra\nE,,p,u,\nF\n"
        #expect(throws: ImportError.rowWidthMismatch(rows: [3, 5, 7], expected: 5)) {
            try CSVImport.plan(csv: csv, ignoredColumns: [], now: now)
        }
    }

    @Test func correctlyQuotedCommaStillImports() throws {
        let csv = "\(header)\nAcme,,\"fake,pass\",u,\n"
        let plan = try CSVImport.plan(csv: csv, ignoredColumns: [], now: now)
        #expect(plan.records[0].logins == [Login(userName: "u", password: "fake,pass")])
    }

    @Test func blankRowsDoNotCountAndKeepSpreadsheetRowNumbers() throws {
        let ok = "\(header)\nA,,p,u,\n\n,,,,\nB,,p,u,\n"
        #expect(try CSVImport.plan(csv: ok, ignoredColumns: [], now: now).records.count == 2)
        // The blank rows still count toward the reported row number: the bad row is row 5.
        let bad = "\(header)\nA,,p,u,\n\n,,,,\nB,,p\n"
        #expect(throws: ImportError.rowWidthMismatch(rows: [5], expected: 5)) {
            try CSVImport.plan(csv: bad, ignoredColumns: [], now: now)
        }
    }
}
