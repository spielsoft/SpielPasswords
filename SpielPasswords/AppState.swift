import Foundation
import Observation
import SpielPasswordsCore
import SwiftUI

#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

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
        #if os(macOS)
        /// The window shown while no database is open.
        case welcome
        #endif
    }

    private(set) var windowRequests: [WindowRequest] = []

    // The welcome window is the Mac's: iOS has no window that shows while no database is
    // open.
    #if os(macOS)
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
    #endif

    /// What went wrong when something shared by every window failed: a file that could not
    /// be opened or a database that could not be made. The welcome window (Mac) and the
    /// database list (iOS) show it. The Mac reports a failed open with an `NSAlert` instead.
    var alert: AppAlert?

    /// Counts every Lock All (and so every sleep, screen lock, device lock, and quit),
    /// whether or not a session is unlocked, so a database being made while one happens can
    /// tell, and open locked. Views that hold a typed password of their own watch it to close.
    private(set) var lockGeneration = 0

    /// True once the app is quitting. Windows may close then, but that is not the user
    /// closing databases, so the list of open databases is left as it was.
    private(set) var isTerminating = false
    #if os(macOS)
    /// True while a quit or a lock is waiting for the answers about unwritten changes
    /// (`confirmQuit(completion:)`, `lockAllAfterAsking()`).
    fileprivate var isAskingAboutUnwrittenChanges = false
    #endif

    /// The most recent `OpenWindowAction` seen, for requests made when no view is watching
    /// the queue (the last window just closed, or Finder opened a file while the app had no
    /// window).
    @ObservationIgnored private var lastOpenWindow: OpenWindowAction?

    /// A remembered open database that could not be reached at launch. Its bookmark stays in
    /// the saved list, so it opens again at a later launch; `url` is where the bookmark
    /// resolved to, or nil if it did not resolve (the volume is not there).
    private struct UnreachableDatabase: Identifiable {
        let id = UUID()
        let bookmark: Data
        let url: URL?
        let name: String
    }

    private var unreachableDatabases: [UnreachableDatabase] = []

    /// Removes a database that could not be reached from the remembered list, with the
    /// bookmark kept for a later launch and its recent entry. The file is not touched.
    private func forgetUnreachable(_ id: UUID) {
        guard let index = unreachableDatabases.firstIndex(where: { $0.id == id }) else { return }
        if let url = unreachableDatabases[index].url {
            recents.removeAll { Self.isSameFile($0.url, url) }
            saveRecents()
        }
        unreachableDatabases.remove(at: index)
        persistOpenDatabases()
    }

    /// The bookmark of each open session as last saved, so a bookmark that cannot be made
    /// again keeps the one the session had.
    @ObservationIgnored private var openBookmarks: [DatabaseSession.ID: Data] = [:]

    /// The names of the remembered databases that could not be opened at this launch, for
    /// telling the user once (the Mac does at launch; `reportUnreachableAtLaunch()`).
    private(set) var unreachableNamesAtLaunch: [String] = []

    #if os(iOS)
    /// Time away and the background task that keeps the app running a little after it is left
    /// (`observeLockTriggers()`).
    @ObservationIgnored private let backgrounding = Backgrounding()

    /// True while the app is in the background: no session watches its file then
    /// (`DatabaseSession.suspendWatching()`), and one that unlocks meanwhile does not start to.
    @ObservationIgnored private(set) var isWatchingSuspended = false
    #endif

    private static let openBookmarksKey = "openDatabaseBookmarks"
    private static let recentBookmarksKey = "recentDatabaseBookmarks"
    /// Before several databases could be open, one bookmark was kept under this key.
    private static let legacyBookmarkKey = "databaseBookmark"
    private static let recentLimit = 10

    init() {
        loadRecents()
        restoreOpenDatabases()
        #if os(macOS)
        isLaunching = !sessions.isEmpty
        observeLockTriggers()
        reportUnreachableAtLaunch()
        #else
        observeLockTriggers()
        #endif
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
            #if os(macOS)
            NSApp.activate()
            #endif
            return existing
        }
        let session = DatabaseSession(appState: self, url: url)
        // The header of a file iCloud has not downloaded cannot be read here: the read would
        // wait for the download on the main actor. The database is listed at once, locked,
        // waiting for the download, and checked when it is here (`sessionIdentified`).
        if DatabaseFileAccess.isAwaitingDownload(url) {
            register(session)
            addRecent(url)
            #if os(macOS)
            NSApp.activate()
            #endif
            session.prepareFile(refusingOtherFiles: true)
            return session
        }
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
            reportOpenCopy(url, of: openCopy)
            return nil
        }
        register(session)
        addRecent(url)
        #if os(macOS)
        NSApp.activate()
        #endif
        return session
    }

    private func reportOpenCopy(_ url: URL, of openCopy: DatabaseSession) {
        #if os(macOS)
        let alert = NSAlert()
        alert.messageText = "Could not open “\(url.lastPathComponent)”"
        alert.informativeText =
            "A copy of this database is already open in the window “\(openCopy.databaseURL.lastPathComponent)”. Close that window first."
        alert.runModal()
        #else
        self.alert = AppAlert(
            title: "Could not open “\(url.lastPathComponent)”",
            message: "A copy of this database is already in the list as “\(openCopy.databaseURL.lastPathComponent)”. Remove that one first.")
        #endif
    }

    /// A database opened while its file was still in iCloud (`open(url:)`) has been
    /// downloaded and its header read: if another open session is a copy of it, this one is
    /// taken back, as `open(url:)` refuses a copy.
    func sessionIdentified(_ session: DatabaseSession) {
        guard let openCopy = sessions.first(where: {
            $0 !== session && $0.databaseID == session.databaseID
        }) else { return }
        let url = session.databaseURL
        takeBack(session)
        reportOpenCopy(url, of: openCopy)
    }

    /// The same, when the downloaded file is not a database (or could not be read): the
    /// session is taken back and the failure reported, as `open(url:)` does.
    func sessionRefused(_ session: DatabaseSession, error: Error) {
        let url = session.databaseURL
        takeBack(session)
        reportOpenFailure(url, error)
    }

    /// Ends a session that `open(url:)` listed before its file was checked, and forgets the
    /// file in Open Recent as if it had never been opened.
    private func takeBack(_ session: DatabaseSession) {
        let url = session.databaseURL
        session.close()
        recents.removeAll { Self.isSameFile($0.url, url) }
        saveRecents()
    }

    func openRecent(_ recent: RecentDatabase) {
        open(url: recent.url)
    }

    private func register(_ session: DatabaseSession) {
        sessions.append(session)
        // Opened again by hand: the entry kept for when the file came back is not needed.
        unreachableDatabases.removeAll { $0.url.map(session.isFile) ?? false }
        persistOpenDatabases()
        request(.database(session.id))
    }

    /// Starts a database that was just made and written: it opens unlocked with the vault it
    /// was made from, and is remembered. A lock since `generation` (taken before the key
    /// calibration) means nothing may finish unlocked: the file is still made and
    /// remembered, but it opens on the unlock screen.
    private func startCreated(
        _ session: DatabaseSession, _ created: (vault: Vault, data: Data), generation: Int
    ) {
        if lockGeneration == generation {
            session.adoptNewDatabase(
                created.vault, fileDigest: DatabaseFileAccess.digest(of: created.data))
        }
        register(session)
        addRecent(session.databaseURL)
    }

    /// Called by a session when its window has closed.
    func remove(_ session: DatabaseSession) {
        sessions.removeAll { $0 === session }
        sessionDidLock(session)
        windowRequests.removeAll { $0 == .database(session.id) }
        persistOpenDatabases()
        #if os(macOS)
        if sessions.isEmpty && !isTerminating { request(.welcome) }
        #endif
    }

    func session(id: DatabaseSession.ID) -> DatabaseSession? {
        sessions.first { $0.id == id }
    }

    private func reportOpenFailure(_ url: URL, _ error: Error) {
        // A file on a volume that is not mounted is out of reach, not gone: it stays in Open
        // Recent for when the volume returns.
        if (error as? CocoaError)?.code == .fileReadNoSuchFile, !Self.isOnUnmountedVolume(url) {
            recents.removeAll { Self.isSameFile($0.url, url) }
            saveRecents()
        }
        #if os(macOS)
        let alert = NSAlert()
        alert.messageText = "Could not open “\(url.lastPathComponent)”"
        alert.informativeText = DatabaseSession.describe(error)
        alert.runModal()
        #else
        alert = AppAlert(
            title: "Could not open “\(url.lastPathComponent)”",
            message: DatabaseSession.describe(error))
        #endif
    }

    // MARK: Windows

    /// The Mac shows an opened database in a window of its own, which waits in the queue
    /// until something can open it. iOS has no queue: the database list shows what it
    /// opens (`open(url:)` returns the session), and a new window is asked for by the
    /// user (`openWindow(value:)`).
    private func request(_ request: WindowRequest) {
        #if os(macOS)
        if !windowRequests.contains(request) { windowRequests.append(request) }
        // A view watching the queue takes the request at once. If none does (no window is
        // open to host one), the last action seen carries it out.
        Task {
            try? await Task.sleep(for: .milliseconds(300))
            if !windowRequests.isEmpty, let lastOpenWindow { flush(using: lastOpenWindow) }
        }
        #endif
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
            #if os(macOS)
            case .welcome: openWindow(id: Self.welcomeWindowID)
            #endif
            }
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
            source.confirmDelete(records)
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
        #if os(macOS)
        // The welcome window's New Database sheet holds a typed password, as the sheets in the
        // database windows do (`DatabaseSession.resetBrowsing`). A database already being made
        // finishes (`createDatabase`).
        isShowingNewDatabaseSheet = false
        #endif
        for session in sessions { session.lock(reason: reason) }
    }

    /// A Touch ID unlock opened `source`: offers the same authentication to every other
    /// database that is locked, not being unlocked, and has a Touch ID item, one after
    /// another, so one touch opens every window (`DatabaseSession.unlockWithSharedTouchID`).
    /// A database that fails stays locked and prompts later by itself. A lock during the
    /// hand-off wins: the remaining databases are skipped, and each one already reading
    /// drops its result by its own lock epoch. So does a close: a database whose window
    /// closed during the hand-off is skipped, and one closed while reading drops its result
    /// (`DatabaseSession.isOpen`). The authentication is ended when the last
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
                guard session.isOpen else { continue }
                await session.unlockWithSharedTouchID(authentication)
            }
            authentication.invalidate()
        }
    }

    /// A session's file was moved by something else and the session follows it: remembers
    /// the new place for the next launch.
    func sessionFileMoved() {
        persistOpenDatabases()
    }

    /// A session saved its database as a new file and follows it (`DatabaseSession.saveAs()`):
    /// the new file is remembered as open and goes first in Open Recent.
    func sessionSavedAs(_ session: DatabaseSession) {
        persistOpenDatabases()
        addRecent(session.databaseURL)
    }

    /// Called from `applicationShouldTerminate`, before any window closes.
    func willTerminate() {
        isTerminating = true
        #if os(macOS)
        for session in sessions { session.cancelTouchIDUnlock() }
        #endif
    }

    // MARK: Remembering the open databases between launches

    /// Reopens each database that was open at quit, locked, in a window of its own. One whose
    /// file cannot be reached (an unmounted volume, a sync provider not ready) is not opened,
    /// but its bookmark stays in the saved list, and its name goes to
    /// `unreachableNamesAtLaunch`. Only a bookmark that can never resolve (its data is
    /// unreadable) is forgotten. The remembered ones are tried again later
    /// (`retryUnreachableDatabases()`, iOS) and at the next launch.
    private func restoreOpenDatabases() {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: Self.openBookmarksKey) == nil,
            let legacy = defaults.data(forKey: Self.legacyBookmarkKey)
        {
            defaults.set([legacy], forKey: Self.openBookmarksKey)
        }
        defaults.removeObject(forKey: Self.legacyBookmarkKey)

        for bookmark in defaults.array(forKey: Self.openBookmarksKey) as? [Data] ?? [] {
            if case .unreachable(let url) = restore(bookmark) {
                keepUnreachable(bookmark, url: url)
            }
        }
        // Writes the list again, which also renews any bookmark that had gone stale (the
        // sessions hold access to their files, which making a bookmark needs).
        persistOpenDatabases()
    }

    /// What became of a remembered bookmark.
    private enum Restored {
        /// Opened as a locked session, or already open.
        case opened
        /// The file cannot be reached now; `url` is where the bookmark resolved to, or nil
        /// if it did not resolve (the volume is not there). The bookmark is worth keeping.
        case unreachable(URL?)
        /// The bookmark can never resolve.
        case unresolvable
    }

    /// Opens the database `bookmark` names as a locked session (and, on the Mac, requests its
    /// window).
    private func restore(_ bookmark: Data) -> Restored {
        let url: URL
        do {
            url = try Self.resolveBookmark(bookmark)
        } catch {
            return (error as? CocoaError)?.code == .fileReadCorruptFile
                ? .unresolvable : .unreachable(nil)
        }
        guard !sessions.contains(where: { $0.isFile(url) }) else { return .opened }
        let session = DatabaseSession(appState: self, url: url)
        // A file iCloud has not downloaded may not be reachable until it has; it is restored,
        // waiting for the download (`prepareFile`), not set aside as missing.
        let awaitingDownload = DatabaseFileAccess.isAwaitingDownload(url)
        guard awaitingDownload || (try? url.checkResourceIsReachable()) == true else {
            session.releaseAccess()
            return .unreachable(url)
        }
        // Remembers which database it is, for refusing a copy of it later. An unreadable
        // file is still restored: its window shows the problem. A file iCloud has not
        // downloaded is not read here (the read would wait on the main actor): the session
        // learns the identity when the download is done.
        if awaitingDownload {
            session.prepareFile(refusingOtherFiles: false)
        } else {
            _ = try? session.checkFile()
        }
        sessions.append(session)
        openBookmarks[session.id] = bookmark
        request(.database(session.id))
        return .opened
    }

    /// Keeps a remembered database that could not be opened in the saved list, and notes its
    /// name for the report. The name comes from the resolved file, or from the bookmark
    /// itself when it did not resolve.
    private func keepUnreachable(_ bookmark: Data, url: URL?) {
        if let url, unreachableDatabases.contains(where: { $0.url.map { Self.isSameFile($0, url) } ?? false }) {
            return
        }
        let name = url?.lastPathComponent
            ?? URL.resourceValues(forKeys: [.nameKey], fromBookmarkData: bookmark)?.name
            ?? "Unknown database"
        unreachableDatabases.append(UnreachableDatabase(bookmark: bookmark, url: url, name: name))
        unreachableNamesAtLaunch.append(name)
    }

    /// Saves the open databases, in order, followed by the remembered ones that could not
    /// be opened at launch. A bookmark that cannot be made keeps the session's earlier one
    /// rather than dropping the database. Not while quitting, because the windows closing
    /// then must not empty the list.
    private func persistOpenDatabases() {
        guard !isTerminating else { return }
        var current: [DatabaseSession.ID: Data] = [:]
        for session in sessions {
            current[session.id] = Self.bookmark(for: session.databaseURL) ?? openBookmarks[session.id]
        }
        openBookmarks = current
        let bookmarks = sessions.compactMap { current[$0.id] } + unreachableDatabases.map(\.bookmark)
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
        // A bookmark that cannot be made keeps the entry's earlier one.
        guard let bookmark = Self.bookmark(for: url)
            ?? recents.first(where: { Self.isSameFile($0.url, url) })?.bookmark
        else { return }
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

    // On the Mac a bookmark carries its own security scope only with this option; the
    // sandbox grants a file the user chose through a bookmark made and resolved with it. iOS
    // has no such option: a bookmark of a URL from the document picker keeps its access
    // without one, and the same `startAccessingSecurityScopedResource` pairing applies.
    #if os(macOS)
    private static let bookmarkCreationOptions: URL.BookmarkCreationOptions = .withSecurityScope
    private static let bookmarkResolutionOptions: URL.BookmarkResolutionOptions = .withSecurityScope
    #else
    private static let bookmarkCreationOptions: URL.BookmarkCreationOptions = []
    private static let bookmarkResolutionOptions: URL.BookmarkResolutionOptions = []
    #endif

    private static func bookmark(for url: URL) -> Data? {
        try? url.bookmarkData(
            options: bookmarkCreationOptions, includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    /// A stale bookmark still resolves; whether it was stale is not used. The next
    /// `bookmark(for:)` of a file the app holds access to renews it.
    private static func resolveBookmark(_ bookmark: Data) throws -> URL {
        var isStale = false
        return try URL(
            resolvingBookmarkData: bookmark, options: bookmarkResolutionOptions,
            relativeTo: nil, bookmarkDataIsStale: &isStale)
    }

    private static func resolve(_ bookmark: Data) -> URL? {
        try? resolveBookmark(bookmark)
    }

    /// Whether `url` is under /Volumes on a volume that is not mounted. Where /Volumes cannot
    /// be looked at, the answer is "not mounted", so the caller keeps what it was going to
    /// forget.
    private static func isOnUnmountedVolume(_ url: URL) -> Bool {
        let parts = url.standardizedFileURL.pathComponents
        guard parts.count > 2, parts[1] == "Volumes" else { return false }
        return !FileManager.default.fileExists(atPath: "/Volumes/" + parts[2])
    }

    private static func isSameFile(_ a: URL, _ b: URL) -> Bool {
        a.standardizedFileURL.resolvingSymlinksInPath()
            == b.standardizedFileURL.resolvingSymlinksInPath()
    }
}

#if os(macOS)
// The Mac's flows: the welcome window, the Open and Save panels, and the notifications that
// lock the databases. iOS shares the rest of `AppState`.
extension AppState {
    // MARK: Windows

    /// Shows the "no database open" window.
    func showWelcome() {
        request(.welcome)
    }

    // MARK: Open

    /// File → Open Database…: asks which file, then opens it. Returns the session for the
    /// file, or nil if the user cancelled or the file could not be opened.
    @discardableResult
    func openDatabaseFromPanel() -> DatabaseSession? {
        guard let url = DatabasePanels.chooseDatabaseToOpen() else { return nil }
        return open(url: url)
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
            startCreated(session, created, generation: generation)
            NSApp.activate()
            return nil
        } catch {
            return AppAlert(title: title, message: DatabaseSession.describe(error))
        }
    }

    // MARK: Launch

    /// Tells the user, once the app has finished launching, which remembered databases could
    /// not be opened (`restoreOpenDatabases`). They stay remembered. Registered from `init`;
    /// the state lives as long as the app, so the observer is never removed.
    private func reportUnreachableAtLaunch() {
        guard !unreachableNamesAtLaunch.isEmpty else { return }
        NotificationCenter.default.addObserver(
            forName: NSApplication.didFinishLaunchingNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.showUnreachableAtLaunch() }
        }
    }

    /// One message per database, each with Forget, so a database that is gone for good can be
    /// dropped instead of being reported at every launch.
    private func showUnreachableAtLaunch() {
        unreachableNamesAtLaunch = []
        for entry in unreachableDatabases {
            let alert = NSAlert()
            alert.messageText = "Could not open “\(entry.name)”"
            alert.informativeText = "It may be on a drive that is not connected, or in a folder that has not synced yet. SpielPasswords remembers it and will try again the next time it launches. Forget removes it from the list; the file is not deleted."
            alert.addButton(withTitle: "OK")
            alert.addButton(withTitle: "Forget")
            if alert.runModal() == .alertSecondButtonReturn { forgetUnreachable(entry.id) }
        }
    }

    // MARK: Quitting

    /// Settles the changes that could not be written before the app quits, one database at a
    /// time: each one's window comes forward and asks
    /// (`DatabaseSession.resolveUnwrittenChanges(completion:)`). `completion(true)` once
    /// every question is answered and none stopped the quit; `completion(false)` if one was
    /// cancelled. Quitting again while the questions are up changes nothing: the pending
    /// answer still arrives.
    func confirmQuit(completion: @escaping (Bool) -> Void) {
        guard !isAskingAboutUnwrittenChanges else { return }
        endEdits()
        isAskingAboutUnwrittenChanges = true
        resolveUnwrittenChanges(of: sessions.filter(\.hasUnwrittenChanges)) { [weak self] proceed in
            self?.isAskingAboutUnwrittenChanges = false
            completion(proceed)
        }
    }

    /// Ends every open edit, each saving the field being typed in, so that a write that
    /// fails there is among the changes a quit, a close, or a lock asks about.
    func endEdits() {
        for session in sessions { session.endEdit() }
    }

    /// Lock (⌘L, Lock All Databases): asks first about each database with changes that could
    /// not be written, as a quit does, and locks every database once the questions are
    /// answered. Cancel in any of them stops the lock.
    func lockAllAfterAsking() {
        confirmQuit { [weak self] proceed in
            if proceed { self?.lockAll() }
        }
    }

    private func resolveUnwrittenChanges(
        of pending: [DatabaseSession], completion: @escaping (Bool) -> Void
    ) {
        guard let session = pending.first else {
            completion(true)
            return
        }
        let rest = Array(pending.dropFirst())
        session.resolveUnwrittenChanges { [weak self] proceed in
            guard proceed, let self else {
                completion(false)
                return
            }
            self.resolveUnwrittenChanges(of: rest, completion: completion)
        }
    }

    // MARK: Locking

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
}
#endif

#if os(iOS)
// The database list's flows: databases that could not be reached, the notifications that lock
// the databases, removing a database from the list, and making a new one with the system's
// file exporter. The Mac has its own (above).
extension AppState {
    /// A remembered database that could not be reached at launch, for the list to show as
    /// unavailable.
    struct UnavailableDatabase: Identifiable {
        let id: UUID
        let name: String
        /// Why it is not available, in a few words.
        let reason: String
    }

    var unavailableDatabases: [UnavailableDatabase] {
        unreachableDatabases.map {
            UnavailableDatabase(
                id: $0.id, name: $0.name,
                reason: $0.url == nil ? "Location not available" : "File not found")
        }
    }

    /// Opens, as locked sessions, the remembered databases that could not be reached before
    /// and can be now (a provider that has caught up, a drive that is back). Those still out
    /// of reach stay remembered and listed as unavailable. Called when the app becomes active.
    func retryUnreachableDatabases() {
        guard !unreachableDatabases.isEmpty else { return }
        var changed = false
        for entry in unreachableDatabases {
            if case .unreachable = restore(entry.bookmark) { continue }
            unreachableDatabases.removeAll { $0.id == entry.id }
            changed = true
        }
        if changed { persistOpenDatabases() }
    }

    // MARK: Locking

    /// Registered once, from `init`. Each handler runs on the main thread (`queue: .main`),
    /// so it can assume the main actor and lock synchronously, as the Mac's do. The state
    /// lives as long as the app, so the observers are never removed.
    ///
    /// Going to the background does not lock (`DESIGN.md` → Unlock and lock): a password can
    /// be pasted elsewhere and the app picked up again. The privacy cover (`PrivacyCover`)
    /// hides the records while the app is not active. Coming back after more than 5 minutes
    /// locks, and the app keeps running for a short while after it is left, so a device lock
    /// soon after is still seen (`Backgrounding`).
    private func observeLockTriggers() {
        let center = NotificationCenter.default
        // Posted while the app is running, as the device locks. This needs a device
        // passcode: without one the system keeps no protected data, never posts this, and
        // the databases stay unlocked when the device locks.
        center.addObserver(
            forName: UIApplication.protectedDataWillBecomeUnavailableNotification, object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.lockAll(reason: .deviceLocked) }
        }
        // The app is closed while it is running. It does not post when the system ends a
        // suspended app. Databases are locked, ending any open edit, and none is forgotten.
        center.addObserver(
            forName: UIApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.willTerminate()
                self?.lockAll(reason: .quit)
            }
        }
        center.addObserver(
            forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.retryUnreachableDatabases() }
        }
        center.addObserver(
            forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.backgrounding.didEnterBackground()
                self?.suspendWatching()
                // iOS ends a suspended app without a notification, and going to the
                // background does not lock: an open edit ends now, with its last field saved.
                for session in self?.sessions ?? [] { session.endEdit() }
            }
        }
        // Posted before the app becomes active, and so before the scene's phase becomes
        // `.active`, which is when `PrivacyCover` stops covering it. The observer runs
        // synchronously on the main thread, so every database is locked before the cover
        // comes off and before any record can be drawn.
        center.addObserver(
            forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.backgrounding.willEnterForeground() { self.lockAll(reason: .awayTooLong) }
                // After the lock check: what stays unlocked watches its file again and
                // merges what changed while the app was away.
                self.resumeWatching()
            }
        }
    }

    // MARK: Watching the files

    /// The app went to the background. iOS requires file presenters to be removed from a
    /// suspended app (another process's coordinated write would wait for it), so no
    /// unlocked database watches its file until the app is back in front.
    private func suspendWatching() {
        isWatchingSuspended = true
        for session in sessions { session.suspendWatching() }
    }

    /// The app is coming back to the front: every unlocked database watches its file again
    /// and looks at it once (`DatabaseSession.resumeWatching()`).
    private func resumeWatching() {
        isWatchingSuspended = false
        for session in sessions where session.isUnlocked { session.resumeWatching() }
    }

    // MARK: Removing

    /// Removes an open database from the list: closes its session, which ends an open edit,
    /// and forgets the file. The file itself is never touched. If the session cannot close,
    /// the database stays, and the reason goes to `alert`.
    func forget(_ session: DatabaseSession) {
        let url = session.databaseURL
        guard session.canClose() else {
            alert = session.alert
            session.alert = nil
            return
        }
        session.close()
        recents.removeAll { Self.isSameFile($0.url, url) }
        saveRecents()
    }

    /// Removes a database that could not be reached from the list, and with it the
    /// bookmark kept for a later launch.
    func forget(_ unavailable: UnavailableDatabase) {
        forgetUnreachable(unavailable.id)
    }

    // MARK: New database

    /// A database that has been made but has no file yet: the user is choosing where the
    /// system's file exporter writes it.
    struct NewDatabase {
        fileprivate let vault: Vault
        /// The encrypted file, as the exporter writes it.
        let data: Data
        fileprivate let generation: Int
    }

    /// Makes the database off the main thread (key calibration takes about a second).
    /// `password` was already checked by `NewMasterPassword`.
    func makeNewDatabase(password: String) async throws -> NewDatabase {
        // Taken before the work and the file exporter, which let a lock happen meanwhile.
        let generation = lockGeneration
        let created = try await DatabaseSession.makeDatabase(password: password)
        return NewDatabase(vault: created.vault, data: created.data, generation: generation)
    }

    /// The exporter has written the file at `url`: checks that it holds the database, then
    /// opens it unlocked and remembers it. The file is replaced if the user chose the
    /// file of a database in the list, so that session has nothing left to show and is
    /// closed first.
    func openNewDatabase(_ new: NewDatabase, at url: URL) throws -> DatabaseSession {
        if let replaced = sessions.first(where: { $0.isFile(url) }) { replaced.close() }
        let session = DatabaseSession(
            appState: self, url: url, databaseID: new.vault.databaseID)
        do {
            guard try session.checkFile() == new.vault.databaseID else {
                throw DatabaseFileError.differentDatabase
            }
        } catch {
            session.releaseAccess()
            throw error
        }
        startCreated(session, (new.vault, new.data), generation: new.generation)
        return session
    }
}
#endif

#if os(iOS)
/// When the app went to the background, and the background task that keeps it running for a
/// short while after that, so a device lock soon after is still delivered
/// (`protectedDataWillBecomeUnavailable` is only posted to a running app).
@MainActor
private final class Backgrounding {
    /// More than this long away locks every database (`DESIGN.md` → Unlock and lock).
    private static let limit: Duration = .seconds(300)

    /// The time away that locks. A debug build can shorten it for testing with the launch
    /// argument `-SPAwayLockSeconds <seconds>` or the user default of that name; a release
    /// build has no such override.
    private static var awayLimit: Duration {
        #if DEBUG
        if UserDefaults.standard.object(forKey: "SPAwayLockSeconds") != nil {
            let seconds = UserDefaults.standard.double(forKey: "SPAwayLockSeconds")
            if seconds >= 0 { return .seconds(seconds) }
        }
        #endif
        return limit
    }

    /// `ContinuousClock` counts while the device sleeps, which is when most time away
    /// passes (`SuspendingClock` and `ProcessInfo.systemUptime` stop during sleep and would
    /// stretch it), and it does not follow the wall clock, so changing the device's date or
    /// time cannot extend the time away.
    private let clock = ContinuousClock()

    /// When the app last entered the background; nil while it is in the foreground.
    private var enteredBackground: ContinuousClock.Instant?

    private var task = UIBackgroundTaskIdentifier.invalid

    func didEnterBackground() {
        enteredBackground = clock.now
        endTask()
        // The expiration handler runs on the main thread, shortly before the system would
        // suspend the app. The task ends there at the latest.
        task = UIApplication.shared.beginBackgroundTask(withName: "Notice a device lock") {
            [weak self] in
            MainActor.assumeIsolated { self?.endTask() }
        }
    }

    /// Ends the background task, and says whether the app was away for longer than the
    /// limit. A foreground that was not preceded by a background (none was recorded) is
    /// not away.
    func willEnterForeground() -> Bool {
        endTask()
        guard let start = enteredBackground else { return false }
        enteredBackground = nil
        return clock.now - start > Self.awayLimit
    }

    /// Ends the task once: the identifier is reset first, so an expiry and a return that
    /// both arrive cannot end it twice.
    private func endTask() {
        guard task != .invalid else { return }
        let ending = task
        task = .invalid
        UIApplication.shared.endBackgroundTask(ending)
    }
}
#endif
