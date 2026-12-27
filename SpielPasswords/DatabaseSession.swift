import CryptoKit
import Foundation
import LocalAuthentication
import Observation
import SpielPasswordsCore
import UniformTypeIdentifiers

#if os(iOS)
import CoreTransferable
import UIKit
#endif

#if os(macOS)
import AppKit
#endif

/// A message for the alert at the top of the window.
struct AppAlert: Identifiable {
    let id = UUID()
    let title: String
    let message: String
    /// The alert for a failed write: it offers Save As… beside Not Now.
    var offersSaveAs = false
}

/// One database and everything about it: whether it is open and locked, browsing and
/// editing, and all file access to it. The rules (header check, password pair check,
/// encryption) are the core's. `AppState` holds the sessions and what is shared between them.
/// A session lives as long as its window: it is made for one file, starts locked, and ends
/// in `close()`.
@MainActor @Observable
final class DatabaseSession: Identifiable {
    /// Names the session's window (`WindowGroup(for:)` presents this value). Fresh for each
    /// session, so it means nothing after a relaunch.
    let id = UUID()

    enum State {
        case locked(URL)
        case unlocked(URL, Vault)
    }

    /// Every assignment refreshes `results`, because the vault inside it may have changed.
    private(set) var state: State {
        didSet {
            stateRevision += 1
            refreshDuplicates()
            refreshResults()
        }
    }
    /// True while a new database is being made (key calibration takes about a second).
    private(set) var isCreating = false
    /// True while the master password is being checked (key derivation takes about half
    /// a second).
    private(set) var isUnlocking = false
    #if os(iOS)
    /// True while this locked database's own Face ID, Touch ID, or passcode request runs, from
    /// before the system's prompt appears until the unlock succeeds or ends. The unlock screen
    /// then shows only its backdrop, and the privacy cover, which has nothing to hide there,
    /// stays off (`PrivacyCover`).
    var isRequestingDeviceUnlock: Bool {
        guard case .locked = state else { return false }
        return deviceUnlockRequested
    }
    private var deviceUnlockRequested = false
    #endif
    /// What went wrong with the last unlock attempt, shown under the password field.
    private(set) var unlockProblem: UnlockProblem?
    /// Why the database is locked, shown on the unlock screen. Nil after a manual lock.
    private(set) var lockNotice: String?
    /// Changes on every lock. The unlock screen uses it as its identity, so its password
    /// field starts empty after each lock, and an unlock still in flight is dropped.
    private(set) var lockEpoch = 0
    /// Changes each time Find (⌘F) is chosen; the record list watches it to focus its
    /// search field.
    private(set) var searchFocusRequest = 0
    /// The New Database sheet (it holds a typed password), the export warning (shown before
    /// the save panel), and the Change Master Password sheet. `resetBrowsing()` closes all
    /// three, so a lock drops them.
    var isShowingNewDatabaseSheet = false
    var isShowingExportWarning = false
    var isShowingChangePasswordSheet = false
    #if os(iOS)
    /// The export waiting for the system's file exporter (iOS): the unencrypted JSON, made
    /// when the warning was accepted, and whether the exporter is on screen. `resetBrowsing()`
    /// drops both, so a lock never leaves the records in memory or the exporter open.
    var exportFile: ExportFile?
    var isShowingFileExporter = false
    /// Save As… on iOS: the file the exporter writes, the vault it was made from, and whether
    /// the exporter is on screen. `resetBrowsing()` drops them with the vault.
    var saveAsFile: DatabaseCopyFile?
    var isShowingSaveAsExporter = false
    @ObservationIgnored var saveAsVault: Vault?
    #endif
    /// True while the new master password is being derived and checked (one to two
    /// seconds). Until the work ends, the vault cannot be edited, because the result is a
    /// copy of the vault as it was when the work began.
    private(set) var isChangingPassword = false
    /// What went wrong with the last attempt, shown inside the Change Master Password sheet.
    private(set) var passwordChangeProblem: PasswordChangeProblem?
    var alert: AppAlert?

    // MARK: Browsing and editing state
    //
    // Held here, not in the record list's view, so that locking can end an open edit.
    // `resetBrowsing()` clears all of it whenever the open database changes or locks.

    /// The search text and the field it searches.
    var query = "" {
        didSet {
            if query != oldValue { clearRetainedRecord() }
            refreshResults()
        }
    }
    var scope = SearchScope.allFields {
        didSet {
            if scope != oldValue { clearRetainedRecord() }
            refreshResults()
        }
    }
    /// The records chosen in the list (Shift-click and ⌘-click select several). May hold ids
    /// the search has filtered out of the list; everything that acts on the selection goes
    /// through `selectedRecords`, which leaves those out. While an edit is open the list is
    /// disabled, so the selection does not change then; Done and Cancel set it after the
    /// edit has closed. The list is bound to this and may write back a selection that
    /// lacks a row it does not show, so nothing here relies on it keeping such an id.
    var selection: Set<Record.ID> = [] {
        didSet {
            trackFocus(from: oldValue)
            // Choosing another record (the selection gains an id) ends the retention;
            // losing an id, as when the list drops the one it does not show, does not.
            if !selection.subtracting(oldValue).isEmpty { clearRetainedRecord() }
            refreshSelection()
        }
    }
    /// The record Done just saved when the search no longer matches it. It is shown in the
    /// detail pane although it is not in `results`, and counts as the selection while no
    /// other record is selected (`selectedRecords`), whether or not `selection` still holds
    /// its id (the list may drop it). It ends when the selection gains an id, the query or
    /// the scope changes, the record is deleted, or the database locks
    /// (`resetBrowsing()`). Set only by `finishEditing`, after it sets `selection`.
    private(set) var retainedRecordID: Record.ID? {
        didSet { refreshSelection() }
    }

    private func clearRetainedRecord() {
        if retainedRecordID != nil { retainedRecordID = nil }
    }
    /// The selected ids in the order they were last focused, the most recent last. Always a
    /// subset of `selection`; empty exactly when nothing is selected. `resetBrowsing()`
    /// clears it.
    private var focusHistory: [Record.ID] = []
    /// The record being edited, if any: what the fields show. Edit mode shows while this is
    /// non-nil. It can be a new record that is not in the vault yet, so the detail pane shows
    /// it from here, not from the list. What has been saved, and the rules, are
    /// `recordEdit`'s.
    var editingDraft: RecordDraft?
    /// The rules and history of the open edit (`RecordEdit`); non-nil exactly when
    /// `editingDraft` is.
    private(set) var recordEdit: RecordEdit?
    /// The field of the edit pane that has focus, reported by the pane. It is the one field
    /// that can differ from what is saved: Escape puts it back, and a change from elsewhere
    /// leaves its text alone.
    var focusedEditField: RecordDraft.Field?
    /// The window's undo manager on iOS, which the edit pane hands over; the Mac uses its
    /// window's (`historyUndoManager`).
    @ObservationIgnored var environmentUndoManager: UndoManager?
    /// What was selected when New Record (⌘N) was chosen. Cancelling the new record goes
    /// back to it.
    private var selectionBeforeNewRecord: Set<Record.ID> = []
    /// Changes when the account name field should take focus: after Done is refused for an
    /// empty or already used name. The edit pane watches it.
    private(set) var nameFocusRequest = 0
    /// Changes when the list should scroll the selected row into view: after the selection
    /// is set by the app (Done, unlock, delete) rather than by a click on a row.
    private(set) var revealSelectionRequest = 0
    /// The record that was selected when the database locked, for the next unlock of the
    /// same database. An id is not a secret. `resetBrowsing()` forgets it.
    private var selectionBeforeLock: (databaseID: UUID, record: Record.ID)?
    /// The records Delete Record (⌘⌫) is asking about, never empty; the confirmation shows
    /// while set.
    var pendingDeletion: [Record]?

    /// An unlock failure for the unlock screen. `offersOpenDatabase` is set when the file
    /// itself could not be read, so the user can point the app at it again.
    struct UnlockProblem {
        let message: String
        var offersOpenDatabase = false
    }

    /// A failed master password change. `isCurrentPassword` is set when the current password
    /// was missing or wrong, so the sheet can show the error at that field and return to it.
    struct PasswordChangeProblem {
        let message: String
        var isCurrentPassword = false
    }

    /// Why `lock()` ran; the unlock screen words it for the user. `sleep` and `screenLocked`
    /// are the Mac's; `deviceLocked` and `awayTooLong` are iOS's.
    enum LockReason {
        case manual, sleep, screenLocked, deviceLocked, awayTooLong, quit

        var notice: String? {
            switch self {
            case .manual, .quit: nil
            case .sleep: "Locked when your Mac went to sleep."
            case .screenLocked: "Locked when the screen was locked."
            case .deviceLocked: "Locked when the device was locked."
            case .awayTooLong: "Locked after 5 minutes away."
            }
        }
    }

    /// The records with changes that could not be written to the file and are held only in
    /// the open database. A write that succeeds writes the whole vault and empties it. Ids
    /// only: a lock drops them and keeps the count (`lostChangesNotice`).
    private(set) var unwrittenRecordIDs: Set<Record.ID> = []
    /// Whether some changes could not be written. The notice shows while it is true, and a
    /// lock, a window close, and a quit ask about it.
    var hasUnwrittenChanges: Bool { !unwrittenRecordIDs.isEmpty }
    /// Why the last write failed, in a sentence, for the question that a lock, a close, or a
    /// quit asks.
    private(set) var lastWriteFailure: String?
    /// The alert for a failure has been shown; no other comes until a write succeeds, so
    /// the keystrokes that follow a failure do not each raise one.
    @ObservationIgnored private var failureAlertShown = false
    /// How many records lost changes when the database last locked, for the notice after the
    /// next unlock.
    @ObservationIgnored private var lostChangesCount = 0
    /// Said after an unlock when the lock before it could not ask and dropped unwritten
    /// changes. Only a count is kept. Dismissed by the owner or the next lock.
    private(set) var lostChangesNotice: String?

    func dismissLostChangesNotice() { lostChangesNotice = nil }

    #if os(macOS)
    /// The window showing this session, for the question about unwritten changes
    /// (`resolveUnwrittenChanges(completion:)`) and for undo (`historyUndoManager`). Set by
    /// the window's `CloseGuard`.
    @ObservationIgnored weak var window: NSWindow?
    /// The question about unwritten changes while it is up.
    @ObservationIgnored var unwrittenChangesPrompt: NSAlert?
    #endif

    /// The file we hold security-scoped access to, so the access can be given back.
    private var scopedURL: URL?

    /// A digest of the file bytes this session last read or wrote, and so has absorbed into
    /// its vault. Not a secret, and not the content. A save (`update`) compares the file
    /// with it to know whether something was written elsewhere since. Set at unlock, after
    /// creating a database, and after each save; nil while locked.
    @ObservationIgnored private var fileDigest: SHA256.Digest?

    /// Counts every assignment of `state`. A read of the file that was started before one
    /// (a save, a move, a lock) is stale when it ends and is dropped (`refreshFromDisk()`).
    @ObservationIgnored private var stateRevision = 0
    @ObservationIgnored private var isRefreshing = false
    /// A refresh was asked for while one was running; one more runs when it ends.
    @ObservationIgnored private var refreshQueued = false
    /// Watches the file while unlocked: set by `beginWatching()`, removed by `stopWatching()`.
    @ObservationIgnored private var filePresenter: DatabaseFilePresenter?
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    /// What `stat` last said about the file, for the poll to tell that it changed.
    @ObservationIgnored private var lastSignature: FileSignature?

    /// True while the unlock screen waits for iCloud to download the database file
    /// (`prepareFile(refusingOtherFiles:)`): unlocking is not offered until it is here.
    private(set) var isDownloading = false
    /// The wait for a download and the read of the header that follows it; nil when none is
    /// running. Ended by `close()`.
    @ObservationIgnored private var filePreparation: Task<Void, Never>?

    /// Why this account cannot save to the file (`DatabaseFileAccess.writability(of:)`), shown
    /// as a banner while unlocked; nil when it can. Checked at unlock, on every
    /// `refreshFromDisk()`, and on each poll, and set when a save fails for lack of
    /// permission. Read-only sessions can view, search, copy, and export.
    private(set) var readOnlyReason: String?

    var isReadOnly: Bool { readOnlyReason != nil }

    /// `readOnlyReason` was set by a save that failed for lack of permission, not by the
    /// check, so the check no longer changes it (it cannot see whether the folder allows
    /// replacing the file). Cleared by a lock, or by a save that succeeds.
    @ObservationIgnored private var readOnlyFromFailedSave = false

    /// What is wrong with the file on disk, shown as a banner while unlocked. The vault is
    /// as it was when the problem began. Nil when the file reads fine. Setting the same
    /// problem again changes nothing, so a problem is shown once, not once per attempt.
    private(set) var fileProblem: FileProblem?

    /// Set while iCloud holds conflicting versions of the file that could not be read or
    /// merged (`checkConflicts()`), shown as a banner. They are left unresolved. Nil
    /// otherwise, and after a lock.
    private(set) var conflictProblem: String?
    @ObservationIgnored private var isCheckingConflicts = false
    /// A check was asked for while one was running; one more runs when it ends.
    @ObservationIgnored private var conflictCheckQueued = false
    /// After a conflict merge could not be saved, no new try is made before this time, so a
    /// save that keeps failing (or keeps being replaced) neither loops nor repeats its alert.
    @ObservationIgnored private var conflictRetryAfter: Date?

    enum FileProblem: Equatable {
        case missing
        case unreadable(String)
        case damaged
        case differentDatabase
        case newerVersion

        /// One short line for the banner; `message` is the full explanation.
        var summary: String {
            switch self {
            case .missing: "The database file is missing"
            case .unreadable: "The database file could not be read"
            case .damaged: "The database file is damaged"
            case .differentDatabase: "The file on disk is a different database"
            case .newerVersion: "The file was saved by a newer version"
            }
        }

        var message: String {
            switch self {
            case .missing:
                "The database file is missing. It may have been moved or deleted."
            case .unreadable(let reason):
                "The database file could not be read: \(reason) What you see is the last version read."
            case .damaged:
                "The database file on disk is damaged. What you see is the last version read, and saving will fail until the file is repaired."
            case .differentDatabase:
                "The file on disk is now a different database. What you see is the last version read, and saving will fail until the original file is back."
            case .newerVersion:
                "The file on disk was saved by a newer version of SpielPasswords. Update the app to see its changes."
            }
        }
    }

    var databaseURL: URL {
        switch state {
        case .locked(let url), .unlocked(let url, _): url
        }
    }

    var isUnlocked: Bool {
        if case .unlocked = state { true } else { false }
    }

    /// The records matching the search, in list order. Empty unless a database is unlocked.
    /// Computed once per change of `state`, `query`, or `scope` (`refreshResults()`), not on
    /// every read.
    private(set) var results: [Record] = []

    /// The line under the search field: how many records are in the list ("N matches" while a
    /// search is typed), and that the file cannot be changed. Empty while locked.
    var countText: String {
        guard isUnlocked else { return "" }
        let count = results.count
        let searching = !query.allSatisfy(\.isWhitespace)
        let noun = searching ? (count == 1 ? "match" : "matches") : (count == 1 ? "record" : "records")
        return isReadOnly ? "\(count) \(noun) · Read-only" : "\(count) \(noun)"
    }

    /// The ids of records whose account names collide with another record's
    /// (`Vault.duplicateRecordIDs`), over the whole vault, not just `results`. The list
    /// shades those rows and the detail pane notes them. It depends only on the vault, so
    /// it is recomputed when `state` changes (every save and every refresh from disk), not
    /// when the search does. Empty while locked.
    private(set) var duplicateIDs: Set<Record.ID> = []

    private func refreshDuplicates() {
        guard case .unlocked(_, let vault) = state else {
            if !duplicateIDs.isEmpty { duplicateIDs = [] }
            return
        }
        let ids = vault.duplicateRecordIDs
        if ids != duplicateIDs { duplicateIDs = ids }
    }

    private func refreshResults() {
        defer { refreshSelection() }
        guard case .unlocked(_, let vault) = state else {
            results = []
            return
        }
        results = vault.search(query, scope: scope)
    }

    /// The retained record (see `retainedRecordID`), looked up in the vault because it is not
    /// in `results`. Nil if none is retained or it is no longer in the vault.
    private var retainedRecord: Record? {
        guard let id = retainedRecordID, case .unlocked(_, let vault) = state else { return nil }
        return vault.database.records.first { $0.id == id }
    }

    /// The selected records that are still in the filtered list, in the list's order, so
    /// nothing the list has filtered away is shown or acted on. With none of the selection
    /// in the list, it is the retained record instead (see `retainedRecordID`), if there is
    /// one. Stored, and recomputed by `refreshSelection()` whenever `results`, `selection`,
    /// or `retainedRecordID` changes, so reading it costs nothing.
    private(set) var selectedRecords: [Record] = []

    private func refreshSelection() {
        var records = selection.isEmpty ? [] : results.filter { selection.contains($0.id) }
        if records.isEmpty, let retained = retainedRecord { records = [retained] }
        selectedRecords = records
    }

    /// The selected record, when exactly one is selected (and still in the filtered list, or
    /// retained). Edit and the detail pane need exactly one.
    var selectedRecord: Record? {
        selectedRecords.count == 1 ? selectedRecords[0] : nil
    }

    /// The selected record the detail pane shows when several are selected: the one clicked
    /// most recently (see `trackFocus(from:)`). With exactly one selected it is that record.
    /// If the focused id is not in the filtered list, the most recently focused one that is
    /// stands in, then the last selected one in list order, so a search never leaves the pane
    /// without a record while some are selected. Nil when none is selected.
    var focusedRecord: Record? {
        let records = selectedRecords
        if records.count == 1 { return records[0] }
        for id in focusHistory.reversed() {
            if let record = records.first(where: { $0.id == id }) { return record }
        }
        return records.last
    }

    /// The records the multiple-selection stack draws behind `focusedRecord`: up to two,
    /// the most recently focused first, then (if the history has fewer) other selected
    /// records in list order. Only records still in the filtered list; never the focused one.
    var stackedRecords: [Record] {
        let records = selectedRecords
        guard let focused = focusedRecord, records.count > 1 else { return [] }
        let limit = 2
        var behind: [Record] = []
        for id in focusHistory.reversed() where id != focused.id {
            guard behind.count < limit else { break }
            if let record = records.first(where: { $0.id == id }) { behind.append(record) }
        }
        for record in records where behind.count < limit {
            if record.id != focused.id, !behind.contains(where: { $0.id == record.id }) {
                behind.append(record)
            }
        }
        return behind
    }

    /// Keeps `focusHistory` in step with `selection`, called after each change:
    /// - Nothing selected: no focus.
    /// - Ids added: the focus goes to the added id, or with several added (a Shift-click
    ///   range) to the one farthest from the previous focus in list order, which is the
    ///   clicked end of the range.
    /// - Otherwise, if the focused id was deselected, the focus falls back to the most
    ///   recently focused id still selected, else the last selected one in list order.
    private func trackFocus(from old: Set<Record.ID>) {
        focusHistory.removeAll { !selection.contains($0) }
        guard !selection.isEmpty else { return }
        let added = selection.subtracting(old)
        if added.count == 1, let id = added.first {
            focus(id)
        } else if !added.isEmpty {
            focus(farthest(of: added, from: focusHistory.last))
        } else if focusHistory.isEmpty {
            focus(lastInListOrder(of: selection))
        }
    }

    private func focus(_ id: Record.ID) {
        focusHistory.removeAll { $0 == id }
        focusHistory.append(id)
    }

    private var listOrder: [Record.ID] {
        results.sections().flatMap(\.records).map(\.id)
    }

    /// The id of `ids` farthest from `previous` in list order; with no usable previous
    /// focus, the last one in list order. Ids the list does not show count last.
    private func farthest(of ids: Set<Record.ID>, from previous: Record.ID?) -> Record.ID {
        let order = listOrder
        var position: [Record.ID: Int] = [:]
        for (offset, id) in order.enumerated() { position[id] = offset }
        let origin = previous.flatMap { position[$0] }
        let shown = ids.compactMap { id in position[id].map { (id: id, position: $0) } }
        let best = shown.max { a, b in
            if let origin {
                let (da, db) = (abs(a.position - origin), abs(b.position - origin))
                return da != db ? da < db : a.position < b.position
            }
            return a.position < b.position
        }
        return best?.id ?? ids.min { $0.uuidString < $1.uuidString }!
    }

    private func lastInListOrder(of ids: Set<Record.ID>) -> Record.ID {
        listOrder.last { ids.contains($0) } ?? ids.min { $0.uuidString < $1.uuidString }!
    }

    /// The one selected id kept across a lock: the first selected record as the list shows
    /// it, else the retained record, else (the search hid them all) the smallest id, so the
    /// choice does not depend on set order.
    private var firstSelectedID: Record.ID? {
        listOrder.first { selection.contains($0) }
            ?? retainedRecord?.id
            ?? selection.min { $0.uuidString < $1.uuidString }
    }

    var isEditing: Bool { editingDraft != nil }

    /// A change made elsewhere reached the record while it is being edited, and the fields
    /// show it (`reconcileEdit(with:)`). The pane says so until the edit ends.
    var editChangedElsewhere: Bool { recordEdit?.changedElsewhere == true }

    /// Why the account name as typed cannot be saved; nil when it can. While there is a
    /// problem the other fields are disabled.
    var editNameProblem: AccountNameProblem? {
        guard let draft = editingDraft, let edit = recordEdit,
            case .unlocked(_, let vault) = state
        else { return nil }
        return edit.nameProblem(for: draft.accountName, in: vault.database)
    }

    /// Whether the fields other than the account name can be edited.
    var allowsEditingOtherFields: Bool { editNameProblem == nil }

    /// A save of the account name was tried and refused (`saveEdit(attemptingName:)`), so a
    /// blank name is now said to be required. Cleared when the name is saved.
    private var editNameSaveRefused = false

    /// The problem shown under the account name field. A name another record uses shows as it
    /// is typed; a blank one only once a save of the name was tried, so a new record does not
    /// open with a complaint.
    var shownEditNameProblem: AccountNameProblem? {
        guard let problem = editNameProblem else { return nil }
        if problem == .required && !editNameSaveRefused { return nil }
        return problem
    }

    /// True while a sheet or the export warning is up. No edit may begin then: the sheet's
    /// action can rewrite the vault (Change Master Password), and an edit open at that
    /// moment would be lost.
    private var isShowingDialog: Bool {
        isShowingNewDatabaseSheet || isShowingExportWarning || isShowingChangePasswordSheet
    }

    /// Edit (⌘E) is available with exactly one record selected, and not while another edit
    /// is open.
    var canBeginEditing: Bool {
        !isEditing && !isCreating && !isChangingPassword && !isShowingDialog
            && !isReadOnly && selectedRecord != nil
    }

    /// New Record (⌘N) is available whenever a database is unlocked, and not while editing.
    var canBeginNewRecord: Bool {
        isUnlocked && !isEditing && !isCreating && !isChangingPassword && !isShowingDialog
            && !isReadOnly
    }

    /// Delete Record (⌘⌫) needs at least one record selected, and is off while editing.
    var canDeleteRecord: Bool {
        canAskToDelete && !selectedRecords.isEmpty
    }

    /// Everything Delete Record needs except a selected record.
    private var canAskToDelete: Bool {
        !isEditing && !isCreating && !isChangingPassword && !isShowingDialog
            && !isReadOnly && pendingDeletion == nil
    }

    /// Export… and Change Master Password… need an unlocked database and nothing else
    /// that rewrites or replaces it in flight, and are off while editing. Export works on a
    /// read-only database; Change Master Password does not (`canChangePassword`).
    var canExportOrChangePassword: Bool {
        isUnlocked && !isEditing && !isCreating && !isChangingPassword && !isShowingDialog
            && pendingDeletion == nil
    }

    /// Change Master Password… rewrites the file, so it is also off while read-only.
    var canChangePassword: Bool {
        canExportOrChangePassword && !isReadOnly
    }

    /// New Database… asks for a password in a sheet on this window, so it is off while a
    /// sheet or the export warning is already up, and while a database is being created.
    var canBeginNewDatabase: Bool {
        !isCreating && !isShowingDialog
    }

    /// The database's identity, read from the file's header (`checkFile()`) or known from
    /// making it. Nil until then. Two sessions with the same one are copies of a database.
    private(set) var databaseID: UUID?

    /// The app state, which holds the sessions and the remembered files. It outlives its
    /// sessions.
    private unowned let appState: AppState

    /// A session for the file at `url`, locked. Starts access to the file, which `close()`
    /// or `releaseAccess()` gives back. Nothing is read: `checkFile()` does that.
    init(appState: AppState, url: URL, databaseID: UUID? = nil) {
        self.appState = appState
        self.databaseID = databaseID
        state = .locked(url)
        beginAccess(to: url)
    }

    // MARK: Unlock

    /// Checks `password` against the file on disk and, if it fits, opens the database.
    /// The file read and the key derivation run off the main actor.
    func unlock(password: String) {
        guard case .locked(let url) = state, !isUnlocking, !waitsForDownload() else { return }
        guard !password.isEmpty else {
            unlockProblem = UnlockProblem(message: "Enter your master password.")
            return
        }
        unlockProblem = nil
        isUnlocking = true
        let epoch = lockEpoch
        Task {
            defer { isUnlocking = false }
            let outcome: Result<(vault: Vault, digest: SHA256.Digest), Error>
            do {
                outcome = .success(try await Self.unlockFile(at: url, password: password))
            } catch {
                outcome = .failure(error)
            }
            // A lock while the key was being derived
            // cancels this attempt; the answer must not unlock a database the user (or
            // the sleeping Mac) just locked.
            guard lockEpoch == epoch, case .locked(let current) = state, current == url
            else { return }
            switch outcome {
            case .success(let unlocked):
                completeUnlock(url: url, unlocked: unlocked)
                considerTouchIDOffer(for: unlocked.vault)
            case .failure(let error):
                unlockProblem = Self.unlockProblem(for: error)
            }
        }
    }

    /// What every unlock does once the vault is open, whether the master password or Touch
    /// ID opened it: the digest, the state, the writability check, the watching, the
    /// selection, and the conflicts check. The caller then sets the Touch ID state.
    private func completeUnlock(url: URL, unlocked: (vault: Vault, digest: SHA256.Digest)) {
        lockNotice = nil
        offersTouchIDUnlock = false
        fileDigest = unlocked.digest
        state = .unlocked(url, unlocked.vault)
        recheckWritability()
        beginWatching()
        restoreAfterUnlock(in: unlocked.vault)
        announceLostChanges(of: url)
        checkConflicts()
    }

    /// After a lock that dropped unwritten changes, says how many records lost them.
    private func announceLostChanges(of url: URL) {
        guard lostChangesCount > 0 else { return }
        let noun = lostChangesCount == 1 ? "1 record" : "\(lostChangesCount) records"
        lostChangesNotice =
            "Changes to \(noun) could not be saved and were lost when “\(url.unlockName)” locked."
        lostChangesCount = 0
    }

    /// Goes back to the record that was selected before the lock, if it is still there, and
    /// scrolls the list to its row. A database always unlocks to its records, never in edit
    /// mode.
    private func restoreAfterUnlock(in vault: Vault) {
        defer { selectionBeforeLock = nil }
        guard let remembered = selectionBeforeLock, remembered.databaseID == vault.databaseID,
            vault.database.records.contains(where: { $0.id == remembered.record })
        else { return }
        selection = [remembered.record]
        revealSelectionRequest += 1
    }

    /// Typing a new password clears the last error. So does coming back to the unlock screen
    /// on iOS, where it is left without a lock.
    func clearUnlockProblem() {
        unlockProblem = nil
    }

    /// Reading and key derivation block, so this runs off the main actor. Returns the
    /// vault and the digest of the bytes it was opened from.
    @concurrent
    private nonisolated static func unlockFile(at url: URL, password: String) async throws
        -> (vault: Vault, digest: SHA256.Digest)
    {
        let data: Data
        do {
            data = try DatabaseFileAccess.read(url)
        } catch {
            throw FileUnreadable()
        }
        return (try Vault.unlock(data, password: password), DatabaseFileAccess.digest(of: data))
    }

    /// The file could not be read at all (moved, deleted, or its volume is gone), as
    /// opposed to being read and rejected.
    private struct FileUnreadable: Error {}

    private static func unlockProblem(for error: Error) -> UnlockProblem {
        if error is FileUnreadable {
            return UnlockProblem(
                message: "The database file could not be found or read. It may have been moved or deleted.",
                offersOpenDatabase: true)
        }
        return UnlockProblem(message: describe(error))
    }

    // MARK: Lock

    /// The one place the database is locked: ⌘L, sleep, screen lock, device lock, quit, and
    /// closing the window all call this. Dropping the vault releases the decrypted records and the data key.
    ///
    /// An open edit ends first (`endEdit()`): the field being typed in is saved, as when it
    /// loses focus, so nothing about an edit is kept across the lock.
    ///
    /// Changes that could not be written are dropped with the vault. The Mac asks before a
    /// lock the owner chose (`AppState.lockAllAfterAsking()`), so what is left here is what
    /// no one could be asked about; the next unlock says how many records lost changes
    /// (`lostChangesNotice`), and only that count is kept.
    func lock(reason: LockReason = .manual) {
        #if os(macOS)
        cancelTouchIDUnlock()
        #endif
        endEdit()
        if isUnlocked { lostChangesCount = unwrittenRecordIDs.count }
        discardUnwrittenChanges()
        lostChangesNotice = nil
        var remembered = selectionBeforeLock
        switch state {
        case .unlocked(let url, let vault):
            remembered = firstSelectedID.map { (vault.databaseID, $0) }
            stopWatching()
            fileProblem = nil
            conflictProblem = nil
            conflictRetryAfter = nil
            readOnlyReason = nil
            readOnlyFromFailedSave = false
            fileDigest = nil
            state = .locked(url)
            isOfferingTouchID = false
            isTouchIDEnabled = false
            lockNotice = reason.notice
        case .locked:
            break  // Already locked; still empty the password field and drop any attempt.
        }
        resetBrowsing()
        selectionBeforeLock = remembered
        unlockProblem = nil
        lockEpoch += 1
        refreshTouchIDUnlockAvailability()
        // Records copied from here must not outlive the unlocked database.
        appState.sessionDidLock(self)
        #if os(macOS)
        // The question was about this database, which is locked now.
        if let prompt = unwrittenChangesPrompt {
            prompt.window.sheetParent?.endSheet(prompt.window, returnCode: .abort)
        }
        #endif
    }

    /// Drops the record of changes that could not be written, because the vault that holds
    /// them is going away or the owner chose to discard them.
    func discardUnwrittenChanges() {
        unwrittenRecordIDs = []
        lastWriteFailure = nil
        failureAlertShown = false
    }

    /// Clears the search, the selection, any open edit, and the sheets that hold a typed
    /// password. A database already being created (`isCreating`) is left to finish. Called
    /// when the vault is dropped.
    private func resetBrowsing() {
        discardEdit()
        selectionBeforeNewRecord = []
        selectionBeforeLock = nil
        pendingDeletion = nil
        isShowingNewDatabaseSheet = false
        isShowingExportWarning = false
        isShowingChangePasswordSheet = false
        #if os(iOS)
        isShowingFileExporter = false
        exportFile = nil
        saveAsFile = nil
        saveAsVault = nil
        isShowingSaveAsExporter = false
        #endif
        passwordChangeProblem = nil
        retainedRecordID = nil
        selection = []
        focusHistory = []
        query = ""
        scope = .allFields
        dismissCopyNotice()
    }

    func requestSearchFocus() {
        searchFocusRequest += 1
    }

    // MARK: Touch ID

    /// Whether the Touch ID item for this database is stored (`TouchIDKeyStore`). Read at
    /// unlock, not on every menu update, because the Keychain query is not free. False
    /// while locked.
    private(set) var isTouchIDEnabled = false

    /// The window shows "Use Touch ID to unlock … next time?" with Turn On and Not Now: set after
    /// a master-password unlock of a database with no stored key, when Touch ID is
    /// available and the user has not said Not Now for this database.
    private(set) var isOfferingTouchID = false

    /// Whether the Database menu shows Use Touch ID at all: not in a build without a
    /// Keychain access group.
    var offersTouchID: Bool { TouchIDKeyStore.isEntitled }

    /// Whether Use Touch ID can be toggled now: unlocked, and either Touch ID is usable
    /// (a sensor with a fingerprint enrolled) or it is on, which can always be turned off.
    var canToggleTouchID: Bool {
        isUnlocked && (isTouchIDEnabled || TouchIDKeyStore.isAvailable)
    }

    /// Looks up whether the item is stored, for `isTouchIDEnabled`. Called after every
    /// unlock, and after a new database is made.
    private func refreshTouchIDState(for vault: Vault) {
        isTouchIDEnabled = TouchIDKeyStore.exists(databaseID: vault.databaseID)
    }

    /// After a master-password unlock: records whether the item exists and, when it does
    /// not, offers one. Read-only databases are offered it too; it stores a key, not a change
    /// to the file.
    private func considerTouchIDOffer(for vault: Vault) {
        refreshTouchIDState(for: vault)
        isOfferingTouchID =
            !isTouchIDEnabled && TouchIDKeyStore.isAvailable
            && !TouchIDDeclined.contains(vault.databaseID)
    }

    // MARK: Unlock with Touch ID

    /// Whether the unlock screen shows Unlock with Touch ID: Touch ID is usable here and an
    /// item is stored for this database. Refreshed by `refreshTouchIDUnlockAvailability()`.
    private(set) var offersTouchIDUnlock = false

    /// The lock epoch the unlock screen last prompted for by itself, so it prompts at most
    /// once per lock.
    @ObservationIgnored private var touchIDPromptedEpoch: Int?
    @ObservationIgnored private var touchIDAttemptID: UUID?
    #if os(macOS)
    /// Present this request in the unlock screen before its authentication starts.
    private(set) var embeddedTouchIDRequest: MacEmbeddedTouchIDRequest?

    /// Cancelling immediately restores password entry and prevents a late biometric
    /// answer from unlocking this session or changing a newer unlock attempt's state.
    func cancelTouchIDUnlock() {
        guard let request = embeddedTouchIDRequest else { return }
        embeddedTouchIDRequest = nil
        touchIDAttemptID = nil
        request.cancel()
        isUnlocking = false
    }
    #endif

    /// Looks up whether an item is stored (`TouchIDKeyStore.exists`, which never prompts).
    /// The unlock screen calls it when it appears and whenever the window or app comes to the
    /// front, because another window of the same database may have stored or removed the
    /// item. `lock()` calls it too.
    func refreshTouchIDUnlockAvailability() {
        let offers: Bool
        if case .locked = state, let databaseID, TouchIDKeyStore.isAvailable {
            offers = TouchIDKeyStore.exists(databaseID: databaseID)
        } else {
            offers = false
        }
        if offers != offersTouchIDUnlock { offersTouchIDUnlock = offers }
    }

    /// The unlock screen came to the front (or appeared in a window that is already in
    /// front): prompts for Touch ID by itself, at most once per lock. The view only calls it
    /// while its window is key (the scene is active, on iOS) and no password has been typed.
    /// Returns whether it started a prompt.
    @discardableResult
    func promptTouchIDAutomatically() -> Bool {
        guard touchIDPromptedEpoch != lockEpoch, !isUnlocking, case .locked = state else {
            return false
        }
        refreshTouchIDUnlockAvailability()
        // A file iCloud has not downloaded is waited for first; the screen asks again when
        // the download ends, and this prompt is not used up.
        guard offersTouchIDUnlock, !waitsForDownload() else { return false }
        touchIDPromptedEpoch = lockEpoch
        unlockWithTouchID()
        return true
    }

    /// Unlock with Touch ID: `TouchIDKeyStore.authenticate` asks for the fingerprint, the key
    /// is read with that authentication, the file is read the way a password unlock reads it,
    /// and `Vault.unlock(_:dataKey:)` opens it. Context operations stay on the main actor;
    /// file reads and decryption run in background work. Success
    /// takes the same path as a password unlock (`completeUnlock`), refreshes the Touch ID
    /// state, and offers the same authentication to the other locked databases
    /// (`AppState.shareTouchIDUnlock`), so one touch opens every window. Cancelling does
    /// nothing but leave the password field for the user. The lock epoch guard is the
    /// password unlock's.
    func unlockWithTouchID() {
        guard isOpen, case .locked(let url) = state, !isUnlocking, let databaseID,
            TouchIDKeyStore.isAvailable, !waitsForDownload()
        else { return }
        unlockProblem = nil
        isUnlocking = true
        let epoch = lockEpoch
        let attemptID = UUID()
        touchIDAttemptID = attemptID
        #if os(macOS)
        let request = MacEmbeddedTouchIDRequest()
        embeddedTouchIDRequest = request
        #else
        deviceUnlockRequested = true
        // One the user asked for counts too, or cancelling it would bring up the automatic one.
        touchIDPromptedEpoch = lockEpoch
        #endif
        Task {
            defer {
                if touchIDAttemptID == attemptID {
                    touchIDAttemptID = nil
                    #if os(macOS)
                    embeddedTouchIDRequest = nil
                    request.cancel()
                    #else
                    deviceUnlockRequested = false
                    #endif
                    isUnlocking = false
                }
            }
            let outcome: Result<TouchIDUnlocked, Error>
            do {
                #if os(macOS)
                try await request.waitUntilMounted()
                outcome = .success(try await Self.unlockFile(
                    at: url, databaseID: databaseID, authentication: request.authentication))
                #else
                outcome = .success(try await Self.unlockFile(at: url, databaseID: databaseID))
                #endif
            } catch {
                outcome = .failure(error)
            }
            #if os(iOS)
            // The answer comes while the system's prompt is still leaving. Until the app is
            // back in front, records would only be covered (`PrivacyCover`).
            await Self.waitWhileInactive()
            #endif
            guard isOpen, touchIDAttemptID == attemptID, lockEpoch == epoch,
                case .locked(let current) = state, current == url
            else {
                // Locked, cancelled or closed meanwhile: nothing may use this touch.
                if case .success(let unlocked) = outcome { unlocked.authentication.invalidate() }
                return
            }
            switch outcome {
            case .success(let unlocked):
                #if os(macOS)
                request.finish()
                #endif
                completeUnlock(url: url, unlocked: (unlocked.vault, unlocked.digest))
                refreshTouchIDState(for: unlocked.vault)
                appState.shareTouchIDUnlock(from: self, using: unlocked.authentication)
            case .failure(let error):
                unlockProblem = touchIDUnlockProblem(for: error, databaseID: databaseID)
                refreshTouchIDUnlockAvailability()
            }
        }
    }

    #if os(iOS)
    /// Returns once the app is active or in the background. It must not wait in the background:
    /// the caller may hold an open vault, which `lock()` can only drop once the session has it.
    private static func waitWhileInactive() async {
        guard UIApplication.shared.applicationState == .inactive else { return }
        let center = NotificationCenter.default
        let (changes, change) = AsyncStream.makeStream(of: Void.self)
        let observers = [
            UIApplication.didBecomeActiveNotification, UIApplication.didEnterBackgroundNotification,
        ].map { name in
            center.addObserver(forName: name, object: nil, queue: nil) { _ in change.yield() }
        }
        defer { observers.forEach(center.removeObserver) }
        for await _ in changes { return }
    }
    #endif

    /// Whether `AppState` may offer this database a Touch ID unlock that another database
    /// just did: it is locked, nothing is unlocking it, and an item is stored for it.
    var canUnlockWithSharedTouchID: Bool {
        guard case .locked = state, !isUnlocking else { return false }
        refreshTouchIDUnlockAvailability()
        return offersTouchIDUnlock
    }

    /// Unlocks with a Touch ID authentication that another database's unlock made, so the
    /// user is not asked again. The read can never prompt. If it fails for any reason (the
    /// item is gone or invalidated, the file is unreadable, the Keychain refuses), the database
    /// stays locked and says nothing: it is left as it was, and prompts by itself when its
    /// window comes to the front, as it would have without this. In particular it does not
    /// use up the once-per-lock prompt (`touchIDPromptedEpoch`), and a missing or invalid
    /// item is not deleted here, because only a real prompt's failure may say so. Returns when
    /// the attempt is over, so the caller can hand the authentication on in turn. A session
    /// whose window was closed (before the attempt, or while its file was being read) is never
    /// unlocked (`isOpen`).
    func unlockWithSharedTouchID(_ authentication: TouchIDAuthentication) async {
        guard isOpen, case .locked(let url) = state, !isUnlocking, let databaseID,
            !waitsForDownload()
        else { return }
        isUnlocking = true
        defer { isUnlocking = false }
        let epoch = lockEpoch
        let unlocked: (vault: Vault, digest: SHA256.Digest)
        do {
            unlocked = try await Self.unlockFile(
                at: url, databaseID: databaseID, using: authentication)
        } catch {
            return
        }
        // A lock while the file was being read wins, as for any unlock. So does a close: a
        // session that has left `AppState` must not end up holding a decrypted vault.
        guard isOpen, lockEpoch == epoch, case .locked(let current) = state, current == url
        else { return }
        completeUnlock(url: url, unlocked: unlocked)
        refreshTouchIDState(for: unlocked.vault)
    }

    /// What a failed Touch ID unlock says, if anything. An item that is gone or does not fit
    /// the file is deleted so the button goes away and the master password is asked for.
    private func touchIDUnlockProblem(for error: Error, databaseID: UUID) -> UnlockProblem? {
        switch error {
        case let failure as TouchIDKeyStore.Failure:
            switch failure {
            case .cancelled:
                return nil
            case .notFound:
                TouchIDKeyStore.delete(databaseID: databaseID)
                #if os(macOS)
                let reason = "Touch ID was turned off for this database because your fingerprints changed."
                #else
                let reason = "Unlocking \(DeviceUnlock.withPhrase) was turned off for this database because its stored key is gone."
                #endif
                return UnlockProblem(
                    message: "\(reason) Unlock with the master password to turn it on again.")
            case .malformed:
                TouchIDKeyStore.delete(databaseID: databaseID)
                return UnlockProblem(
                    message: "The stored key no longer fits this database. Unlock with the master password.")
            case .keychain:
                return UnlockProblem(
                    message: "\(DeviceUnlock.subject) could not be used. Unlock with the master password.")
            }
        case DatabaseFileError.dataKeyRejected:
            TouchIDKeyStore.delete(databaseID: databaseID)
            return UnlockProblem(
                message: "The stored key no longer fits this database. Unlock with the master password.")
        default:
            return Self.unlockProblem(for: error)
        }
    }

    /// What a Touch ID unlock that asked for the fingerprint brings back: the open vault, and
    /// the authentication that can open the other databases' keys too.
    private struct TouchIDUnlocked: Sendable {
        let vault: Vault
        let digest: SHA256.Digest
        let authentication: TouchIDAuthentication
    }

    /// Asks for the fingerprint, reads the key with that authentication, reads the file, and
    /// opens it with the key. Blocks, so it runs off the main actor. The key's bytes were
    /// zeroed by `TouchIDKeyStore.load`; the `SymmetricKey` it returns lives on in the vault,
    /// which is the point. If anything after the touch fails, the authentication is ended
    /// here, since nobody else has it yet.
    @concurrent
    private nonisolated static func unlockFile(
        at url: URL, databaseID: UUID, authentication prepared: TouchIDAuthentication? = nil
    ) async throws -> TouchIDUnlocked {
        // The Mac's prompt completes a sentence with the reason ("SpielPasswords is trying to
        // …"); iOS shows it as a line of its own.
        #if os(macOS)
        let reason = "unlock “\(url.lastPathComponent)”"
        #else
        let reason = "Unlock “\(url.unlockName)”"
        #endif
        let authentication = try await TouchIDKeyStore.authenticate(reason: reason, using: prepared)
        do {
            // Authentication already happened. The small Keychain lookup stays with its
            // context's actor and cannot prompt; file reads and decryption remain here.
            let key = try await authentication.loadKey(databaseID: databaseID)
            let opened = try openFile(at: url, key: key)
            return TouchIDUnlocked(
                vault: opened.vault, digest: opened.digest, authentication: authentication)
        } catch {
            await authentication.invalidate()
            throw error
        }
    }

    /// Reads the key with an authentication that already happened, and opens the file with
    /// it. The read is not allowed to prompt. Blocks, so it runs off the main actor.
    @concurrent
    private nonisolated static func unlockFile(
        at url: URL, databaseID: UUID, using authentication: TouchIDAuthentication
    ) async throws -> (vault: Vault, digest: SHA256.Digest) {
        let key = try await authentication.loadKey(databaseID: databaseID)
        return try openFile(at: url, key: key)
    }

    private nonisolated static func openFile(at url: URL, key: SymmetricKey) throws
        -> (vault: Vault, digest: SHA256.Digest)
    {
        let data: Data
        do {
            data = try DatabaseFileAccess.read(url)
        } catch {
            throw FileUnreadable()
        }
        return (try Vault.unlock(data, dataKey: key), DatabaseFileAccess.digest(of: data))
    }

    /// Use Touch ID in the offer: stores the key.
    func acceptTouchIDOffer() {
        isOfferingTouchID = false
        setTouchID(enabled: true)
    }

    /// Not Now: remembers it for this database, so the offer is not made at every unlock.
    /// The Database menu still turns Touch ID on.
    func declineTouchIDOffer() {
        isOfferingTouchID = false
        if case .unlocked(_, let vault) = state { TouchIDDeclined.insert(vault.databaseID) }
    }

    /// Database → Use Touch ID. On stores the data key (and the offer is over); off deletes
    /// the item and forgets Not Now, so the offer comes again at the next unlock. A password
    /// change needs nothing here: it rewraps the same data key, so a stored key stays valid.
    func setTouchID(enabled: Bool) {
        guard case .unlocked(let url, let vault) = state else { return }
        isOfferingTouchID = false
        if enabled {
            guard TouchIDKeyStore.isAvailable else { return }
            do {
                try TouchIDKeyStore.save(vault.dataKey, databaseID: vault.databaseID)
                TouchIDDeclined.remove(vault.databaseID)
            } catch {
                alert = AppAlert(
                    title: "Could not turn on \(DeviceUnlock.name)",
                    message: "The key for “\(url.lastPathComponent)” could not be stored in the Keychain. The master password still unlocks the database.")
            }
        } else {
            TouchIDKeyStore.delete(databaseID: vault.databaseID)
            TouchIDDeclined.remove(vault.databaseID)
        }
        refreshTouchIDState(for: vault)
    }

    // MARK: Changing the vault

    /// What `update(_:)` did with a change.
    enum UpdateOutcome {
        /// The file holds the change, confirmed by reading it back.
        case written
        /// The file could not be written. The open database holds the change anyway, as
        /// unwritten changes (`unwrittenRecordIDs`), and every later change tries the file
        /// again.
        case kept
        /// Nothing was changed: no database is unlocked, or its password is being changed.
        case notApplied

        /// The change is in the open database, written or not.
        var applied: Bool { self != .notApplied }
    }

    /// Saves a change to the open database: one read, merge, write, and confirm
    /// (`DatabaseFileAccess.save`). The file is read first, and anything written elsewhere
    /// since this session last read it is absorbed into a copy of the vault; `change` is
    /// applied to that copy; the copy is written, replacing the file in a way that keeps its
    /// permissions; and the file is read back to confirm. `change` may be applied twice, if a
    /// write from elsewhere lands in between and the save runs again, and once more on the
    /// open vault if the write fails, so it must be a pure function of the vault.
    ///
    /// A change is never lost to a failed write. When the file could not be read, absorbed,
    /// written, or confirmed, or iCloud has not downloaded it, the change is applied to the
    /// open database anyway and the result is `.kept`: the records it touched join
    /// `unwrittenRecordIDs`, and an alert says why and offers Save As… (once, until a write
    /// succeeds). The next change tries the file again with the whole vault, which merges
    /// with the file as usual; a write that succeeds empties `unwrittenRecordIDs`. A refusal
    /// for lack of permission also makes the database read-only, which ends an open edit.
    ///
    /// If the file was written and confirmed but its permissions could not be put back, the
    /// save counts as written and a warning alert says so.
    @discardableResult
    func update(_ change: (inout Vault) -> Void) -> UpdateOutcome {
        // A password change in flight will replace the vault with its own copy and write
        // that copy's file; a change made now would be lost from both.
        guard !isChangingPassword, case .unlocked(let url, let vault) = state else {
            return .notApplied
        }
        // A save is a coordinated write on the main actor, which would wait here for iCloud to
        // download an evicted file. The download starts instead, and the change is kept.
        if DatabaseFileAccess.isAwaitingDownload(url) {
            try? DatabaseFileAccess.startDownload(of: url)
            return keepUnwritten(change, reason: "iCloud has not downloaded this file yet.")
        }
        do {
            switch try DatabaseFileAccess.save(
                vault, knownDigest: fileDigest, at: url, change: change)
            {
            case .saved(let saved, let digest, let permissionsKept):
                if readOnlyFromFailedSave {
                    readOnlyFromFailedSave = false
                    readOnlyReason = nil
                }
                fileDigest = digest
                state = .unlocked(url, saved)
                noteWritten()
                if !permissionsKept { alert = Self.permissionsAlert }
                return .written
            case .unconfirmed(let kept, let digest):
                fileDigest = digest
                // The records the change touched, not those the file's own changes brought in.
                var probe = vault
                change(&probe)
                state = .unlocked(url, kept)
                noteUnwritten(
                    probe.database.idsOfChanges(since: vault.database),
                    reason: "The file was changed by something else while it was being saved, twice.")
                return .kept
            }
        } catch {
            let outcome = keepUnwritten(change, reason: Self.describe(error))
            if DatabaseFileAccess.isPermissionError(error) {
                becomeReadOnly(url: url)
                // Editing is disabled now. Ended after this save returns, so the edit that
                // made it can finish what it is doing.
                Task { if isReadOnly, isEditing { endEdit() } }
            }
            return outcome
        }
    }

    /// Applies `change` to the open vault, which the file could not take, and notes it as
    /// unwritten.
    private func keepUnwritten(_ change: (inout Vault) -> Void, reason: String) -> UpdateOutcome {
        guard case .unlocked(let url, let vault) = state else { return .notApplied }
        var kept = vault
        change(&kept)
        state = .unlocked(url, kept)
        noteUnwritten(kept.database.idsOfChanges(since: vault.database), reason: reason)
        return .kept
    }

    private func noteUnwritten(_ ids: Set<Record.ID>, reason: String) {
        unwrittenRecordIDs.formUnion(ids)
        lastWriteFailure = reason
        guard hasUnwrittenChanges, !failureAlertShown else { return }
        failureAlertShown = true
        presentAlertSoon(
            AppAlert(
                title: "Could not save “\(databaseURL.lastPathComponent)”",
                message: "\(reason) Your changes are kept in the open database. Save As writes it to a new file, which becomes the open database; other devices keep the old file until you open the new one there.",
                offersSaveAs: true),
            while: { [weak self] in self?.hasUnwrittenChanges == true })
    }

    /// Shows `alert` a moment from now, if `condition` still holds. An alert raised while the
    /// screen is changing (a failed save ends the edit, a deletion from elsewhere ends it,
    /// and both pop the record column on iOS) is dropped by the system, so it waits for the
    /// change to finish.
    private func presentAlertSoon(_ alert: AppAlert, while condition: @escaping () -> Bool) {
        let epoch = lockEpoch
        Task {
            try? await Task.sleep(for: .milliseconds(500))
            guard lockEpoch == epoch, isUnlocked, condition() else { return }
            self.alert = alert
        }
    }

    /// The file holds the whole vault: nothing is unwritten.
    private func noteWritten() {
        unwrittenRecordIDs = []
        lastWriteFailure = nil
        failureAlertShown = false
    }

    /// A save that was written and confirmed, but whose file could not get its permissions
    /// back.
    private static var permissionsAlert: AppAlert {
        AppAlert(
            title: "Saved, but the file's permissions changed",
            message: "Your change was saved, but the file's permissions could not be restored, so other accounts on this Mac may not be able to save to it. Check its permissions in Get Info.")
    }

    // MARK: Editing

    /// Edit (⌘E): opens the selected record for editing.
    func beginEditing() {
        guard canBeginEditing, let record = selectedRecord else { return }
        editNameSaveRefused = false
        recordEdit = RecordEdit(editing: record)
        editingDraft = RecordDraft(record)
    }

    /// Edit in a row's context menu: selects that row, then does what Edit (⌘E) does.
    func beginEditing(recordID: Record.ID) {
        guard !isEditing, results.contains(where: { $0.id == recordID }) else { return }
        selection = [recordID]
        beginEditing()
    }

    /// Leaves the record pane where a stack shows it apart from the list (iOS, compact
    /// width): nothing is selected, so the row can be chosen again. An open edit is left
    /// alone, and so is a record being shown only because Done just saved it past the search
    /// (`retainedRecordID`), which this ends.
    func clearSelection() {
        guard !isEditing else { return }
        clearRetainedRecord()
        selection = []
    }

    /// New Record (⌘N): clears the search so the new record will show in the list, and
    /// opens a blank record with the account name field focused. Nothing is selected while
    /// it is open. The record is not in the file until its account name is saved. Not
    /// available while another edit is open.
    func beginNewRecord() {
        guard canBeginNewRecord else { return }
        let before = selection
        query = ""
        scope = .allFields
        selection = []
        selectionBeforeNewRecord = before
        editNameSaveRefused = false
        let record = Record.newDraft(now: .now)
        recordEdit = RecordEdit(creating: record)
        editingDraft = RecordDraft(record, isNew: true)
    }

    /// What `saveEdit()` did.
    enum EditSave {
        /// The change was written, or there was nothing to write.
        case saved
        /// The account name is blank or taken; nothing was saved.
        case refused
        /// The change could not be applied (a password change is in flight); the edit stays
        /// open.
        case failed
    }

    /// Saves what the fields show that differs from what is saved: a field lost focus (Return,
    /// Tab, a click elsewhere), a login was added, removed, or moved, or Done. Only the field
    /// being typed in can differ, so this is that field's save. A blank or taken account name
    /// is not saved (`editNameProblem` says why). `attemptingName` says the save is of the
    /// account name (focus left that field, Return in it, or Done), which makes a blank name
    /// say so.
    ///
    /// It is written through `update(_:)`, so `modified` is stamped and the merge
    /// rule applies, and only the fields that changed are written, onto the record as it is
    /// in the file by then (`RecordEdit.Write`). If the record is gone, nothing is written.
    /// Afterwards the edit is compared with the record (`reconcileEdit(with:)`), so anything
    /// that came from elsewhere shows.
    @discardableResult
    func saveEdit(attemptingName: Bool = false) -> EditSave {
        guard var edit = recordEdit, let draft = editingDraft,
            case .unlocked(_, let vault) = state
        else { return .saved }
        let result = edit.save(draft.record, in: vault.database)
        if attemptingName {
            if case .refused = result { editNameSaveRefused = true } else { editNameSaveRefused = false }
        }
        switch result {
        case .refused:
            return .refused
        case .unchanged:
            return .saved
        case .write(let write):
            guard
                update({ vault in
                    guard let record = write.record(in: vault.database) else { return }
                    vault.save(record, now: .now)
                }).applied
            else { return .failed }
            recordEdit = edit
            editingDraft?.markSaved()
            registerSavedChange()
            reconcileAfterWrite()
            return .saved
        }
    }

    /// Compares the edit with the open database as it is after a write, which may have
    /// absorbed changes from elsewhere.
    private func reconcileAfterWrite() {
        if case .unlocked(_, let vault) = state { reconcileEdit(with: vault) }
    }

    /// Done (⌘S, ⌘Return): saves the field being typed in and ends the edit, selecting the
    /// record. Without an account name, or with one another record uses, nothing is saved,
    /// the edit stays open, and the pane says why. A write that fails keeps the change
    /// (`update(_:)`), and the edit ends as it does on success.
    func finishEditing() {
        guard let draft = editingDraft, let edit = recordEdit else { return }
        switch saveEdit(attemptingName: true) {
        case .refused:
            nameFocusRequest += 1
            return
        case .failed:
            return
        case .saved:
            break
        }
        // The save may have shown that the record was deleted elsewhere, which ends the edit.
        guard isEditing else { return }
        let renamed = recordEdit.map { $0.saved.accountName != edit.original.accountName } ?? false
        discardEdit()
        selectionBeforeNewRecord = []
        selection = [draft.id]
        // The search stays. If it no longer matches the saved record (a search typed during
        // the edit, or the edit itself), the record stays selected and shown anyway, even
        // if the list drops its id from `selection`. Set after `selection`, whose didSet
        // clears it when the selection gains an id.
        if results.contains(where: { $0.id == draft.id }) {
            retainedRecordID = nil
            // A new record, or a renamed one, may have landed outside the visible rows.
            if draft.isNew || renamed { revealSelectionRequest += 1 }
        } else {
            retainedRecordID = draft.id
        }
    }

    /// Cancel (⌘.): puts the record back as it was when the edit began, saved again so that it
    /// wins the merge, and ends the edit. A new record that was written is deleted, and one
    /// that never was leaves nothing. The selection goes back to what it was before New
    /// Record.
    func cancelEditing() {
        guard var edit = recordEdit, let draft = editingDraft else { return }
        // A restore or a delete acts only on a record still as the edit saved it. If the
        // record was changed elsewhere meanwhile, the edit just ends and the record stays as
        // it is; Cancel never reaches back past a change from elsewhere.
        switch edit.cancel() {
        case .nothing:
            break
        case .restore(let write):
            guard
                update({ vault in
                    guard let record = write.record(in: vault.database) else { return }
                    vault.save(record, now: .now)
                }).applied
            else { return }
        case .delete(let deletion):
            guard
                update({ vault in
                    if deletion.applies(in: vault.database) {
                        vault.delete(id: deletion.id, now: .now)
                    }
                }).applied
            else { return }
        }
        discardEdit()
        if draft.isNew {
            let before = selectionBeforeNewRecord
            selectionBeforeNewRecord = []
            if case .unlocked(_, let vault) = state {
                let stillThere = before.filter { id in
                    vault.database.records.contains { $0.id == id }
                }
                if !stillThere.isEmpty { selection = stillThere }
            }
        }
    }

    /// Puts back the saved value of the field being typed in (Escape). The edit goes on.
    func revertFocusedEditField() {
        guard let field = focusedEditField, let saved = recordEdit?.saved else { return }
        editingDraft?.restore(field, from: saved)
    }

    /// Ends an open edit without Cancel, as a lock, a window close, a quit, and (on iOS) going
    /// to the background do: the field being typed in is saved, as when it loses focus,
    /// unless its account name is blank or taken, in which case it goes back to its last
    /// saved value, and a new record that never had an acceptable name is dropped. Then edit
    /// mode ends. Does nothing with no edit open.
    func endEdit() {
        guard isEditing else { return }
        saveEdit()
        discardEdit()
        selectionBeforeNewRecord = []
    }

    /// Closes the edit and its undo history without saving anything.
    private func discardEdit() {
        clearSavedChangeHistory()
        editNameSaveRefused = false
        editingDraft = nil
        recordEdit = nil
        focusedEditField = nil
    }

    /// A change from elsewhere was absorbed into `vault`: the record being edited is
    /// compared with the file's, and a changed one shows in every field except the one being
    /// typed in (`RecordEdit.absorb(_:)`); a deleted one ends the edit with an alert.
    private func reconcileEdit(with vault: Vault) {
        guard var edit = recordEdit, editingDraft != nil else { return }
        let current = vault.database.records.first { $0.id == edit.id }
        switch edit.absorb(current) {
        case .unaffected:
            break
        case .changed(let record):
            recordEdit = edit
            clearSavedChangeHistory()
            editingDraft?.apply(record, keeping: focusedEditField)
            editingDraft?.markSaved()
        case .deleted:
            let name = editingDraft?.accountName ?? ""
            discardEdit()
            selectionBeforeNewRecord = []
            presentAlertSoon(
                AppAlert(
                    title: name.isEmpty ? "The record was deleted" : "“\(name)” was deleted",
                    message: "It was deleted elsewhere, so the edit has ended."),
                while: { true })
        }
    }

    // MARK: Undo and redo of saved changes

    /// The undo manager that holds the edit's history: the window's on the Mac, so the Edit
    /// menu's Undo and Redo reach it, and the scene's on iOS, which the system's undo
    /// gestures use.
    private var historyUndoManager: UndoManager? {
        #if os(macOS)
        window?.undoManager ?? environmentUndoManager
        #else
        environmentUndoManager
        #endif
    }

    private enum HistoryStep {
        case undo, redo
    }

    /// Registers the change just saved as one undo step. The history itself is
    /// `RecordEdit`'s: each registered action asks it for the step, so while a text field is
    /// being typed in, the field's own typing is undone first, as in any text field.
    private func registerSavedChange() {
        guard let manager = historyUndoManager else { return }
        manager.registerUndo(withTarget: self) { session in
            MainActor.assumeIsolated { session.step(.undo) }
        }
        manager.setActionName("Change")
    }

    /// Removes this session's steps from the undo manager: the edit has ended, or a change
    /// from elsewhere cleared its history.
    private func clearSavedChangeHistory() {
        historyUndoManager?.removeAllActions(withTarget: self)
    }

    /// Undoes or redoes one saved change: the record goes back to what was saved before (or
    /// after), is written like any change, and the fields show it. The opposite step is
    /// registered, which the undo manager files under redo while it is undoing and under
    /// undo while it is redoing.
    private func step(_ step: HistoryStep) {
        guard var edit = recordEdit, case .unlocked(_, let vault) = state else { return }
        let result =
            switch step {
            case .undo: edit.undo(in: vault.database)
            case .redo: edit.redo(in: vault.database)
            }
        guard case .write(let write) = result else { return }
        // Written only if the record is still as the edit saved it. If it was changed or
        // deleted elsewhere meanwhile (even inside this very save), nothing is written and
        // the edit takes the record as it is (`reconcileEdit(with:)`), which clears the
        // history: an undo or redo never reaches back past a change from elsewhere.
        var wrote = false
        guard
            update({ vault in
                wrote = false
                guard let record = write.record(in: vault.database) else { return }
                vault.save(record, now: .now)
                wrote = true
            }).applied
        else { return }
        if wrote {
            recordEdit = edit
            editingDraft?.apply(write.record, keeping: nil)
            editingDraft?.markSaved()
            if let manager = historyUndoManager {
                let opposite: HistoryStep = step == .undo ? .redo : .undo
                manager.registerUndo(withTarget: self) { session in
                    MainActor.assumeIsolated { session.step(opposite) }
                }
                manager.setActionName("Change")
            }
        }
        reconcileAfterWrite()
    }

    // MARK: Copies from other databases

    /// A short note that copies created duplicate names ("2 duplicate records were
    /// created."), shown as a banner in the detail pane until dismissed, replaced by the
    /// next one, or after a few seconds. Only `insertCopies(_:)` sets it: a sync or a
    /// refresh from disk never does, since the shaded rows say enough there.
    private(set) var copyNotice: String?
    @ObservationIgnored private var copyNoticeTask: Task<Void, Never>?

    func dismissCopyNotice() {
        copyNoticeTask?.cancel()
        copyNoticeTask = nil
        if copyNotice != nil { copyNotice = nil }
    }

    private func showCopyNotice(_ text: String) {
        copyNoticeTask?.cancel()
        copyNotice = text
        copyNoticeTask = Task {
            try? await Task.sleep(for: .seconds(8))
            if !Task.isCancelled { copyNotice = nil }
        }
    }

    /// Whether copies of records from another database may be inserted now: an unlocked,
    /// writable database with no edit, new record, sheet, password change, or deletion
    /// question in the way.
    var canInsertCopies: Bool {
        isUnlocked && !isEditing && !isCreating && !isChangingPassword && !isShowingDialog
            && !isReadOnly && pendingDeletion == nil
    }

    /// Inserts copies of `records` (a drop or paste from another database) in one safe save
    /// (`update`), then selects and reveals them. The search is cleared first if it would
    /// hide any of them. If the copies leave more duplicate names than the vault had before,
    /// a notice says how many more. Returns the new records' ids in the order of `records`,
    /// or nil when nothing was inserted: the guards (`canInsertCopies`) refuse or `records` is
    /// empty. A write that fails keeps the copies in the open database (`update(_:)`).
    @discardableResult
    func insertCopies(_ records: [Record]) -> [Record.ID]? {
        guard canInsertCopies, !records.isEmpty else { return nil }
        // Counted inside the change, on the vault as the save sees it (after anything
        // another account wrote in the meantime), so a merge never counts as growth. The
        // change may run twice; the last run's values are the ones saved.
        var newIDs: [Record.ID] = []
        var growth = 0
        guard update({ vault in
            let before = vault.duplicateRecordIDs.count
            newIDs = vault.insertCopies(of: records, now: .now)
            growth = vault.duplicateRecordIDs.count - before
        }).applied, !newIDs.isEmpty else { return nil }
        if growth > 0 {
            showCopyNotice(
                growth == 1
                    ? "1 duplicate record was created."
                    : "\(growth) duplicate records were created.")
        }
        let shown = Set(results.map(\.id))
        if !newIDs.allSatisfy(shown.contains) {
            query = ""
            scope = .allFields
        }
        selection = Set(newIDs)
        revealSelectionRequest += 1
        return newIDs
    }

    // MARK: Moving records between databases

    /// The live records with these ids, in the order given. An id no longer in the vault
    /// (deleted or merged away since the drag or copy began) is skipped. Looked up in the
    /// whole vault, not `results`, so a search in this window does not matter. Empty while
    /// locked.
    func records(withIDs ids: [Record.ID]) -> [Record] {
        guard case .unlocked(_, let vault) = state else { return [] }
        let byID = Dictionary(
            vault.database.records.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return ids.compactMap { byID[$0] }
    }

    /// Copy (⌘C) puts the selected records on the record clipboard.
    var canCopyRecords: Bool {
        isUnlocked && !isEditing && !selectedRecords.isEmpty
    }

    /// Whether this database may give up records to a move: the originals are deleted from
    /// here only after another database has saved the copies, and that delete needs the same
    /// room as Delete Record, without a selection.
    var canDeleteMovedRecords: Bool {
        isUnlocked && !isEditing && !isCreating && !isChangingPassword && !isShowingDialog
            && !isReadOnly && pendingDeletion == nil
    }

    /// The ids and this window's id for a drag started on `recordID`: the whole selection
    /// when the row is part of it, else that row alone. Ids only; nothing secret.
    func dragPayload(for recordID: Record.ID) -> RecordTransfer {
        let selected = selectedRecords.map(\.id)
        return RecordTransfer(
            sourceID: id, recordIDs: selected.contains(recordID) ? selected : [recordID])
    }

    /// A drop of records from another window on this one, or a paste. A plain one inserts
    /// copies; with `move`, the originals are then deleted from their window.
    @discardableResult
    func receive(_ transfer: RecordTransfer, move: Bool) -> Bool {
        appState.receive(transfer, into: self, move: move)
    }

    /// Copy (⌘C) in the list: the selected records go on the app's record clipboard.
    func copyRecordsToClipboard() {
        guard canCopyRecords else { return }
        appState.setRecordClipboard(
            RecordTransfer(sourceID: id, recordIDs: selectedRecords.map(\.id)))
    }

    /// Copy in a row's menu (iOS): the records the menu was opened on go on the record
    /// clipboard, in the order given, whether or not they are selected.
    func copyRecordsToClipboard(recordIDs: [Record.ID]) {
        guard isUnlocked, !isEditing, !recordIDs.isEmpty else { return }
        appState.setRecordClipboard(RecordTransfer(sourceID: id, recordIDs: recordIDs))
    }

    /// Paste (⌘V) in the list: inserts copies of the records on the record clipboard.
    @discardableResult
    func pasteRecordsFromClipboard() -> Bool {
        guard let clipboard = appState.recordClipboard else { return false }
        return receive(clipboard, move: false)
    }

    /// Whether Paste (⌘V) in the list would insert something.
    var canPasteRecords: Bool {
        canInsertCopies && appState.recordClipboardHasRecords
    }

    // MARK: Delete

    /// Delete Record (⌘⌫): asks first, about every selected record that is in the list. The
    /// confirmation is `pendingDeletion`.
    func requestDelete() {
        guard canDeleteRecord else { return }
        pendingDeletion = selectedRecords
    }

    /// Delete… in a row's context menu: selects the rows the menu was opened on (those of
    /// them that are in the list), then does what Delete Record (⌘⌫) does, which is to ask
    /// first. With `selecting` false the rows are asked about without being selected, so a
    /// stack of columns (iOS, compact width) stays on the list instead of opening the record.
    func requestDelete(recordIDs: Set<Record.ID>, selecting: Bool = true) {
        guard !isEditing, !isReadOnly else { return }
        let visible = Set(results.map(\.id)).intersection(recordIDs)
        guard !visible.isEmpty else { return }
        if selecting {
            selection = visible
            requestDelete()
        } else if canAskToDelete {
            pendingDeletion = results.filter { visible.contains($0.id) }
        }
    }

    /// Writes a tombstone for each record, in one change so the file is written once, and
    /// selects the record that followed the last deleted one in the list, or else the one
    /// before the first deleted one, or nothing. A write that fails keeps the deletion in the
    /// open database (`update(_:)`). Returns whether they were deleted.
    @discardableResult
    func confirmDelete(_ records: [Record]) -> Bool {
        pendingDeletion = nil
        guard case .unlocked(_, let vault) = state else { return false }
        let doomed = Set(records.map(\.id)).filter { id in
            vault.database.records.contains { $0.id == id }
        }
        guard !doomed.isEmpty else { return false }
        // Section order, as the list shows it (`listOrder`).
        let order = listOrder
        let positions = order.indices.filter { doomed.contains(order[$0]) }
        var next: Record.ID?
        if let first = positions.first, let last = positions.last {
            if order.indices.contains(last + 1) {
                next = order[last + 1]
            } else if first > 0 {
                next = order[first - 1]
            }
        }
        guard update({ $0.delete(ids: doomed, now: .now) }).applied else { return false }
        if let retained = retainedRecordID, doomed.contains(retained) { retainedRecordID = nil }
        selection = next.map { [$0] } ?? []
        if next != nil { revealSelectionRequest += 1 }
        return true
    }

    // MARK: Export

    /// The name the export file is offered under.
    static let exportFileName = "SpielPasswords Export.json"

    /// File → Export… asks first, because the file will hold every password unencrypted.
    /// The save panel (the system's file exporter on iOS) comes only after the user agrees.
    /// Not available while editing.
    func beginExport() {
        guard canExportOrChangePassword else { return }
        isShowingExportWarning = true
    }

    // MARK: Change master password

    /// Database → Change Master Password…: opens the sheet. Not available while editing.
    func beginChangePassword() {
        guard canChangePassword else { return }
        passwordChangeProblem = nil
        isShowingChangePasswordSheet = true
    }

    /// Typing in the sheet clears the last error.
    func clearPasswordChangeProblem() {
        passwordChangeProblem = nil
    }

    /// Changes the master password. `new` was already checked by `NewMasterPassword`.
    ///
    /// The new header must be made from the newest content, because absorbing a file whose
    /// header differs adopts that header and would undo the change. So a round is:
    /// 1. Read the file and absorb it into a copy of the vault if it changed since this
    ///    session last read it (`DatabaseFileAccess.absorbFromDisk`). An error stops here
    ///    with the file and the vault untouched.
    /// 2. Off the main actor, on that copy: check `current` against its header (a wrong one
    ///    changes nothing), derive the new key, rewrap, seal the file bytes, then open those
    ///    bytes with `new` and compare them with the copy. Any failure stops with the file
    ///    and the vault untouched.
    /// 3. Back on the main actor: drop the result if the database was locked or changed
    ///    meanwhile (the file is untouched).
    /// 4. In one coordinated operation, write the file only if it still has the bytes step 1
    ///    read, and read it back to confirm (`DatabaseFileAccess.replaceIfUnchanged`). If it
    ///    changed, or the read-back does not match, start again at step 1, up to three
    ///    rounds, then give up with the file untouched or unconfirmed and the alert saying
    ///    so. If the write fails, the file is unchanged, the vault keeps the old password,
    ///    and the alert says so.
    /// 5. Only after a confirmed write, the vault in `state` becomes the changed copy, and
    ///    the remembered digest that of the file.
    ///
    /// Steps 4 and 5 run with no suspension between them, so nothing can lock or edit in
    /// between.
    func changePassword(current: String, new: String) {
        guard case .unlocked(let url, _) = state, !isChangingPassword else { return }
        guard !current.isEmpty else {
            passwordChangeProblem = PasswordChangeProblem(
                message: "Enter your current master password.", isCurrentPassword: true)
            return
        }
        passwordChangeProblem = nil
        isChangingPassword = true
        let epoch = lockEpoch
        Task {
            defer { isChangingPassword = false }
            await runPasswordChange(url: url, epoch: epoch, current: current, new: new)
        }
    }

    private func runPasswordChange(
        url: URL, epoch: Int, current: String, new: String
    ) async {
        for _ in 0..<3 {
            // A lock while the key was being derived discards the result. Nothing was
            // written.
            guard lockEpoch == epoch, case .unlocked(let liveURL, let live) = state,
                liveURL == url
            else {
                isShowingChangePasswordSheet = false
                return
            }
            let base: (vault: Vault, digest: SHA256.Digest)
            do {
                base = try DatabaseFileAccess.absorbFromDisk(
                    live, knownDigest: fileDigest, at: url)
            } catch {
                passwordChangeProblem = PasswordChangeProblem(message: Self.describe(error))
                return
            }
            let changed: (vault: Vault, data: Data)
            do {
                changed = try await Self.rewrap(base.vault, current: current, new: new)
            } catch {
                guard lockEpoch == epoch, case .unlocked(let liveURL, _) = state, liveURL == url
                else {
                    isShowingChangePasswordSheet = false
                    return
                }
                passwordChangeProblem = (error as? DatabaseFileError) == .wrongPassword
                    ? PasswordChangeProblem(
                        message: "The current password is wrong.", isCurrentPassword: true)
                    : PasswordChangeProblem(message: Self.describe(error))
                return
            }
            guard lockEpoch == epoch, case .unlocked(let liveURL, let now) = state,
                liveURL == url, now.databaseID == live.databaseID
            else {
                isShowingChangePasswordSheet = false
                return
            }
            // The vault cannot be edited while this runs, so this holds unless something
            // unforeseen changed it; then the copy is stale and must not overwrite the file.
            guard now.database == live.database else {
                isShowingChangePasswordSheet = false
                alert = AppAlert(
                    title: "The master password was not changed",
                    message: "The database changed while the password was being changed. Try again.")
                return
            }
            do {
                switch try DatabaseFileAccess.replaceIfUnchanged(
                    changed.data, at: url, expecting: base.digest)
                {
                case .written(let digest, let permissionsKept):
                    fileDigest = digest
                    state = .unlocked(url, changed.vault)
                    noteWritten()
                    isShowingChangePasswordSheet = false
                    if !permissionsKept { alert = Self.permissionsAlert }
                    return
                case .fileChanged:
                    continue  // Written elsewhere meanwhile: absorb that, and rewrap again.
                }
            } catch {
                // The write replaces the file whole, so it still has the old password.
                if DatabaseFileAccess.isPermissionError(error) { becomeReadOnly(url: url) }
                isShowingChangePasswordSheet = false
                alert = AppAlert(
                    title: "Could not save “\(url.lastPathComponent)”",
                    message: "\(Self.describe(error)) The master password was not changed.")
                return
            }
        }
        isShowingChangePasswordSheet = false
        alert = AppAlert(
            title: "The master password was not changed",
            message: "The database file kept changing while the password was being changed. Try again.")
    }

    /// Verifying and rederiving the key, calibrating, and the proof below each take about
    /// half a second or more, so this runs off the main actor, on a copy.
    ///
    /// The proof opens the bytes about to be written with the new password: a file that
    /// would not open, or would hold different content, is never written.
    @concurrent
    private nonisolated static func rewrap(_ vault: Vault, current: String, new: String)
        async throws -> (vault: Vault, data: Data)
    {
        var copy = vault
        try copy.changePassword(current: current, new: new)
        let data = try copy.fileData()
        let proof = try Vault.unlock(data, password: new)
        guard proof.databaseID == vault.databaseID, proof.database == vault.database else {
            throw PasswordChangeUnverified()
        }
        return (copy, data)
    }

    private struct PasswordChangeUnverified: LocalizedError {
        var errorDescription: String? {
            "The changed file could not be verified, so the master password was not changed."
        }
    }

    // MARK: Changes made elsewhere

    /// Reads the file and absorbs what another account or device wrote since this session
    /// last read or wrote it (`DESIGN.md` → Sync and conflicts). The one entry point for the
    /// three things that notice a change: the file presenter, the app becoming active, and
    /// the poll of the file's modification date.
    ///
    /// - Only while unlocked, and not during a password change (which absorbs for itself).
    ///   One refresh runs at a time; a request made meanwhile runs once more afterwards.
    /// - The coordinated read runs off the main actor. If the session changed in between (a
    ///   save, a move, a lock), the result is stale and dropped, and the file is read again.
    ///   A save is synchronous on the main actor, so it never overlaps the apply step.
    /// - A file whose digest is the one already absorbed (our own save, say) changes
    ///   nothing. Otherwise the merged vault replaces the open one: `results` refresh, and
    ///   the query, scope, selection, focus, and retained record stay, minus records that
    ///   no longer exist. A change to the record being edited shows in the edit pane
    ///   (`reconcileEdit(with:)`).
    /// - A missing, unreadable, damaged, or different file leaves the vault as it was and
    ///   sets `fileProblem`; the next good read clears it.
    func refreshFromDisk() {
        guard case .unlocked(let url, let vault) = state, !isChangingPassword else { return }
        recheckWritability()
        guard !isRefreshing else {
            refreshQueued = true
            return
        }
        isRefreshing = true
        let epoch = lockEpoch
        let revision = stateRevision
        let known = fileDigest
        Task {
            let outcome: Result<(vault: Vault, digest: SHA256.Digest), Error>
            do {
                outcome = .success(try await Self.readAndAbsorb(vault, known: known, at: url))
            } catch {
                outcome = .failure(error)
            }
            isRefreshing = false
            let again = refreshQueued
            refreshQueued = false
            guard lockEpoch == epoch, !isChangingPassword else { return }
            guard stateRevision == revision else {
                refreshFromDisk()  // Something changed the session meanwhile: look again.
                return
            }
            applyRefresh(outcome, url: url)
            checkConflicts()
            if again { refreshFromDisk() }
        }
    }

    @concurrent
    private nonisolated static func readAndAbsorb(
        _ vault: Vault, known: SHA256.Digest?, at url: URL
    ) async throws -> (vault: Vault, digest: SHA256.Digest) {
        try DatabaseFileAccess.absorbFromDisk(vault, knownDigest: known, at: url)
    }

    private func applyRefresh(
        _ outcome: Result<(vault: Vault, digest: SHA256.Digest), Error>, url: URL
    ) {
        switch outcome {
        case .failure(let error):
            // A file iCloud has not downloaded is on its way, not missing.
            fileProblem =
                DatabaseFileAccess.isAwaitingDownload(url)
                ? .unreadable("iCloud has not finished downloading it.")
                : Self.fileProblem(for: error)
        case .success(let fresh):
            fileProblem = nil
            guard fresh.digest != fileDigest else { return }
            fileDigest = fresh.digest
            state = .unlocked(url, fresh.vault)
            reconcileEdit(with: fresh.vault)
            dropVanishedRecords(from: fresh.vault)
        }
    }

    /// Forgets selected and retained records that were deleted elsewhere. The selection is
    /// left alone while an edit is open, which Done and Cancel settle.
    private func dropVanishedRecords(from vault: Vault) {
        let live = Set(vault.database.records.map(\.id))
        if let retained = retainedRecordID, !live.contains(retained) { retainedRecordID = nil }
        if !isEditing {
            let kept = selection.intersection(live)
            if kept != selection { selection = kept }
        }
    }

    private static func fileProblem(for error: Error) -> FileProblem {
        switch error as? DatabaseFileError {
        case .notADatabase, .corrupted: return .damaged
        case .unsupportedVersion, .unsupportedKDF: return .newerVersion
        case .differentDatabase, .dataKeyRejected: return .differentDatabase
        case .wrongPassword, nil: break
        }
        let code = (error as? CocoaError)?.code
        if code == .fileReadNoSuchFile || code == .fileNoSuchFile { return .missing }
        return .unreadable(error.localizedDescription)
    }

    // MARK: iCloud conflict versions

    /// Merges the conflicting versions iCloud holds of the file (`NSFileVersion`) into the
    /// open database, saves the result, and marks them resolved. Runs at unlock, at the end
    /// of every `refreshFromDisk()`, and when the presenter hears of a version gained or
    /// resolved. (For a file that is not in iCloud there are none.)
    ///
    /// - Only while unlocked, writable, not changing the password, and with a file that reads
    ///   fine; a read-only account leaves the conflicts for one that can write.
    /// - Each version is read and trial-merged off the main actor
    ///   (`DatabaseFileAccess.scanConflicts`). One that cannot be read or merged is skipped,
    ///   left unresolved, and reported in `conflictProblem`.
    /// - If any merged, one save through `update` (read, merge, write, confirm) absorbs them
    ///   all into the vault it makes. Only after that save is confirmed are exactly those
    ///   versions marked resolved, and the other versions removed only if none was skipped
    ///   (`DatabaseFileAccess.resolveConflicts`). A failed save resolves nothing.
    private func checkConflicts() {
        guard case .unlocked(let url, let vault) = state, !isChangingPassword, !isReadOnly,
            fileProblem == nil
        else { return }
        if let retry = conflictRetryAfter, retry > .now { return }
        guard !isCheckingConflicts else {
            conflictCheckQueued = true
            return
        }
        isCheckingConflicts = true
        let epoch = lockEpoch
        let revision = stateRevision
        Task {
            let scan = await Self.scanConflicts(vault, at: url)
            isCheckingConflicts = false
            let again = conflictCheckQueued
            conflictCheckQueued = false
            guard lockEpoch == epoch, isUnlocked, databaseURL == url, !isChangingPassword,
                !isReadOnly
            else { return }
            guard stateRevision == revision else {
                checkConflicts()  // The vault changed meanwhile: look again.
                return
            }
            applyConflictScan(scan, url: url)
            if again { checkConflicts() }
        }
    }

    @concurrent
    private nonisolated static func scanConflicts(_ vault: Vault, at url: URL) async
        -> DatabaseFileAccess.ConflictScan
    {
        DatabaseFileAccess.scanConflicts(vault, at: url)
    }

    private func applyConflictScan(_ scan: DatabaseFileAccess.ConflictScan, url: URL) {
        var reasons: [String] = []
        for reason in scan.failures where !reasons.contains(reason) { reasons.append(reason) }
        if reasons.isEmpty {
            if conflictProblem != nil { conflictProblem = nil }
        } else {
            let list = reasons.joined(separator: "; ")
            let message =
                scan.failures.count == 1
                ? "A conflicting copy of this database could not be merged: \(list). It is kept by iCloud."
                : "\(scan.failures.count) conflicting copies of this database could not be merged: \(list). They are kept by iCloud."
            if conflictProblem != message { conflictProblem = message }
        }
        guard !scan.absorbable.isEmpty else { return }

        let versions = scan.absorbable.map(\.data)
        var absorbedCount = 0
        let outcome = update { vault in
            // May run twice (`DatabaseFileAccess.save`), so it starts the count again.
            absorbedCount = 0
            // A conflict version may predate a password change elsewhere, so its header is
            // not adopted: the file's own header, which the save absorbed, is kept.
            for data in versions where (try? vault.absorb(fileData: data, adoptingHeader: false)) != nil {
                absorbedCount += 1
            }
        }
        // The merged versions may have changed the record being edited.
        if outcome.applied, case .unlocked(_, let merged) = state { reconcileEdit(with: merged) }
        // The versions are marked resolved only once the file holds their merge. A merge that
        // could not be written stays in the open database, and iCloud keeps the versions.
        guard outcome == .written, absorbedCount == versions.count else {
            conflictRetryAfter = Date.now.addingTimeInterval(60)
            return
        }
        conflictRetryAfter = nil
        if case .unlocked(_, let merged) = state { dropVanishedRecords(from: merged) }

        let absorbed = Set(scan.absorbable.map(\.url))
        let epoch = lockEpoch
        Task {
            do {
                try await Self.resolveConflicts(absorbed: absorbed, at: url)
            } catch {
                // The merge is saved, so nothing is lost. The versions were marked resolved
                // first; what failed is removing the other versions.
                guard lockEpoch == epoch, isUnlocked else { return }
                alert = AppAlert(
                    title: "Could not clear the conflicting copies of “\(url.lastPathComponent)”",
                    message: "Their records were merged and saved, but the old versions could not be removed. \(Self.describe(error))")
            }
        }
    }

    @concurrent
    private nonisolated static func resolveConflicts(absorbed: Set<URL>, at url: URL) async throws {
        try DatabaseFileAccess.resolveConflicts(absorbed: absorbed, at: url)
    }

    /// Starts the presenter and the poll for the open file. Called whenever a session
    /// becomes unlocked; `stopWatching()` undoes it on lock and close.
    ///
    /// On iOS nothing starts while the app is in the background (`suspendWatching()`);
    /// `resumeWatching()` starts it when the app returns.
    private func beginWatching() {
        guard case .unlocked(let url, _) = state else { return }
        #if os(iOS)
        guard !appState.isWatchingSuspended else { return }
        #endif
        stopWatching()
        let presenter = DatabaseFilePresenter(url: url) { [weak self] event in
            Task { @MainActor in self?.handle(event) }
        }
        NSFileCoordinator.addFilePresenter(presenter)
        filePresenter = presenter
        lastSignature = FileSignature.current(of: url)
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard !Task.isCancelled, let self else { return }
                await self.pollFile()
            }
        }
    }

    private func stopWatching() {
        if let filePresenter { NSFileCoordinator.removeFilePresenter(filePresenter) }
        filePresenter = nil
        pollTask?.cancel()
        pollTask = nil
        lastSignature = nil
    }

    #if os(iOS)
    /// The app went to the background: removes the presenter and ends the poll, which iOS
    /// requires of a suspended app (another process's coordinated write waits for a presenter
    /// that is no longer running). The vault stays open; `resumeWatching()` catches up.
    func suspendWatching() {
        stopWatching()
    }

    /// The app is back in front: starts the presenter and the poll again, then looks at the
    /// file as the Mac does when its app becomes active, so what another device wrote while
    /// the app was away is merged now (and any conflict versions with it, at the end of the
    /// refresh). Only while unlocked.
    func resumeWatching() {
        guard isUnlocked else { return }
        beginWatching()
        refreshFromDisk()
    }
    #endif

    private func handle(_ event: DatabaseFilePresenter.Event) {
        guard isUnlocked else { return }
        #if os(iOS)
        // An event queued before the presenter was removed arrives after it.
        guard !appState.isWatchingSuspended else { return }
        #endif
        switch event {
        case .changed:
            refreshFromDisk()
        case .conflictsChanged:
            checkConflicts()
        case .deleted:
            // An eviction is not a deletion; a presenter makes the system refuse it, but an
            // item iCloud is about to give back as a placeholder must not read as gone.
            if !DatabaseFileAccess.isAwaitingDownload(databaseURL) { fileProblem = .missing }
        case .moved(let newURL):
            adoptMovedFile(at: newURL)
        }
    }

    /// The file was moved or renamed (or a folder above it): the session follows it, so
    /// saving, the window's title, and the remembered open databases use the new place.
    private func adoptMovedFile(at newURL: URL) {
        guard case .unlocked(let old, let vault) = state,
            old.standardizedFileURL != newURL.standardizedFileURL
        else { return }
        if newURL.startAccessingSecurityScopedResource() {
            scopedURL?.stopAccessingSecurityScopedResource()
            scopedURL = newURL
        }
        state = .unlocked(newURL, vault)
        lastSignature = FileSignature.current(of: newURL)
        appState.sessionFileMoved()
        refreshFromDisk()
    }

    /// The five-second check: only `stat`, off the main actor, and a read of the file only
    /// if what it says changed since the last look. Catches what the presenter is not told,
    /// such as another account's save.
    private func pollFile() async {
        guard case .unlocked(let url, _) = state else { return }
        #if os(iOS)
        guard !appState.isWatchingSuspended else { return }
        #endif
        let epoch = lockEpoch
        let look = await Self.look(at: url)
        guard lockEpoch == epoch, isUnlocked, databaseURL == url else { return }
        // Permissions can change without the file's modification date doing so.
        recheckWritability()
        // A file iCloud has not downloaded cannot be `stat`ed (or has no news to read): the
        // download is started, and the last signature kept, so the file is read again only
        // if it differs once it is here.
        guard !look.isAwaitingDownload else { return }
        let signature = look.signature
        guard signature != lastSignature else { return }
        lastSignature = signature
        refreshFromDisk()
    }

    /// The file's signature and whether it is an iCloud placeholder (and, if it is, starts
    /// the download). The placeholder is only asked about when `stat` finds nothing.
    @concurrent
    private nonisolated static func look(at url: URL) async
        -> (signature: FileSignature?, isAwaitingDownload: Bool)
    {
        let signature = FileSignature.current(of: url)
        guard signature == nil, DatabaseFileAccess.isAwaitingDownload(url) else {
            return (signature, false)
        }
        try? DatabaseFileAccess.startDownload(of: url)
        return (nil, true)
    }

    // MARK: Files iCloud has not downloaded

    /// For an unlock: whether the file is an iCloud placeholder, so the unlock must wait.
    /// A read would wait for the download on a background thread, with nothing on the
    /// screen to say so. Starts the wait (`prepareFile(refusingOtherFiles:)`), which shows
    /// "Downloading from iCloud…" and keeps the unlock buttons off until the file is here.
    private func waitsForDownload() -> Bool {
        if !isDownloading, DatabaseFileAccess.isAwaitingDownload(databaseURL) {
            prepareFile(refusingOtherFiles: false)
        }
        return isDownloading
    }

    /// Makes the locked database's file ready for the unlock screen without reading it on
    /// the main actor:
    /// - A file iCloud has not downloaded gets its download started, and `isDownloading` is
    ///   true until it is here (checked every second). A download that fails says so in the
    ///   unlock screen's message; Unlock tries again.
    /// - A session without a `databaseID` (the file could not be read to get it) then reads
    ///   the header off the main actor and learns it, so Touch ID and the copy check work.
    ///   If the header cannot be read, `AppState` is told when `refusingOtherFiles` (the
    ///   database was opened by hand and must be refused if it is not one); otherwise the
    ///   unlock reports the problem.
    /// Does nothing if there is nothing to wait for or one is already running.
    func prepareFile(refusingOtherFiles: Bool) {
        guard !isClosed, filePreparation == nil, case .locked(let url) = state,
            databaseID == nil || DatabaseFileAccess.isAwaitingDownload(url)
        else { return }
        filePreparation = Task { [weak self] in
            await self?.runFilePreparation(url: url, refusingOtherFiles: refusingOtherFiles)
        }
    }

    private func runFilePreparation(url: URL, refusingOtherFiles: Bool) async {
        defer {
            isDownloading = false
            filePreparation = nil
        }
        if DatabaseFileAccess.isAwaitingDownload(url) {
            isDownloading = true
            unlockProblem = nil
            do {
                try DatabaseFileAccess.startDownload(of: url)
                while DatabaseFileAccess.isAwaitingDownload(url) {
                    try await Task.sleep(for: .seconds(1))
                    if let error = DatabaseFileAccess.downloadError(of: url) { throw error }
                }
            } catch is CancellationError {
                return
            } catch {
                unlockProblem = UnlockProblem(
                    message: "iCloud could not download “\(url.lastPathComponent)”: \(error.localizedDescription)")
                return
            }
            isDownloading = false
        }
        guard databaseID == nil else { return }
        let outcome: Result<UUID, Error>
        do {
            outcome = .success(try await Self.readDatabaseID(at: url))
        } catch {
            outcome = .failure(error)
        }
        guard !isClosed, !Task.isCancelled else { return }
        switch outcome {
        case .success(let id):
            databaseID = id
            refreshTouchIDUnlockAvailability()
            if refusingOtherFiles { appState.sessionIdentified(self) }
        case .failure(let error):
            if refusingOtherFiles { appState.sessionRefused(self, error: error) }
        }
    }

    /// The header read of `checkFile()`, off the main actor.
    @concurrent
    private nonisolated static func readDatabaseID(at url: URL) async throws -> UUID {
        try Vault.databaseID(ofFile: try DatabaseFileAccess.read(url))
    }

    // MARK: Read-only

    /// Looks at the permissions again (`DatabaseFileAccess.writability(of:)`; `access` and
    /// `stat` only) and updates `readOnlyReason`. Does nothing while `readOnlyFromFailedSave`:
    /// a real failure outranks the check, which cannot see the folder.
    private func recheckWritability() {
        guard case .unlocked(let url, _) = state, !readOnlyFromFailedSave else { return }
        let reason: String?
        switch DatabaseFileAccess.writability(of: url) {
        case .writable: reason = nil
        case .notWritable(let why): reason = why.message
        }
        if readOnlyReason != reason { readOnlyReason = reason }
    }

    /// A save failed for lack of permission: the session is read-only until it is locked
    /// (and so also until reopened) or a save goes through. The reason is the check's if it
    /// finds one; else the file is writable and the folder is what refused it.
    private func becomeReadOnly(url: URL) {
        readOnlyFromFailedSave = true
        switch DatabaseFileAccess.writability(of: url) {
        case .notWritable(let why): readOnlyReason = why.message
        case .writable: readOnlyReason = DatabaseFileAccess.NotWritableReason.folder.message
        }
    }

    // MARK: Closing

    /// Whether the window may close. The close locks the database, which ends an open edit
    /// (`lock(reason:)`). On the Mac the close first asks about changes that could not be
    /// written (`resolveUnwrittenChanges(completion:)`). Called from the window's close
    /// request, before the window goes.
    func canClose() -> Bool {
        lock()
        return !isUnlocked
    }

    /// The window has closed: locks the database (ending an open edit), gives back access to
    /// the file, and leaves `AppState`. Safe to call again.
    func close() {
        guard !isClosed else { return }
        isClosed = true
        filePreparation?.cancel()
        lock(reason: .quit)
        releaseAccess()
        appState.remove(self)
    }

    private(set) var isClosed = false

    /// Whether the window is still open: `close()` has not run and `AppState` still lists the
    /// session. Work that finishes after the window is gone checks it, so a closed session
    /// never unlocks.
    var isOpen: Bool {
        !isClosed && appState.sessions.contains { $0 === self }
    }

    // MARK: New

    func beginNewDatabase() {
        guard canBeginNewDatabase else { return }
        isShowingNewDatabaseSheet = true
    }

    /// Key calibration and the key derivation behind `create` take about a second, so
    /// this runs off the main actor.
    @concurrent
    nonisolated static func makeDatabase(password: String) async throws
        -> (vault: Vault, data: Data)
    {
        let vault = try Vault.create(password: password)
        return (vault, try vault.fileData())
    }

    /// Opens the freshly made database, which `AppState` has just written, with the vault
    /// it was made from.
    func adoptNewDatabase(_ vault: Vault, fileDigest digest: SHA256.Digest) {
        fileDigest = digest
        state = .unlocked(databaseURL, vault)
        beginWatching()
        considerTouchIDOffer(for: vault)
    }

    // MARK: Open

    /// Whether `url` names this session's file, after standardizing and resolving symlinks.
    func isFile(_ url: URL) -> Bool {
        databaseURL.standardizedFileURL.resolvingSymlinksInPath()
            == url.standardizedFileURL.resolvingSymlinksInPath()
    }

    /// Reads the file and checks its header, so a file that is not a database is refused
    /// before a window opens for it. Returns the database's identity.
    @discardableResult
    func checkFile() throws -> UUID {
        let data = try DatabaseFileAccess.read(databaseURL)
        let id = try Vault.databaseID(ofFile: data)
        databaseID = id
        return id
    }

    // MARK: Save As

    /// The name Save As offers: the file's, without its extension, and " copy".
    static func saveAsName(for url: URL) -> String {
        url.deletingPathExtension().lastPathComponent + " copy"
    }

    /// Why a file cannot take the open database as its copy: it is a database that is open in
    /// a window, this one included. Nil when it can.
    fileprivate func saveAsRefusal(for url: URL) -> String? {
        guard appState.sessions.contains(where: { $0.isFile(url) }) else { return nil }
        return "“\(url.lastPathComponent)” is open in a window. Choose another name."
    }

    /// The file at `url` now holds `vault`, confirmed by reading it back (`digest`): the
    /// session follows it. The file watcher, the access to the file, and the remembered
    /// and recent databases move to it; the digest is its own; what the old file's failure
    /// left behind is cleared, the read-only state and the unwritten changes among it. The
    /// old file is not touched.
    fileprivate func follow(_ url: URL, holding vault: Vault, digest: SHA256.Digest) {
        stopWatching()
        if url.startAccessingSecurityScopedResource() {
            scopedURL?.stopAccessingSecurityScopedResource()
            scopedURL = url
        }
        fileDigest = digest
        state = .unlocked(url, vault)
        noteWritten()
        readOnlyFromFailedSave = false
        readOnlyReason = nil
        fileProblem = nil
        conflictProblem = nil
        conflictRetryAfter = nil
        recheckWritability()
        beginWatching()
        appState.sessionFileMoved()
        appState.sessionSavedAs(self)
    }

    // MARK: Security-scoped access

    /// Starts access to `url`; `releaseAccess()` gives it back.
    private func beginAccess(to url: URL) {
        if url.startAccessingSecurityScopedResource() { scopedURL = url }
    }

    /// Gives back the access to the file. For a session `AppState` is not going to keep
    /// (the file turned out not to be a database); a registered session ends in `close()`.
    func releaseAccess() {
        scopedURL?.stopAccessingSecurityScopedResource()
        scopedURL = nil
    }

    // MARK: Messages

    static func describe(_ error: Error) -> String {
        switch error as? DatabaseFileError {
        case .notADatabase:
            "This file is not a SpielPasswords database."
        case .unsupportedVersion, .unsupportedKDF:
            "This database was made by a newer version of SpielPasswords. Update the app to open it."
        case .corrupted:
            "This file is damaged and cannot be opened."
        case .wrongPassword:
            "Wrong password."
        case .dataKeyRejected, .differentDatabase:
            "This file does not match the database."
        case nil:
            error.localizedDescription
        }
    }
}

#if os(macOS)
// The flows built on AppKit: the Save panel for Export and New Database, the Open panel behind
// Open Database, and Finder. The session logic they sit beside is shared with iOS.
extension DatabaseSession {
    // MARK: Export

    /// The warning's Export button: asks where to save and writes the export there, and
    /// nowhere else. A write failure shows the alert. The save panel is modal, so the app
    /// can lock while it is open; nothing is written then, and the vault is read again
    /// from the state after the panel rather than kept from before it.
    func exportRecords() {
        isShowingExportWarning = false
        guard case .unlocked(let databaseURL, _) = state, !isChangingPassword else {
            return
        }
        let epoch = lockEpoch
        let panel = NSSavePanel()
        panel.title = "Export"
        panel.message = "This file will hold every password unencrypted."
        panel.nameFieldStringValue = Self.exportFileName
        panel.canCreateDirectories = true
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        // A lock while the panel was open means nothing decrypted may be used any more.
        guard lockEpoch == epoch, case .unlocked(let liveURL, let vault) = state,
            liveURL == databaseURL, !isChangingPassword
        else { return }
        // The panel only offers .json names, but never write over the database itself, nor
        // through a symbolic link that reaches it.
        guard !isFile(url) else {
            alert = AppAlert(
                title: "Could not export",
                message: "Choose a different file; this one is the database.")
            return
        }
        do {
            // The file holds every password unencrypted: it is private (0600) from the
            // moment it exists, and only then published at `url`.
            try DatabaseFileAccess.writePrivately(vault.jsonExport(now: .now), to: url)
        } catch DatabaseFileAccess.PrivateWriteError.permissionsNotRestricted {
            alert = AppAlert(
                title: "Could not export to “\(url.lastPathComponent)”",
                message: "The export was removed because its permissions could not be restricted.")
        } catch {
            alert = AppAlert(
                title: "Could not export to “\(url.lastPathComponent)”",
                message: Self.describe(error))
        }
    }

    // MARK: Save As

    /// Save As…: asks where to save, writes the open database there, with the same master
    /// password, and follows it: the new file becomes the open database and the old file is
    /// left as it is. Returns whether it did. The panel is modal, so the app can lock while it
    /// is open; nothing is written then, and the vault is read again from the state after
    /// the panel rather than kept from before it.
    @discardableResult
    func saveAs() -> Bool {
        guard case .unlocked(let oldURL, _) = state, !isChangingPassword else { return false }
        let epoch = lockEpoch
        let panel = NSSavePanel()
        panel.title = "Save As"
        panel.message = "The database is written to the new file, which becomes the open database. The old file is left as it is."
        panel.nameFieldStringValue = Self.saveAsName(for: oldURL)
        panel.canCreateDirectories = true
        panel.allowedContentTypes = [DatabaseFileType.utType]
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        guard lockEpoch == epoch, case .unlocked(_, let vault) = state, !isChangingPassword
        else { return false }
        let title = "Could not save as “\(url.lastPathComponent)”"
        if let refusal = saveAsRefusal(for: url) {
            alert = AppAlert(title: title, message: refusal)
            return false
        }
        do {
            let data = try vault.fileData()
            try DatabaseFileAccess.write(data, to: url)
            let written = DatabaseFileAccess.digest(of: data)
            guard DatabaseFileAccess.digest(of: try DatabaseFileAccess.read(url)) == written else {
                throw CocoaError(.fileWriteUnknown)
            }
            follow(url, holding: vault, digest: written)
            return true
        } catch {
            alert = AppAlert(title: title, message: Self.describe(error))
            return false
        }
    }

    /// The alert's and the notice's Save As… button.
    func beginSaveAs() { saveAs() }

    // MARK: New

    /// Makes the database where the user chooses and opens it, unlocked, in a window of its
    /// own (`AppState.createDatabase`); this window is unchanged. `password` was already
    /// checked by `NewMasterPassword`.
    func createDatabase(password: String) {
        guard !isCreating else { return }
        isCreating = true
        Task {
            defer { isCreating = false }
            if let failure = await appState.createDatabase(password: password) {
                alert = failure
            }
        }
    }

    // MARK: Open

    /// Open Database… from the unlock screen of a file that could not be read: opens the
    /// file the user chooses in its own window. Returns true if that is another database,
    /// so the caller can close this window.
    func openAnotherDatabase() -> Bool {
        guard let opened = appState.openDatabaseFromPanel() else { return false }
        return opened !== self
    }

    // MARK: Finder

    func showDatabaseInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([databaseURL])
    }
}
#endif

#if os(iOS)
/// The unencrypted JSON export, for the system's file exporter to write where the user
/// chooses.
struct ExportFile: Transferable {
    let data: Data

    nonisolated static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .json) { $0.data }
    }
}

/// A copy of the open database's encrypted file, for the system's file exporter to write
/// where the owner chooses (Save As…).
struct DatabaseCopyFile: Transferable {
    let data: Data

    nonisolated static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: DatabaseFileType.utType) { $0.data }
    }
}

// The export on iOS is the system's file exporter. The user's choice of location is the
// export's privacy; unlike the Mac's `exportRecords`, the file is not checked for owner-only
// permissions, which a file provider may not report, and is never removed or rewritten by the
// app (`DatabaseFileAccess.writePrivately` is the Mac's).
extension DatabaseSession {
    // MARK: Export

    /// The warning's Export button: makes the JSON from the live records and shows the file
    /// exporter. The exporter comes a moment after the warning has gone, because the system
    /// drops a presentation made while an alert is still dismissing. The export is a snapshot
    /// of the records at this moment, and the exporter is modal, so nothing else is held off
    /// while it is pending; a lock drops it.
    func exportRecords() {
        isShowingExportWarning = false
        guard case .unlocked(_, let vault) = state, !isChangingPassword else { return }
        // A flag left on by an exporter that never appeared would swallow this one.
        isShowingFileExporter = false
        exportFile = ExportFile(data: vault.jsonExport(now: .now))
        let epoch = lockEpoch
        Task {
            try? await Task.sleep(for: .milliseconds(400))
            guard lockEpoch == epoch, exportFile != nil else { return }
            isShowingFileExporter = true
        }
    }

    /// The exporter has written the file, been cancelled, or failed. Only a failure is
    /// reported; the exporter's own dismissal is the confirmation.
    func finishExport(_ result: Result<URL, Error>) {
        exportFile = nil
        isShowingFileExporter = false
        if case .failure(let error) = result {
            alert = AppAlert(title: "Could not export", message: Self.describe(error))
        }
    }

    /// The exporter was cancelled.
    func cancelExport() {
        exportFile = nil
        isShowingFileExporter = false
    }

    // MARK: Save As

    /// The alert's and the notice's Save As… button: makes the file of the open database as
    /// it is now and shows the file exporter, which writes it where the owner chooses. The
    /// exporter comes a moment after the alert has gone, as Export's does.
    func beginSaveAs() {
        guard case .unlocked(_, let vault) = state, !isChangingPassword else { return }
        isShowingSaveAsExporter = false
        do {
            saveAsFile = DatabaseCopyFile(data: try vault.fileData())
        } catch {
            alert = AppAlert(title: "Could not save as a new file", message: Self.describe(error))
            return
        }
        saveAsVault = vault
        let epoch = lockEpoch
        Task {
            try? await Task.sleep(for: .milliseconds(400))
            guard lockEpoch == epoch, saveAsFile != nil else { return }
            isShowingSaveAsExporter = true
        }
    }

    /// The exporter has written the file, been cancelled, or failed. A written file is read
    /// back to confirm it holds what was made, and then followed: it becomes the open
    /// database. If the vault changed while the exporter was up, the changes since are
    /// written to it as any change is.
    func finishSaveAs(_ result: Result<URL, Error>) {
        let file = saveAsFile
        let snapshot = saveAsVault
        cancelSaveAs()
        switch result {
        case .failure(let error):
            alert = AppAlert(
                title: "Could not save as a new file", message: Self.describe(error))
        case .success(let url):
            guard let file, let snapshot, case .unlocked(_, let live) = state,
                !isChangingPassword
            else { return }
            let title = "Could not save as “\(url.lastPathComponent)”"
            if let refusal = saveAsRefusal(for: url) {
                alert = AppAlert(title: title, message: refusal)
                return
            }
            let written = DatabaseFileAccess.digest(of: file.data)
            do {
                guard DatabaseFileAccess.digest(of: try DatabaseFileAccess.read(url)) == written
                else { throw CocoaError(.fileWriteUnknown) }
            } catch {
                alert = AppAlert(title: title, message: Self.describe(error))
                return
            }
            follow(url, holding: live, digest: written)
            if live.database != snapshot.database { update { _ in } }
        }
    }

    /// The exporter was dismissed.
    func cancelSaveAs() {
        saveAsFile = nil
        saveAsVault = nil
        isShowingSaveAsExporter = false
    }
}
#endif
