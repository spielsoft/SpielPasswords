import Foundation
import Testing
import SpielPasswordsCore

private let when = Date(timeIntervalSinceReferenceDate: 1_000)

private func makeRecord(_ n: Int, name: String) -> Record {
    Record(
        id: UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))!,
        accountName: name, websiteURL: "", logins: [], notes: "", created: when, modified: when)
}

@Suite struct SectionsTests {
    @Test func groupsRecordsByLetterKeepingInputOrder() {
        let records = [
            makeRecord(1, name: "apple"), makeRecord(2, name: "Avocado"),
            makeRecord(3, name: "Brave"), makeRecord(4, name: "Émile"),
            makeRecord(5, name: "Éclair"),
        ]
        let sections = records.sections()
        #expect(sections.map(\.letter) == ["A", "B", "E"])
        #expect(sections[0].records.map(\.accountName) == ["apple", "Avocado"])
        #expect(sections[1].records.map(\.accountName) == ["Brave"])
        #expect(sections[2].records.map(\.accountName) == ["Émile", "Éclair"])
    }

    @Test func hashSectionComesLastEvenWhenDigitNamesSortFirst() {
        // List order puts "1Password" and "" before letters; the section still goes last.
        let records = [
            makeRecord(1, name: ""), makeRecord(2, name: "1Password"),
            makeRecord(3, name: "Apple"), makeRecord(4, name: "Zed"),
        ]
        let sections = records.sections()
        #expect(sections.map(\.letter) == ["A", "Z", "#"])
        #expect(sections[2].records.map(\.accountName) == ["", "1Password"])
    }

    @Test func onlyHashRecordsGiveOneHashSection() {
        let sections = [makeRecord(1, name: "7-Eleven")].sections()
        #expect(sections.map(\.letter) == ["#"])
    }

    @Test func lettersRunInAlphabeticalOrderEvenIfInputIsNot() {
        let records = [makeRecord(1, name: "Zed"), makeRecord(2, name: "Apple")]
        #expect(records.sections().map(\.letter) == ["A", "Z"])
    }

    @Test func emptyInputGivesNoSections() {
        #expect([Record]().sections().isEmpty)
    }
}
