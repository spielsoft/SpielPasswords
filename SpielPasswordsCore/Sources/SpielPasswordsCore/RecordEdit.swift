import Foundation

/// The rules of one edit of one record, from Edit (or New Record) until Done, Cancel, a lock,
/// or a close. The interface holds the live text and the focus; this holds what has been
/// saved, and says what to write when a field is saved, undone, redone, or cancelled, and
/// what a change from elsewhere does to the edit.
///
/// Every change is saved as it is made, so the edit tracks three records: `original`, the
/// record as it was when editing began (what Cancel puts back); `saved`, the record as last
/// written (what Escape puts back); and the draft the interface passes in. Operations that
/// write return a `Write`, which the caller applies inside the change it makes to the open
/// database (`Write.record(in:)`), because the file may have changed elsewhere since the edit
/// last looked: a field save writes only the fields it changed, onto the record as it now is,
/// and an undo, a redo, or Cancel's restore writes nothing if the record is no longer as the
/// edit saved it, so none of them reaches back past a change from elsewhere. The caller
/// writes the result with `save(_:now:)`, which drops empty logins and stamps `modified`.
/// `saved` keeps logins as written, so a login whose three fields are all empty is never part
/// of it.
///
/// The undo and redo history holds the records saved since the edit began. It belongs to the
/// edit: `cancel()` and `absorb(_:)` end or clear it.
public struct RecordEdit: Equatable, Sendable {
    /// What a field save, an undo, or a redo asks the caller to do.
    public enum Save: Equatable, Sendable {
        /// Nothing differs from what is saved, or there is nothing to step to.
        case unchanged
        /// Write this.
        case write(Write)
        /// The account name cannot be saved; nothing changed.
        case refused(AccountNameProblem)
    }

    /// A record to write, and the rule for writing it onto the database as it is when the write
    /// happens. Pure: the same database gives the same answer.
    public struct Write: Equatable, Sendable {
        enum Mode: Equatable, Sendable {
            /// A field save: the fields that differ from `base` go onto the record in the
            /// database. With no `base` the record is new and is written whole.
            case fields
            /// An undo, a redo, or Cancel's restore: written only if the record in the
            /// database still has the content of `base`.
            case exact
        }

        /// The record as the edit now has it: what is written if the database has not
        /// changed.
        public let record: Record
        /// The record as the edit had saved it before this write; nil for a new record's
        /// first write.
        let base: Record?
        let mode: Mode

        /// The record to write into `database`, or nil to write nothing: the record is gone
        /// (deleted elsewhere), or, for an undo, a redo, or a restore, it is no longer as the
        /// edit saved it (changed elsewhere). Afterwards the caller compares the record with
        /// the edit (`RecordEdit.absorb(_:)`), which shows what came from elsewhere.
        public func record(in database: Database) -> Record? {
            guard let base else { return record }
            guard let current = database.records.first(where: { $0.id == record.id })
            else { return nil }
            switch mode {
            case .exact:
                return RecordEdit.sameContent(current, base) ? record : nil
            case .fields:
                var merged = current
                if record.accountName != base.accountName { merged.accountName = record.accountName }
                if record.websiteURL != base.websiteURL { merged.websiteURL = record.websiteURL }
                if record.notes != base.notes { merged.notes = record.notes }
                if RecordEdit.written(record).logins != RecordEdit.written(base).logins {
                    merged.logins = record.logins
                }
                return merged
            }
        }
    }

    /// Deleting the record that Cancel undoes the creation of.
    public struct Deletion: Equatable, Sendable {
        public let id: UUID
        let expected: Record

        /// Whether to delete: the record is in `database` and still has the content the edit
        /// saved. One changed elsewhere is left alone.
        public func applies(in database: Database) -> Bool {
            guard let current = database.records.first(where: { $0.id == id }) else { return false }
            return RecordEdit.sameContent(current, expected)
        }
    }

    /// What Cancel asks the caller to do.
    public enum Cancellation: Equatable, Sendable {
        /// Nothing was written that needs undoing.
        case nothing
        /// Write the record as it was when editing began.
        case restore(Write)
        /// Delete the record: it was created by this edit and has been written.
        case delete(Deletion)
    }

    /// What a change from elsewhere to the record being edited does.
    public enum Absorption: Equatable, Sendable {
        /// The record is as the edit has it, or is a new one not yet in the file.
        case unaffected
        /// The record was changed elsewhere; the edit now starts from this record.
        case changed(Record)
        /// The record was deleted elsewhere; the edit has ended.
        case deleted
    }

    public let id: UUID
    /// True for a record made by New Record, until a change from elsewhere to it is absorbed.
    /// Cancelling a new record that was written deletes it.
    public private(set) var isNew: Bool
    /// Whether the record has been written to the file by this edit or was there already.
    public private(set) var isWritten: Bool
    /// The record as it was when editing began, or as it was when a change from elsewhere was
    /// last absorbed. Cancel puts it back.
    public private(set) var original: Record
    /// The record as last written. Logins with all three fields empty are not part of it.
    public private(set) var saved: Record
    /// A change from elsewhere to the record was absorbed during this edit.
    public private(set) var changedElsewhere = false

    private var undoStack: [Record] = []
    private var redoStack: [Record] = []

    /// An edit of a record that is in the file.
    public init(editing record: Record) {
        id = record.id
        isNew = false
        isWritten = true
        original = record
        saved = Self.written(record)
    }

    /// An edit of a record made by New Record (`Record.newDraft(now:)`), which is not in the
    /// file until its account name is saved.
    public init(creating record: Record) {
        id = record.id
        isNew = true
        isWritten = false
        original = record
        saved = Self.written(record)
    }

    // MARK: The account name

    /// Why `name` cannot be the account name, or nil. A blank name is `.required`; a name
    /// another record uses is `.alreadyUsed`, for a new record or a rename, while a record
    /// that already shares its name from the start of the edit may keep it
    /// (`Database.accountNameProblem`).
    public func nameProblem(for name: String, in database: Database) -> AccountNameProblem? {
        var probe = saved
        probe.accountName = name
        return database.accountNameProblem(
            for: probe, isNew: isNew, originalName: original.accountName)
    }

    /// Whether the fields other than the account name can be edited while `name` is what is
    /// typed in the name field: only when `name` could be saved.
    public func allowsOtherFields(forName name: String, in database: Database) -> Bool {
        nameProblem(for: name, in: database) == nil
    }

    // MARK: Saving

    /// Saves `draft`, the record as the fields now show it (empty logins included): a field
    /// lost focus, a login was added, removed, or moved, or Done was chosen.
    ///
    /// The account name is checked first; an unacceptable name is `.refused` and nothing
    /// changes, even if nothing else differs. A draft whose content (without empty logins)
    /// equals `saved` is `.unchanged`. Otherwise the draft becomes `saved` and is returned to
    /// write. A new record's first save is always a write, and starts its history: the write
    /// that creates the record cannot be undone.
    public mutating func save(_ draft: Record, in database: Database) -> Save {
        if let problem = nameProblem(for: draft.accountName, in: database) {
            return .refused(problem)
        }
        let content = Self.written(draft)
        guard !isWritten || !Self.sameContent(content, saved) else { return .unchanged }
        let base = isWritten ? saved : nil
        if isWritten {
            undoStack.append(saved)
            redoStack = []
        }
        saved = content
        isWritten = true
        return .write(Write(record: draft, base: base, mode: .fields))
    }

    // MARK: Undo and redo

    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }

    /// Steps back to the record saved before the last change and returns it to write. The
    /// name is checked against the names now in `database`, since another record may have
    /// taken it meanwhile; then nothing changes and the step stays available.
    public mutating func undo(in database: Database) -> Save {
        guard let target = undoStack.last else { return .unchanged }
        if let problem = nameProblem(for: target.accountName, in: database) {
            return .refused(problem)
        }
        undoStack.removeLast()
        redoStack.append(saved)
        let base = saved
        saved = target
        return .write(Write(record: target, base: base, mode: .exact))
    }

    /// Steps forward again after an undo. Checked like `undo(in:)`.
    public mutating func redo(in database: Database) -> Save {
        guard let target = redoStack.last else { return .unchanged }
        if let problem = nameProblem(for: target.accountName, in: database) {
            return .refused(problem)
        }
        redoStack.removeLast()
        undoStack.append(saved)
        let base = saved
        saved = target
        return .write(Write(record: target, base: base, mode: .exact))
    }

    // MARK: Cancel

    /// Cancel: what puts the file back as it was when editing began, and ends the history.
    /// A record created by this edit is deleted if it was written and left alone if not. For
    /// any other record the original is written back only if something was saved since. Both
    /// act only on a record still as the edit saved it (`Write.record(in:)`,
    /// `Deletion.applies(in:)`).
    public mutating func cancel() -> Cancellation {
        undoStack = []
        redoStack = []
        if isNew { return isWritten ? .delete(Deletion(id: id, expected: saved)) : .nothing }
        guard !Self.sameContent(saved, original) else { return .nothing }
        let base = saved
        saved = Self.written(original)
        return .restore(Write(record: original, base: base, mode: .exact))
    }

    // MARK: A change from elsewhere

    /// Takes in the record as it now is in the file, after the file changed elsewhere;
    /// `current` is nil if the record is no longer there.
    ///
    /// A record that is as `saved` has it is `.unaffected`, and so is a new record not yet
    /// written. A record that differs was changed elsewhere: it becomes `saved` and
    /// `original`, so Cancel puts it back and never reaches past it, the history is cleared,
    /// and `changedElsewhere` is set. A written new record that is changed elsewhere is no
    /// longer new, so Cancel does not delete it. A record that is gone is `.deleted`.
    public mutating func absorb(_ current: Record?) -> Absorption {
        if isNew && !isWritten { return .unaffected }
        guard let current else { return .deleted }
        guard !Self.sameContent(current, saved) else { return .unaffected }
        original = current
        saved = Self.written(current)
        isNew = false
        undoStack = []
        redoStack = []
        changedElsewhere = true
        return .changed(current)
    }

    // MARK: Content

    /// `record` as the file would hold it: without logins whose three fields are all empty.
    fileprivate static func written(_ record: Record) -> Record {
        var kept = record
        kept.logins.removeAll { $0.userName.isEmpty && $0.password.isEmpty && $0.info.isEmpty }
        return kept
    }

    /// Whether two records say the same thing, ignoring `modified`, `created`, and empty
    /// logins.
    fileprivate static func sameContent(_ a: Record, _ b: Record) -> Bool {
        let a = written(a)
        let b = written(b)
        return a.accountName == b.accountName && a.websiteURL == b.websiteURL
            && a.notes == b.notes && a.logins == b.logins
    }
}
