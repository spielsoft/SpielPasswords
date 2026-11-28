import Foundation
import Testing
import SpielPasswordsCore

private let idA = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
private let idB = UUID(uuidString: "22222222-2222-2222-2222-222222222222")!
private let idNew = UUID(uuidString: "33333333-3333-3333-3333-333333333333")!
private let t1 = Date(timeIntervalSinceReferenceDate: 1_000.25)
private let t2 = Date(timeIntervalSinceReferenceDate: 2_000.5)
private let t3 = Date(timeIntervalSinceReferenceDate: 3_000.75)

private let loginOne = Login(userName: "alice@example.com", password: "fake-password-1")
private let loginTwo = Login(userName: "bob@example.com", password: "fake-password-2")

private func makeRecord(
    id: UUID = idA, name: String = "Example Bank", url: String = "https://www.example.com",
    logins: [Login] = [loginOne], notes: String = "fake notes"
) -> Record {
    Record(
        id: id, accountName: name, websiteURL: url, logins: logins, notes: notes,
        created: t1, modified: t1)
}

private func makeDatabase(_ records: Record...) -> Database {
    Database(records: records, tombstones: [])
}

/// A blank record as New Record makes it, with a fixed id.
private func blankRecord() -> Record {
    var record = Record.newDraft(now: t1)
    record = Record(
        id: idNew, accountName: record.accountName, websiteURL: record.websiteURL,
        logins: record.logins, notes: record.notes, created: t1, modified: t1)
    return record
}

/// Applies a write the way the app does, so a test can follow what the file would hold: the
/// record is worked out against the database as it is, and nothing is written if the write
/// says so.
private func apply(_ result: RecordEdit.Save, to database: inout Database, now: Date = t2) {
    if case .write(let write) = result, let record = write.record(in: database) {
        database.save(record, now: now)
    }
}

/// The record a save, undo, or redo asked to write, if it asked to write one.
private func written(_ result: RecordEdit.Save) -> Record? {
    if case .write(let write) = result { write.record } else { nil }
}

@Suite("Record edit")
struct RecordEditTests {
    // MARK: Saving a field

    @Test func aFieldSaveWritesTheDraftAndBecomesTheSavedState() {
        let database = makeDatabase(makeRecord())
        var edit = RecordEdit(editing: makeRecord())
        var draft = makeRecord()
        draft.websiteURL = "https://www.example.org"

        #expect(written(edit.save(draft, in: database)) == draft)
        #expect(edit.saved.websiteURL == "https://www.example.org")
    }

    @Test func savingTheSameDraftAgainWritesNothing() {
        let database = makeDatabase(makeRecord())
        var edit = RecordEdit(editing: makeRecord())
        var draft = makeRecord()
        draft.notes = "changed"
        _ = edit.save(draft, in: database)

        #expect(edit.save(draft, in: database) == .unchanged)
    }

    @Test func aDraftEqualToTheRecordAtEditWritesNothing() {
        let database = makeDatabase(makeRecord())
        var edit = RecordEdit(editing: makeRecord())
        #expect(edit.save(makeRecord(), in: database) == .unchanged)
        #expect(!edit.canUndo)
    }

    @Test func anAddedEmptyLoginAloneWritesNothing() {
        let database = makeDatabase(makeRecord())
        var edit = RecordEdit(editing: makeRecord())
        let draft = makeRecord(logins: [loginOne, Login(userName: "", password: "")])
        #expect(edit.save(draft, in: database) == .unchanged)
    }

    @Test func aFilledInLoginIsWrittenAndAnEmptyOneStaysOutOfTheSavedState() {
        let database = makeDatabase(makeRecord())
        var edit = RecordEdit(editing: makeRecord())
        let draft = makeRecord(
            logins: [loginOne, Login(userName: "", password: ""), loginTwo])
        #expect(written(edit.save(draft, in: database)) == draft)
        #expect(edit.saved.logins == [loginOne, loginTwo])
    }

    @Test func reorderingAndRemovingLoginsAreChanges() {
        let database = makeDatabase(makeRecord(logins: [loginOne, loginTwo]))
        var edit = RecordEdit(editing: makeRecord(logins: [loginOne, loginTwo]))

        let reordered = makeRecord(logins: [loginTwo, loginOne])
        #expect(written(edit.save(reordered, in: database)) == reordered)
        let removed = makeRecord(logins: [loginTwo])
        #expect(written(edit.save(removed, in: database)) == removed)
        #expect(edit.saved.logins == [loginTwo])
    }

    // MARK: Account name

    @Test func aBlankNameIsRefusedAndNothingChanges() {
        let database = makeDatabase(makeRecord())
        var edit = RecordEdit(editing: makeRecord())
        let before = edit
        var draft = makeRecord(name: "  ")
        draft.notes = "typed meanwhile"

        #expect(edit.save(draft, in: database) == .refused(.required))
        #expect(edit == before)
    }

    @Test func aNameAnotherRecordUsesIsRefusedIgnoringCaseAndAccents() {
        let other = makeRecord(id: idB, name: "Café Crédit")
        let database = makeDatabase(makeRecord(), other)
        var edit = RecordEdit(editing: makeRecord())

        let taken = makeRecord(name: "  cafe credit ")
        #expect(edit.save(taken, in: database) == .refused(.alreadyUsed("Café Crédit")))
        #expect(edit.saved.accountName == "Example Bank")
    }

    @Test func aRenameToAFreeNameIsWritten() {
        let database = makeDatabase(makeRecord(), makeRecord(id: idB, name: "Other Place"))
        var edit = RecordEdit(editing: makeRecord())
        let renamed = makeRecord(name: "Brand New Name")
        #expect(written(edit.save(renamed, in: database)) == renamed)
    }

    @Test func aRecordThatAlreadySharesItsNameKeepsItAndCanChangeOtherFields() {
        let twin = makeRecord(id: idB, name: "example bank")
        let database = makeDatabase(makeRecord(), twin)
        var edit = RecordEdit(editing: makeRecord())
        #expect(edit.nameProblem(for: "Example Bank", in: database) == nil)
        var draft = makeRecord()
        draft.notes = "still allowed"
        #expect(written(edit.save(draft, in: database)) == draft)
    }

    @Test func aRecordThatSharesItsNameMayReturnToItAfterRenaming() {
        let twin = makeRecord(id: idB, name: "example bank")
        let database = makeDatabase(makeRecord(), twin)
        var edit = RecordEdit(editing: makeRecord())
        _ = edit.save(makeRecord(name: "Unique Name"), in: database)
        #expect(edit.nameProblem(for: "Example Bank", in: database) == nil)
    }

    @Test func otherFieldsAreDisabledForABlankOrTakenTypedName() {
        let database = makeDatabase(makeRecord(), makeRecord(id: idB, name: "Other Place"))
        let edit = RecordEdit(editing: makeRecord())

        #expect(!edit.allowsOtherFields(forName: "", in: database))
        #expect(!edit.allowsOtherFields(forName: " \n", in: database))
        #expect(!edit.allowsOtherFields(forName: "OTHER PLACE", in: database))
        #expect(edit.allowsOtherFields(forName: "Example Bank", in: database))
        #expect(edit.allowsOtherFields(forName: "Something Else", in: database))
    }

    @Test func theTypedNameProblemIsTheOneTheFieldShows() {
        let database = makeDatabase(makeRecord(), makeRecord(id: idB, name: "Other Place"))
        let edit = RecordEdit(editing: makeRecord())
        #expect(edit.nameProblem(for: "", in: database) == .required)
        #expect(edit.nameProblem(for: "other place", in: database) == .alreadyUsed("Other Place"))
        #expect(edit.nameProblem(for: "Fine", in: database) == nil)
    }

    // MARK: A new record

    @Test func aNewRecordStartsUnwrittenAndOtherFieldsAreDisabledUntilItIsNamed() {
        let database = makeDatabase(makeRecord())
        let edit = RecordEdit(creating: blankRecord())
        #expect(edit.isNew)
        #expect(!edit.isWritten)
        #expect(!edit.allowsOtherFields(forName: "", in: database))
        #expect(edit.allowsOtherFields(forName: "Fresh Name", in: database))
    }

    @Test func aNewRecordWithoutANameIsNotWritten() {
        let database = makeDatabase(makeRecord())
        var edit = RecordEdit(creating: blankRecord())
        #expect(edit.save(blankRecord(), in: database) == .refused(.required))
        #expect(!edit.isWritten)
    }

    @Test func aNewRecordCannotTakeAnExistingName() {
        let database = makeDatabase(makeRecord())
        var edit = RecordEdit(creating: blankRecord())
        var draft = blankRecord()
        draft.accountName = "example bank"
        #expect(edit.save(draft, in: database) == .refused(.alreadyUsed("Example Bank")))
        #expect(!edit.isWritten)
    }

    @Test func theFirstNamedSaveOfANewRecordIsAWriteEvenWithOnlyEmptyLogins() {
        let database = makeDatabase(makeRecord())
        var edit = RecordEdit(creating: blankRecord())
        var draft = blankRecord()
        draft.accountName = "Fresh Name"

        #expect(written(edit.save(draft, in: database)) == draft)
        #expect(edit.isWritten)
        #expect(edit.isNew)
        #expect(edit.saved.accountName == "Fresh Name")
        #expect(edit.saved.logins.isEmpty)
    }

    @Test func afterTheFirstWriteALaterChangeIsAnotherWrite() {
        var database = makeDatabase(makeRecord())
        var edit = RecordEdit(creating: blankRecord())
        var draft = blankRecord()
        draft.accountName = "Fresh Name"
        apply(edit.save(draft, in: database), to: &database)

        draft.websiteURL = "https://fresh.example"
        #expect(written(edit.save(draft, in: database)) == draft)
        #expect(edit.save(draft, in: database) == .unchanged)
    }

    @Test func theFirstWriteOfANewRecordIsNotUndoable() {
        let database = makeDatabase(makeRecord())
        var edit = RecordEdit(creating: blankRecord())
        var draft = blankRecord()
        draft.accountName = "Fresh Name"
        _ = edit.save(draft, in: database)
        #expect(!edit.canUndo)
        #expect(edit.undo(in: database) == .unchanged)
    }

    // MARK: Undo and redo

    @Test func undoStepsBackThroughTheSavedChangesAndRedoForward() {
        let database = makeDatabase(makeRecord())
        var edit = RecordEdit(editing: makeRecord())
        var draft = makeRecord()
        draft.websiteURL = "https://one.example"
        _ = edit.save(draft, in: database)
        let afterFirst = draft
        draft.notes = "second change"
        _ = edit.save(draft, in: database)
        let afterSecond = draft
        #expect(edit.canUndo)
        #expect(!edit.canRedo)

        #expect(written(edit.undo(in: database)) == afterFirst)
        #expect(edit.saved == afterFirst)
        #expect(written(edit.undo(in: database)) == makeRecord())
        #expect(!edit.canUndo)
        #expect(edit.canRedo)
        #expect(edit.undo(in: database) == .unchanged)

        #expect(written(edit.redo(in: database)) == afterFirst)
        #expect(written(edit.redo(in: database)) == afterSecond)
        #expect(!edit.canRedo)
        #expect(edit.redo(in: database) == .unchanged)
        #expect(edit.canUndo)
    }

    @Test func aNewSaveAfterAnUndoDropsTheRedoSteps() {
        let database = makeDatabase(makeRecord())
        var edit = RecordEdit(editing: makeRecord())
        var draft = makeRecord()
        draft.notes = "first"
        _ = edit.save(draft, in: database)
        _ = edit.undo(in: database)
        #expect(edit.canRedo)

        var other = makeRecord()
        other.notes = "a different change"
        _ = edit.save(other, in: database)
        #expect(!edit.canRedo)
        #expect(edit.redo(in: database) == .unchanged)
    }

    @Test func undoneRenameIsCheckedAgainstTheNamesNowInUse() {
        var database = makeDatabase(makeRecord())
        var edit = RecordEdit(editing: makeRecord())
        _ = edit.save(makeRecord(name: "Second Name"), in: database)
        _ = edit.save(makeRecord(name: "Third Name"), in: database)
        // Elsewhere, another record took the name this one had a moment ago.
        database = makeDatabase(
            makeRecord(name: "Third Name"), makeRecord(id: idB, name: "Second Name"))

        #expect(edit.undo(in: database) == .refused(.alreadyUsed("Second Name")))
        #expect(edit.saved.accountName == "Third Name")
        #expect(edit.canUndo)
    }

    @Test func undoAndRedoFollowTheFileThroughASequenceOfWrites() throws {
        var database = makeDatabase(makeRecord())
        var edit = RecordEdit(editing: makeRecord())
        var draft = makeRecord()
        draft.accountName = "Renamed"
        apply(edit.save(draft, in: database), to: &database, now: t2)
        draft.logins = [loginOne, loginTwo]
        apply(edit.save(draft, in: database), to: &database, now: t3)

        apply(edit.undo(in: database), to: &database)
        #expect(try #require(database.records.first).logins == [loginOne])
        #expect(try #require(database.records.first).accountName == "Renamed")
        apply(edit.undo(in: database), to: &database)
        #expect(try #require(database.records.first).accountName == "Example Bank")
        apply(edit.redo(in: database), to: &database)
        #expect(try #require(database.records.first).accountName == "Renamed")
        #expect(database.records.count == 1)
    }

    // MARK: Cancel

    @Test func cancelRestoresAnExistingRecordAsItWasAtEdit() {
        let database = makeDatabase(makeRecord())
        var edit = RecordEdit(editing: makeRecord())
        var draft = makeRecord()
        draft.accountName = "Renamed"
        _ = edit.save(draft, in: database)
        draft.notes = "more"
        _ = edit.save(draft, in: database)

        guard case .restore(let write) = edit.cancel() else {
            Issue.record("Cancel did not restore")
            return
        }
        #expect(write.record == makeRecord())
    }

    @Test func cancelWithNothingSavedWritesNothing() {
        var edit = RecordEdit(editing: makeRecord())
        #expect(edit.cancel() == .nothing)
    }

    @Test func cancelAfterChangesThatWereUndoneWritesNothing() {
        let database = makeDatabase(makeRecord())
        var edit = RecordEdit(editing: makeRecord())
        var draft = makeRecord()
        draft.notes = "changed"
        _ = edit.save(draft, in: database)
        _ = edit.undo(in: database)
        #expect(edit.cancel() == .nothing)
    }

    @Test func cancelDeletesANewRecordThatWasWritten() {
        let database = makeDatabase()
        var edit = RecordEdit(creating: blankRecord())
        var draft = blankRecord()
        draft.accountName = "Fresh Name"
        _ = edit.save(draft, in: database)
        guard case .delete(let deletion) = edit.cancel() else {
            Issue.record("Cancel did not delete")
            return
        }
        #expect(deletion.id == idNew)
    }

    @Test func cancelWritesNothingForANewRecordThatWasNeverWritten() {
        var edit = RecordEdit(creating: blankRecord())
        #expect(edit.cancel() == .nothing)
    }

    @Test func cancelEndsTheHistory() {
        let database = makeDatabase(makeRecord())
        var edit = RecordEdit(editing: makeRecord())
        var draft = makeRecord()
        draft.notes = "changed"
        _ = edit.save(draft, in: database)
        _ = edit.undo(in: database)
        _ = edit.cancel()
        #expect(!edit.canUndo)
        #expect(!edit.canRedo)
    }

    @Test func cancelPutsTheFileBackToTheRecordAtEdit() throws {
        var database = makeDatabase(makeRecord())
        var edit = RecordEdit(editing: makeRecord())
        var draft = makeRecord()
        draft.accountName = "Renamed"
        draft.logins = [loginTwo]
        apply(edit.save(draft, in: database), to: &database)

        guard case .restore(let write) = edit.cancel(),
            let record = write.record(in: database)
        else {
            Issue.record("Cancel did not restore")
            return
        }
        database.save(record, now: t3)
        let stored = try #require(database.records.first)
        #expect(stored.accountName == "Example Bank")
        #expect(stored.logins == [loginOne])
        #expect(stored.modified == t3)
    }

    // MARK: A change from elsewhere

    @Test func aChangeFromElsewhereClearsTheHistoryAndBecomesCancelsTarget() {
        let database = makeDatabase(makeRecord())
        var edit = RecordEdit(editing: makeRecord())
        var draft = makeRecord()
        draft.notes = "mine"
        _ = edit.save(draft, in: database)
        _ = edit.undo(in: database)
        _ = edit.save(draft, in: database)

        let elsewhere = makeRecord(url: "https://moved.example", notes: "theirs")
        #expect(edit.absorb(elsewhere) == .changed(elsewhere))
        #expect(edit.changedElsewhere)
        #expect(!edit.canUndo)
        #expect(!edit.canRedo)
        #expect(edit.saved == elsewhere)

        // Cancel restores the record as absorbed, and writes nothing if nothing followed.
        #expect(edit.cancel() == .nothing)
    }

    @Test func cancelAfterAnAbsorbedChangeNeverReachesBackPastIt() {
        let database = makeDatabase(makeRecord())
        var edit = RecordEdit(editing: makeRecord())
        let elsewhere = makeRecord(notes: "theirs")
        _ = edit.absorb(elsewhere)
        var draft = elsewhere
        draft.websiteURL = "https://after.example"
        _ = edit.save(draft, in: database)

        guard case .restore(let write) = edit.cancel() else {
            Issue.record("Cancel did not restore")
            return
        }
        #expect(write.record == elsewhere)
    }

    @Test func absorbingTheRecordAsSavedIsNotAChange() {
        let database = makeDatabase(makeRecord())
        var edit = RecordEdit(editing: makeRecord())
        var draft = makeRecord()
        draft.notes = "mine"
        _ = edit.save(draft, in: database)

        var stored = draft
        stored.modified = t3
        #expect(edit.absorb(stored) == .unaffected)
        #expect(!edit.changedElsewhere)
        #expect(edit.canUndo)
    }

    @Test func aRecordDeletedElsewhereEndsTheEdit() {
        var edit = RecordEdit(editing: makeRecord())
        #expect(edit.absorb(nil) == .deleted)
    }

    @Test func aNewRecordNotYetWrittenIsNotAffectedByTheFileChanging() {
        var edit = RecordEdit(creating: blankRecord())
        #expect(edit.absorb(nil) == .unaffected)
    }

    @Test func aNewRecordThatWasWrittenAndDeletedElsewhereEndsTheEdit() {
        let database = makeDatabase()
        var edit = RecordEdit(creating: blankRecord())
        var draft = blankRecord()
        draft.accountName = "Fresh Name"
        _ = edit.save(draft, in: database)
        #expect(edit.absorb(nil) == .deleted)
    }

    @Test func aWrittenNewRecordChangedElsewhereBecomesAnExistingRecordForCancel() {
        let database = makeDatabase()
        var edit = RecordEdit(creating: blankRecord())
        var draft = blankRecord()
        draft.accountName = "Fresh Name"
        _ = edit.save(draft, in: database)

        var elsewhere = draft
        elsewhere.notes = "theirs"
        #expect(edit.absorb(elsewhere) == .changed(elsewhere))
        #expect(!edit.isNew)
        #expect(edit.cancel() == .nothing)
    }

    // MARK: Writing onto the record as it is in the file

    /// What the write puts in `database`, or nil when it writes nothing.
    private func result(of save: RecordEdit.Save, in database: Database) -> Record? {
        guard case .write(let write) = save else { return nil }
        return write.record(in: database)
    }

    @Test func aFieldSaveWritesOnlyTheFieldsItChangedOntoTheRecordAsItIsInTheFile() throws {
        var edit = RecordEdit(editing: makeRecord())
        var draft = makeRecord()
        draft.notes = "my notes"
        let save = edit.save(draft, in: makeDatabase(makeRecord()))
        // Meanwhile another device changed the URL.
        let inFile = makeDatabase(makeRecord(url: "https://moved.example"))

        let record = try #require(result(of: save, in: inFile))
        #expect(record.notes == "my notes")
        #expect(record.websiteURL == "https://moved.example")
    }

    @Test func aLoginsChangeKeepsANameChangedElsewhere() throws {
        var edit = RecordEdit(editing: makeRecord())
        let draft = makeRecord(logins: [loginOne, loginTwo])
        let save = edit.save(draft, in: makeDatabase(makeRecord()))
        let inFile = makeDatabase(makeRecord(name: "Renamed Elsewhere"))

        let record = try #require(result(of: save, in: inFile))
        #expect(record.logins == [loginOne, loginTwo])
        #expect(record.accountName == "Renamed Elsewhere")
    }

    @Test func aNameChangeKeepsLoginsAndNotesChangedElsewhere() throws {
        var edit = RecordEdit(editing: makeRecord())
        let save = edit.save(makeRecord(name: "My Rename"), in: makeDatabase(makeRecord()))
        let inFile = makeDatabase(makeRecord(logins: [loginTwo], notes: "their notes"))

        let record = try #require(result(of: save, in: inFile))
        #expect(record.accountName == "My Rename")
        #expect(record.logins == [loginTwo])
        #expect(record.notes == "their notes")
    }

    @Test func aFieldSaveWritesNothingWhenTheRecordIsGoneFromTheFile() {
        var edit = RecordEdit(editing: makeRecord())
        var draft = makeRecord()
        draft.notes = "my notes"
        let save = edit.save(draft, in: makeDatabase(makeRecord()))
        #expect(result(of: save, in: makeDatabase(makeRecord(id: idB, name: "Other"))) == nil)
    }

    @Test func aNewRecordsFirstWriteIsTheWholeDraft() throws {
        var edit = RecordEdit(creating: blankRecord())
        var draft = blankRecord()
        draft.accountName = "Fresh Name"
        let save = edit.save(draft, in: makeDatabase())
        #expect(try #require(result(of: save, in: makeDatabase())) == draft)
    }

    @Test func anUndoWritesNothingWhenTheRecordWasChangedElsewhere() {
        let database = makeDatabase(makeRecord())
        var edit = RecordEdit(editing: makeRecord())
        var draft = makeRecord()
        draft.notes = "mine"
        _ = edit.save(draft, in: database)
        // The file now has something other than what the edit saved.
        var elsewhere = draft
        elsewhere.websiteURL = "https://moved.example"

        let undo = edit.undo(in: database)
        #expect(result(of: undo, in: makeDatabase(elsewhere)) == nil)
    }

    @Test func aRedoWritesNothingWhenTheRecordWasChangedElsewhere() {
        let database = makeDatabase(makeRecord())
        var edit = RecordEdit(editing: makeRecord())
        var draft = makeRecord()
        draft.notes = "mine"
        _ = edit.save(draft, in: database)
        _ = edit.undo(in: database)
        // The file has the undone state plus a change from elsewhere.
        let elsewhere = makeRecord(notes: "theirs")

        let redo = edit.redo(in: database)
        #expect(result(of: redo, in: makeDatabase(elsewhere)) == nil)
    }

    @Test func anUndoWritesNothingWhenTheRecordIsGone() {
        let database = makeDatabase(makeRecord())
        var edit = RecordEdit(editing: makeRecord())
        var draft = makeRecord()
        draft.notes = "mine"
        _ = edit.save(draft, in: database)
        #expect(result(of: edit.undo(in: database), in: makeDatabase()) == nil)
    }

    @Test func anUndoWritesWhenTheFileOnlyDiffersInDatesAndEmptyLogins() throws {
        let database = makeDatabase(makeRecord())
        var edit = RecordEdit(editing: makeRecord())
        var draft = makeRecord()
        draft.notes = "mine"
        _ = edit.save(draft, in: database)
        var stored = draft
        stored.modified = t3

        let undo = edit.undo(in: database)
        #expect(try #require(result(of: undo, in: makeDatabase(stored))) == makeRecord())
    }

    @Test func cancelsRestoreWritesNothingWhenTheRecordWasChangedElsewhere() {
        let database = makeDatabase(makeRecord())
        var edit = RecordEdit(editing: makeRecord())
        var draft = makeRecord()
        draft.notes = "mine"
        _ = edit.save(draft, in: database)
        var elsewhere = draft
        elsewhere.websiteURL = "https://moved.example"

        guard case .restore(let write) = edit.cancel() else {
            Issue.record("Cancel did not restore")
            return
        }
        #expect(write.record(in: makeDatabase(elsewhere)) == nil)
        #expect(write.record(in: makeDatabase()) == nil)
        #expect(write.record(in: makeDatabase(draft)) == makeRecord())
    }

    @Test func cancelDeletesAWrittenNewRecordOnlyIfItIsStillAsSaved() {
        var edit = RecordEdit(creating: blankRecord())
        var draft = blankRecord()
        draft.accountName = "Fresh Name"
        _ = edit.save(draft, in: makeDatabase())
        var changed = draft
        changed.notes = "from elsewhere"

        guard case .delete(let deletion) = edit.cancel() else {
            Issue.record("Cancel did not delete")
            return
        }
        #expect(deletion.applies(in: makeDatabase(draft)))
        #expect(!deletion.applies(in: makeDatabase(changed)))
        #expect(!deletion.applies(in: makeDatabase()))
    }
}
