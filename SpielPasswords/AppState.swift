#if os(macOS)
import AppKit
import Foundation
import Observation
import SpielPasswordsCore
import SwiftUI

/// What the whole app shares, as opposed to one database (`DatabaseSession`): the open
/// sessions, the remembered files, requests to open windows, the "no database open" window's
/// flow, and the events that lock every database. Owned by `AppDelegate`.
@MainActor @Observable
final class AppState {
    /// Every open database, in the order they were opened. Each has one window.
    private(set) var sessions: [DatabaseSession] = []

    /// The databases opened most recently, newest first, for File → Open Recent.
    private(set) var recents: [RecentDatabase] = []

    /// A file remembered for Open Recent. The bookmark is what is saved; `url` is what it
    /// resolved to at launch (or when the file was opened).
    struct RecentDatabase: Identifiable {
        let url: URL
        let bookmark: Data
        var id: URL { url }
    }

    /// A window that something asked for. SwiftUI opens windows through an environment action
    /// (`OpenWindowAction`), which `AppState` does not have, so a request waits here until a
    /// view or a menu command with that action takes it (`flush(using:)`).
    enum WindowRequest: Equatable {
        /// The window of this session. Asking again for a window that is open brings it to
        /// the front.
        case database(DatabaseSession.ID)
        /// The window shown while no database is open.
        case welcome
    }

    private(set) var windowRequests: [WindowRequest] = []

    /// The "no database open" window's scene identifier.
    static let welcomeWindowID = "welcome"

    /// True from launch until the welcome window has seen that databases were restored. The
    /// welcome window is the scene that opens at launch (the windows of the databases are
    /// opened from it), so it stays invisible while this holds, and closes itself once the
    /// restored windows are opening.
    var isLaunching = false

    /// The New Database sheet and its work, for the case where no database window has focus:
    /// the welcome window shows them. In a database window, they are the session's own.
    var isShowingNewDatabaseSheet = false
    private(set) var isCreating = false
    var alert: AppAlert?

    /// Counts every Lock All (and so every sleep, screen lock, and quit), whether or not a
    /// session is unlocked, so a database being made while one happens can tell, and open
    /// locked.
    private var lockGeneration = 0

    /// True once the app is quitting. Windows may close then, but that is not the user
    /// closing databases, so the list of open databases is left as it was.
    private(set) var isTerminating = false

    /// The most recent `OpenWindowAction` seen, for requests made when no view is watching
    /// the queue (the last window just closed, or Finder opened a file while the app had no
    /// window).
    @ObservationIgnored private var lastOpenWindow: OpenWindowAction?

    private static let openBookmarksKey = "openDatabaseBookmarks"
    private static let recentBookmarksKey = "recentDatabaseBookmarks"
    /// Before several databases could be open, one bookmark was kept under this key.
    private static let legacyBookmarkKey = "databaseBookmark"
    private static let recentLimit = 10

    init() {
        loadRecents()
        restoreOpenDatabases()
        isLaunching = !sessions.isEmpty
        observeLockTriggers()
    }

    // MARK: Opening

    /// The one way a database gets a window: New Database, Open Database, Open Recent, and
    /// Finder all end here. If a session for this file exists its window is brought forward.
    /// Otherwise the file is checked, a session is made for it (locked), and a window is
    /// requested. A file that cannot be opened is reported with an alert.
    @discardableResult
    func open(url: URL) -> DatabaseSession? {
        if let existing = sessions.first(where: { $0.isFile(url) }) {
            request(.database(existing.id))
            NSApp.activate()
            return existing
        }
        let session = DatabaseSession(appState: self, url: url)
        let databaseID: UUID
        do {
            databaseID = try session.checkFile()
        } catch {
            session.releaseAccess()
            reportOpenFailure(url, error)
            return nil
        }
        // A copy of an open database (same identity, another file) would share its pending
        // edit with the open one, so only one of them may be open.
        if let openCopy = sessions.first(where: { $0.databaseID == databaseID }) {
            session.releaseAccess()
            let alert = NSAlert()
            alert.messageText = "Could not open “\(url.lastPathComponent)”"
            alert.informativeText =
                "A copy of this database is already open in the window “\(openCopy.databaseURL.lastPathComponent)”. Close that window first."
            alert.runModal()
            return nil
        }
        register(session)
        addRecent(url)
        NSApp.activate()
        return session
    }

    /// File → Open Database…: asks which file, then opens it. Returns the session for the
    /// file, or nil if the user cancelled or the file could not be opened.
    @discardableResult
    func openDatabaseFromPanel() -> DatabaseSession? {
        guard let url = DatabasePanels.chooseDatabaseToOpen() else { return nil }
        return open(url: url)
    }

    func openRecent(_ recent: RecentDatabase) {
        open(url: recent.url)
    }

    private func register(_ session: DatabaseSession) {
        sessions.append(session)
        persistOpenDatabases()
        request(.database(session.id))
    }

    /// Called by a session when its window has closed.
    func remove(_ session: DatabaseSession) {
        sessions.removeAll { $0 === session }
        sessionDidLock(session)
        windowRequests.removeAll { $0 == .database(session.id) }
        persistOpenDatabases()
        if sessions.isEmpty && !isTerminating { request(.welcome) }
    }

    func session(id: DatabaseSession.ID) -> DatabaseSession? {
        sessions.first { $0.id == id }
    }

    private func reportOpenFailure(_ url: URL, _ error: Error) {
        if (error as? CocoaError)?.code == .fileReadNoSuchFile {
            recents.removeAll { Self.isSameFile($0.url, url) }
            saveRecents()
        }
        let alert = NSAlert()
        alert.messageText = "Could not open “\(url.lastPathComponent)”"
        alert.informativeText = DatabaseSession.describe(error)
        alert.runModal()
    }

    // MARK: Windows

    /// Shows the "no database open" window.
    func showWelcome() {
        request(.welcome)
    }

    private func request(_ request: WindowRequest) {
        if !windowRequests.contains(request) { windowRequests.append(request) }
        // A view watching the queue takes the request at once. If none does (no window is
        // open to host one), the last action seen carries it out.
        Task {
            try? await Task.sleep(for: .milliseconds(300))
            if !windowRequests.isEmpty, let lastOpenWindow { flush(using: lastOpenWindow) }
        }
    }

    /// Opens the windows that were requested. Called by every window's view when the queue
    /// changes, and by a menu command after it acts.
    func flush(using openWindow: OpenWindowAction) {
        lastOpenWindow = openWindow
        guard !windowRequests.isEmpty else { return }
        let requests = windowRequests
        windowRequests = []
        for request in requests {
            switch request {
            case .database(let id): openWindow(value: id)
            case .welcome: openWindow(id: Self.welcomeWindowID)
            }
        }
    }

    // MARK: New database

    /// New Database… with no database window in front: the welcome window asks for the
    /// password.
    func beginNewDatabase() {
        guard !isCreating else { return }
        isShowingNewDatabaseSheet = true
        showWelcome()
    }

    /// The welcome window's sheet is done: makes the database and opens it.
    func createDatabaseFromWelcome(password: String) {
        guard !isCreating else { return }
        isCreating = true
        Task {
            defer { isCreating = false }
            if let failure = await createDatabase(password: password) { alert = failure }
        }
    }

    /// Asks where to save, makes the database off the main thread, writes it, and opens it
    /// unlocked in a window of its own. `password` was already checked by
    /// `NewMasterPassword`. Returns what to tell the user if it failed; nil on success or
    /// when the user cancelled.
    func createDatabase(password: String) async -> AppAlert? {
        // Taken before the save panel, which is modal but lets a lock happen while it is up.
        let generation = lockGeneration
        guard let url = DatabasePanels.chooseNewDatabaseLocation() else { return nil }
        let title = "Could not create the database"
        // The panel lets the user replace a file; replacing an open database would pull
        // it out from under its window.
        let isOpenMessage = "“\(url.lastPathComponent)” is open in a window. Close it first, or choose another name."
        if sessions.contains(where: { $0.isFile(url) }) {
            return AppAlert(title: title, message: isOpenMessage)
        }
        do {
            let created = try await DatabaseSession.makeDatabase(password: password)
            if sessions.contains(where: { $0.isFile(url) }) {
                return AppAlert(title: title, message: isOpenMessage)
            }
            try DatabaseFileAccess.write(created.data, to: url)
            let session = DatabaseSession(
                appState: self, url: url, databaseID: created.vault.databaseID)
            // A lock during the key calibration means nothing may finish unlocked: the
            // file is still made and remembered, but it opens on the unlock screen.
            if lockGeneration == generation {
                session.adoptNewDatabase(
                    created.vault, fileDigest: DatabaseFileAccess.digest(of: created.data))
            }
            register(session)
            addRecent(url)
            NSApp.activate()
            return nil
        } catch {
            return AppAlert(title: title, message: DatabaseSession.describe(error))
        }
    }

    // MARK: Records moving between databases

    /// What Copy (⌘C) in a list put aside for Paste (⌘V) in another: the source window and
    /// the record ids, never the records and never `NSPasteboard`. Cleared by every lock, and
    /// when the source locks or closes.
    private(set) var recordClipboard: RecordTransfer?

    /// Whether something on the record clipboard can still be pasted: its database is
    /// unlocked and holds at least one of the records.
    var recordClipboardHasRecords: Bool {
        guard let clipboard = recordClipboard else { return false }
        return !records(for: clipboard).isEmpty
    }

    func setRecordClipboard(_ transfer: RecordTransfer) {
        recordClipboard = transfer
    }

    /// A session has locked (or closed): records copied from it leave the clipboard.
    func sessionDidLock(_ session: DatabaseSession) {
        if recordClipboard?.sourceID == session.id { recordClipboard = nil }
    }

    /// The live records a transfer names, from its source database; empty if that database is
    /// gone or locked.
    private func records(for transfer: RecordTransfer) -> [Record] {
        guard let source = session(id: transfer.sourceID), source.isUnlocked else { return [] }
        return source.records(withIDs: transfer.recordIDs)
    }

    /// A drop or paste of records into `target`: resolves them in their source database and
    /// inserts copies through the target's safe save (`insertCopies`). With `move`, the
    /// originals are deleted from the source afterward, through its own safe save, and only
    /// if the target saved. If that delete fails the copies stay and the source says so, so a
    /// move can leave a record in both databases but never in neither. Refused, with nothing
    /// changed, when the source is locked or gone, when the target cannot take copies
    /// (locked, read-only, editing, a dialog up), and for a move when it is onto the same
    /// window or the source cannot delete. Returns whether copies were inserted.
    @discardableResult
    func receive(_ transfer: RecordTransfer, into target: DatabaseSession, move: Bool) -> Bool {
        guard target.canInsertCopies, let source = session(id: transfer.sourceID),
            source.isUnlocked
        else { return false }
        if move, source === target || !source.canDeleteMovedRecords { return false }
        let records = source.records(withIDs: transfer.recordIDs)
        guard !records.isEmpty, target.insertCopies(records) != nil else { return false }
        if move {
            source.confirmDelete(
                records,
                failureNote: "The records were copied to “\(target.databaseURL.lastPathComponent)”, but not removed from here.")
        }
        return true
    }

    // MARK: Locking

    var isAnyUnlocked: Bool { sessions.contains { $0.isUnlocked } }

    /// Locks every session: Lock (⌘L), sleep, screen lock, and quit all lock every
    /// database. A session that cannot keep its open edit refuses a manual lock and says so;
    /// the others still lock.
    func lockAll(reason: DatabaseSession.LockReason = .manual) {
        lockGeneration += 1
        recordClipboard = nil
        for session in sessions { session.lock(reason: reason) }
    }

    /// A Touch ID unlock opened `source`: offers the same authentication to every other
    /// database that is locked, not being unlocked, and has a Touch ID item, one after
    /// another, so one touch opens every window (`DatabaseSession.unlockWithSharedTouchID`).
    /// A database that fails stays locked and prompts later by itself. A lock during the
    /// hand-off wins: the remaining databases are skipped, and each one already reading
    /// drops its result by its own lock epoch. The authentication is ended when the last
    /// database has had its turn, so it is not held and is never used after a lock.
    func shareTouchIDUnlock(from source: DatabaseSession, using authentication: TouchIDAuthentication) {
        let others = sessions.filter { $0 !== source && $0.canUnlockWithSharedTouchID }
        guard !others.isEmpty else {
            authentication.invalidate()
            return
        }
        let generation = lockGeneration
        Task {
            for session in others {
                guard lockGeneration == generation else { break }
                await session.unlockWithSharedTouchID(authentication)
            }
            authentication.invalidate()
        }
    }

    /// Registered once, from `init`. Each handler runs on the main thread (`queue: .main`),
    /// so it can assume the main actor and lock synchronously, before the Mac finishes going
    /// to sleep. The state lives as long as the app, so the observers are never removed.
    private func observeLockTriggers() {
        func observe(
            _ center: NotificationCenter, _ name: Notification.Name,
            _ reason: DatabaseSession.LockReason
        ) {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.lockAll(reason: reason) }
            }
        }
        observe(NSWorkspace.shared.notificationCenter, NSWorkspace.willSleepNotification, .sleep)
        observe(
            DistributedNotificationCenter.default(),
            Notification.Name("com.apple.screenIsLocked"), .screenLocked)
        observe(.default, NSApplication.willTerminateNotification, .quit)
        // Another account or device may have saved while this app was in the background.
        NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                for session in self?.sessions ?? [] where session.isUnlocked {
                    session.refreshFromDisk()
                }
            }
        }
    }

    /// A session's file was moved by something else and the session follows it: remembers
    /// the new place for the next launch.
    func sessionFileMoved() {
        persistOpenDatabases()
    }

    /// Called from `applicationShouldTerminate`, before any window closes.
    func willTerminate() {
        isTerminating = true
    }

    // MARK: Remembering the open databases between launches

    /// Reopens each database that was open at quit, locked, in a window of its own. A
    /// bookmark that no longer resolves, or a file that has gone away, is forgotten.
    private func restoreOpenDatabases() {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: Self.openBookmarksKey) == nil,
            let legacy = defaults.data(forKey: Self.legacyBookmarkKey)
        {
            defaults.set([legacy], forKey: Self.openBookmarksKey)
        }
        defaults.removeObject(forKey: Self.legacyBookmarkKey)

        for bookmark in defaults.array(forKey: Self.openBookmarksKey) as? [Data] ?? [] {
            guard let url = Self.resolve(bookmark),
                !sessions.contains(where: { $0.isFile(url) })
            else { continue }
            let session = DatabaseSession(appState: self, url: url)
            guard (try? url.checkResourceIsReachable()) == true else {
                session.releaseAccess()
                continue
            }
            // Remembers which database it is, for refusing a copy of it later. An unreadable
            // file is still restored: its window shows the problem.
            _ = try? session.checkFile()
            sessions.append(session)
            request(.database(session.id))
        }
        // Writes the list again, which also renews any bookmark that had gone stale (the
        // sessions hold access to their files, which making a bookmark needs).
        persistOpenDatabases()
    }

    /// Saves the open databases, in order. Not while quitting, because the windows closing
    /// then must not empty the list.
    private func persistOpenDatabases() {
        guard !isTerminating else { return }
        let bookmarks = sessions.compactMap { Self.bookmark(for: $0.databaseURL) }
        UserDefaults.standard.set(bookmarks, forKey: Self.openBookmarksKey)
    }

    // MARK: Open Recent

    /// The menu title for `recent`: the file name, and for a name shared with another entry
    /// the folder it is in, to tell them apart.
    func menuTitle(for recent: RecentDatabase) -> String {
        let name = recent.url.lastPathComponent
        guard recents.contains(where: {
            $0.url != recent.url && $0.url.lastPathComponent == name
        }) else { return name }
        return "\(name) — \(recent.url.deletingLastPathComponent().lastPathComponent)"
    }

    func clearRecents() {
        recents = []
        saveRecents()
    }

    /// Puts `url` first in Open Recent. Called after a session holds access to the file,
    /// which making the bookmark needs.
    private func addRecent(_ url: URL) {
        guard let bookmark = Self.bookmark(for: url) else { return }
        recents.removeAll { Self.isSameFile($0.url, url) }
        recents.insert(RecentDatabase(url: url, bookmark: bookmark), at: 0)
        if recents.count > Self.recentLimit { recents.removeLast(recents.count - Self.recentLimit) }
        saveRecents()
    }

    private func saveRecents() {
        UserDefaults.standard.set(recents.map(\.bookmark), forKey: Self.recentBookmarksKey)
    }

    private func loadRecents() {
        let bookmarks = UserDefaults.standard.array(forKey: Self.recentBookmarksKey) as? [Data]
        for bookmark in bookmarks ?? [] {
            guard let url = Self.resolve(bookmark) else { continue }
            recents.append(RecentDatabase(url: url, bookmark: bookmark))
        }
    }

    // MARK: Bookmarks

    private static func bookmark(for url: URL) -> Data? {
        try? url.bookmarkData(
            options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    private static func resolve(_ bookmark: Data) -> URL? {
        var isStale = false
        return try? URL(
            resolvingBookmarkData: bookmark, options: .withSecurityScope,
            relativeTo: nil, bookmarkDataIsStale: &isStale)
    }

    private static func isSameFile(_ a: URL, _ b: URL) -> Bool {
        a.standardizedFileURL.resolvingSymlinksInPath()
            == b.standardizedFileURL.resolvingSymlinksInPath()
    }
}
#endif
